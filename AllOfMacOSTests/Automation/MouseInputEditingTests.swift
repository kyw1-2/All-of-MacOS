import AppKit
import XCTest
@testable import AllOfMacOS

@MainActor
final class MouseInputEditingTests: XCTestCase {
    func testEveryMouseGestureIsReachableOnce() {
        let choices = MouseInputDraft.Family.allCases.flatMap(\.kinds)
        XCTAssertEqual(choices.count, MouseTriggerKind.allCases.count)
        XCTAssertEqual(Set(choices), Set(MouseTriggerKind.allCases))
    }

    func testExtraClicksKeepTheLegacyIdentityAndTheirModifierRequirement() throws {
        for button in MouseButton.allCases {
            var trigger = Trigger(name: "", input: .mouseButton(button))
            for mask: UInt? in [nil, 0, NSEvent.ModifierFlags.option.rawValue] {
                trigger.requiredModifiers = mask
                let draft = try XCTUnwrap(MouseInputDraft(trigger: trigger))
                XCTAssertEqual(draft.input, trigger.input)
                XCTAssertEqual(draft.requiredModifiers, mask)
                XCTAssertNil(draft.problem)
            }
        }
    }

    func testSwitchingToTheWheelAndBackPreservesButtonAndDirection() {
        var draft = MouseInputDraft()
        draft.button = 31
        draft.kind = .dragLeft
        draft.family = .scroll
        XCTAssertEqual(draft.input, .mouse(MouseTriggerSpec(button: 0, kind: .scrollLeft)))
        XCTAssertNotNil(draft.problem)
        draft.modifiers = NSEvent.ModifierFlags.control.rawValue
        XCTAssertNil(draft.problem)
        draft.family = .drag
        XCTAssertEqual(draft.input, .mouse(MouseTriggerSpec(button: 31, kind: .dragLeft)))
        draft.family = .press
        draft.modifiers = 0
        for button in [0, 1] {
            draft.button = button
            XCTAssertNotNil(draft.problem)
        }
    }

    func testEditingOnlyChangesTheInputAndKeys() throws {
        var trigger = Trigger(name: "", input: .mouseButton(.button3), appBundleID: "com.apple.finder")
        var draft = try XCTUnwrap(MouseInputDraft(trigger: trigger))
        trigger.actions = [TriggerAction(actionType: .maximizeWindow)]
        draft.button = 3
        draft.modifiers = NSEvent.ModifierFlags.command.rawValue
        let edited = draft.applying(to: trigger)
        XCTAssertEqual(edited.id, trigger.id)
        XCTAssertEqual(edited.actions, trigger.actions)
        XCTAssertEqual(edited.appBundleID, trigger.appBundleID)
        XCTAssertEqual(edited.input, .mouseButton(.button4))
        XCTAssertEqual(edited.requiredModifiers, NSEvent.ModifierFlags.command.rawValue)
        XCTAssertEqual(edited.aomListTitle, "⌘ Button 4")
    }

    func testSearchCrossesScopeAndBranchWithoutMatchingActionPayloads() {
        var trigger = Trigger(name: "Layout", input: .mouseButton(.button4))
        var branch = TriggerAction(actionType: .ifElse)
        var step = TriggerAction(actionType: .maximizeWindow)
        step.parameters.label = "Expand"
        step.parameters.notes = "private"
        branch.parameters.elseChildren = [step]
        trigger.actions = [branch]
        XCTAssertTrue(ModernGesturesWorkspace.matches(trigger, words: ["finder", "4", "expand", "maximize"], scope: "Finder"))
        XCTAssertFalse(ModernGesturesWorkspace.matches(trigger, words: ["private"], scope: "Finder"))
    }
}
