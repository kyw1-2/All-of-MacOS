import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class FlowEditorTests: XCTestCase {
    func testDuplicateInputReviewRecognizesLegacyButtonsButExcludesOverrides() {
        let base = Trigger(name: "Back", input: .mouseButton(.button4))
        let same = Trigger(name: "Other", input: .mouse(MouseTriggerSpec(button: 3, kind: .click)))
        var app = Trigger(name: "App", input: base.input, appBundleID: "com.apple.finder")
        var exact = Trigger(name: "No modifiers", input: base.input)
        exact.requiredModifiers = 0
        var off = Trigger(name: "Disabled", input: base.input)
        off.isEnabled = false
        let index = AutomationInputIndex([base, same, app, exact, off])
        XCTAssertEqual(index.others(base).map(\.id), [same.id])
        XCTAssertFalse(index.shared(app))
        XCTAssertFalse(index.shared(exact))
        XCTAssertFalse(index.shared(off))
        app.activationGroupID = UUID()
        app.appBundleID = nil
        XCTAssertFalse(AutomationInputIndex([base, app]).shared(app))
    }

    func testCheckSeparatesPressReleaseAndDoublePress() {
        let shortcut = KeyboardShortcut(keyCode: 3, modifiers: [.command, .option])
        let down = Trigger(name: "Down", input: .keyboardShortcut(shortcut))
        var up = Trigger(name: "Up", input: down.input)
        up.keyboardPhase = .keyUp
        var twice = Trigger(name: "Twice", input: down.input)
        twice.pressCount = 2
        let index = AutomationInputIndex([down, up, twice])
        XCTAssertFalse(index.shared(down))
        XCTAssertFalse(index.shared(up))
    }

    func testInspectorBorrowsWidthOnlyIfTheEditorAndListStillFit() {
        let reserved = ModernGesturesWorkspace.reservedWidth(for: 1086, minimumList: 288, inspecting: true)
        let room = AOMWorkbenchPolicy.inspectorRoom(available: 1086, list: 1086 - reserved,
                                                    detailMinimum: AOMSize.editorMinimum)
        XCTAssertGreaterThanOrEqual(room, AOMSize.inspectorWidth.lowerBound + AOMWorkbenchPolicy.hysteresis)
        XCTAssertGreaterThanOrEqual(1086 - reserved, 288)
        XCTAssertEqual(ModernGesturesWorkspace.reservedWidth(for: 746, minimumList: 288, inspecting: true),
                       AOMSize.editorMinimum + AOMWorkbenchPolicy.dividerAllowance)
    }

    func testFolderPreviewExposesEveryFileWithoutAnUnboundedList() {
        let pages = (0...3).flatMap { FolderRulesPreviewPage.range(page: $0, count: 25) }
        XCTAssertEqual(pages, Array(0..<25))
        XCTAssertEqual(FolderRulesPreviewPage.range(page: 3, count: 9), 8..<9)
        XCTAssertTrue(FolderRulesPreviewPage.range(page: 0, count: 0).isEmpty)
    }

    func testSkippedItemsShowTheReasonWithoutClaimingTheActionWillRun() {
        let file = FolderRuleFileInfo(url: URL(fileURLWithPath: "/Sample Files/Invoice.pdf"))
        var item = FolderRulePreviewItem(id: "test", info: file, state: .willRun,
                                         steps: ["Move to Invoices"], conditionResults: [true])
        XCTAssertEqual(FolderRulesPreviewRow.visibleSteps(item), item.steps)
        for state: FolderRulePreviewItem.State in [.handled, .earlierRule("PDFs"), .waiting,
                                                  .cloudOnly(.skip), .needsReview("Unreadable")] {
            item.state = state
            XCTAssertTrue(FolderRulesPreviewRow.visibleSteps(item).isEmpty)
            XCTAssertNotNil(FolderRulesPreviewRow.stateText(state))
        }
    }

    func testPreviewUsesSamplesAndChecksThatTheRewriteStillApplies() throws {
        var settings = TextActionsSettings()
        settings.setAction(.changeCase, isOn: true)
        settings.setAction(.formatJSON, isOn: true)
        let text = TextActionsStage.items(settings: settings, sample: .text, installed: false)
        XCTAssertTrue(text.contains { $0.id == .lookUp })
        XCTAssertFalse(text.contains { $0.id == .formatJSON })
        let casing = try XCTUnwrap(text.first { $0.id == .changeCase })
        XCTAssertEqual(TextActionsStage.result(casing, variant: .changeCase(.lower), sample: .text),
                       TextActionsPreviewSample.text.text.lowercased())
        let json = TextActionsStage.items(settings: settings, sample: .json, installed: false)
        let formatter = try XCTUnwrap(json.first { $0.id == .formatJSON })
        let formatted = TextActionsStage.result(formatter, variant: .changeCase(.upper), sample: .json)
        XCTAssertTrue(formatted.contains("\n"))
        XCTAssertTrue(formatted.contains("Seoul"))
    }
}
