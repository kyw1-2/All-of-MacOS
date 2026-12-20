import SwiftUI
import XCTest
@testable import AllOfMacOS

/// 8.12: the menu bar panel as Control Center tiles — lit tool tiles, one
/// thick sound bar and round quick keys.
@MainActor
final class AOM812Tests: XCTestCase {
    private typealias Panel = AOMMenuBarCraftPanel

    private func tile(isOn: Bool = false, toggles: Bool = true, step: Bool = false, pending: Bool = false,
                      menu: Bool = false) -> Panel.ToggleTile {
        Panel.ToggleTile(id: "t", title: "Warmth", subtitle: isOn ? "Night 2700 K" : "Off", symbol: "sun.horizon",
                         tint: AOMColor.warning, isOn: isOn, onToggle: toggles ? {} : nil,
                         menu: menu ? [AOMFeatureCommand(id: "w.off", title: "Off", symbol: "sun.min") {}] : nil,
                         primary: step ? AOMFeatureCommand(id: "retry", title: "Retry", symbol: "arrow.clockwise") {} : nil,
                         pending: pending)
    }

    func testTilesSitTwoToARowAndAnOddLastOneAlone() {
        XCTAssertEqual(Panel.tileRows(count: 5), [[0, 1], [2, 3], [4]])
        XCTAssertEqual(Panel.tileRows(count: 4), [[0, 1], [2, 3]])
        XCTAssertEqual(Panel.tileRows(count: 1), [[0]])
        XCTAssertEqual(Panel.tileRows(count: 0), [])
        XCTAssertTrue(Panel.tileIsWide(4, count: 5), "the odd last tile spans the row")
        XCTAssertFalse(Panel.tileIsWide(3, count: 4))
        XCTAssertFalse(Panel.tileIsWide(0, count: 5))
    }

    func testATileLightsOnlyWhileItsToolIsOn() {
        XCTAssertEqual(Panel.tileLook(tile(isOn: true)), .on)
        XCTAssertEqual(Panel.tileLook(tile(isOn: false)), .off)
        XCTAssertEqual(Panel.tileLook(tile(toggles: false, step: true)), .attention, "a step the tool needs is amber")
        XCTAssertEqual(Panel.tileLook(tile(isOn: true, pending: true)), .pending)
        XCTAssertEqual(AOMPanelTile.fill(.on), AOMColor.accent)
        XCTAssertNotEqual(AOMPanelTile.fill(.off), AOMColor.accent)
        XCTAssertEqual(AOMPanelTile.titleInk(.on), AOMMenuBarPanelStyle.onAccent, "white type on the lit tile")
        XCTAssertEqual(AOMPanelTile.discFill(.on), AOMMenuBarPanelStyle.onAccent)
        XCTAssertEqual(AOMPanelTile.glyphInk(.on), AOMColor.accent)
    }

    func testTileHelpSaysWhatAClickDoes() {
        XCTAssertEqual(Panel.tileHelp(tile(isOn: true)), "Turn off Warmth")
        XCTAssertEqual(Panel.tileHelp(tile(isOn: false)), "Turn on Warmth")
        XCTAssertEqual(Panel.tileHelp(tile(toggles: false, step: true)), "Warmth: Retry")
        XCTAssertEqual(Panel.tileHelp(tile(toggles: false, menu: true)), "Warmth options")
    }

    func testBigControlsDipLessThanRoundButtons() {
        XCTAssertLessThan(AOMPanelPressStyle.pressScale, AOMMenuBarPanelStyle.tilePressScale)
        XCTAssertLessThan(AOMMenuBarPanelStyle.tilePressScale, 1)
        XCTAssertEqual(AOMPanelPressStyle().scale, AOMPanelPressStyle.pressScale)
        XCTAssertGreaterThanOrEqual(AOMMenuBarPanelStyle.keyDisc, 44, "a quick key is at least the 44 pt target")
        XCTAssertGreaterThanOrEqual(AOMMenuBarPanelStyle.tileMinHeight, 2 * AOMMenuBarPanelStyle.tileDisc)
    }
}
