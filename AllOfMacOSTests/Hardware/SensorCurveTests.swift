import XCTest
@testable import AOMCore
@testable import AllOfMacOS

final class SensorCurveTests: XCTestCase {
    func testCurveInterpolatesAndRejectsMalformedHelperRequests() {
        let curve = FanCurve.standard
        XCTAssertEqual(FanCurve(wireValue: curve.wireValue), curve)
        XCTAssertEqual(curve.rpm(at: 30), 2000)
        XCTAssertEqual(curve.rpm(at: 60), 2850)
        XCTAssertEqual(curve.rpm(at: 95), 6000)
        XCTAssertNil(FanCurve(wireValue: curve.wireValue + ",broken"))
        var invalid = curve
        invalid.points[1].rpm = 800
        XCTAssertFalse(invalid.isValid)
    }

    func testThresholdAlertsOnceUntilRecovery() {
        let start = Date(timeIntervalSince1970: 500)
        var threshold = SensorThreshold()
        XCTAssertFalse(threshold.record(over: true, at: start, duration: 300))
        XCTAssertFalse(threshold.record(over: true, at: start.addingTimeInterval(299), duration: 300))
        XCTAssertTrue(threshold.record(over: true, at: start.addingTimeInterval(300), duration: 300))
        XCTAssertFalse(threshold.record(over: true, at: start.addingTimeInterval(500), duration: 300))
        XCTAssertFalse(threshold.record(over: false, at: start.addingTimeInterval(501), duration: 300))
        XCTAssertFalse(threshold.record(over: true, at: start.addingTimeInterval(600), duration: 300))
        XCTAssertTrue(threshold.record(over: true, at: start.addingTimeInterval(900), duration: 300))
    }
}
