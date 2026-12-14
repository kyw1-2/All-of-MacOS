import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.46 audit, app shell and services: defects found by reading the code.
@MainActor
final class AOM746AuditShellTests: XCTestCase, AOMSourceReading {
    /// A save that leaves out `enabled` must not switch an existing automation off.
    func testSavingWithoutEnabledKeepsAnExistingTriggerAsItWas() {
        XCTAssertTrue(AutomationMCP.namedTriggerEnabled(argument: nil, existing: true))
        XCTAssertFalse(AutomationMCP.namedTriggerEnabled(argument: nil, existing: false))
    }

    func testAnExplicitEnabledFlagAlwaysWins() {
        XCTAssertFalse(AutomationMCP.namedTriggerEnabled(argument: false, existing: true))
        XCTAssertTrue(AutomationMCP.namedTriggerEnabled(argument: true, existing: false))
    }

    func testANewTriggerStartsDisabledUnlessAskedOtherwise() {
        XCTAssertFalse(AutomationMCP.namedTriggerEnabled(argument: nil, existing: nil))
        XCTAssertTrue(AutomationMCP.namedTriggerEnabled(argument: true, existing: nil))
    }

}
