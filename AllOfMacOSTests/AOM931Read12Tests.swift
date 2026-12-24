import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1: gestures, keys, the pointer and actions, read line by line.
@MainActor
final class AOM931Read12Tests: XCTestCase {
    /// macOS says the same for a percent less as for the plug pulled.
    func testAPowerAutomationRunsOnceForEachTurn() {
        var power = PowerSourceTurns(onAC: true)
        XCTAssertFalse(power.turned(onAC: true), "a percent more while it charges")
        XCTAssertTrue(power.turned(onAC: false), "unplugged")
        XCTAssertFalse(power.turned(onAC: false), "a percent less")
        XCTAssertFalse(power.turned(onAC: false))
        XCTAssertTrue(power.turned(onAC: true), "plugged in again")
        XCTAssertFalse(power.turned(onAC: true))
    }
}
