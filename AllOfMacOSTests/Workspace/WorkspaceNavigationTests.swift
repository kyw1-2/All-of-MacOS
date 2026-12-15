import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class WorkspaceNavigationTests: XCTestCase {
    func testBothSidebarSizesAndTheCollapsedLauncherHaveRealSystemGlyphs() {
        let glyph = AOMSidebarRoutes.launcherSymbol
        XCTAssertNotNil(NSImage(systemSymbolName: glyph, accessibilityDescription: nil), glyph)
        for tab in AOMMainTab.allCases {
            let symbol = AOMSidebarRoutes.symbol(for: tab)
            XCTAssertEqual(symbol, tab.identity.outlineSymbol)
            XCTAssertNotNil(NSImage(systemSymbolName: symbol, accessibilityDescription: nil), tab.title)
        }
    }

    func testLatestKeyboardOrPointerChoiceWinsWithoutVisitingDiscardedPages() throws {
        let history = AOMNavigationHistory()
        let navigation = AOMNavigation(history: history, persistsLastPage: false)
        let pending = AOMSidebarSelection()
        let first = try XCTUnwrap(pending.request(.capture, from: .home, in: navigation))
        let last = try XCTUnwrap(pending.request(.clipboard, from: .home, in: navigation))
        XCTAssertEqual(navigation.selected, .home, "A List setter must not publish during its render")
        first()
        XCTAssertEqual(navigation.selected, .home)
        last()
        XCTAssertEqual(navigation.selected, .clipboard)
        XCTAssertEqual(history.backStack, [.home])
        XCTAssertFalse(navigation.activity(for: .capture).isActive)
        XCTAssertTrue(navigation.activity(for: .clipboard).isActive)
        XCTAssertNil(pending.request(.audio, from: .home, in: navigation), "Rendered source is stale")
        let next = try XCTUnwrap(pending.request(.files, from: .clipboard, in: navigation))
        XCTAssertNil(pending.request(.clipboard, from: .clipboard, in: navigation))
        next()
        XCTAssertEqual(navigation.selected, .clipboard, "Returning to the current row cancels a queued move")
    }

    func testQueuedSidebarChangeCannotOvertakeAnExternalRouteEvenAfterBack() throws {
        let history = AOMNavigationHistory()
        let navigation = AOMNavigation(history: history, persistsLastPage: false)
        let state = AppState(navigation: navigation)
        let pending = AOMSidebarSelection()
        let click = try XCTUnwrap(pending.request(.audio, from: .home, in: navigation))
        state.selectedMainTab = .files
        history.goBack(state)
        XCTAssertEqual(navigation.selected, .home)
        click()
        XCTAssertEqual(navigation.selected, .home)
        XCTAssertEqual(history.forwardTarget, .files, "An old click must not destroy the forward stack")
        let another = try XCTUnwrap(pending.request(.tools, from: .home, in: navigation))
        history.goForward(state)
        another()
        XCTAssertEqual(navigation.selected, .files)
        XCTAssertEqual(history.backStack, [.home])
    }

    func testStaleMenuOrDragCannotOverwriteNewFavorites() {
        let pinned: [AOMMainTab] = [.audio, .clipboard, .capture]
        let raw = AOMSidebarFavorites.encode(pinned)
        let source = IndexSet(integer: 1)
        let moved = AOMSidebarFavorites.moving(raw, expected: pinned, from: source, to: 3)
        XCTAssertEqual(AOMSidebarFavorites.decode(moved), [.audio, .capture, .clipboard])
        let up = AOMSidebarFavorites.moving(raw, expected: pinned, from: source, to: 0)
        XCTAssertEqual(AOMSidebarFavorites.decode(up), [.clipboard, .audio, .capture])
        XCTAssertEqual(AOMSidebarFavorites.moving(moved, expected: pinned, from: source, to: 0), moved)
        let added = AOMSidebarFavorites.updating(raw, tab: .files, pinned: true)
        XCTAssertEqual(AOMSidebarFavorites.moving(added, expected: pinned, from: source, to: 0), added)
        let removed = AOMSidebarFavorites.updating(added, tab: .audio, pinned: false)
        XCTAssertEqual(AOMSidebarFavorites.decode(removed), [.clipboard, .capture, .files])
        XCTAssertEqual(AOMSidebarFavorites.moving(raw, expected: pinned, from: IndexSet(integer: 3), to: 2), raw)
        XCTAssertEqual(AOMSidebarFavorites.moving(raw, expected: pinned, from: source, to: 4), raw)
    }
}
