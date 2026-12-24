import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1 (line reading, part 10): the actions of an automation, what a run
/// holds down, and the input source an app is held to.
@MainActor
final class AOM931Read10Tests: XCTestCase {
    // MARK: A step is added first and filled in after

    func testEveryActionCanBeAddedAsItComes() {
        for type in ActionType.allCases {
            let step = TriggerAction(actionType: type, parameters: type.defaultParameters)
            XCTAssertNil(ActionTree.problem([step]), type.rawValue)
        }
    }

    func testAnUnfinishedStepStopsTheRunAndNotTheSaving() throws {
        for type in [ActionType.matchScreenImage, .pressAccessibilityElement, .setAccessibilityValue] {
            let step = TriggerAction(actionType: type, parameters: type.defaultParameters)
            XCTAssertNotNil(ActionTree.missing([step]), type.rawValue)
            var group = TriggerAction(actionType: .actionGroup)
            group.parameters.children = [TriggerAction(actionType: .playPause), step]
            XCTAssertNotNil(ActionTree.missing([group]), type.rawValue)
            group.isEnabled = false
            XCTAssertNil(ActionTree.missing([group]), "a step that is off stops nothing")

            var preset = Preset(name: "Kept")
            var draft = Trigger(name: "Draft", input: .namedTrigger("draft"))
            draft.actions = [step]
            preset.addTrigger(draft)
            let read = try PresetCodec.decode(PresetCodec.encode(preset))
            XCTAssertEqual(read.triggers.first?.actions.first?.actionType, type)
        }
        var named = TriggerAction(actionType: .pressAccessibilityElement)
        named.parameters.uiElementTitle = "OK"
        XCTAssertNil(ActionTree.missing([named]))
        var image = TriggerAction(actionType: .matchScreenImage)
        image.parameters.imageTemplatePath = "button.png"
        XCTAssertNotNil(ActionTree.problem([image]), "a path that leads nowhere is still refused")
    }
}
