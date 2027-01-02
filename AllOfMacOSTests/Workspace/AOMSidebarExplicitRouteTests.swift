import AOMCore
@testable import AllOfMacOS
import XCTest

@MainActor
final class AOMSidebarExplicitRouteTests: XCTestCase {
    func testOpeningTodayFromTheRowMenuSelectsTheNamedWorkspaceAndInvalidatesOldListWrite() throws {
        let navigation = AOMNavigation(history: AOMNavigationHistory(), persistsLastPage: false)
        let pending = AOMSidebarSelection()
        let old = try XCTUnwrap(pending.request(.files, from: .home, in: navigation))
        var workspace = AOMWorkspaceDestination.allTools
        // Inject the workspace preference instead of modifying user defaults.
        pending.openRow(.home, in: navigation) { place, target in
            workspace = place
            target.selected = .home
        }
        old()
        XCTAssertEqual(workspace, .today)
        XCTAssertEqual(navigation.selected, .home)
        let stale = try XCTUnwrap(pending.request(.files, from: .home, in: navigation))
        pending.openRow(.capture, in: navigation) { _, _ in
            XCTFail("Opening a module is not a workspace destination")
        }
        stale()
        XCTAssertEqual(navigation.selected, .capture)
    }
}
