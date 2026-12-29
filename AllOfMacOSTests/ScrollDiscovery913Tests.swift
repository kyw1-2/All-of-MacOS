import XCTest
@testable import AOMCore

final class ScrollDiscovery913Tests: XCTestCase {
    func testTypingCoalescesAndStillCatchesLateViewInsertions() {
        var edits = AOMScrollChromePolicy.TextEdits()
        for i in 0...20 { edits.note(at: Double(i) / 20) }
        XCTAssertEqual(edits.due ?? -1, 1.2, accuracy: 0.0001)
        edits.didScan(at: 1.2)
        XCTAssertEqual(edits.due ?? -1, 2.1, accuracy: 0.0001)
        edits.didScan(at: 2.1)
        XCTAssertNil(edits.due, "no periodic walk remains after typing stops")
    }

    func testSustainedTypingIsBoundedAndNeverStarvesANewList() {
        var edits = AOMScrollChromePolicy.TextEdits(), scans: [Double] = []
        for tick in 0...85 {
            let t = Double(tick) / 10
            if tick <= 70 { edits.note(at: t) }
            if let due = edits.due, due <= t {
                scans.append(t)
                edits.didScan(at: t)
            }
        }
        XCTAssertLessThanOrEqual(scans.count, 5)
        XCTAssertEqual(scans.first, 2)
        XCTAssertTrue(scans.contains { $0 >= 7 }, "final state after the last edit was walked")
        XCTAssertNil(edits.due)
    }
}
