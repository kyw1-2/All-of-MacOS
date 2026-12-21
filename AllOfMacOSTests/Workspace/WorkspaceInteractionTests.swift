import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class WorkspaceInteractionTests: XCTestCase {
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

    func testSidebarFavoritesKeepEveryRouteAndItsMenuKeyUnique() {
        let pins: [AOMMainTab] = [.clipboard, .capture, .textActions, .files]
        let raw = AOMSidebarFavorites.encode(pins) + ",unknown," + AOMMainTab.capture.rawValue
        for selected in AOMMainTab.allCases {
            let routes = AOMSidebarRoutes(raw: raw, showsActivity: false, selected: selected)
            XCTAssertEqual(routes.favorites, pins)
            XCTAssertFalse(routes.sections.contains { $0.tabs.isEmpty })
            // 9.0-d: Today leads the Now group instead of sitting above the list.
            let tabs = routes.favorites + routes.sections.flatMap(\.tabs)
            XCTAssertEqual(routes.sections.first?.tabs.first, .home)
            XCTAssertEqual(Set(tabs).count, tabs.count)
            XCTAssertTrue(tabs.contains(selected))
            XCTAssertEqual(tabs.contains(.insights), selected == .insights)
            XCTAssertEqual(AOMSidebarRoutes.shortcuts[selected], selected.pageShortcutLabel)
        }
        let pinnedActivity = AOMSidebarRoutes(raw: AOMMainTab.insights.rawValue, showsActivity: false, selected: .home)
        XCTAssertEqual(pinnedActivity.favorites, [.insights])
        XCTAssertFalse(pinnedActivity.sections.flatMap(\.tabs).contains(.insights))
    }
}
