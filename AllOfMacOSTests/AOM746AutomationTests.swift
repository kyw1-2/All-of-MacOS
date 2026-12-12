import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.46 — Automation, Window Tiling and Activity: the calm list, the selection
/// as a fill rather than a border, the switcher without a ring, and the totals
/// as a plain list under the chart.
@MainActor
final class AOM746AutomationTests: XCTestCase {
    private func source(_ path: String) throws -> String {
        try String(contentsOf: AOMSourceTree.repository.appendingPathComponent(path), encoding: .utf8)
    }

    func testTheMouseSideButtonsReadAsBackAndForward() {
        XCTAssertEqual(AOMTriggerGlyph.symbol(name: "Button 4 Click", category: .normalMouse), "arrow.backward.circle")
        XCTAssertEqual(AOMTriggerGlyph.symbol(name: "Button 5 Click", category: .normalMouse), "arrow.forward.circle")
        XCTAssertEqual(AOMTriggerGlyph.symbol(name: "Middle Click (Button 3)", category: .normalMouse), "cursorarrow.click",
                       "other buttons keep the click glyph")
    }

    func testAnAutomationRowIsAGlyphAndAFillNotATileOrABorder() throws {
        let rows = try source("AllOfMacOS/Views/AutomationRows.swift")
        let row = rows.components(separatedBy: "struct AutomationListRow: View, Equatable {")[1]
        XCTAssertFalse(row.contains("AOMAppIcon("), "the trigger is a glyph, not a coloured tile")
        XCTAssertFalse(row.contains("AOMColor.accent.opacity(0.35)"), "a selected row has no accent border")
        XCTAssertFalse(row.contains("Capsule().fill(activeState"), "nor an accent bar on its edge")
        XCTAssertTrue(row.contains("AOMColor.selectionFill(active: active)"), "the selection is the row's fill")
    }

    func testTheSwitcherSelectsWithoutARing() throws {
        let switcher = try source("AllOfMacOS/Views/WindowSwitcherOverlay.swift")
        let card = switcher.components(separatedBy: "private struct WindowSwitcherCard: View {")[1]
        XCTAssertFalse(card.contains(".aomFocusRing(isSelected"), "the selected window is highlighted, not ringed")
        XCTAssertTrue(card.contains("isSelected ? AOMColor.selection"))
    }

    func testTheLayoutPreviewIsAnObjectNotAnOutline() throws {
        let tiling = try source("AllOfMacOS/Views/ModernWindowSnappingView.swift")
        XCTAssertFalse(tiling.contains("strokeBorder(Color.accentColor.opacity(hoveredLayout == nil"))
        XCTAssertTrue(tiling.contains("fill(hoveredLayout == nil ? AOMColor.raised : Color.accentColor.opacity(0.22))"))
    }

    func testActivityTotalsAreAListNotStatTiles() throws {
        let view = try source("AllOfMacOS/Views/StatisticsView.swift")
        XCTAssertFalse(view.contains("AOMStatStrip("), "no stat tiles under the chart")
        XCTAssertFalse(view.contains("stripSingleRowWidth"))
        XCTAssertTrue(view.contains("(\"Automations run\", figures.fired)"))
        XCTAssertTrue(view.contains("AOMRowDivider()"), "one figure per line, divided")
    }
}
