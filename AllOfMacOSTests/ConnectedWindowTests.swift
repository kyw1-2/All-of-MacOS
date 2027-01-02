import AppKit
import XCTest
@testable import AllOfMacOS

@MainActor
final class ConnectedWindowTests: XCTestCase {
    func testUnpinAndRecoveryYieldToANewerPlacement() {
        let original = CGRect(x: 20, y: 60, width: 400, height: 300)
        let parked = original.offsetBy(dx: -1000, dy: 0)
        let scene = original.offsetBy(dx: 320, dy: 80)
        let journal = WindowPinRestoration.Entry(windowID: 2, pid: 7, bundleID: "fixture", launchDate: Date(),
                                                 frame: original, parkedFrame: parked)
        for live in [parked, scene] {
            XCTAssertEqual(WindowPinRestoration.stillParked(parked, current: live), live == parked)
            XCTAssertEqual(WindowPinRestoration.shouldRecover(journal, current: live, screens: []), live == parked)
        }
        XCTAssertTrue(WindowPinRestoration.stillParked(parked, current: CGRect(origin: parked.origin, size: .init(width: 500, height: 350))))
    }
}
