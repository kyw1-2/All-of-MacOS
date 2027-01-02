import AOMCore
@testable import AllOfMacOS
import XCTest

/// 9.0-d: the sidebar's five groups, page order and shortcuts, the
/// context switcher's keys and the icon rail (redesign spec, "사이드바").
final class AOM90SidebarTests: XCTestCase {
    func testFiveGroupsInTheSpecOrder() {
        XCTAssertEqual(AOMFeatureGroup.allCases.map(\.title), ["Overview", "Capture & Text", "Windows & Files", "Automation & Focus", "Mac & Audio"])
        XCTAssertEqual(AOMFeatureGroup.now.tabs, [.home, .insights])
        XCTAssertEqual(AOMFeatureGroup.make.tabs, [.capture, .clipboard, .textActions])
        XCTAssertEqual(AOMFeatureGroup.arrange.tabs, [.snapping, .menuBar, .files])
        XCTAssertEqual(AOMFeatureGroup.run.tabs, [.gestures, .folderRules, .focus])
        XCTAssertEqual(AOMFeatureGroup.machine.tabs, [.audio, .tools])
    }

    func testPagesAreTodayAndRecap() {
        XCTAssertEqual(AOMMainTab.home.title, "Today")
        XCTAssertEqual(AOMMainTab.insights.title, "Recap")
    }

    /// ⌘1–9 and the View menu follow the new order.
    func testShortcutsFollowTheNewOrder() {
        let order = AOMMainTab.displayOrder
        XCTAssertEqual(order, AOMFeatureGroup.allCases.flatMap(\.tabs))
        XCTAssertEqual(order.prefix(9).map(\.pageShortcutLabel), (1...9).map { "⌘\($0)" })
        XCTAssertEqual(AOMMainTab.gestures.pageShortcutLabel, "⌘9")
        XCTAssertEqual(AOMMainTab.folderRules.pageShortcutLabel, "⌥⌘1")
        XCTAssertEqual(AOMMainTab.tools.pageShortcutLabel, "⌥⌘4")
        XCTAssertEqual(order.last, .tools)
    }

    /// Favorites never pin Today, and a pinned page leaves its group.
    func testRoutesKeepTodayInNow() {
        let routes = AOMSidebarRoutes(raw: AOMMainTab.capture.rawValue, showsActivity: true, selected: .home)
        XCTAssertEqual(routes.favorites, [.capture])
        XCTAssertEqual(routes.sections.first?.id, .now)
        XCTAssertEqual(routes.sections.first?.tabs, [.home, .insights])
        XCTAssertFalse(routes.sections.first { $0.id == .make }?.tabs.contains(.capture) ?? true)
    }

    func testRailAndFoldKeys() {
        XCTAssertEqual(AOMSize.sidebarRail, 56)
        XCTAssertEqual(AOMSize.sidebarRow, 32)
        XCTAssertGreaterThan(AOMSize.sidebarRow, AOMIcon.sidebarTile, "a tile fits its row with air around it")
        XCTAssertGreaterThan(AOMSize.sidebarRowShort, AOMIcon.sidebarTile, "in the smallest window too")
        XCTAssertNotEqual(AOMSidebarDensity.railKey, AOMSidebarDensity.collapsedKey)
        XCTAssertNotEqual(AOMSidebarDensity.railKey, AOMSidebarDensity.key)
    }

    /// ⌃⌥1–⌃⌥3 in order, each context with a symbol of its own.
    func testContextSwitcherKeysAndSymbols() {
        XCTAssertEqual(AOMContextKind.allCases.map(\.shortcutDigit), [1, 2, 3])
        XCTAssertEqual(AOMContextKind.allCases.map(\.title), ["Class", "Build", "Everyday"])
        XCTAssertEqual(Set(AOMContextKind.allCases.map(\.symbol)).count, AOMContextKind.allCases.count)
    }

    /// Choosing the context already chosen returns to auto.
    @MainActor
    func testChoosingTwiceReturnsToAuto() {
        let defaults = UserDefaults(suiteName: "AOM90SidebarTests")!
        defaults.removePersistentDomain(forName: "AOM90SidebarTests")
        let store = AOMContextStore(defaults: defaults)
        store.choose(.build)
        XCTAssertEqual(store.state.current, .build)
        XCTAssertFalse(store.state.isAuto)
        store.choose(.build)
        XCTAssertTrue(store.state.isAuto)
        defaults.removePersistentDomain(forName: "AOM90SidebarTests")
    }
}
