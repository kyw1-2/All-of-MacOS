import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class RecordingTargetTests: XCTestCase {
    func testCannotAppendToAnotherPresetWithTheSameTriggerIDOrToADeletedTrigger() {
        let trigger = Trigger(name: "Original", input: .namedTrigger("Original"))
        var original = Preset(name: "Original")
        original.addTrigger(trigger)
        var imported = Preset(name: "Imported")
        imported.addTrigger(trigger)
        let id = AutomationEditorID(preset: original.id, trigger: trigger.id)
        let steps = [TriggerAction(actionType: .centerWindow)]
        XCTAssertNil(id.appendingRecording(steps, in: imported))
        original.removeTrigger(id: trigger.id)
        XCTAssertNil(id.appendingRecording(steps, in: original))
    }

    func testAppendsToLatestEditsAndRejectsEmptyOrInvalidRecording() throws {
        var trigger = Trigger(name: "Original", input: .namedTrigger("Original"))
        var preset = Preset(name: "Work")
        preset.addTrigger(trigger)
        let id = AutomationEditorID(preset: preset.id, trigger: trigger.id)
        let edit = TriggerAction(actionType: .maximizeWindow)
        let step = TriggerAction(actionType: .centerWindow)
        trigger.actions = [edit]
        preset.updateTrigger(trigger)
        let updated = try XCTUnwrap(id.appendingRecording([step], in: preset))
        XCTAssertEqual(updated.actions.map(\.id), [edit.id, step.id])
        XCTAssertNil(id.appendingRecording([], in: preset))
        XCTAssertNil(id.appendingRecording([edit], in: preset))
        XCTAssertEqual(preset.triggers.first?.actions.map(\.id), [edit.id])
    }
}
