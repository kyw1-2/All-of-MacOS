@testable import AllOfMacOS
import XCTest

final class BackendAudioSettingsDeadlineTests: XCTestCase {
    func testExpirationStopsFurtherAXWorkAndDiscardsLateReads() {
        var now: TimeInterval = 0
        var reads = 0
        let deadline = AudioOutputService.SettingsRouteDeadline(end: 1, now: { now })
        XCTAssertEqual(deadline.read { reads += 1; return 5 }, 5)
        XCTAssertNil(deadline.read { reads += 1; now = 2; return 6 })
        XCTAssertNil(deadline.read { reads += 1; return 7 })
        XCTAssertEqual(reads, 2, "never start the next AX request after expiry")
        XCTAssertFalse(deadline.isOpen)
    }
}
