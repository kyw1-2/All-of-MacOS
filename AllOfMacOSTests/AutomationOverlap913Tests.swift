import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class AutomationOverlap913Tests: XCTestCase {
    func testLateRepliesCannotResumeACancelledMiddleStep() throws {
        let steps = (0..<3).map { _ in TriggerAction(actionType: .playPause) }
        var started: [UUID] = [], finished: [Bool] = []
        var pending: ((Bool) -> Void)?
        let runner = ActionSequenceRunner(perform: { action, reply in
            started.append(action.id)
            if started.count == 2 { pending = reply } else { reply(true) }
        })
        runner.run(steps, isChecked: true) { finished.append($0) }
        let reply = try XCTUnwrap(pending)
        runner.cancel()
        reply(true)
        reply(false)
        XCTAssertTrue(runner.wasCancelled)
        XCTAssertEqual(started, [steps[0].id, steps[1].id])
        XCTAssertEqual(finished, [false])
    }

    func testCancellingLongWaitReleasesRunnerImmediately() {
        var wait = TriggerAction(actionType: .wait)
        wait.parameters.waitMs = 60_000
        var results: [Bool] = []
        weak var retained: ActionSequenceRunner?
        do {
            let runner = ActionSequenceRunner(perform: { _, _ in XCTFail("Unexpected step") })
            retained = runner
            runner.run([wait], isChecked: true) { results.append($0) }
            runner.cancel()
        }
        XCTAssertEqual(results, [false])
        XCTAssertNil(retained)
    }

    func testFinishedAndCancelledDebouncesReleaseOnlyTheirOwnToken() {
        var wait = TriggerAction(actionType: .debounce)
        wait.parameters.waitMs = 60_000
        let first = ActionSequenceRunner(perform: { _, _ in XCTFail() })
        let second = ActionSequenceRunner(perform: { _, _ in XCTFail() })
        first.run([wait], isChecked: true) { XCTAssertFalse($0) }
        second.run([wait], isChecked: true) { XCTAssertFalse($0) }
        first.cancel()
        XCTAssertTrue(ActionFlowState.hasDebounce(wait.id))
        second.cancel()
        XCTAssertFalse(ActionFlowState.hasDebounce(wait.id))
        wait.parameters.waitMs = 0
        let immediate = ActionSequenceRunner(perform: { _, _ in XCTFail() })
        immediate.run([wait], isChecked: true) { XCTAssertTrue($0) }
        XCTAssertFalse(ActionFlowState.hasDebounce(wait.id))
    }

    func testSupersededDebounceCannotContinueThroughAGroupOrRepeat() async {
        var wait = TriggerAction(actionType: .debounce)
        wait.parameters.waitMs = 25
        wait.parameters.continueOnFailure = true
        let after = TriggerAction(actionType: .playPause)
        var group = TriggerAction(actionType: .actionGroup)
        group.parameters.continueOnFailure = true
        group.parameters.children = [wait, after]
        var loop = TriggerAction(actionType: .repeatLoop)
        loop.parameters.loopCount = 2
        loop.parameters.children = [group]
        loop.parameters.continueOnFailure = true
        var performed = 0
        let runner = ActionSequenceRunner(perform: { _, done in performed += 1; done(true) })
        let ok = await withCheckedContinuation { result in
            runner.run([loop, after], isChecked: true) { result.resume(returning: $0) }
            _ = ActionFlowState.beginDebounce(wait.id)
        }
        XCTAssertFalse(ok)
        XCTAssertEqual(performed, 0)
    }
}
