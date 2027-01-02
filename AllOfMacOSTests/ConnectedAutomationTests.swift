import Combine
import XCTest
@testable import AllOfMacOS

@MainActor
final class ConnectedAutomationTests: XCTestCase {
    func testMCPAndRunNowReachBothHistoryAndTodayOnce() async throws {
        let before = ActionExecutor.registeredTriggers, hook = ActionExecutor.onActionExecuted
        defer { ActionExecutor.registerTriggers(before); ActionExecutor.onActionExecuted = hook }
        ActionExecutor.onActionExecuted = { _ in }
        var trigger = Trigger(name: "Shared", input: .namedTrigger("Shared"))
        trigger.actions = [TriggerAction(actionType: .playPause)]
        ActionExecutor.registerTriggers([trigger])
        let id = trigger.id, history = AutomationRuns.shared, stats = GestureStatistics.shared
        for count in 1...2 {
            let finished = expectation(description: "Run visible to both consumers")
            let observer = history.changed.filter { $0 == id }.first().sink { _ in finished.fulfill() }
            if count == 1 {
                _ = try AutomationMCP.call("automation_run_named_trigger", ["name": "Shared"])
            } else {
                ActionExecutor.executeActions(trigger.actions, triggerID: id)
            }
            await fulfillment(of: [finished], timeout: 3)
            observer.cancel()
            XCTAssertEqual(history.runs(of: id).reduce(0) { $0 + $1.times }, count)
            XCTAssertEqual(stats.events.filter { $0.triggerID == id && $0.fired }.count, count)
            XCTAssertNotNil(stats.lastRun(of: id, input: "Shared", sharedInput: true))
        }
        history.add(AutomationRun(trigger: id, outcome: .busy))
        XCTAssertEqual(stats.events.filter { $0.triggerID == id && $0.fired }.count, 2)
    }

    func testLateParallelCompletionAndPowerChangeKeepSeparateHistory() {
        let id = UUID(), history = AutomationRuns(file: nil), now = Date()
        for (offset, power) in [(0.0, "ac"), (-10.0, "ac"), (-9.8, "battery")] {
            history.add(AutomationRun(trigger: id, at: now.addingTimeInterval(offset), power: power, outcome: .noMatch))
        }
        XCTAssertEqual(history.runs(of: id).map(\.power), ["battery", "ac", "ac"])
    }

    func testSecondPressDuringDelayIsRecordedAsBusyWithoutRunning() async {
        var trigger = Trigger(name: "Delayed", input: .systemEvent(.systemDidWake))
        trigger.delayBeforeTriggeringMs = 500
        let id = trigger.id, schedule = TriggerGate.schedule
        defer { TriggerGate.cancel(id); TriggerGate.schedule = schedule }
        TriggerGate.schedule = { _, _ in }
        let missed = expectation(description: "Busy while waiting")
        let observer = AutomationRuns.shared.changed.filter { $0 == id }.first().sink { _ in missed.fulfill() }
        for _ in 0..<2 {
            XCTAssertFalse(TriggerGate.admit(triggerID: id, trigger: trigger, redispatch: { XCTFail("Not due") }))
        }
        await fulfillment(of: [missed], timeout: 3)
        observer.cancel()
        XCTAssertEqual(AutomationRuns.shared.runs(of: id).first?.outcome, .busy)
    }
}
