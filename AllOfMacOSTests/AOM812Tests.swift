import SwiftUI
import XCTest
@testable import AOMCore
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

    func testVolumeBarMapsClicksAndSteps() {
        XCTAssertEqual(AOMPanelVolumeBar.fraction(x: 50, width: 200), 0.25, accuracy: 0.0001)
        XCTAssertEqual(AOMPanelVolumeBar.fraction(x: -10, width: 200), 0)
        XCTAssertEqual(AOMPanelVolumeBar.fraction(x: 400, width: 200), 1)
        XCTAssertEqual(AOMPanelVolumeBar.fraction(x: 10, width: 0), 0)
        XCTAssertEqual(AOMPanelVolumeBar.step(0.5, up: true), 0.5625, accuracy: 0.0001)
        XCTAssertEqual(AOMPanelVolumeBar.step(0.02, up: false), 0)
        XCTAssertEqual(AOMPanelVolumeBar.step(0.99, up: true), 1)
        XCTAssertEqual(AOMPanelVolumeBar.symbol(0.8, muted: true), "speaker.slash.fill")
        XCTAssertEqual(AOMPanelVolumeBar.symbol(0, muted: false), "speaker.slash.fill")
        XCTAssertEqual(AOMPanelVolumeBar.symbol(0.2, muted: false), "speaker.wave.1.fill")
        XCTAssertEqual(AOMPanelVolumeBar.symbol(0.5, muted: false), "speaker.wave.2.fill")
        XCTAssertEqual(AOMPanelVolumeBar.symbol(0.9, muted: false), "speaker.wave.3.fill")
    }

    func testBigControlsDipLessThanRoundButtons() {
        XCTAssertLessThan(AOMPanelPressStyle.pressScale, AOMMenuBarPanelStyle.tilePressScale)
        XCTAssertLessThan(AOMMenuBarPanelStyle.tilePressScale, 1)
        XCTAssertEqual(AOMPanelPressStyle().scale, AOMPanelPressStyle.pressScale)
        XCTAssertGreaterThanOrEqual(AOMMenuBarPanelStyle.keyDisc, 44, "a quick key is at least the 44 pt target")
        XCTAssertGreaterThanOrEqual(AOMMenuBarPanelStyle.volumeBarHeight, 28)
        XCTAssertGreaterThanOrEqual(AOMMenuBarPanelStyle.tileMinHeight, 2 * AOMMenuBarPanelStyle.tileDisc)
    }
}
