import XCTest
@testable import AOMCore

final class WindowReturn913Tests: XCTestCase {
    func testUnrelatedProcessInIntermediateSnapshotCannotAuthorizeMove() {
        let part = CGRect(x: 0, y: 0, width: 0.5, height: 1)
        let saved = WindowReturnPlan.Place(window: 1, pid: 11, display: "Desk", part: part)
        let other = WindowReturnPlan.Place(window: 1, pid: 12, display: "Mac", part: part)
        let here = WindowReturnPlan.Place(window: 1, pid: 11, display: "Mac", part: part)
        XCTAssertTrue(WindowReturnPlan.moves(before: [saved], pushed: [other], now: [here], displays: ["Mac", "Desk"]).isEmpty)
        XCTAssertEqual(WindowReturnPlan.moves(before: [saved], pushed: [here], now: [here], displays: ["Mac", "Desk"]), [saved])
    }
}
