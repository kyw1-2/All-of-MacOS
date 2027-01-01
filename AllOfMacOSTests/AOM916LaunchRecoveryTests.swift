import AppKit
import AVFoundation
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class AOM916LaunchRecoveryTests: XCTestCase {
    func testEarlyQuitClosesRestAtLaunchBeforeDeferredRead() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let original = Data(#"{"since":100,"rests":[]}"#.utf8)
        try original.write(to: file)
        let logger = AOMRestLogger(url: file), launch = Date(timeIntervalSinceReferenceDate: 120)
        logger.start(now: launch)
        XCTAssertEqual(try Data(contentsOf: file), original)
        logger.stop(now: launch + 0.1)
        logger.finishStart()
        let written = try JSONDecoder().decode(AOMRestLog.self, from: Data(contentsOf: file))
        XCTAssertEqual(written.rests, [DateInterval(start: launch - 20, duration: 20)])
        XCTAssertEqual(written.since, launch + 0.1)
        XCTAssertEqual(logger.revision, 2)
    }

    func testScratchpadFailureReportingDoesNotOpenNotesAtLaunchOrQuit() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("notes.json")
        let access = ScratchpadStore.Access()
        var called = false
        access.onFailure = { _ in called = true }
        access.opened?.saveNow()
        XCTAssertNil(access.opened)
        let first = access.open(fileURL: file)
        XCTAssertTrue(first === access.open())
        first.onSaveFailure?(CocoaError(.fileWriteOutOfSpace))
        XCTAssertTrue(called)
        first.add("pending")
        access.opened?.saveNow()
        XCTAssertEqual(ScratchpadStore(fileURL: file).notes.map(\.text), ["pending"])
    }

    func testFirstSubscriberAfterUserSwitchWaitsForThisSession() {
        let workspace = NotificationCenter(), session = NotificationCenter()
        let use = AOMScreenUse(workspace: workspace, session: session, onConsole: false)
        XCTAssertFalse(use.isInUse)
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        session.post(name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
        XCTAssertFalse(use.isInUse)
        workspace.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        XCTAssertTrue(use.isInUse)
    }

    func testDictationTapRequiresTheFormatAfterAnalyzerStartup() throws {
        let prepared = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        XCTAssertEqual(try DictationTap.frames(prepared: prepared, current: prepared), 960)
        let rate = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let channels = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        for changed in [rate, channels] {
            XCTAssertThrowsError(try DictationTap.frames(prepared: prepared, current: changed)) { error in
                guard case DictationError.inputChanged = error else { return XCTFail("Expected an input change") }
            }
        }
    }
}
