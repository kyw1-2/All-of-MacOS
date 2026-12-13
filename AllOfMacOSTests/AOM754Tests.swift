import AppKit
import XCTest
import AOMCore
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
    }

    func testTheShelfIsATileAndSoundIsItsOwnCard() throws {
        let panel = try source("AllOfMacOS/Views/MenuBar/AOMMenuBarCraftPanel.swift")
        let tools = panel.components(separatedBy: "private var toolsGroup: some View {")[1]
            .components(separatedBy: "// MARK:")[0]
        XCTAssertTrue(tools.contains("shelfRow(shelf)"))
        let sound = panel.components(separatedBy: "private var nowGroup: some View {")[1]
            .components(separatedBy: "private func soundRows")[0]
        XCTAssertFalse(sound.contains("shelf"), "the output alone")
        // 7.54.1: the system slider — a click on the knob keeps the level, and it takes the keys.
        XCTAssertTrue(panel.contains("onEditingChanged: { editing in if !editing { sound.onVolumeEnded() } })"),
                      "A31: a drag still ends")
        XCTAssertFalse(panel.contains("AOMPanelVolumeBar"))
    }

    // MARK: 7.54.1 — the keys follow the grid, a needed step shows

    func testTheArrowsFollowTheGridAndReachTheShelf() {
        typealias Panel = AOMMenuBarCraftPanel
        // Four tools and the shelf: [0 1] [2 3] [4].
        XCTAssertEqual(Panel.gridTarget(from: 0, count: 5, move: .down), 2, "↓ keeps the column")
        XCTAssertEqual(Panel.gridTarget(from: 3, count: 5, move: .down), 4, "the shelf under both columns")
        XCTAssertEqual(Panel.gridTarget(from: 4, count: 5, move: .down), 0, "and round to the top")
        XCTAssertEqual(Panel.gridTarget(from: 1, count: 5, move: .up), 4, "↑ from the top row to the shelf")
        XCTAssertEqual(Panel.gridTarget(from: 0, count: 5, move: .right), 1)
        XCTAssertNil(Panel.gridTarget(from: 1, count: 5, move: .right), "at the right edge → opens the choices")
        XCTAssertNil(Panel.gridTarget(from: 4, count: 5, move: .right), "a lone tile has no neighbour")
        XCTAssertEqual(Panel.gridTarget(from: 3, count: 5, move: .left), 2)
        XCTAssertNil(Panel.gridTarget(from: 2, count: 5, move: .left))
        XCTAssertEqual(Panel.gridTarget(from: nil, count: 4, move: .down), 0)
        XCTAssertEqual(Panel.gridTarget(from: nil, count: 4, move: .up), 3)
        XCTAssertEqual(Panel.gridTarget(from: 0, count: 4, move: .up), 2)
        XCTAssertNil(Panel.gridTarget(from: 0, count: 0, move: .down))
        // Every reachable place is a tile, from every tile.
        for count in 1...7 {
            for index in 0..<count {
                for move in [Panel.GridMove.up, .down, .left, .right] {
                    if let target = Panel.gridTarget(from: index, count: count, move: move) {
                        XCTAssertTrue((0..<count).contains(target), "\(index) \(move) in \(count)")
                    }
                }
            }
        }
    }

    func testAToolThatNeedsAStepShowsItsButton() throws {
        let panel = try source("AllOfMacOS/Views/MenuBar/AOMMenuBarCraftPanel.swift")
        XCTAssertTrue(panel.contains("if tile.onToggle == nil, !tile.pending, let action = tile.primary {\n                Button(action.title) { onCommand(action) }"),
                      "Clipboard's Retry or Settings… is a button, not only the badge")
        XCTAssertTrue(panel.contains("private var tileIDs: [String] { toggles.map(\\.id) + (shelf == nil ? [] : [Self.shelfTileID]) }"),
                      "the keys walk the shelf too")
    }

    // MARK: Square edges and thick scrollers

    private func appSources() throws -> [(name: String, text: String)] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("AllOfMacOS")
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        XCTAssertGreaterThan(files.count, 100)
        return try files.map { (name: $0.lastPathComponent, text: try String(contentsOf: $0, encoding: .utf8)) }
    }

    /// The window server draws a borderless window's shadow as a 1 px line
    /// round its rectangle: black right angles outside every rounded panel.
    func testNoBorderlessWindowAsksForTheSystemShadow() throws {
        let shadowed = try appSources().filter { $0.text.contains("hasShadow = true") }.map(\.name)
        XCTAssertEqual(shadowed, ["AOMMenuShelf.swift"], "only the titled shelf window, whose corners the system rounds")
        let kit = try source("AllOfMacOS/Views/AOMFeatureKit.swift")
        XCTAssertTrue(kit.contains(".overlay(shape.strokeBorder(AOMCraftColor.panelRim, lineWidth: 0.5))"), "the rim instead")
        let chrome = try source("AllOfMacOS/Views/AOMDesignKit.swift")
        XCTAssertTrue(chrome.contains("state: .active, cornerRadius: radius))"), "the fallback blur is masked, not square")
    }

    /// 7.54.1: the floating windows share the HUDs' one setup, not 18 copies.
    @MainActor func testFloatingWindowsShareTheHUDSetup() throws {
        let window = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        window.hasShadow = true
        AOMHUDWindow.configure(window)
        XCTAssertFalse(window.hasShadow)
        XCTAssertFalse(window.isOpaque)
        XCTAssertEqual(window.backgroundColor, .clear)
        let callers = try appSources().filter { $0.text.contains("AOMHUDWindow.configure(") }
        XCTAssertGreaterThanOrEqual(callers.count, 18)
    }

    /// `.hidden` still shows the legacy scroller with a mouse attached; only
    /// `.never` hides it. The launcher and the panel keep a thin overlay one.
    func testHiddenScrollersStayHiddenAndPanelsScrollThin() throws {
        for file in try appSources() {
            XCTAssertFalse(file.text.contains("showsIndicators: false"), file.name)
            XCTAssertFalse(file.text.contains(".scrollIndicators(.hidden)"), file.name)
            XCTAssertFalse(file.text.contains(".listStyle(.bordered"), "\(file.name): a square frame; use aomListWell")
        }
        let rows = try source("AllOfMacOS/Views/Launcher/QuickCommandPalette+Rows.swift")
        XCTAssertTrue(rows.contains("ScrollView { AOMOverlayScrollers {\n                LazyVStack(alignment: .leading, spacing: 0) {"),
                      "the launcher's results")
        let panel = try source("AllOfMacOS/Views/MenuBar/AOMMenuBarCraftPanel.swift")
        XCTAssertTrue(panel.contains("ScrollView { AOMOverlayScrollers { measuredBody }}"))
    }

    func testTheEditorsPreviewSaysWhereTheShelfIs() throws {
        let panes = try source("AllOfMacOS/Views/MenuBar/MenuBarSettingsPanes.swift")
        XCTAssertFalse(panes.contains("Shelf stays beside Sound"))
        XCTAssertTrue(panes.contains("Drop Shelf is a tool tile"))
    }
}
