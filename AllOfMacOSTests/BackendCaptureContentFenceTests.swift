@testable import AllOfMacOS
import XCTest

final class BackendCaptureContentFenceTests: XCTestCase {
    func testTopologyChangeRevokesAnInFlightContentList() {
        var fence = CaptureContentFence()
        let before = fence.begin()
        fence.invalidate()
        XCTAssertFalse(fence.isCurrentTopology(before))
        XCTAssertFalse(fence.publish(before))
        let after = fence.begin()
        XCTAssertTrue(fence.isCurrentTopology(after))
        XCTAssertTrue(fence.publish(after))
        XCTAssertFalse(fence.publish(before))
    }

    func testLateSnapshotCannotReplaceNewerCachedMetadata() {
        var fence = CaptureContentFence()
        let earlier = fence.begin(), later = fence.begin()
        XCTAssertTrue(fence.publish(later))
        XCTAssertTrue(fence.isCurrentTopology(earlier), "older result can belong to its original caller")
        XCTAssertFalse(fence.publish(earlier), "it cannot replace a newer list or its exclusion metadata")
        XCTAssertFalse(fence.publish(later), "a duplicate callback is not a new snapshot")
    }
}
