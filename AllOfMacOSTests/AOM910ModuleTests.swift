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
