import AOMCore
import AppKit
import ApplicationServices
import AVFoundation
import CoreAudio
import Darwin
import XCTest
@testable import AllOfMacOS

final class ServiceTransitionTests: XCTestCase {
    func testLiveAirPlayOutputGetsGraceOnFirstMissingRead() {
        XCTAssertFalse(SharedOutputRenderer.releasesMissingAirPlay(missingFor: 0, deviceAlive: true))
        XCTAssertTrue(SharedOutputRenderer.releasesMissingAirPlay(missingFor: SharedOutputRenderer.airPlayMissingGrace, deviceAlive: true))
        XCTAssertTrue(SharedOutputRenderer.releasesMissingAirPlay(missingFor: 0, deviceAlive: false))
    }

    func testAudioReformatFailureReportsPartialTake() {
        let url = URL(fileURLWithPath: "/take.m4a")
        for silent in [true, false] {
            XCTAssertEqual(SoundFileEnd.recorded(url, problem: "format", silent: silent), .cut(url, "format"))
            XCTAssertEqual(SoundFileEnd.recorded(url, problem: SoundFileEnd.restartProblem, silent: silent),
                           .cut(url, SoundFileEnd.restartProblem))
        }
        XCTAssertEqual(SoundFileEnd.recorded(url, problem: nil, silent: false), .made(url))
    }

    func testEmptyAudioTakeNeverDeletesAnUnownedOrReplacedFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("take.m4a")
        try Data([1]).write(to: url)
        SoundRecordingInput.removeEmptyTake(at: url, createdIdentity: nil)
        let original = try XCTUnwrap(CaptureHistoryEntry.facts(url.path))
        try FileManager.default.moveItem(at: url, to: folder.appendingPathComponent("moved.m4a"))
        try Data([2]).write(to: url)
        SoundRecordingInput.removeEmptyTake(at: url, createdIdentity: original.identity)
        XCTAssertEqual(try Data(contentsOf: url), Data([2]))
        SoundRecordingInput.removeEmptyTake(at: url, createdIdentity: CaptureHistoryEntry.facts(url.path)?.identity)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    @MainActor
    func testDelayedCaptureCopyRejectsNewerClipboard() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let revision = CaptureClipboardRevision(board)
        try revision.check()
        board.clearContents()
        XCTAssertTrue(board.setString("newer", forType: .string))
        XCTAssertThrowsError(try revision.check())
        XCTAssertEqual(board.string(forType: .string), "newer")
    }

    /// Two captures in a row: the first copy lands while the second is encoded.
    @MainActor
    func testASecondCaptureReplacesTheCopyOfTheFirst() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let second = CaptureClipboardRevision(board)
        board.clearContents()
        CaptureClipboardRevision.wrote(board)
        XCTAssertNoThrow(try second.check())
        board.clearContents()
        XCTAssertThrowsError(try second.check())
    }

    func testRecordingRestartNeverDiscardsFailedTakeWithPictures() {
        XCTAssertEqual(ScreenRecordingService.cancellation(toTrash: true, hasPictures: true, status: .failed), .keep)
        XCTAssertEqual(ScreenRecordingService.cancellation(toTrash: true, hasPictures: true, status: .writing), .finish)
        XCTAssertEqual(ScreenRecordingService.cancellation(toTrash: true, hasPictures: true, status: .completed), .trash)
        XCTAssertEqual(ScreenRecordingService.cancellation(toTrash: false, hasPictures: true, status: .writing), .discard)
        XCTAssertEqual(ScreenRecordingService.cancellation(toTrash: true, hasPictures: false, status: .writing), .discard)
    }

    @MainActor
    func testRecordingNameAvoidsOrphanedSidecars() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let date = Date(timeIntervalSince1970: 10)
        let movie = ScreenRecordingService.uniqueRecordingURL(in: folder, at: date)
        for file in [AOMCursorJournal.url(for: movie), AOMCursorTrack.sidecarURL(for: movie), AOMStudioCameraFrames.url(for: movie)] {
            try Data([42]).write(to: file, options: .withoutOverwriting)
            XCTAssertNotEqual(ScreenRecordingService.uniqueRecordingURL(in: folder, at: date), movie)
            try FileManager.default.removeItem(at: file)
        }
        XCTAssertEqual(ScreenRecordingService.uniqueRecordingURL(in: folder, at: date), movie)
    }

    func testGrabTapLossCancelsCarryAndIgnoresLateLookup() {
        var grab = WindowGrabMachine()
        _ = grab.pressed(.left, at: .zero, verb: .move)
        _ = grab.looked(found: true)
        _ = grab.dragged(.left, to: CGPoint(x: 20, y: 10))
        XCTAssertTrue(grab.isCarrying)
        XCTAssertEqual(grab.lost(), .cancel)
        XCTAssertTrue(grab.isIdle)
        XCTAssertTrue(grab.looked(found: true).isEmpty)
        XCTAssertTrue(grab.released(.left, at: .zero).passes)
    }

    func testAppRestWaitsForBothWakeAndActiveSession() {
        var state = AppRest.Availability()
        XCTAssertTrue(state.ready)
        state.inactive = true
        state.asleep = true
        state.inactive = false
        XCTAssertFalse(state.ready)
        state.inactive = true
        state.asleep = false
        XCTAssertFalse(state.ready)
        state.inactive = false
        XCTAssertTrue(state.ready)
        state.shuttingDown = true
        XCTAssertFalse(state.ready)
    }

    func testWorkspaceRecoveryConsumesEachCornerMatchOnlyOnce() {
        let target = WindowManager.Target(window: AXUIElementCreateApplication(getpid()), pid: getpid())
        let corner = CGRect(x: 999, y: 799, width: 400, height: 300)
        var windows = ["first", "second"].map {
            WindowManager.OpenWindow(target: target, bundleID: "a", title: "", identifier: $0, frame: corner)
        }
        XCTAssertEqual(Workspaces.takeParkedWindow(pid: getpid(), parked: corner, from: &windows)?.identifier, "first")
        XCTAssertEqual(Workspaces.takeParkedWindow(pid: getpid(), parked: corner, from: &windows)?.identifier, "second")
        XCTAssertNil(Workspaces.takeParkedWindow(pid: getpid(), parked: corner, from: &windows))
    }

    func testARecoveredWindowIsNotPutOnAMonitorThatIsGone() {
        let laptop = CGRect(x: 0, y: 0, width: 1440, height: 900), screens = [(frame: laptop, visible: laptop)]
        let near = CGRect(x: 100, y: 100, width: 600, height: 400), far = CGRect(x: 2000, y: 100, width: 600, height: 400)
        XCTAssertEqual(Workspaces.reachable(near, screens: screens), near)
        XCTAssertTrue(laptop.contains(Workspaces.reachable(far, screens: screens)))
        XCTAssertEqual(Workspaces.reachable(far, screens: []), far)
    }

    func testWorkspaceRecoveryKeepsAWindowWhoseAppDidNotAnswer() {
        let corner = CGRect(x: 999, y: 799, width: 400, height: 300)
        XCTAssertTrue(Workspaces.stillWaits(pid: 7, parked: corner, among: [(7, corner.offsetBy(dx: 3, dy: -2))]))
        XCTAssertFalse(Workspaces.stillWaits(pid: 7, parked: corner, among: [(8, corner)]), "another app's")
        XCTAssertFalse(Workspaces.stillWaits(pid: 7, parked: corner, among: [(7, corner.offsetBy(dx: -500, dy: -400))]), "moved by hand")
    }

    @MainActor
    func testQuitRestoresOffMainInPIDOrderAndKeepsOnlyFailures() async {
        let items = [1, 2, 1, 2].map { pid in
            let target = WindowManager.Target(window: AXUIElementCreateApplication(getpid()), pid: pid_t(pid))
            return Workspaces.Item(target: target, bundleID: "a", appName: "A", home: .zero, parked: .zero)
        }
        let writes = AOMLocked([Int]())
        let done = expectation(description: "restored")
        Workspaces.restore(items, on: DispatchQueue(label: "restore", attributes: .concurrent)) { index in
            XCTAssertFalse(Thread.isMainThread)
            writes.withValue { $0.append(index) }
            return index == 0 || index == 3
        } completion: { failed in
            XCTAssertEqual(failed.map(\.id), [items[1].id, items[2].id])
            XCTAssertEqual(writes.value.filter { $0.isMultiple(of: 2) }, [0, 2])
            XCTAssertEqual(writes.value.filter { !$0.isMultiple(of: 2) }, [1, 3])
            done.fulfill()
        }
        await fulfillment(of: [done], timeout: 3)
    }

    func testWorkspaceReparkKeepsUnmovedWindowsAndActualLanding() {
        let target = WindowManager.Target(window: AXUIElementCreateApplication(getpid()), pid: getpid())
        let old = CGRect(x: 999, y: 799, width: 400, height: 300)
        let first = Workspaces.Item(target: target, bundleID: "a", appName: "A", home: .zero, parked: old)
        let second = Workspaces.Item(target: target, bundleID: "a", appName: "A", home: .zero, parked: old)
        let landed = old.offsetBy(dx: 200, dy: 100)
        let result = Workspaces.reparked([2: [first], 3: [second]], frames: [first.id: landed])
        XCTAssertEqual(result[2]?.first?.parked, landed)
        XCTAssertEqual(result[3]?.first?.parked, old)
    }

    func testDuckTracksMicrophoneStopWithOutputStillOpen() throws {
        guard #available(macOS 14.2, *) else { throw XCTSkip("Process audio requires macOS 14.2") }
        XCTAssertTrue(DuckMusic.playbackChanges.contains(kAudioProcessPropertyIsRunningInput))
        XCTAssertTrue(DuckMusic.playbackChanges.contains(kAudioProcessPropertyIsRunningOutput))
        var rule = DuckMusic.Rule()
        for n in 0...4 { _ = rule.hears(0, inCall: true, at: Double(n) * 0.3) }
        XCTAssertEqual(rule.hears(0, inCall: false, at: 3.3), .bringBack)
    }

    func testLateMusicVolumeReadBelongsOnlyToItsDuck() throws {
        var rule = DuckMusic.Rule()
        for n in 0...4 { _ = rule.hears(1, inCall: false, at: Double(n) * 0.3) }
        let ticket = try XCTUnwrap(rule.lowering)
        XCTAssertEqual(rule.over(), .bringBack)
        XCTAssertNil(rule.lowering)
        for n in 5...9 { _ = rule.hears(1, inCall: false, at: Double(n) * 0.3) }
        XCTAssertNotEqual(try XCTUnwrap(rule.lowering), ticket)
    }

    func testDisplayWakeCannotOutliveStopOrAnotherSleep() {
        var wake = BuiltInDisplayOff.WakeDelay()
        wake.sleep()
        let first = wake.begin()
        wake.sleep()
        XCTAssertFalse(wake.finish(first))
        XCTAssertTrue(wake.isAsleep)
        let second = wake.begin()
        wake = .init()
        XCTAssertFalse(wake.finish(second))
        XCTAssertFalse(wake.isAsleep)
        wake.sleep()
        let last = wake.begin()
        XCTAssertTrue(wake.finish(last))
        XCTAssertFalse(wake.isAsleep)
    }
}
