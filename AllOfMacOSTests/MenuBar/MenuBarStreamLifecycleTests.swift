import XCTest
@testable import AOMCore
@testable import AllOfMacOS

final class MenuBarStreamLifecycleTests: XCTestCase {
    func testTerminalCommandIsPrivateAndNeverOverwritesAnExistingFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let original = Data("first".utf8)
        try MenuBarScripts.writeTerminalCommand(original, to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o700)
        XCTAssertThrowsError(try MenuBarScripts.writeTerminalCommand(Data(), to: file))
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    func testLockedStreamCoalescesUntilUnlockWithoutSchedulingMoreDraws() {
        let inbox = MenuBarStreamInbox()
        XCTAssertFalse(inbox.receive("A"))
        XCTAssertTrue(inbox.receive("~~~"))
        XCTAssertNil(inbox.drain(screenInUse: false))
        for line in ["B", "~~~", "C", "~~~", "partial"] { XCTAssertFalse(inbox.receive(line)) }
        XCTAssertEqual(inbox.drain(screenInUse: true)?.content, "C")
        XCTAssertTrue(inbox.receive("~~~"))
        XCTAssertEqual(inbox.drain()?.content, "partial")
    }

    func testOnlyCompleteFramesCanRequestDrawAndTheNewestReplacesQueuedFrames() {
        let inbox = MenuBarStreamInbox()
        XCTAssertFalse(inbox.receive("A"))
        XCTAssertNil(inbox.drain())
        XCTAssertTrue(inbox.receive("~~~"))
        XCTAssertFalse(inbox.receive("B"))
        XCTAssertEqual(inbox.drain()?.content, "A")
        XCTAssertFalse(inbox.receive("---"))
        XCTAssertFalse(inbox.receive("Action"))
        XCTAssertNil(inbox.drain(), "Keep displaying A until B has a closing delimiter")
        XCTAssertTrue(inbox.receive("~~~"))
        XCTAssertFalse(inbox.receive("C"))
        XCTAssertFalse(inbox.receive("~~~"), "Only one main-thread draw may be pending")
        XCTAssertEqual(inbox.drain()?.content, "C")
        XCTAssertNil(inbox.drain())
    }

    func testOrderlyEOFFlushesTheNewestValidTailWithoutWaitingForScheduledDraw() {
        let inbox = MenuBarStreamInbox()
        for line in ["First", "---", "Old row"] { XCTAssertFalse(inbox.receive(line)) }
        XCTAssertTrue(inbox.receive("~~~"))
        for line in ["Final", "---", "New row"] { XCTAssertFalse(inbox.receive(line)) }
        XCTAssertEqual(inbox.finish(completeTail: true)?.content, "Final\n---\nNew row")
        XCTAssertNil(inbox.drain())
        XCTAssertFalse(inbox.receive("Late callback"))
    }

    func testOversizedFrameCannotPublishItsPrefixAndWarningIsOncePerStream() {
        let warnings = WarningRecorder()
        let inbox = MenuBarStreamInbox(onWarning: { warnings.record($0) })
        for line in ["A", "---", "Previous safe action"] { XCTAssertFalse(inbox.receive(line)) }
        XCTAssertTrue(inbox.receive("~~~"))
        let line = String(repeating: "a", count: 65_536)
        for _ in 0..<1_000 { XCTAssertFalse(inbox.receive(line)) }
        XCTAssertFalse(inbox.receive("~~~"), "Discard the entire over-limit frame")
        XCTAssertEqual(inbox.drain()?.content, "A\n---\nPrevious safe action")
        XCTAssertFalse(inbox.receive("Incomplete"))
        inbox.limit(.stdoutLine)
        XCTAssertFalse(inbox.receive("~~~"))
        XCTAssertNil(inbox.drain())
        XCTAssertFalse(inbox.receive("Recovered"))
        XCTAssertTrue(inbox.receive("~~~"))
        XCTAssertEqual(inbox.drain()?.content, "Recovered")
        XCTAssertEqual(warnings.get(), [.frame])
    }

    func testEOFDoesNotFlushAKnownInvalidTail() {
        let inbox = MenuBarStreamInbox(onWarning: { _ in })
        XCTAssertFalse(inbox.receive("Good"))
        XCTAssertTrue(inbox.receive("~~~"))
        XCTAssertFalse(inbox.receive("Bad"))
        inbox.limit(.stdoutLine)
        XCTAssertEqual(inbox.finish(completeTail: true)?.content, "Good")
    }

    func testClosingWithoutOrderlyEOFDiscardsTheUnterminatedTail() {
        let inbox = MenuBarStreamInbox()
        XCTAssertFalse(inbox.receive("Good"))
        XCTAssertTrue(inbox.receive("~~~"))
        XCTAssertFalse(inbox.receive("Not complete"))
        XCTAssertEqual(inbox.finish()?.content, "Good")
    }

    private final class WarningRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [MenuBarStreamInbox.Limit] = []

        func record(_ value: MenuBarStreamInbox.Limit) {
            lock.withLock { values.append(value) }
        }

        func get() -> [MenuBarStreamInbox.Limit] {
            lock.withLock { values }
        }
    }

    func testCancelAndLatestRestartNeverRequestASecondStop() {
        var retirement = MenuBarStreamRetirement<String>()
        XCTAssertTrue(retirement.request("first"))
        XCTAssertTrue(retirement.isRetiring)
        XCTAssertFalse(retirement.request("latest"))
        XCTAssertEqual(retirement.next, "latest")
        XCTAssertFalse(retirement.request(nil))
        XCTAssertNil(retirement.next)
    }

    func testOutputSignaturePreservesFieldBoundariesAndFailurePresence() {
        let separator = "\u{1}"
        XCTAssertNotEqual(MenuBarScriptOutput.signature(stdout: "b" + separator + "c", failure: "a", dark: false),
                          MenuBarScriptOutput.signature(stdout: "c", failure: "a" + separator + "b", dark: false))
        XCTAssertNotEqual(MenuBarScriptOutput.signature(stdout: "", failure: nil, dark: false),
                          MenuBarScriptOutput.signature(stdout: "", failure: "", dark: false))
    }

    func testStreamingRequiresFreshApprovalAndDropsOversizedCompleteLines() {
        let url = URL(fileURLWithPath: "/private/tmp/fixture.sh")
        let interval = MenuBarScripts.Script(url: url, name: "Fixture", interval: nil)
        let stream = MenuBarScripts.Script(url: url, name: "Fixture", interval: nil, isStreamable: true)
        XCTAssertEqual(interval.id, stream.id)
        XCTAssertNotEqual(interval.approvalKey, stream.approvalKey)

        var data = Data("Good\n~~~\n01234567890123456\nshort\r\nnext".utf8)
        XCTAssertEqual(StreamingCommand.takeLineRecords(from: &data, limit: 16),
                       [.text("Good"), .text("~~~"), .overLimit, .text("short")])
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "next")
    }
}
