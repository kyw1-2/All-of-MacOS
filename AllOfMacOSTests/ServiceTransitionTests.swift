import XCTest
@testable import AllOfMacOS

final class ServiceTransitionTests: XCTestCase {
    func testDisplayWakeCannotOutliveStopOrAnotherSleep() {
        var wake = BuiltInDisplayOff.WakeDelay()
        wake.sleep()
        let first = wake.begin()
        wake.sleep()
        XCTAssertFalse(wake.finish(first))
        XCTAssertTrue(wake.isAsleep)
        let second = wake.begin()
        wake = .init()
        XCTAssertFalse(wake.finish(second))
        XCTAssertFalse(wake.isAsleep)
        wake.sleep()
        let last = wake.begin()
        XCTAssertTrue(wake.finish(last))
        XCTAssertFalse(wake.isAsleep)
    }
}
