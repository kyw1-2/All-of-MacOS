import AOMCore
import AppKit
@testable import AllOfMacOS
import XCTest

@MainActor
final class AOMWorkspaceDiscoverabilityUXTests: XCTestCase {
    func testTwoWorkspaceDestinationsKeepTheExistingPreference() {
        XCTAssertEqual(AOMWorkspaceDestination.key, "AOMWorkspaceShowsNow")
        XCTAssertEqual(AOMWorkspaceDestination(showingToday: true), .today)
        XCTAssertEqual(AOMWorkspaceDestination(showingToday: false), .allTools)
        XCTAssertEqual(AOMWorkspaceDestination.allCases.map(\.title), ["Today", "All Tools"])
        for destination in AOMWorkspaceDestination.allCases {
            XCTAssertNotNil(NSImage(systemSymbolName: destination.symbol, accessibilityDescription: nil))
        }
    }

    func testAnExplicitWorkspaceModeInvalidatesAQueuedOldListSelection() throws {
        let navigation = AOMNavigation(history: AOMNavigationHistory(), persistsLastPage: false)
        let pending = AOMSidebarSelection()
        let old = try XCTUnwrap(pending.request(.files, from: .home, in: navigation))
        pending.invalidate()
        old()
        XCTAssertEqual(navigation.selected, .home)
    }

    func testGroupScopeStaysHonestAndKeyboardSubmitRequiresExactlyOneNavigation() {
        XCTAssertTrue(AOMDirectoryScope.all.searchesSettings)
        XCTAssertFalse(AOMDirectoryScope.group(.make).searchesSettings)
        XCTAssertFalse(AOMDirectoryScope.utilities.searchesSettings)
        XCTAssertFalse(AOMDirectoryScope.setup.searchesSettings)
        XCTAssertEqual(AOMDirectoryReturn.target(pages: 1, utilities: 1, topics: 0, settings: 0), .page)
        XCTAssertNil(AOMDirectoryReturn.target(pages: 2, utilities: 0, topics: 0, settings: 0))
        XCTAssertEqual(AOMDirectoryReturn.target(pages: 0, utilities: 1, topics: 0, settings: 0), .utility)
        XCTAssertNil(AOMDirectoryReturn.target(pages: 0, utilities: 1, topics: 0, settings: 0, utilityStarts: true))
        XCTAssertEqual(AOMDirectoryReturn.target(pages: 0, utilities: 0, topics: 0, settings: 2), .settings)
        let utilities = AOMUtilityLink.all
        XCTAssertEqual(Set(utilities.map(\.id)).count, utilities.count)
        XCTAssertEqual(utilities.filter(\.startsAtOnce).map(\.id), ["cleaning"])
        XCTAssertEqual(utilities.first { $0.id == "convert" }?.group, .make)
        XCTAssertEqual(AOMDirectoryColumnPolicy.columns(width: 500), 1)
        XCTAssertEqual(AOMDirectoryColumnPolicy.columns(width: 1000), 2)
        XCTAssertEqual(AOMDirectoryColumnPolicy.columns(width: 1700), 2)
    }

    func testOnlyThePermissionAlreadyShownInTheTopBlockerIsOmittedFromAttention() {
        let missing: [AOMPermission] = [.accessibility, .inputMonitoring, .screenRecording]
        XCTAssertEqual(WorkspaceHeroState.blocked(.accessibility, count: 3).additionalPermissions(missing),
                       [.inputMonitoring, .screenRecording])
        XCTAssertEqual(WorkspaceHeroState.running.additionalPermissions(missing), missing)
    }

    func testCriticalAttentionCannotBeHiddenByRoutineDisclosure() {
        XCTAssertEqual(AOMTodayAttentionPolicy.visibleCount(total: 9, critical: 7, expanded: false), 7)
        XCTAssertEqual(AOMTodayAttentionPolicy.visibleCount(total: 9, critical: 2, expanded: false), 4)
        XCTAssertEqual(AOMTodayAttentionPolicy.visibleCount(total: 9, critical: 7, expanded: true), 9)
        XCTAssertEqual(AOMTodayAttentionPolicy.visibleCount(total: 1, critical: 2, expanded: false), 1)
        XCTAssertEqual(AOMTodayAttentionPolicy.visibleCount(total: 0, critical: 0, expanded: false), 0)
    }
}
