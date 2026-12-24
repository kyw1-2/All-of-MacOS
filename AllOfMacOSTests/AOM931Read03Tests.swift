import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1, the line-by-line read of the system tools: battery care, clean-up,
/// Keep Awake, the network and the Mac's own settings. What each fix promises,
/// where it can be asked without the Mac's hardware.
final class AOM931Read03Tests: XCTestCase {
    // MARK: Battery

    func testAHoldSaysWhatItDoesFromHere() {
        func line(_ limit: Int, _ percent: Int, _ onAdapter: Bool) -> String {
            HardwareCareModel.holdLine(limit: limit, percent: percent, onAdapter: onAdapter)
        }
        XCTAssertTrue(line(85, 85, true).hasPrefix("Holding at 85%"))
        XCTAssertTrue(line(85, 82, true).hasPrefix("Charges to 85%"), "it still charges three percent")
        XCTAssertTrue(line(80, 60, true).hasPrefix("Charges to 80%"))
        XCTAssertFalse(line(85, 85, false).contains("rests"), "on battery nothing rests")
    }

    // MARK: Keep Awake

    /// A rule ends it without telling the display rule that a person did.
    @MainActor
    func testARuleEndsASessionAndGivesTheAssertionBack() {
        let service = KeepAwakeService()
        service.blockedByLowPower = { false }
        service.blockedBatteryPercent = { nil }
        var released: [UInt32] = []
        service.createAssertion = { minutes, display in .init(id: 9, minutes: minutes, keepDisplay: display, endsAt: nil) }
        service.releaseAssertion = { released.append($0) }
        service.end(byRule: "Low Power Mode is on")
        XCTAssertTrue(released.isEmpty, "nothing was on")
        XCTAssertTrue(service.start(minutes: 90, keepDisplay: false))
        service.end(byRule: "Low Power Mode is on")
        XCTAssertEqual(released, [9])
        XCTAssertFalse(service.hasAssertion)
    }
}
