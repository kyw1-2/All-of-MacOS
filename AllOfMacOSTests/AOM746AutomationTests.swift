import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.46 — Automation, Window Tiling and Activity: the calm list, the selection
/// as a fill rather than a border, the switcher without a ring, and the totals
/// as a plain list under the chart.
@MainActor
final class AOM746AutomationTests: XCTestCase, AOMSourceReading {
    func testTheMouseSideButtonsReadAsBackAndForward() {
        XCTAssertEqual(AOMTriggerGlyph.symbol(name: "Button 4 Click", category: .normalMouse), "arrow.backward.circle")
        XCTAssertEqual(AOMTriggerGlyph.symbol(name: "Button 5 Click", category: .normalMouse), "arrow.forward.circle")
        XCTAssertEqual(AOMTriggerGlyph.symbol(name: "Middle Click (Button 3)", category: .normalMouse), "cursorarrow.click",
                       "other buttons keep the click glyph")
    }

}
