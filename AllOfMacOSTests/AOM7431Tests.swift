import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.43.1: Capture leaves the main window where it was, the menu bar panel
/// rebuilt from the Oracle report's §5.4. Uninstall safety has its own tests.
@MainActor
final class AOM7431Tests: XCTestCase {
    private func source(_ path: String) throws -> String {
        try String(contentsOf: AOMSourceTree.repository.appendingPathComponent(path), encoding: .utf8)
    }

    // MARK: Capture doesn't bring the main window up

    func testTheMainWindowGoesBackWhenTheActivationLands() throws {
        XCTAssertEqual(AOMOverlayActivation.settleDelays.first, 0)
        XCTAssertGreaterThanOrEqual(AOMOverlayActivation.settleDelays.last ?? 0, 0.2, "after SwiftUI's own re-ordering")
        let activation = try source("AOMCore/Services/AOMOverlayActivation.swift")
        XCTAssertTrue(activation.contains("forName: NSApplication.didBecomeActiveNotification, object: NSApp, queue: .main"),
                      "the put-back runs when the activation lands, not one turn after the call")
        XCTAssertTrue(activation.contains("guard let window, !wasActive else { return }"),
                      "with AOM already in front its window stays where the person put it")
    }

    func testTheSelectionIsKeyBeforeAOMActivates() throws {
        let overlay = try source("AllOfMacOS/Views/SelectionOverlay.swift")
        let present = overlay.components(separatedBy: "func present() {")[1].components(separatedBy: "\n    }\n")[0]
        let key = try XCTUnwrap(present.range(of: "windows.first?.makeKey()"))
        let activate = try XCTUnwrap(present.range(of: "AOMOverlayActivation.activateForOverlay()"))
        XCTAssertLessThan(key.lowerBound, activate.lowerBound)
    }

    func testAfterACaptureTheAppItWasTakenOverGetsTheKeyboardBack() {
        XCTAssertTrue(SelectionOverlayController.returnsFocusAfterCapture(keyWindowIsAOMs: false))
        XCTAssertFalse(SelectionOverlayController.returnsFocusAfterCapture(keyWindowIsAOMs: true),
                       "the editor or a save panel opened for it keeps the keyboard")
        XCTAssertGreaterThan(SelectionOverlayController.returnFocusDelay, 0)
    }

    // MARK: The menu bar panel (report §5.4)

    /// 7.54 (Control Center): one large switch on top, the tools as tiles two
    /// to a row with the Drop Shelf among them, then Sound as its own card.
    func testThePanelIsOneSwitchOnTopThenTilesThenSound() throws {
        let panel = try source("AllOfMacOS/Views/MenuBar/AOMMenuBarCraftPanel.swift")
        XCTAssertTrue(panel.contains(".controlSize(.regular)"), "the one large switch")
        let tiles = try XCTUnwrap(panel.range(of: "if !toggles.isEmpty || shelf != nil { toolsGroup }"))
        let sound = try XCTUnwrap(panel.range(of: "if sound != nil { nowGroup }"))
        let quick = try XCTUnwrap(panel.range(of: "            commandDeck\n"))
        XCTAssertLessThan(tiles.lowerBound, sound.lowerBound)
        XCTAssertLessThan(sound.lowerBound, quick.lowerBound)
        XCTAssertFalse(panel.contains("sessionsOrChips"), "the chips are quick buttons now")
        XCTAssertFalse(panel.contains("quickActionRow"))
        XCTAssertFalse(panel.contains(".controlSize(.mini)"), "no small switches beside the tiles")
        XCTAssertEqual(AOMMenuBarCraftPanel.width, 360)
        XCTAssertEqual(AOMMenuBarCraftPanel.tileRows(count: 4), [[0, 1], [2, 3]])
        XCTAssertEqual(AOMMenuBarCraftPanel.tileRows(count: 5), [[0, 1], [2, 3], [4]], "a lone last tile takes the row")
        XCTAssertEqual(AOMMenuBarCraftPanel.tileRows(count: 0), [])
    }

    func testTheVolumeBarFollowsThePointerWithinItsEnds() {
        XCTAssertEqual(AOMPanelVolumeBar.level(at: 50, width: 200), 0.25)
        XCTAssertEqual(AOMPanelVolumeBar.level(at: -10, width: 200), 0)
        XCTAssertEqual(AOMPanelVolumeBar.level(at: 260, width: 200), 1)
        XCTAssertEqual(AOMPanelVolumeBar.level(at: 10, width: 0), 0)
    }

    func testEveryRowHasTheSameMark() throws {
        let panel = try source("AllOfMacOS/Views/MenuBar/AOMMenuBarCraftPanel.swift")
        XCTAssertTrue(panel.contains("struct AOMMenuBarPanelMark: View"))
        XCTAssertFalse(panel.contains("tile.tint"), "no identity colour on a control (DESIGN.md)")
        let host = try source("AllOfMacOS/Views/AOMMenuBarPanel.swift")
        XCTAssertTrue(host.contains("AOMMenuBarPanelMark(symbol: power?.isCharging"), "the battery row too")
    }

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
        let ids = ["qa.recordScreen", "qa.muteMicrophone", "scene.personal", "qa.focusSession", "focus.awake"]
        let actions = ids.map { AOMMenuBarCraftPanel.QuickAction(id: $0, title: "Stop & Save", symbol: "circle") {} }
        for (index, session) in [(0, "rec"), (1, "mic"), (3, "focus"), (4, "awake")] {
            let visible = AOMMenuBarCraftPanel.pinned(actions, sessionIDs: [session], hasShelfRow: false)
            XCTAssertEqual(visible.map(\.id), ids.filter { $0 != ids[index] })
        }
        let live = AOMMenuBarCraftPanel.pinned(actions, sessionIDs: ["rec", "mic", "focus", "awake"], hasShelfRow: true)
        XCTAssertEqual(live.map(\.id), ["scene.personal"])
        XCTAssertEqual(AOMMenuBarCraftPanel.pinned(actions, sessionIDs: [], hasShelfRow: false).map(\.id), ids)
    }
}
