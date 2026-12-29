import XCTest
@testable import AllOfMacOS

final class WorkflowInterpolation913Tests: XCTestCase {
    func testAdjacentVariablesKeepTheirBoundariesWhenAnAccentJoinsThePreviousValue() {
        let values = ["base": "e", "mark": "\u{301}", "literal": "{{var:base}}"]
        let text = "📘{{var:base}}{{var:mark}}\n{{var:base}}\u{301} {{var:literal}} {{var:missing}}"
        let result = WorkflowVariables.interpolate(text) { values[$0] }
        let expected = "📘e\u{301}\ne\u{301} {{var:base}} {{var:missing}}"
        XCTAssertEqual(Array(result.utf8), Array(expected.utf8))
    }
}
