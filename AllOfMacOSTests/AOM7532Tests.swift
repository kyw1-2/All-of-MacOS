import AppKit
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

    func testTheFirstPressAsksAndOnlyASeparateSecondPressOnTheSameRowEnds() {
        var confirmation = PaletteProcesses.Confirmation()
        XCTAssertEqual(confirmation.press("proc.1.10", isRepeat: false), .ask)
        XCTAssertEqual(confirmation.press("proc.1.10", isRepeat: true), .ignore, "a held-down Return never counts")
        XCTAssertEqual(confirmation.armed, "proc.1.10", "and leaves the question up")
        XCTAssertEqual(confirmation.press("proc.1.10", isRepeat: false), .kill)
        XCTAssertNil(confirmation.armed)
        XCTAssertEqual(confirmation.press("proc.1.10", isRepeat: false), .ask, "the next press asks again")
    }

    func testAnotherRowOrAReusedPIDIsAskedAboutAfresh() {
        var confirmation = PaletteProcesses.Confirmation()
        XCTAssertEqual(confirmation.press("proc.1.10", isRepeat: false), .ask)
        // A reordered list puts another process under the selection.
        XCTAssertEqual(confirmation.press("proc.2.20", isRepeat: false), .ask)
        // The same PID started again is another instance.
        XCTAssertEqual(confirmation.press("proc.2.21", isRepeat: false), .ask)
        XCTAssertEqual(confirmation.armed, "proc.2.21")
    }

    func testCancelAndAVanishedProcessDropTheQuestion() {
        var confirmation = PaletteProcesses.Confirmation()
        _ = confirmation.press("proc.1.10", isRepeat: false)
        confirmation.cancel()
        XCTAssertEqual(confirmation.press("proc.1.10", isRepeat: false), .ask)
        confirmation.keep(only: ["proc.1.10", "proc.3.30"])
        XCTAssertEqual(confirmation.armed, "proc.1.10", "a refresh that keeps it keeps the question")
        confirmation.keep(only: ["proc.3.30"])
        XCTAssertNil(confirmation.armed, "its process left the list")
    }

    /// A test-only /bin/sleep through the screen's own model: the first
    /// press leaves it running, a repeat doesn't count, a cancel resets, and
    /// only the second separate press ends that instance.
    func testATestProcessSurvivesTheQuestionAndEndsOnTheSecondPress() throws {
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

        screens.requestForceQuit(entry, isRepeat: false) { ended += 1 }
        XCTAssertTrue(PaletteProcesses.isAlive(entry), "the first press only asks")
        let notice = try XCTUnwrap(screens.notice)
        XCTAssertTrue(notice.contains("sleep") && notice.contains("PID \(entry.pid)") && notice.contains("Unsaved work"))

        screens.requestForceQuit(entry, isRepeat: true) { ended += 1 }
        XCTAssertTrue(PaletteProcesses.isAlive(entry), "a repeat doesn't confirm")

        screens.cancelForceQuit()
        XCTAssertNil(screens.killConfirmation.armed)
        XCTAssertNil(screens.notice, "esc takes the question away")
        screens.requestForceQuit(entry, isRepeat: false) { ended += 1 }
        XCTAssertTrue(PaletteProcesses.isAlive(entry), "after a cancel the next press asks again")

        screens.requestForceQuit(entry, isRepeat: false) { ended += 1 }
        target.waitUntilExit()
        XCTAssertFalse(PaletteProcesses.isAlive(entry))
        XCTAssertEqual(ended, 1)
        XCTAssertTrue(other.isRunning, "only that instance")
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
