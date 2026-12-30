import AOMCore
import SwiftUI
import XCTest
@testable import AllOfMacOS

@MainActor
final class TextActionsSamplePreviewTests: XCTestCase {
    func testReadOnlySampleMatchesTheBarWithoutMutatingTheSavedConfiguration() throws {
        var config = TextActionsSettings()
        for id: TextActionID in [.cut, .paste, .formatJSON] { config.setAction(id, isOn: true) }
        let original = config
        for sample in TextActionsPreviewSample.allCases {
            let editable = TextActionsStage.items(settings: config, sample: sample, installed: false)
            let page = TextActionsStage.items(settings: config, sample: sample, installed: false, readOnly: true)
            XCTAssertTrue(editable.contains { $0.id == .cut })
            XCTAssertTrue(editable.contains { $0.id == .paste })
            XCTAssertEqual(page.map(\.id), editable.map(\.id).filter { $0 != .cut && $0 != .paste })
            XCTAssertNil(TextActionsStage.focus(in: page, sample: sample, inspected: nil, editing: .cut))
            if sample == .json {
                let item = try XCTUnwrap(page.first { $0.id == .formatJSON })
                XCTAssertTrue(item.help.contains("copy the result"))
                XCTAssertFalse(TextActionPerformer.hidesBarFirst(item, variant: nil, alternate: false, editability: .readOnly))
                XCTAssertTrue(TextActionPerformer.hidesBarFirst(item, variant: nil, alternate: false, editability: .editable))
            }
        }
        XCTAssertEqual(config, original)
    }

    func testBuiltInSamplesSuggestApplicableEffectsWithoutChangingAnyPreference() throws {
        let saved = TextActionsSettings()
        XCTAssertFalse(saved.isOn)
        for sample in TextActionsPreviewSample.allCases {
            let id = sample.suggestion
            let shown = TextActionsStage.preview(saved, editing: id)
            XCTAssertFalse(shown.isOn)
            XCTAssertTrue(shown.isOn(id))
            XCTAssertEqual(shown.actions.map(\.id), saved.actions.map(\.id))
            XCTAssertEqual(shown.enabledActions.filter { $0 != id }, saved.enabledActions.filter { $0 != id })
            let items = TextActionsStage.items(settings: shown, sample: sample, installed: false)
            let effect = try XCTUnwrap(TextActionsStage.focus(in: items, sample: sample, inspected: nil, editing: nil))
            XCTAssertEqual(effect.id, id)
            XCTAssertFalse(TextActionsStage.result(effect, variant: nil, sample: sample, settings: shown).isEmpty)
        }
        XCTAssertFalse(saved.isOn(.formatJSON))
    }

    func testOffOrInapplicableExampleDoesNotSilentlyDisplayAnotherAction() throws {
        let saved = TextActionsSettings()
        let json = TextActionsStage.items(settings: saved, sample: .json, installed: false)
        XCTAssertFalse(json.isEmpty)
        XCTAssertNil(TextActionsStage.focus(in: json, sample: .json, inspected: nil, editing: nil))
        let text = TextActionsStage.items(settings: saved, sample: .text, installed: false)
        XCTAssertNil(TextActionsStage.focus(in: text, sample: .text, inspected: nil, editing: .openLink))
        let manual = try XCTUnwrap(TextActionsStage.focus(in: text, sample: .text, inspected: .cut, editing: .openLink))
        XCTAssertEqual(manual.id, .cut)
        let demo = TextActionsStage.preview(saved, editing: .formatJSON)
        let options = TextActionsStage.items(settings: demo, sample: .json, installed: false)
        let effect = try XCTUnwrap(TextActionsStage.focus(in: options, sample: .json, inspected: nil, editing: .formatJSON))
        XCTAssertTrue(TextActionsStage.result(effect, variant: nil, sample: .json, settings: demo).contains("\n"))
        XCTAssertFalse(saved.isOn(.formatJSON))
    }

    func testActionCountSaysChosenWhileTheSelectionBarIsOff() {
        XCTAssertEqual(TextActionsPage.actionCount(enabled: 7, total: 12, barOn: true), "7 of 12 on")
        XCTAssertEqual(TextActionsPage.actionCount(enabled: 7, total: 12, barOn: false), "7 of 12 chosen")
    }

    func testExternalActionsAreDescriptionsOnlyAndOmitPrivateSettings() throws {
        var config = TextActionsSettings()
        config.translator = .papago
        config.searchEngine = .custom
        config.customSearchURL = "https://sample.invalid/private-template?q={query}"
        config.customChatGPTPrompt = "private-template"
        config.setAction(.askChatGPT, isOn: true)
        let items = TextActionsStage.items(settings: config, sample: .korean, installed: true)
        for id: TextActionID in [.copy, .paste, .search, .translate, .askChatGPT] {
            let action = try XCTUnwrap(items.first { $0.id == id })
            let description = TextActionsStage.result(action, variant: nil, sample: .korean, settings: config)
            XCTAssertTrue(description.hasPrefix("Would "))
            XCTAssertFalse(description.contains("private-template"))
            if id == .translate { XCTAssertTrue(description.contains("Papago")) }
        }
    }

    func testListReordersOnlyWithOptionArrowsAndLeavesVoiceOverAlone() {
        XCTAssertEqual(TextActionsPage.reorderStep(.upArrow, modifiers: .option), -1)
        XCTAssertEqual(TextActionsPage.reorderStep(.downArrow, modifiers: [.option, .capsLock]), 1)
        XCTAssertNil(TextActionsPage.reorderStep(.downArrow, modifiers: []))
        XCTAssertNil(TextActionsPage.reorderStep(.upArrow, modifiers: [.control, .option]))
        XCTAssertNil(TextActionsPage.reorderStep(.upArrow, modifiers: [.command, .option]))
        XCTAssertNil(TextActionsPage.reorderStep(.downArrow, modifiers: [.shift, .option]))
        XCTAssertNil(TextActionsPage.reorderStep(.return, modifiers: .option))
    }

    func testResumeInTextActionsAndClickHintsPreservesIndependentPauses() throws {
        let service = TriggerSuppression(defaults: TriggerSuppression.defaultsForCurrentProcess(tag: "TextActionsPause"),
                                         schedulesExpiry: false)
        service.pauseApp("local.example.paused")
        service.pauseUntilResumed()
        let displayed = try XCTUnwrap(service.globalPause)
        let recording = try XCTUnwrap(service.snapshotOfGlobalPause(recordingMacro: true))
        XCTAssertFalse(TextActionsPauseNotice.resume(displayed, masterOn: false, in: service))
        XCTAssertFalse(TextActionsPauseNotice.resume(recording, masterOn: true, in: service))
        XCTAssertEqual(service.globalPause, displayed)
        service.endIndefinitePause()
        service.pauseUntilResumed()
        XCTAssertFalse(TextActionsPauseNotice.resume(displayed, masterOn: true, in: service))
        let current = try XCTUnwrap(service.globalPause)
        XCTAssertTrue(TextActionsPauseNotice.resume(current, masterOn: true, in: service))
        XCTAssertNil(service.globalPause)
        XCTAssertTrue(service.isPaused(forApp: "local.example.paused"))
    }
}
