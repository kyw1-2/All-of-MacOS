import XCTest
import AppKit
@testable import AllOfMacOS

/// Model and storage only. No monitors, events, scripts or action runners.
final class TriggerBindingPreservationTests: XCTestCase {
    private func fixture(_ input: TriggerInput = .systemEvent(.forceTouchStage(stage: 1))) -> Trigger {
        var trigger = Trigger(name: "Fixture", input: input)
        var placeholder = TriggerAction(actionType: .wait)
        placeholder.isEnabled = false
        trigger.actions = [placeholder]
        trigger.notes = "Keep this note"
        return trigger
    }

    private func record(_ trigger: Trigger) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(trigger)) as? [String: Any])
    }

    private func decode(_ trigger: Trigger, binding: Any) throws -> Trigger {
        var data = try record(trigger)
        data["valueBinding"] = binding
        return try JSONDecoder().decode(Trigger.self, from: JSONSerialization.data(withJSONObject: data))
    }

    func testFutureOrInvalidBindingSurvivesWithoutEnablingTheTrigger() throws {
        let original = fixture()
        let values: [Any] = [
            ["target": "futureTarget", "options": [true, 4.5, NSNull(), ["mode": "fixture"]] as [Any]] as [String: Any],
            ["nextMapping": ["mode": "fixture"]],
            ["curve": "futureCurve"], ["outputMinimum": 0.7, "outputMaximum": 0.1],
            ["inverted": "not a flag"], "unrecognized", [1, 2], false
        ]
        for binding in values {
            var item = try decode(original, binding: binding)
            XCTAssertEqual(item.id, original.id)
            XCTAssertEqual(item.actions, original.actions)
            XCTAssertEqual(item.notes, original.notes)
            XCTAssertFalse(item.isEnabled)
            let issue = try XCTUnwrap(TriggerValidation.problem(for: item))
            XCTAssertFalse(item.canRunEditorSteps)
            XCTAssertEqual(AOMAutomationEditorStatus.resolve(isEnabled: item.isEnabled, stepCount: item.actions.count,
                                                            inputProblem: issue, stepsProblem: nil), .invalidInput(issue))
            item.valueBinding = nil
            item.isEnabled = true
            XCTAssertFalse(item.isEnabled)
            let saved = try record(item)
            XCTAssertEqual(saved["isEnabled"] as? Bool, false)
            let actual = try XCTUnwrap(saved["valueBinding"])
            XCTAssertEqual(try JSONSerialization.data(withJSONObject: [actual], options: .sortedKeys),
                           try JSONSerialization.data(withJSONObject: [binding], options: .sortedKeys))
            XCTAssertEqual(try JSONDecoder().decode(Trigger.self, from: JSONEncoder().encode(item)), item)
        }
    }

    func testMissingNullAndKnownLegacyFieldsKeepTheirMeaning() throws {
        let original = fixture()
        XCTAssertNil(try record(original)["valueBinding"])
        XCTAssertTrue(original.canRunEditorSteps)
        XCTAssertEqual(try decode(original, binding: NSNull()), original)
        let legacy = try decode(original, binding: [String: Any]())
        XCTAssertEqual(legacy.valueBinding, ContinuousValueBinding())
        XCTAssertTrue(legacy.isEnabled)
        let partial = try decode(original, binding: ["inverted": true, "futureLabel": "Fixture"] as [String: Any])
        XCTAssertEqual(partial.valueBinding, ContinuousValueBinding(inverted: true))
        XCTAssertTrue(partial.isEnabled)
        let known = try decode(original, binding: ["target": "displayBrightness"])
        XCTAssertEqual(known.valueBinding, ContinuousValueBinding(target: .displayBrightness))
        XCTAssertTrue(known.isEnabled)
        XCTAssertNil(known.valueBindingIssue)
        XCTAssertEqual(try JSONDecoder().decode(Trigger.self, from: JSONEncoder().encode(known)), known)
    }

    func testRepairNeedsAnExplicitEnableAndInvalidEditsStopTheMapping() throws {
        var item = try decode(fixture(), binding: ["target": "futureTarget"])
        item.valueBinding = ContinuousValueBinding(target: .displayBrightness)
        XCTAssertNil(item.valueBindingIssue)
        XCTAssertFalse(item.isEnabled)
        item.isEnabled = true
        XCTAssertTrue(item.isEnabled)
        item.valueBinding?.inputMaximum = 0
        XCTAssertFalse(item.isEnabled)
        XCTAssertNotNil(item.valueBindingIssue)
        item.valueBinding?.inputMaximum = 1
        XCTAssertFalse(item.isEnabled)
        item.isEnabled = true
        item.input = .systemEvent(.displayChanged)
        XCTAssertFalse(item.isEnabled)
        XCTAssertNotNil(item.valueBindingIssue)
    }

    func testPresetAndInMemoryTrackpadStoreRetainBothLanesAndTheirOrder() throws {
        let first = fixture()
        let middle = try decode(fixture(), binding: ["curve": "futureCurve"])
        var scroll = fixture(.trackpadGesture(.scrollUp))
        scroll.requiredModifiers = NSEvent.ModifierFlags.option.rawValue
        let last = try decode(scroll, binding: ["target": "futureTarget"])
        var preset = Preset(name: "Fixture")
        preset.triggers = [first, middle, last]
        let imported = try PresetCodec.decode(PresetCodec.encode(preset, envelope: true))
        XCTAssertEqual(imported.triggers, preset.triggers)
        XCTAssertEqual(imported.triggers.map(\.isEnabled), [true, false, false])
        let graph = try TrackpadPresetStore(url: nil, inMemory: true)
        try graph.save(imported)
        let restored = try XCTUnwrap(graph.load())
        XCTAssertEqual(restored.triggers, imported.triggers)
    }
}
