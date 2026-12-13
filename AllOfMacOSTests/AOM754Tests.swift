import AppKit
import XCTest
@testable import AllOfMacOS

/// 7.54: the menu bar panel as Control Center, and outline symbols that exist.
final class AOM754Tests: XCTestCase {
    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    // MARK: Outline symbols

    func testAnOutlineDropsOnlyAWholeFillPart() {
        XCTAssertEqual(AOMIdentity.outline("star.fill"), "star")
        XCTAssertEqual(AOMIdentity.outline("rectangle.fill.on.rectangle.fill"), "rectangle.on.rectangle")
        XCTAssertEqual(AOMIdentity.outline("gearshape"), "gearshape")
        // "…filled" is not a ".fill" part: these drew blank in the launcher.
        XCTAssertEqual(AOMIdentity.outline("rectangle.lefthalf.filled"), "rectangle.lefthalf.filled")
        XCTAssertEqual(AOMIdentity.outline("circle.lefthalf.filled"), "circle.lefthalf.filled")
    }

    func testEveryWindowLayoutRowHasASymbolThatExists() {
        let symbols = QuickCommandPalette.windowLayouts.map(\.type.iconName)
            + ["rectangle.lefthalf.filled", "rectangle.righthalf.filled", ActionType.toggleWindowDimming.iconName]
        for symbol in symbols {
            let outline = AOMIdentity(symbol: symbol, color: .accentColor).outlineSymbol
            XCTAssertNotNil(NSImage(systemSymbolName: outline, accessibilityDescription: nil), "\(symbol) → \(outline)")
        }
    }

    // MARK: The panel

    func testTheTilesPairUpAndALoneOneTakesTheRow() {
        XCTAssertEqual(AOMMenuBarCraftPanel.tileRows(count: 1), [[0]])
        XCTAssertEqual(AOMMenuBarCraftPanel.tileRows(count: 2), [[0, 1]])
        XCTAssertEqual(AOMMenuBarCraftPanel.tileRows(count: 3), [[0, 1], [2]])
        XCTAssertEqual(AOMMenuBarCraftPanel.tileRows(count: -1), [])
    }

    func testEveryBadgeInThePanelIsRoundAndLargeEnoughToHit() throws {
        let panel = try source("AllOfMacOS/Views/MenuBar/AOMMenuBarCraftPanel.swift")
        XCTAssertFalse(panel.contains("AOMMenuBarPanelStyle.mark"), "the squircle mark is gone")
        XCTAssertTrue(panel.contains(".background(fill, in: Circle())"))
        XCTAssertGreaterThanOrEqual(AOMMenuBarPanelStyle.badge, AOMIcon.hitArea)
        XCTAssertGreaterThanOrEqual(AOMMenuBarPanelStyle.quickCircle, AOMIcon.hitArea)
        XCTAssertGreaterThanOrEqual(AOMMenuBarPanelStyle.volumeHeight, 20, "the HIG's smallest macOS control")
    }

    func testTheShelfIsATileAndSoundIsItsOwnCard() throws {
        let panel = try source("AllOfMacOS/Views/MenuBar/AOMMenuBarCraftPanel.swift")
        let tools = panel.components(separatedBy: "private var toolsGroup: some View {")[1]
            .components(separatedBy: "// MARK:")[0]
        XCTAssertTrue(tools.contains("shelfRow(shelf)"))
        let sound = panel.components(separatedBy: "private var nowGroup: some View {")[1]
            .components(separatedBy: "private func soundRows")[0]
        XCTAssertFalse(sound.contains("shelf"), "the output alone")
        XCTAssertTrue(panel.contains("AOMPanelVolumeBar(value: volume, muted: sound.muted, onChange: sound.onVolume, onEnded: sound.onVolumeEnded)"),
                      "A31: a drag still ends")
        XCTAssertTrue(panel.contains(".accessibilityAdjustableAction { direction in"), "VoiceOver adjusts the level")
    }

    func testTheEditorsPreviewSaysWhereTheShelfIs() throws {
        let panes = try source("AllOfMacOS/Views/MenuBar/MenuBarSettingsPanes.swift")
        XCTAssertFalse(panes.contains("Shelf stays beside Sound"))
        XCTAssertTrue(panes.contains("Drop Shelf is a tool tile"))
    }
}
