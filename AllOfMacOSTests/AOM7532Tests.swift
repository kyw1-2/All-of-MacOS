import AppKit
import Combine
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.53.2 (Astra's review of 7.53.1): Kill Process asks before it force
/// quits, and Tab opens an AI draft from the empty root search.
@MainActor
final class AOM7532Tests: XCTestCase {
    private static let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("AllOfMacOS")

    private func source(_ path: String) throws -> String {
        try String(contentsOf: Self.app.appendingPathComponent(path), encoding: .utf8)
    }

    // MARK: Kill Process — the question

    private typealias Key = PaletteProcesses.Confirmation.Key
    private func ret(_ releases: Int, modifiers: NSEvent.ModifierFlags = [], isRepeat: Bool = false,
                     composing: Bool = false, code: UInt16 = 36) -> PaletteProcesses.Confirmation.Input {
        .key(Key(code: code, modifiers: modifiers, isRepeat: isRepeat, composing: composing, releases: releases))
    }

    func testTheFirstPressAsksAndOnlyAReleasedPlainReturnOnTheSameRowEnds() {
        var confirmation = PaletteProcesses.Confirmation()
        XCTAssertEqual(confirmation.press("proc.1.10", ret(0)), .ask)
        XCTAssertEqual(confirmation.press("proc.1.10", ret(0, isRepeat: true)), .ignore, "the key repeating while held")
        XCTAssertEqual(confirmation.press("proc.1.10", ret(0)), .ignore, "another key down before Return was let go")
        XCTAssertEqual(confirmation.press("proc.1.10", ret(0, code: 36)), .ignore, "the keypad's Enter is the same key")
        XCTAssertEqual(confirmation.armed, "proc.1.10", "and the question stays")
        XCTAssertEqual(confirmation.press("proc.1.10", ret(1)), .kill, "let go, pressed again")
        XCTAssertNil(confirmation.armed)
        XCTAssertEqual(confirmation.press("proc.1.10", ret(2)), .ask, "the next press asks again")
    }

    func testModifiedOrComposingReturnNeverAsksOrConfirms() {
        var confirmation = PaletteProcesses.Confirmation()
        for flag: NSEvent.ModifierFlags in [.shift, .control, .option, .command, .function, [.shift, .command]] {
            XCTAssertEqual(confirmation.press("proc.1.10", ret(0, modifiers: flag)), .ignore)
        }
        XCTAssertEqual(confirmation.press("proc.1.10", ret(0, composing: true)), .ignore, "Return that commits 한글")
        XCTAssertNil(confirmation.armed)
        XCTAssertEqual(confirmation.press("proc.1.10", ret(0, modifiers: .capsLock)), .ask, "Caps Lock is not a combination")
        for flag: NSEvent.ModifierFlags in [.shift, .control, .option, .command] {
            XCTAssertEqual(confirmation.press("proc.1.10", ret(1, modifiers: flag)), .ignore)
        }
        XCTAssertEqual(confirmation.press("proc.1.10", ret(1, composing: true)), .ignore)
        XCTAssertEqual(confirmation.armed, "proc.1.10")
        XCTAssertEqual(confirmation.press("proc.1.10", ret(1)), .kill)
    }

    func testTheEventDecidesTheInput() throws {
        func event(_ type: NSEvent.EventType, code: UInt16 = 36, flags: NSEvent.ModifierFlags = [], isRepeat: Bool = false) -> NSEvent? {
            NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                             characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: isRepeat, keyCode: code)
        }
        let releases: (UInt16) -> Int = { $0 == 36 ? 3 : 0 }
        XCTAssertEqual(PaletteProcesses.Confirmation.input(nil, composing: false, releases: releases), .pointer)
        XCTAssertEqual(PaletteProcesses.Confirmation.input(event(.keyDown), composing: false, releases: releases),
                       ret(3))
        XCTAssertEqual(PaletteProcesses.Confirmation.input(event(.keyDown, code: 76), composing: false, releases: releases),
                       ret(3), "keypad Enter counts as Return")
        XCTAssertEqual(PaletteProcesses.Confirmation.input(event(.keyDown, flags: .shift, isRepeat: true), composing: true,
                                                           releases: releases),
                       ret(3, modifiers: .shift, isRepeat: true, composing: true))
        let click = NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                       context: nil, eventNumber: 0, clickCount: 1, pressure: 0)
        XCTAssertEqual(PaletteProcesses.Confirmation.input(click, composing: false, releases: releases), .pointer)
    }

    func testAClickAsksAndConfirmsLikeAPress() {
        var confirmation = PaletteProcesses.Confirmation()
        XCTAssertEqual(confirmation.press("proc.1.10", .pointer), .ask)
        XCTAssertEqual(confirmation.press("proc.1.10", .pointer), .kill)
        XCTAssertEqual(confirmation.press("proc.1.10", ret(0)), .ask)
        XCTAssertEqual(confirmation.press("proc.1.10", .pointer), .kill, "the footer button after ↩")
    }

    func testAnotherRowOrAReusedPIDIsAskedAboutAfresh() {
        var confirmation = PaletteProcesses.Confirmation()
        XCTAssertEqual(confirmation.press("proc.1.10", ret(0)), .ask)
        XCTAssertEqual(confirmation.press("proc.2.20", ret(1)), .ask, "a reordered list puts another process under ↩")
        XCTAssertEqual(confirmation.press("proc.2.21", ret(2)), .ask, "the same PID started again is another instance")
        XCTAssertEqual(confirmation.armed, "proc.2.21")
    }

    func testCancelAndAVanishedProcessDropTheQuestion() {
        var confirmation = PaletteProcesses.Confirmation()
        _ = confirmation.press("proc.1.10", ret(0))
        confirmation.cancel()
        XCTAssertEqual(confirmation.press("proc.1.10", ret(1)), .ask)
        confirmation.keep(only: ["proc.1.10", "proc.3.30"])
        XCTAssertEqual(confirmation.armed, "proc.1.10", "a refresh that keeps it keeps the question")
        confirmation.keep(only: ["proc.3.30"])
        XCTAssertNil(confirmation.armed, "its process left the list")
    }

    /// A test-only /bin/sleep through the screen's own model and its key
    /// release count: the first Return only asks, a held or modified Return
    /// doesn't count, a cancel resets, and only a Return after a release ends
    /// that instance.
    func testATestProcessSurvivesUntilAReleasedPlainReturn() throws {
        let target = Process(), other = Process()
        for process in [target, other] {
            process.executableURL = URL(fileURLWithPath: "/bin/sleep")
            process.arguments = ["60"]
            try process.run()
        }
        defer { for process in [target, other] where process.isRunning { process.terminate() } }
        let rows = PaletteProcesses.snapshot(apps: [:])
        let entry = try XCTUnwrap(rows.first { $0.pid == target.processIdentifier })
        let screens = PaletteRouteModels()
        var ended = 0
        func press(_ modifiers: NSEvent.ModifierFlags = [], isRepeat: Bool = false, composing: Bool = false) {
            screens.requestForceQuit(entry, input: ret(screens.releases(of: 36), modifiers: modifiers, isRepeat: isRepeat,
                                                       composing: composing)) { ended += 1 }
        }

        press()
        XCTAssertTrue(PaletteProcesses.isAlive(entry), "the first Return only asks")
        let notice = try XCTUnwrap(screens.notice)
        XCTAssertTrue(notice.contains("sleep") && notice.contains("PID \(entry.pid)") && notice.contains("Unsaved work"))
        var published = 0
        let watch = screens.objectWillChange.sink { _ in published += 1 }
        press(isRepeat: true)
        press()
        XCTAssertTrue(PaletteProcesses.isAlive(entry), "held down: neither the repeat nor another key down counts")
        XCTAssertEqual(published, 0, "an ignored press publishes nothing (7.53.4)")
        watch.cancel()
        screens.noteKeyUp(76) // keypad Enter let go
        press(.shift); press(.command); press(.option); press(.control)
        press(composing: true)
        XCTAssertTrue(PaletteProcesses.isAlive(entry), "⇧/⌘/⌥/⌃ Return and a Return that commits 한글 don't count")
        XCTAssertNotNil(screens.killConfirmation.armed)

        screens.cancelForceQuit()
        XCTAssertNil(screens.notice, "esc takes the question away")
        press()
        screens.noteKeyUp(36)
        XCTAssertTrue(PaletteProcesses.isAlive(entry), "after a cancel the next Return asks again")
        press()
        target.waitUntilExit()
        XCTAssertFalse(PaletteProcesses.isAlive(entry))
        XCTAssertEqual(ended, 1)
        XCTAssertTrue(other.isRunning, "only that instance")
    }

    // MARK: Quitting (7.53.5)

    /// The storage queue held by a keychain read nobody answers: quitting
    /// waits a bounded time and goes on, instead of hanging for good.
    func testQuittingDoesNotWaitForeverOnABlockedStorageQueue() throws {
        let queue = DispatchQueue(label: "test.clipboard-storage")
        let held = DispatchSemaphore(value: 0)
        queue.async { held.wait() }
        let start = Date()
        XCTAssertFalse(ClipboardStore.run(on: queue, waitingAtMost: 0.2) {})
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.5)
        held.signal()
        XCTAssertTrue(ClipboardStore.run(on: queue, waitingAtMost: 2) {}, "a free queue finishes in time")
        XCTAssertLessThanOrEqual(ClipboardStore.quitWait, 5)
        let store = try source("Services/ClipboardStore.swift")
        let start2 = try XCTUnwrap(store.range(of: "func flushForQuit()"))
        let end = try XCTUnwrap(store[start2.upperBound...].range(of: "nonisolated static let quitWait"))
        XCTAssertFalse(store[start2.upperBound..<end.lowerBound].contains("queue.sync"), "no unbounded wait at quit")
    }

    func testProtectionIsCheckedAgainRightBeforeTheSignal() {
        // A row read as unprotected that is in fact AOM itself.
        let own = ProcessInfo.processInfo.processIdentifier
        let info = PaletteProcesses.bsd(own)
        let stale = PaletteProcesses.Entry(pid: own, name: "worker", path: nil, started: info?.started ?? 0,
                                           kind: .process, owner: nil, bundleID: nil, memory: nil, isProtected: false)
        XCTAssertEqual(PaletteProcesses.forceQuit(stale), .protected)
        XCTAssertTrue(PaletteProcesses.isProtected(pid: own, name: "worker", path: nil, bundleID: nil))
    }

    func testEveryWayToRunTheRowAsksAndEveryWayAwayCancels() throws {
        let results = try source("Views/Launcher/QuickCommandPalette+Results.swift")
        let start = try XCTUnwrap(results.range(of: "private func killProcessItems()"))
        let end = try XCTUnwrap(results[start.upperBound...].range(of: "private static func bundlePath"))
        let rows = results[start.upperBound..<end.lowerBound]
        XCTAssertTrue(rows.contains("screens.requestForceQuit(entry"), "↩, click, ⌘1…⌘9 and the footer all run the primary")
        // 7.53.4: the key is read at once; the answer lands outside SwiftUI's view update.
        let read = try XCTUnwrap(rows.range(of: "Confirmation.input(NSApp.currentEvent"))
        let later = try XCTUnwrap(rows.range(of: "DispatchQueue.main.async {"))
        let answer = try XCTUnwrap(rows.range(of: "screens.requestForceQuit(entry"))
        XCTAssertTrue(read.lowerBound < later.lowerBound && later.lowerBound < answer.lowerBound)
        XCTAssertFalse(rows.contains("screens.forceQuit("), "nothing ends a process without the question")
        let keys = try source("Views/Launcher/QuickCommandPalette+Interaction.swift")
        XCTAssertTrue(keys.contains("else if screens.killConfirmation.armed != nil { screens.cancelForceQuit() }"))
        let presentation = try source("Views/Launcher/QuickCommandPalette+Presentation.swift")
        XCTAssertTrue(presentation.contains("screens.cancelForceQuit()\n            // A popped screen"), "a new search")
        XCTAssertTrue(presentation.contains("if screens.killConfirmation.armed != nil { screens.cancelForceQuit(); return }"))
        // 7.53.3 (Astra): the effective selection, not only selectedID — an
        // implicit first-row selection changes rows on a reorder without it.
        XCTAssertTrue(presentation.contains(".onChange(of: selected?.id)"))
        XCTAssertTrue(presentation.contains("if let armed = screens.killConfirmation.armed, armed != id { screens.cancelForceQuit() }"))
        let pin = try XCTUnwrap(rows.range(of: "selectedID = entry.id"), "asking pins the selection to its process")
        let ask = try XCTUnwrap(rows.range(of: "screens.requestForceQuit(entry"))
        XCTAssertLessThan(pin.lowerBound, ask.lowerBound)
        let models = try source("Services/Palette/PaletteRoutes/PaletteRouteModels.swift")
        XCTAssertTrue(models.contains("if !on { cancelForceQuit() }"), "leaving the screen or closing the launcher")
    }
}
