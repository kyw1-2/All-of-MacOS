import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class AutomationMCP913Tests: XCTestCase {
    func testAmbiguousAndOutOfScopeTriggersAreNotReportedAsQueued() {
        let before = ActionExecutor.registeredTriggers
        let hook = ActionExecutor.onActionExecuted
        defer { ActionExecutor.registerTriggers(before); ActionExecutor.onActionExecuted = hook }
        ActionExecutor.onActionExecuted = { _ in XCTFail("No action should run") }
        func named(_ app: String? = nil) -> Trigger {
            var trigger = Trigger(name: "Sample", input: .namedTrigger("Sample"), appBundleID: app)
            trigger.actions = [TriggerAction(actionType: .playPause)]
            return trigger
        }
        for triggers in [[named(), named()], [named("invalid.fixture.not-running")]] {
            ActionExecutor.registerTriggers(triggers)
            XCTAssertTrue(ActionExecutor.namedTriggerCandidates("Sample").count != 1)
            XCTAssertThrowsError(try AutomationMCP.call("automation_run_named_trigger", ["name": "Sample"]))
        }
    }

    func testTrimmedNameQueuesOnceAndBusyTriggerIsRejected() throws {
        let before = ActionExecutor.registeredTriggers
        let hook = ActionExecutor.onActionExecuted
        defer { ActionExecutor.registerTriggers(before); ActionExecutor.onActionExecuted = hook }
        ActionExecutor.onActionExecuted = { _ in XCTFail("Only the wait should run") }
        var trigger = Trigger(name: "Example", input: .namedTrigger("  자료📎  "))
        var wait = TriggerAction(actionType: .wait)
        wait.parameters.waitMs = 5_000
        trigger.actions = [wait]
        ActionExecutor.registerTriggers([trigger])
        let args = ["name": "자료📎".decomposedStringWithCanonicalMapping]
        let first = try AutomationMCP.call("automation_run_named_trigger", args)
        XCTAssertEqual(first["queued"] as? Bool, true)
        XCTAssertThrowsError(try AutomationMCP.call("automation_run_named_trigger", args))
        XCTAssertEqual(ActionExecutor.runningRuns(for: trigger.id).count, 1)
    }
}
