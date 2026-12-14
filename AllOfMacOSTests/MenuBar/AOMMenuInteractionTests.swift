import XCTest
@testable import AllOfMacOS

@MainActor
final class AOMMenuInteractionTests: XCTestCase {
    func testPreviewTracksTheRealGridAndDoesNotCountTheShelfTwice() {
        let ids = ["a", "b", "qa.dropShelf", "c", "d", "e", "f", "g", "h"]
        let idle = AOMPanelPreviewPlan(ids: ids, columns: 4, running: false)
        XCTAssertEqual(idle.visibleCount, 7)
        XCTAssertEqual(idle.location(of: "qa.dropShelf"), "Shelf row")
        XCTAssertEqual(idle.location(of: "b"), "Row 1")
        XCTAssertEqual(idle.location(of: "d"), "Row 2")
        XCTAssertEqual(idle.location(of: "g"), "More")
        let running = AOMPanelPreviewPlan(ids: ids, columns: 4, running: true)
        XCTAssertEqual(running.ids.count, 8)
        XCTAssertEqual(running.location(of: "h"), "Row 2")
        XCTAssertEqual(running.location(of: "absent"), "Unavailable")
        XCTAssertEqual(AOMPanelPreviewPlan(ids: [], columns: 1, running: true).columns, 3)
    }

    func testEveryPaneHasExactlyOneNavigationEntry() {
        let entries = MenuBarSettingsTab.quickPanes + MenuBarSettingsTab.otherPanes
        XCTAssertEqual(entries.count, MenuBarSettingsTab.allCases.count)
        XCTAssertEqual(Set(entries), Set(MenuBarSettingsTab.allCases))
    }

    func testRevealHintsRespectTheTwoDifferentGestures() {
        XCTAssertFalse(MenuBarHeadline.revealHint(hidden: 2, always: 0).contains("Show All"))
        XCTAssertTrue(MenuBarHeadline.revealHint(hidden: 0, always: 2).contains("⌥-click"))
        XCTAssertFalse(MenuBarHeadline.revealHint(hidden: 0, always: 2).contains("Click ❮"))
        let both = MenuBarHeadline.revealHint(hidden: 6, always: 3)
        XCTAssertTrue(both.contains("6 hidden"))
        XCTAssertTrue(both.contains("3 always hidden"))
        XCTAssertTrue(both.contains("Show All"))
    }
}
