import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class WorkspaceInteractionTests: XCTestCase {
    func testDestinationsStayDistinctFromImmediateCommands() {
        for kind in WorkspaceQuickActionKind.allCases {
            let command = WorkspaceCommand(kind, recording: true, muted: true)
            XCTAssertEqual(command.opensPanel, [.clipboardHistory, .dropShelf, .windowSwitcher].contains(kind))
        }
    }

    func testSuggestionNavigationRestoresLauncherAtTheEdges() {
        let matches: [AOMMainTab] = [.clipboard, .snapping]
        XCTAssertEqual(WorkspaceLookup.move(nil, in: matches, down: true), .clipboard)
        XCTAssertEqual(WorkspaceLookup.move(nil, in: matches, down: false), .snapping)
        XCTAssertEqual(WorkspaceLookup.move(.clipboard, in: matches, down: true), .snapping)
        XCTAssertNil(WorkspaceLookup.move(.snapping, in: matches, down: true))
        XCTAssertNil(WorkspaceLookup.move(.clipboard, in: matches, down: false))
        XCTAssertNil(WorkspaceLookup.move(.snapping, in: [], down: false))
    }

    func testWorkspaceLookupsSeparateToolTitlesFromWiderSearches() {
        XCTAssertEqual(WorkspaceLookup.matches("  \n "), [])
        XCTAssertEqual(WorkspaceLookup.matches("clIp").first, .clipboard)
        XCTAssertEqual(WorkspaceLookup.matches("창 배치"), [.snapping])
        XCTAssertNil(WorkspaceLookup.exact("창 배치"))
        XCTAssertNil(WorkspaceLookup.exact("screenshot"))
        XCTAssertNil(WorkspaceLookup.exact("Workspace"))
        for tab in AOMMainTab.allCases where tab != .home {
            let input = "\n " + tab.title.uppercased() + " "
            XCTAssertEqual(WorkspaceLookup.exact(input), tab)
            XCTAssertTrue(WorkspaceLookup.matches(input).contains(tab))
        }
    }

    func testOnlyHealthyWorkspaceCanCondenseStatus() {
        XCTAssertFalse(WorkspaceHeroState.paused(detail: nil).canUseInlineSummary)
        XCTAssertFalse(WorkspaceHeroState.blocked(.accessibility, count: 2).canUseInlineSummary)
        XCTAssertTrue(WorkspaceHeroState.running(on: 4, total: 10, automations: 5, last: nil).canUseInlineSummary)
        XCTAssertEqual(WorkspaceHubLayout.activeFraction(on: 4, total: 10), 0.4, accuracy: 0.0001)
        XCTAssertEqual(WorkspaceHubLayout.activeFraction(on: 4, total: 0), 0)
        XCTAssertEqual(WorkspaceHubLayout.activeFraction(on: 12, total: 10), 1)
    }

    func testFavoritesRespectLimitAndKeepCustomOrder() {
        let expected: [AOMMainTab] = [.focus, .clipboard, .audio, .capture, .files, .menuBar]
        let raw = AOMSidebarFavorites.encode(expected)
        XCTAssertEqual(AOMSidebarFavorites.updating(raw, tab: .gestures, pinned: true), raw)
        XCTAssertEqual(AOMSidebarFavorites.updating(raw, tab: .audio, pinned: true), raw)
        let shorter = AOMSidebarFavorites.updating(raw, tab: .clipboard, pinned: false)
        let updated = AOMSidebarFavorites.updating(shorter, tab: .tools, pinned: true)
        XCTAssertEqual(AOMSidebarFavorites.decode(updated), [.focus, .audio, .capture, .files, .menuBar, .tools])
        XCTAssertEqual(AOMSidebarFavorites.updating(shorter, tab: .home, pinned: true), shorter)
    }
}
