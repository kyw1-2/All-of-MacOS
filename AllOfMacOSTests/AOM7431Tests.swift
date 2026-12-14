import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.43.1: Capture leaves the main window where it was, the menu bar panel
/// rebuilt from the Oracle report's §5.4. Uninstall safety has its own tests.
@MainActor
final class AOM7431Tests: XCTestCase {
    // MARK: Capture doesn't bring the main window up

    func testAfterACaptureTheAppItWasTakenOverGetsTheKeyboardBack() {
        XCTAssertTrue(SelectionOverlayController.returnsFocusAfterCapture(keyWindowIsAOMs: false))
        XCTAssertFalse(SelectionOverlayController.returnsFocusAfterCapture(keyWindowIsAOMs: true),
                       "the editor or a save panel opened for it keeps the keyboard")
        XCTAssertGreaterThan(SelectionOverlayController.returnFocusDelay, 0)
    }

    // MARK: The menu bar panel (report §5.4)

    /// 7.46 (Ice, Bartender): a row names its state in words, switch or not.
    func testOnAndOffBesideASwitchAreSaidInWords() {
        XCTAssertEqual(AOMMenuBarCraftPanel.rowDetail("On", hasSwitch: true), "On")
        XCTAssertEqual(AOMMenuBarCraftPanel.rowDetail("Off", hasSwitch: true), "Off")
        XCTAssertEqual(AOMMenuBarCraftPanel.rowDetail("Saving copies", hasSwitch: true), "Saving copies")
        XCTAssertEqual(AOMMenuBarCraftPanel.rowDetail("On", hasSwitch: false), "On")
    }

    func testQuickButtonsFillTwoRowsThenMore() {
        XCTAssertEqual(AOMMenuBarCraftPanel.quickColumns(4), 4)
        XCTAssertEqual(AOMMenuBarCraftPanel.quickColumns(9), 5)
        XCTAssertEqual(AOMMenuBarCraftPanel.quickColumns(1), 3)
        XCTAssertTrue(AOMMenuBarCraftPanel.quickShown(count: 6, columns: 4, expanded: false) == (6, false))
        XCTAssertTrue(AOMMenuBarCraftPanel.quickShown(count: 8, columns: 4, expanded: false) == (8, false))
        XCTAssertTrue(AOMMenuBarCraftPanel.quickShown(count: 11, columns: 4, expanded: false) == (7, true), "the eighth place is More")
        XCTAssertTrue(AOMMenuBarCraftPanel.quickShown(count: 11, columns: 4, expanded: true) == (11, true), "and Less once open")
    }

    func testTheShelfIsntBothARowAndAQuickButton() {
        let actions = ["qa.captureArea", "qa.dropShelf", "bar.revealAll"].map {
            AOMMenuBarCraftPanel.QuickAction(id: $0, title: $0, symbol: "circle") {}
        }
        XCTAssertEqual(AOMMenuBarCraftPanel.pinned(actions, sessionIDs: [], hasShelfRow: true).map(\.id),
                       ["qa.captureArea", "bar.revealAll"])
        XCTAssertEqual(AOMMenuBarCraftPanel.pinned(actions, sessionIDs: [], hasShelfRow: false).count, 3)
    }

    func testSessionsCoverOnlyTheirOwnBuiltInAndPreservePinOrder() {
        let ids = ["qa.recordScreen", "qa.muteMicrophone", "scene.personal", "focus.awake"]
        let actions = ids.map { AOMMenuBarCraftPanel.QuickAction(id: $0, title: "Stop & Save", symbol: "circle") {} }
        for (index, session) in [(0, "rec"), (1, "mic"), (3, "awake")] {
            let visible = AOMMenuBarCraftPanel.pinned(actions, sessionIDs: [session], hasShelfRow: false)
            XCTAssertEqual(visible.map(\.id), ids.filter { $0 != ids[index] })
        }
        let live = AOMMenuBarCraftPanel.pinned(actions, sessionIDs: ["rec", "mic", "awake"], hasShelfRow: true)
        XCTAssertEqual(live.map(\.id), ["scene.personal"])
        XCTAssertEqual(AOMMenuBarCraftPanel.pinned(actions, sessionIDs: [], hasShelfRow: false).map(\.id), ids)
    }
}
