import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class AutomationStop913Tests: XCTestCase {
    func testLateAnswerAfterStopCannotOverwriteANewerValue() {
        let key = "test_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let old = AskForInput.provider
        defer { WorkflowVariables.remove(key); AskForInput.provider = old }
        var answer: ((String?) -> Void)?
        AskForInput.provider = { _, _, done in answer = done }
        var ask = TriggerAction(actionType: .askForInput)
        ask.parameters.variableName = key
        var cancelled = false
        var replies: [Bool] = []
        ControlFlowActions.perform(ask, testing: true, isCancelled: { cancelled }) { replies.append($0) }
        cancelled = true
        XCTAssertTrue(WorkflowVariables.set(key, value: "new"))
        answer?("old")
        answer?("duplicate")
        XCTAssertEqual(WorkflowVariables.value(key), "new")
        XCTAssertEqual(replies, [false])
    }
}
