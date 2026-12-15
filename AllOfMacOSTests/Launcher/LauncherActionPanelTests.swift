import AOMCore
import AppKit
import XCTest
@testable import AllOfMacOS

@MainActor
final class LauncherActionPanelTests: XCTestCase {
    private typealias Palette = QuickCommandPalette
    private typealias Action = Palette.PaletteAction
    private typealias Plan = LauncherActionPanel

    private func action(_ title: String, destructive: Bool = false, group: Plan.Group? = nil,
                        editor: Plan.Editor? = nil) -> Action {
        Action(title: title, isDestructive: destructive, panelGroup: group, inlineEditor: editor) {
            XCTFail("Planning an action must not run it.")
        }
    }

    func testGroupsWithoutFilterAndFlatSearchKeepsOriginalIndexes() {
        let actions = [action("Open"), action("Reveal in Finder"), action("Copy Path"),
                       action("Force Quit", destructive: true), action("Send To…", group: .share),
                       action("Set Hotkey…", group: .configure, editor: .hotkey),
                       action("Set Alias…", group: .configure, editor: .alias)]
        let grouped = Plan.rows(actions, query: "  ")
        XCTAssertEqual(grouped.map(\.index), Array(actions.indices))
        XCTAssertEqual(grouped.compactMap(\.heading), [.primary, .related, .manage, .share, .configure])
        let filtered = Plan.rows(actions, query: "set")
        XCTAssertEqual(filtered.map(\.index), [5, 6])
        XCTAssertTrue(filtered.allSatisfy { $0.heading == nil })
        XCTAssertEqual(Plan.selectedIndex(6, rows: filtered), 6)
        XCTAssertEqual(Plan.selectedIndex(0, rows: filtered), 5)
        XCTAssertEqual(Plan.move(5, by: 1, rows: filtered), 6)
        XCTAssertEqual(Plan.move(6, by: 1, rows: filtered), 6)
        XCTAssertNil(Plan.selectedIndex(0, rows: Plan.rows(actions, query: "impossibly absent")))
        XCTAssertEqual(Plan.rows(actions, query: "cpy pth").first?.index, 2)
    }

    func testDisplayHintsMatchRealShortcutsAndChangeOfEditorInvalidatesTheAction() {
        var item = Palette.PaletteItem(id: "test.item", title: "Test", subtitle: "", icon: "app", section: .applications,
                                       primary: action("Open"), secondaries: [action("Show"), action("Quit", destructive: true)])
        item.sendText = "some payload"
        let share = action("Send To…", group: .share)
        XCTAssertEqual(Plan.keys(index: 0, selected: 1, item: item, action: item.primary), [])
        XCTAssertEqual(Plan.keys(index: 1, selected: 1, item: item, action: item.secondaries[0]), ["↩", "⌘↩"])
        XCTAssertEqual(Plan.keys(index: 2, selected: 1, item: item, action: item.secondaries[1]), [])
        XCTAssertEqual(Plan.keys(index: 3, selected: 1, item: item, action: share), ["⌥↩"])
        let before = item.actions + [action("Configure", editor: .hotkey)]
        let after = item.actions + [action("Configure", editor: .alias)]
        XCTAssertFalse(Palette.ActionTarget(item: item, actions: before).matches(item, actions: after))
    }

    func testRecorderSeparatesProposalSaveCancelAndRejectsReservedLauncherChords() {
        let chord = KeyboardShortcut(keyCode: 40, modifiers: [.command, .option])
        XCTAssertEqual(Plan.recorderKey(code: 40, modifiers: [.command, .option], repeated: false), .capture(chord))
        XCTAssertEqual(Plan.recorderKey(code: 36, modifiers: [], repeated: false), .save)
        XCTAssertEqual(Plan.recorderKey(code: 76, modifiers: [], repeated: false), .save)
        XCTAssertEqual(Plan.recorderKey(code: 36, modifiers: [], repeated: true), .ignore)
        XCTAssertEqual(Plan.recorderKey(code: 53, modifiers: [], repeated: false), .cancel)
        XCTAssertEqual(Plan.recorderKey(code: 48, modifiers: [], repeated: false), .ignore)
        XCTAssertEqual(Plan.recorderKey(code: 55, modifiers: [.command], repeated: false), .ignore)
        XCTAssertTrue(Plan.ownsRecorderShortcut(KeyboardShortcut(keyCode: 40, modifiers: [.command])))
        XCTAssertTrue(Plan.ownsRecorderShortcut(KeyboardShortcut(keyCode: 76, modifiers: [.option])))
        XCTAssertFalse(Plan.ownsRecorderShortcut(chord))
    }

    func testAliasesPersistRejectConflictsAndNeverPullItemsFromOtherScopes() throws {
        let suite = "LauncherActionPanelTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LauncherAliasStore(defaults: defaults)
        try store.set("  Café  ", for: "app.notes")
        XCTAssertEqual(LauncherAliasStore(defaults: defaults).aliases, ["app.notes": "café"])
        XCTAssertThrowsError(try store.set("CAFE\u{0301}", for: "app.other")) {
            XCTAssertEqual($0 as? LauncherAliasStore.Problem, .duplicate)
        }
        XCTAssertThrowsError(try store.set(" window ", for: "app.other", reserved: ["window"])) {
            XCTAssertEqual($0 as? LauncherAliasStore.Problem, .reserved)
        }
        XCTAssertThrowsError(try store.set("a b", for: "app.notes")) {
            XCTAssertEqual($0 as? LauncherAliasStore.Problem, .invalid)
        }
        XCTAssertEqual(store.aliases["app.notes"], "café")
        var aliased = Palette.PaletteItem(id: "app.notes", title: "Notes", subtitle: "", icon: "app",
                                          section: .applications, primary: action("Open"))
        aliased.userAlias = "café"
        let other = Palette.PaletteItem(id: "other", title: "Café other", subtitle: "", icon: "doc",
                                        section: .commands, primary: action("Open"))
        var knowledge = PaletteKnowledge()
        knowledge.record(itemID: other.id, query: "café")
        XCTAssertEqual(Palette.PaletteSearch.results(for: [other, aliased], query: "café", knowledge: knowledge).first?.id, aliased.id)
        XCTAssertEqual(Palette.PaletteSearch.results(for: [other], query: "café", knowledge: knowledge).first?.id, other.id)
        XCTAssertFalse(Palette.PaletteSearch.results(for: [aliased], query: "caf").contains { $0.id == aliased.id })
        store.remove("app.notes")
        XCTAssertTrue(LauncherAliasStore(defaults: defaults).aliases.isEmpty)
    }
}
