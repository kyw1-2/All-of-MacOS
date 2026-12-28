import AOMCore
import SwiftUI
import XCTest
@testable import AllOfMacOS

/// AOM 9.10: the capsules of the main window.
final class AOM910ModuleTests: XCTestCase {
    func testModulesFillTheirLines() {
        func columns(_ width: CGFloat, _ count: Int) -> Int { AOMModuleGrid.columns(width: width, count: count, minimum: 248, gap: 10) }
        XCTAssertEqual(columns(200, 4), 1)
        XCTAssertEqual(columns(520, 5), 2)
        XCTAssertEqual(columns(900, 6), 3)
        XCTAssertEqual(columns(900, 4), 2, "three and a single one under them")
        XCTAssertEqual(columns(900, 2), 2, "two share the line")
        XCTAssertEqual(columns(900, 1), 1)
    }

    func testAWideModuleTakesTwoPlaces() {
        XCTAssertEqual(AOMModuleGrid.lines(spans: [1, 1, 1], columns: 2), [0..<2, 2..<3])
        XCTAssertEqual(AOMModuleGrid.lines(spans: [1, 2, 1], columns: 2), [0..<1, 1..<2, 2..<3])
        XCTAssertEqual(AOMModuleGrid.lines(spans: [2, 1, 1, 1], columns: 3), [0..<2, 2..<4])
        XCTAssertEqual(AOMModuleGrid.lines(spans: [2], columns: 1), [0..<1])
        XCTAssertEqual(AOMModuleGrid.lines(spans: [], columns: 3), [])
    }

    /// The last line's modules are as wide as each other, and a line of full
    /// places reaches the end.
    func testALineIsSharedEvenly() {
        XCTAssertEqual(AOMModuleGrid.widths(spans: [1, 1], width: 510, gap: 10), [250, 250])
        XCTAssertEqual(AOMModuleGrid.widths(spans: [2, 1], width: 320, gap: 10), [210, 100])
        XCTAssertEqual(AOMModuleGrid.widths(spans: [1], width: 510, gap: 10), [510])
    }

    func testWaysToCaptureFillEveryLine() {
        func columns(_ width: CGFloat) -> Int { AOMModuleGrid.evenColumns(width: width, count: 8, minimum: 156, gap: 8) }
        XCTAssertEqual(columns(1400), 8)
        XCTAssertEqual(columns(929), 4)
        XCTAssertEqual(columns(696), 4)
        XCTAssertEqual(columns(500), 2)
        XCTAssertEqual(columns(100), 1)
    }

    @MainActor
    func testAChoiceSaysItsWordsAndKeepsAnUnlistedValue() {
        let choices = ModernWindowSnappingView.choices(ModernWindowSnappingView.sensitivityPresets, with: 1.4, custom: "%.2f×")
        XCTAssertEqual(choices.last?.1, "Custom (1.40×)")
        XCTAssertEqual(AOMChoiceRow<Double>.words(1.0, choices.map { (value: $0.0, title: $0.1) }), "Standard")
        XCTAssertEqual(ModernWindowSnappingView.choices(ModernWindowSnappingView.sensitivityPresets, with: 1, custom: "%.2f×").count, 4)
    }

    /// What a page works on is pressed as easily as its settings; filters stay small.
    func testControlsStandInThreeSizes() {
        XCTAssertGreaterThanOrEqual(AOMSize.workTab.height, 44)
        XCTAssertGreaterThanOrEqual(AOMSize.placeButton.height, 44)
        XCTAssertGreaterThanOrEqual(AOMSize.foldRow, 44)
        XCTAssertLessThan(AOMFeatureSize.chip, AOMSize.workTab.height)
        XCTAssertGreaterThan(AOMSize.module, AOMSize.workTab.height)
    }

    func testEveryButtonIsACapsuleAndGrows() {
        XCTAssertEqual(AOMButtonMetrics.radius(.regular), AOMButtonMetrics.height(.regular) / 2)
        XCTAssertGreaterThanOrEqual(AOMSize.module, 60, "a module is pressed anywhere, so it is large")
    }

    /// See-through by default, and solid for the person who asked for it.
    @MainActor
    func testModulesAreSolidOnRequest() throws {
        func alpha(_ color: Color) throws -> CGFloat { try XCTUnwrap(NSColor(color).usingColorSpace(.sRGB)).alphaComponent }
        for scheme in [ColorScheme.light, .dark] {
            XCTAssertLessThan(try alpha(AOMColor.pane(scheme, active: false)), 1)
            for lit in [true, false] {
                XCTAssertLessThan(try alpha(AOMColor.module(scheme, lit: lit, active: false, solid: false)), 1)
                XCTAssertEqual(try alpha(AOMColor.module(scheme, lit: lit, active: false, solid: true)), 1)
            }
        }
    }
}
