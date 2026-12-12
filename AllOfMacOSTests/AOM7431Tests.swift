import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.43.1: Capture leaves the main window where it was, the menu bar panel
/// rebuilt from the Oracle report's §5.4, and Uninstall App in two Returns.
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

    func testThePanelIsOneSwitchOnTopAndOneColumnOfRows() throws {
        let panel = try source("AllOfMacOS/Views/MenuBar/AOMMenuBarCraftPanel.swift")
        XCTAssertTrue(panel.contains(".controlSize(.regular)"), "the one large switch")
        XCTAssertTrue(panel.contains("if !toggles.isEmpty { toolsGroup }"))
        XCTAssertFalse(panel.contains("sessionsOrChips"), "the chips are quick buttons now")
        XCTAssertFalse(panel.contains("quickActionRow"))
        XCTAssertTrue(panel.contains("if sound != nil || shelf != nil { nowGroup }"), "the output and the shelf are one group")
        XCTAssertEqual(AOMMenuBarCraftPanel.width, 360)
    }

    func testEveryRowHasTheSameMark() throws {
        let panel = try source("AllOfMacOS/Views/MenuBar/AOMMenuBarCraftPanel.swift")
        XCTAssertTrue(panel.contains("struct AOMMenuBarPanelMark: View"))
        XCTAssertFalse(panel.contains("tile.tint"), "no identity colour on a control (DESIGN.md)")
        let host = try source("AllOfMacOS/Views/AOMMenuBarPanel.swift")
        XCTAssertTrue(host.contains("AOMMenuBarPanelMark(symbol: power?.isCharging"), "the battery row too")
    }

    func testOnAndOffBesideASwitchArentSaidTwice() {
        XCTAssertNil(AOMMenuBarCraftPanel.rowDetail("On", hasSwitch: true))
        XCTAssertNil(AOMMenuBarCraftPanel.rowDetail("Off", hasSwitch: true))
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
        XCTAssertEqual(AOMMenuBarCraftPanel.pinned(actions, coveredTitles: [], hasShelfRow: true).map(\.id),
                       ["qa.captureArea", "bar.revealAll"])
        XCTAssertEqual(AOMMenuBarCraftPanel.pinned(actions, coveredTitles: [], hasShelfRow: false).count, 3)
    }

    // MARK: Uninstall App: Return, Return

    func testReturnOnMoveToTrashMovesInEveryPhase() {
        typealias Flow = PaletteUninstallFlow
        XCTAssertEqual(Flow.trashStep(.review), .now)
        XCTAssertEqual(Flow.trashStep(.checking), .whenReady)
        XCTAssertEqual(Flow.trashStep(.scanning), .whenReady, "a Return during the scan isn't lost")
        XCTAssertEqual(Flow.trashStep(.needsQuit("Notes Plus")), .quitThenTrash)
        XCTAssertEqual(Flow.trashStep(.moving), .nothing)
    }

    func testTheMoveIsTheFirstRowAndAsksNothingMore() throws {
        let results = try source("AllOfMacOS/Views/Launcher/QuickCommandPalette+Results.swift")
        XCTAssertTrue(results.contains("PaletteAction(title: \"Uninstall…\", symbol: \"trash\""))
        XCTAssertTrue(results.contains("return [moveNow(summary)] + flow.candidates.map"))
        XCTAssertFalse(results.contains("confirmTrash("), "Put Back restores it; no second question")
    }
}
