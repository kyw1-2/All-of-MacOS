import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class LauncherWorkspaceClarityTests: XCTestCase {
    private typealias Item = QuickCommandPalette.PaletteItem
    private typealias Action = QuickCommandPalette.PaletteAction

    func testCatalogCaptionsStaySearchableInKorean() throws {
        let screen = try XCTUnwrap(QuickCommandPalette.screenCommands.first { $0.route == .windowLayouts })
        var item = Item(id: screen.id, title: screen.route.title, subtitle: screen.subtitle,
                        icon: screen.route.symbol, section: .commands,
                        primary: Action(title: "Open", effect: .push(screen.route)) {})
        item.usesCatalogCaption = true
        item.aliases = screen.aliases
        let summary = QuickCommandPalette.rootSummary(item, kind: "Commands", query: "window")
        XCTAssertEqual(summary.body, "Halves, quarters, thirds and pins for the front window")
        XCTAssertEqual(summary.body, item.visibleSubtitle(for: "window"))
        XCTAssertEqual(item.visibleSubtitle(for: "창"), screen.subtitle)
        XCTAssertEqual(item.visibleSubtitle(for: "ㅊㅂㅊ"), screen.subtitle)
        XCTAssertEqual(QuickCommandPalette.PaletteSearch.rank(of: item, matching: "창 배치"), 0)
        XCTAssertEqual(QuickCommandPalette.PaletteSearch.rank(of: item, matching: "배치"), 2)
        XCTAssertNil(QuickCommandPalette.rootWindowTarget(item), "Opening a tool is not applying a layout")
        XCTAssertEqual(summary.fields.map(\.0), ["Kind"], "Open is already in the footer")
    }

    func testSearchAcceptsWordsFromDifferentFieldsAndPreservesExactAliasPriority() {
        var item = Item(id: "layout", title: "Window Layout", subtitle: "Move to display",
                        icon: "rectangle", section: .commands, primary: Action(title: "Open") {})
        item.aliases = ["window arrangement", "arrange screen", "arrange"]
        item.keywords = "모니터 정렬"
        typealias Search = QuickCommandPalette.PaletteSearch
        XCTAssertEqual(Search.rank(of: item, matching: "arrange"), 0)
        XCTAssertEqual(Search.rank(of: item, matching: "WINDOW  display 정렬"), 2)
        XCTAssertNil(Search.rank(of: item, matching: "window display 영상"))
        XCTAssertEqual(Search.filtered([item], query: "move 모니터").map(\.id), ["layout"])
    }

    func testOnlyTheCatalogAliasIsPresentationMetadata() {
        let text = "Work · Tomorrow · 서울 회의"
        let event = Item(id: "event.1", title: "Planning", subtitle: text, icon: "calendar",
                         section: .events, primary: Action(title: "Open") {})
        XCTAssertEqual(event.visibleSubtitle(for: "planning"), text)
        var command = Item(id: "test", title: "Test", subtitle: "First · important status · PDF 비교",
                           icon: "doc", section: .commands, primary: Action(title: "Run") {})
        command.usesCatalogCaption = true
        XCTAssertEqual(command.visibleSubtitle(for: "pdf"), "First · important status")
        XCTAssertEqual(command.visibleSubtitle(for: "비교"), command.subtitle)
    }

    func testSummaryOnlyAdvertisesAvailableKeys() {
        var item = Item(id: "app.test", title: "Example", subtitle: "/Applications", icon: "app",
                        section: .applications, shortcut: "⌥⌘E", primary: Action(title: "Open") {},
                        secondaries: [Action(title: "Show in Finder") {}, Action(title: "Hide") {}])
        let summary = QuickCommandPalette.rootSummary(item, kind: "Applications", query: "example")
        XCTAssertEqual(summary.fields.map(\.0), ["Kind", "⌘ Return", "Shortcut"])
        XCTAssertEqual(summary.fields.map(\.1), ["Applications", "Show in Finder", "⌥⌘E"])
        item.isDimmed = true
        let unavailable = QuickCommandPalette.rootSummary(item, kind: "Applications", query: "example")
        XCTAssertEqual(unavailable.fields.map(\.0), ["Kind"])
    }

    func testConcreteWindowCommandsPreviewTheSameAreaAsTheirTool() {
        func target(_ id: String) -> CGRect? {
            let row = Item(id: "window." + id, title: id, subtitle: "", icon: "rectangle",
                           section: .commands, primary: Action(title: "Run") {})
            return QuickCommandPalette.rootWindowTarget(row)
        }
        XCTAssertEqual(target("left"), CGRect(x: 0, y: 0, width: 0.5, height: 1))
        XCTAssertEqual(target("bottomRight"), CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5))
        for layout in QuickCommandPalette.windowLayouts {
            XCTAssertNotNil(target(layout.id), layout.title)
            XCTAssertEqual(target(layout.id), AOMLauncherWindowDetail.target(for: layout.id))
        }
        XCTAssertNil(target("pinFront"))
        XCTAssertNil(target("switcher"))
    }

    func testListPolicyInspectsBothBranchesWithoutEvaluatingAnySteps() {
        // Inert kind markers only: no text, executor, focus, or system input.
        func marker(_ type: ActionType) -> TriggerAction {
            var result = TriggerAction(actionType: type)
            result.isEnabled = false
            return result
        }
        let flag = marker(.showHUD)
        let unrelated = marker(.wait)
        XCTAssertFalse(ActionTree.contains(.showHUD, in: []))
        XCTAssertTrue(ActionTree.contains(.showHUD, in: [unrelated, flag]))

        var group = marker(.actionGroup)
        group.parameters.children = [unrelated, flag]
        var split = marker(.ifElse)
        split.parameters.children = [group]
        XCTAssertTrue(ActionTree.contains(.showHUD, in: [split]))
        split.parameters.children = [unrelated]
        split.parameters.elseChildren = [group]
        XCTAssertTrue(ActionTree.contains(.showHUD, in: [split]))
        split.parameters.elseChildren = [unrelated]
        XCTAssertFalse(ActionTree.contains(.showHUD, in: [split]))
    }

    func testEditorOnlyPinsDoNotLookLikeRunnableShortcuts() {
        let keys = KeyboardShortcut(keyCode: 40, modifiers: .command)
        var trigger = Trigger(name: "Arrange", input: .keyboardShortcut(keys))
        func assertEditorOnly(_ pin: WorkspacePinnedCommand) {
            XCTAssertFalse(pin.canRun)
            XCTAssertNil(pin.shortcut)
            XCTAssertEqual(pin.label, "Open “Arrange” in Automation")
        }
        assertEditorOnly(WorkspacePinnedCommand(trigger))
        trigger.actions = [TriggerAction(actionType: .snapWindowLeft)]
        let runnable = WorkspacePinnedCommand(trigger)
        XCTAssertTrue(runnable.canRun)
        XCTAssertEqual(runnable.shortcut, keys.displayString)
        XCTAssertEqual(runnable.label, "Run “Arrange”")
        trigger.isEnabled = false
        assertEditorOnly(WorkspacePinnedCommand(trigger))
        trigger.isEnabled = true
        trigger.actions.append(TriggerAction(actionType: .typeText))
        assertEditorOnly(WorkspacePinnedCommand(trigger))
    }
}
