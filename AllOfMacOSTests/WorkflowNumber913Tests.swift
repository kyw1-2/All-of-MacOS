import XCTest
@testable import AOMCore
@testable import AllOfMacOS

final class WorkflowNumber913Tests: XCTestCase {
    func testNumericOutputWithLineEndingsBehavesLikeTheSameNumberInAConditionAndCounter() {
        let key = "test_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        defer { WorkflowVariables.remove(key) }
        let output = " \t41\r\n"
        XCTAssertTrue(WorkflowBranchCondition.compare(output, with: "40\n", operation: "greater"))
        XCTAssertTrue(WorkflowVariables.set(key, value: output))
        XCTAssertTrue(ControlFlowActions.adjust(variable: key, by: 1))
        XCTAssertEqual(WorkflowVariables.value(key), "42")
        XCTAssertFalse(WorkflowBranchCondition.compare("4\n1", with: "1", operation: "greater"))
    }

    func testDecimalInputUsesTheLocaleWithoutBreakingStoredNumbers() {
        let german = Locale(identifier: "de_DE")
        XCTAssertEqual(WorkflowVariables.number(" -3,25\n", locale: german), -3.25)
        XCTAssertEqual(WorkflowVariables.number("3.25", locale: german), 3.25)
        XCTAssertNil(WorkflowVariables.number("3,25 kg", locale: german))
        XCTAssertNil(WorkflowVariables.number("1,2,3", locale: german))
        XCTAssertNil(WorkflowVariables.number("1.2,3", locale: german))
        XCTAssertNil(WorkflowVariables.number("1,234", locale: Locale(identifier: "en_US")))
    }
}
