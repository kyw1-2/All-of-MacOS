import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class AutomationLink913Tests: XCTestCase {
    func testLinkCannotRunOrRememberConsentAfterTriggerChangesDuringQuestion() {
        let old = ActionExecutor.registeredTriggers
        let hook = ActionExecutor.onActionExecuted
        let allowed = AOMLinkConsent.allowed
        defer {
            ActionExecutor.registerTriggers(old)
            ActionExecutor.onActionExecuted = hook
            AOMLinkConsent.allowed = allowed
        }
        var trigger = Trigger(name: "Link", input: .namedTrigger("Link"))
        trigger.actions = [TriggerAction(actionType: .playPause)]
        ActionExecutor.onActionExecuted = { _ in XCTFail("Stale link ran") }
        for removed in [true, false] {
            ActionExecutor.registerTriggers([trigger])
            var asked = false
            AOMLinkConsent.run("Link") { original in
                asked = true
                var edited = original
                edited.actions = [TriggerAction(actionType: .wait)]
                ActionExecutor.registerTriggers(removed ? [] : [edited])
                return .always
            }
            XCTAssertTrue(asked)
            XCTAssertFalse(AOMLinkConsent.allowed.contains(trigger.id.uuidString))
        }
    }
}
