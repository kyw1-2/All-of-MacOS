import SwiftUI
import XCTest
@testable import AllOfMacOS

/// 8.12: the menu bar panel as Control Center tiles — lit tool tiles, one
/// thick sound bar and round quick keys.
@MainActor
final class AOM812Tests: XCTestCase {
    func testBigControlsDipLessThanRoundButtons() {
        XCTAssertLessThan(AOMPanelPressStyle.pressScale, AOMMenuBarPanelStyle.tilePressScale)
        XCTAssertLessThan(AOMMenuBarPanelStyle.tilePressScale, 1)
        XCTAssertEqual(AOMPanelPressStyle().scale, AOMPanelPressStyle.pressScale)
        XCTAssertGreaterThanOrEqual(AOMMenuBarPanelStyle.commandHeight, 44, "a quick key is at least the 44 pt target")
        XCTAssertGreaterThan(AOMMenuBarPanelStyle.commandHeight, AOMMenuBarPanelStyle.tileDisc, "room for the name")
    }
}
