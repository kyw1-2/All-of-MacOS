import XCTest
@testable import AOMCore
@testable import AllOfMacOS

final class MenuBarStreamLifecycleTests: XCTestCase {
    func testEOFDrainsTheNewestFrameWithoutWaitingForScheduledDraw() {
        let inbox = MenuBarStreamInbox()
        XCTAssertTrue(inbox.receive("First"))
        for line in ["---", "Old row", "~~~", "Final", "---", "New row"] {
            XCTAssertFalse(inbox.receive(line), "Only one UI callback may be pending")
        }
        XCTAssertEqual(inbox.finish().content, "Final\n---\nNew row")
        XCTAssertNil(inbox.drain())
        XCTAssertFalse(inbox.receive("Late callback"))
    }

    func testBurstCapacityAndResetSurviveIgnoredLines() {
        let inbox = MenuBarStreamInbox()
        let line = String(repeating: "a", count: 65_536)
        XCTAssertTrue(inbox.receive(line))
        for _ in 0..<1_000 { XCTAssertFalse(inbox.receive(line)) }
        let first = inbox.drain()
        XCTAssertEqual(first?.lines.count, 3)
        XCTAssertLessThanOrEqual(first?.bytes ?? Int.max, MenuBarStreamBuffer.byteLimit)
        XCTAssertTrue(inbox.receive("~~~"))
        XCTAssertFalse(inbox.receive("Recovered"))
        XCTAssertEqual(inbox.drain()?.content, "Recovered")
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

        var data = Data("01234567890123456\nshort\r\nnext".utf8)
        XCTAssertEqual(StreamingCommand.takeLines(from: &data, limit: 16), ["short"])
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "next")
    }
}
