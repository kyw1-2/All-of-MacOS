import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class AOM912RetiredStepsTests: XCTestCase {
    private typealias Object = [String: Any]

    private var retired: [(String, Object)] {
        [
            ("Launchpad", ["label": "Old name"]),
            ("Send OSC Message", ["oscHost": "localhost", "oscPort": 8000, "oscAddress": "/test", "text": "1 2"]),
            ("Post Distributed Notification", ["notificationName": "test.fixture", "text": "object"]),
        ]
    }

    private func oldSteps() throws -> [Object] {
        let live = try JSONEncoder().encode(TriggerAction(actionType: .playPause))
        let first = try XCTUnwrap(JSONSerialization.jsonObject(with: live) as? Object)
        var last = first
        last["id"] = UUID().uuidString
        let missing = retired.enumerated().map { index, pair -> Object in
            var parameters = pair.1
            parameters["future"] = ["array": [true, 12.75, NSNull()] as [Any]]
            parameters["delayBeforeMs"] = 1500
            return ["id": UUID().uuidString, "actionType": pair.0, "isEnabled": index != 1, "parameters": parameters]
        }
        return [first] + missing + [last]
    }

    private func decode(_ rows: [Object]) throws -> [TriggerAction] {
        try JSONDecoder().decode([TriggerAction].self, from: JSONSerialization.data(withJSONObject: rows))
    }

    private func assertSame(_ steps: [TriggerAction], _ original: [Object], file: StaticString = #filePath, line: UInt = #line) throws {
        let saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(steps)) as? NSArray
        XCTAssertEqual(saved, original as NSArray, file: file, line: line)
    }

    func testOldStepsStayInOrderButCannotRunOrBeEnabled() throws {
        let rows = try oldSteps()
        var steps = try decode(rows)
        for index in retired.indices {
            XCTAssertNil(ActionType(rawValue: retired[index].0))
            XCTAssertEqual(steps[index + 1].displayName, "No longer in AOM")
            steps[index + 1].isEnabled = true
            XCTAssertFalse(steps[index + 1].isEnabled)
            XCTAssertNil(steps[index + 1].parameters.hudText)
        }
        XCTAssertNil(ActionTree.problem(steps))
        XCTAssertNil(ActionTree.missing(steps))
        var ran: [UUID] = []
        let runner = ActionSequenceRunner(perform: { action, done in ran.append(action.id); done(true) })
        var result: Bool?
        runner.run(steps) { result = $0 }
        XCTAssertEqual(result, true)
        XCTAssertEqual(ran, [steps[0].id, steps[steps.count - 1].id])
        try assertSame(steps, rows)
    }

    func testKeyboardTrackpadAndNestedRecipeRoundTrip() throws {
        var rows = try oldSteps()
        rows[1]["extensionField"] = ["legacy": true]
        let steps = try decode(rows)
        var group = TriggerAction(actionType: .actionGroup)
        group.parameters.children = try decode(oldStepsForCopy(rows))
        var gesture = Trigger(name: "Gesture", input: .trackpadGesture(.fourFingerTap))
        gesture.actions = steps + [group]
        var keyboard = Trigger(name: "Key", input: .keyboardShortcut(KeyboardShortcut(keyCode: 24, modifiers: .option)))
        keyboard.actions = steps
        var preset = Preset(name: "Mixed", isMaster: true)
        preset.triggers = [gesture, keyboard]
        let document = try PresetCodec.encode(preset, envelope: true)
        let loaded = try PresetCodec.decode(document)
        let store = try TrackpadPresetStore(url: nil, inMemory: true)
        try store.save(loaded)
        let restored = try XCTUnwrap(store.load())
        XCTAssertEqual(restored.triggers, preset.triggers)
        try assertSame(Array(restored.triggers[0].actions.dropLast()), rows)
        try assertSame(restored.triggers[1].actions, rows)
        XCTAssertEqual(try PresetCodec.encode(restored, envelope: true), document)
    }

    private func oldStepsForCopy(_ rows: [Object]) -> [Object] {
        rows.map { row in
            var copy = row
            copy["id"] = UUID().uuidString
            return copy
        }
    }

    func testMenuPreservesExtensionsAndDuplicationChangesOnlyIdentity() throws {
        var rows = try oldSteps()
        rows[1]["extensionField"] = ["legacy": true]
        var menu = FloatingMenuDefinition()
        menu.items[0].actions = try decode(rows)
        let saved = try JSONEncoder().encode(menu)
        let opened = try JSONDecoder().decode(FloatingMenuDefinition.self, from: saved)
        try opened.validate()
        try assertSame(opened.items[0].actions, rows)
        let original = opened.items[0].actions[1]
        let copy = ActionTree.duplicate(original)
        XCTAssertNotEqual(copy.id, original.id)
        rows[1]["id"] = copy.id.uuidString
        try assertSame([copy], [rows[1]])
        let replacement = copy.changed(to: .playPause)
        XCTAssertFalse(replacement.isRetired)
        XCTAssertEqual(replacement.actionType, .playPause)
        XCTAssertTrue(replacement.isEnabled)
    }
}
