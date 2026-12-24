import AppKit
import ServiceManagement
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1, reader 29: Settings shows the state things are in, a reset keeps what
/// a person made, and a backup of a folder survives a name that changed only
/// its capitals.
@MainActor
final class AOM931Read29Tests: XCTestCase {
    // MARK: Launch at login

    func testLaunchAtLoginSaysWhatHoldsItBack() {
        typealias Hold = LaunchAtLoginRow.Hold
        XCTAssertNil(Hold.after(asking: true, status: .enabled, error: nil))
        XCTAssertNil(Hold.after(asking: false, status: .notRegistered, error: nil))
        // Off is off, whichever way macOS puts it.
        XCTAssertNil(Hold.after(asking: false, status: .requiresApproval, error: nil))
        XCTAssertEqual(Hold.after(asking: true, status: .requiresApproval, error: nil), .needsApproval)
        // It may refuse outright and wait for the same switch.
        XCTAssertEqual(Hold.after(asking: true, status: .requiresApproval, error: "Operation not permitted"), .needsApproval)
        XCTAssertEqual(Hold.after(asking: true, status: .notRegistered, error: "No signature"), .refused("No signature"))
        XCTAssertEqual(Hold.after(asking: false, status: .enabled, error: "Busy"), .refused("Busy"))
    }
}
