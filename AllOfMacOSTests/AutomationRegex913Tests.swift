import XCTest
@testable import AOMCore
@testable import AllOfMacOS

final class AutomationRegex913Tests: XCTestCase {
    func testRegexSearchBudgetIsNotAnEndOfTextAnchor() {
        let prefix = String(repeating: "📘", count: 1023) + "X"
        func check(_ source: String, _ pattern: String, _ expected: Bool) {
            XCTAssertEqual(WorkflowBranchCondition.compare(source, with: pattern, operation: "regex"), expected)
            var step = TriggerAction(actionType: .playPause)
            step.parameters.windowTitleRegex = pattern
            XCTAssertEqual(ActionSequenceRunner.matches(step, bundleID: "", windowTitle: source), expected)
        }
        check(prefix, "X$", true)
        check(prefix + "Y", "X$", false)
        check(prefix + "\nY", "X$", false)
        check(prefix + "Y", #"X\b"#, false)
        check(prefix + "Y", "X", true)
        check(prefix + "Y", "Y", false)
    }
}
