import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class AutomationOverlap913Tests: XCTestCase {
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
