import AOMCore
import SwiftUI
import XCTest
@testable import AllOfMacOS

@MainActor
final class LauncherFavoritesTests: XCTestCase {
    private typealias Palette = QuickCommandPalette
    private typealias Store = LauncherFavorites
    private let app = "app./Applications/Notes.app"
    private let command = "quickentry"
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func defaults() -> UserDefaults {
        let suite = "LauncherFavoritesTests." + UUID().uuidString
        addTeardownBlock { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        return UserDefaults(suiteName: suite)!
    }

    private func row(_ id: String, _ section: Palette.Section = .commands,
                     run: @escaping () -> Void = { XCTFail("Editing Favorites must never invoke the result") }) -> Palette.PaletteItem {
        Palette.PaletteItem(id: id, title: id, subtitle: "", icon: "star", section: section,
                            primary: Palette.PaletteAction(title: "Open", run: run))
    }

    func testExplicitAddRemovePersistsOnlyValidatedIDsAndRejectsStaleOperations() {
        let prefs = defaults(), switches = AOMModuleSwitches(defaults: prefs)
        prefs.set(["ai.screen.ask", app, app, "app.relative.app", "app./../Other.app", "clipboard.1"], forKey: Store.key)
        let store = Store(defaults: prefs)
        XCTAssertEqual(store.ids, [app])
        let rows = [row(command), row(app, .applications)]
        XCTAssertFalse(store.apply(.add, id: command, in: [], switches: switches))
        XCTAssertTrue(store.apply(.add, id: command, in: rows, switches: switches))
        XCTAssertFalse(store.apply(.add, id: command, in: rows, switches: switches))
        XCTAssertEqual(prefs.stringArray(forKey: Store.key), [app, command])
        let reloaded = Store(defaults: prefs)
        XCTAssertTrue(reloaded.apply(.remove, id: app, in: rows, switches: switches))
        XCTAssertFalse(reloaded.apply(.remove, id: app, in: rows, switches: switches))
        XCTAssertEqual(Store(defaults: prefs).ids, [command])
    }

    func testEmptyRootResolvesLiveRowsInSavedOrderWithoutLearningOrDuplicating() {
        let prefs = defaults(), switches = AOMModuleSwitches(defaults: prefs)
        prefs.set([app, "app./Applications/Missing.app", command], forKey: Store.key)
        let store = Store(defaults: prefs)
        var knowledge = PaletteKnowledge()
        for id in [command, "scratchpad"] {
            for _ in 0..<2 { knowledge.record(itemID: id, query: "q", now: now) }
        }
        var invoked = 0
        let live = [row(command), row("scratchpad"), row(app, .applications) { invoked += 1 }, row("recent.1", .recent)]
        let rows = store.results(for: live, query: "  ", scope: .all, knowledge: knowledge, switches: switches, now: now)
        XCTAssertEqual(rows.map(\.id), [app, command, "scratchpad", "recent.1"])
        XCTAssertEqual(rows.filter { $0.group == Store.heading }.map(\.id), [app, command])
        XCTAssertEqual(rows.filter(\.isSuggestion).map(\.id), ["scratchpad"])
        XCTAssertEqual(rows.first?.section, .applications)
        XCTAssertEqual(invoked, 0)
        rows.first?.primary.run()
        XCTAssertEqual(invoked, 1)
    }

    func testNeverUsedAppComesFromLiveSnapshotWithoutTakingASuggestionSlot() {
        let prefs = defaults()
        prefs.set([app, "app./Applications/Missing.app", command], forKey: Store.key)
        let store = Store(defaults: prefs)
        let other = (1...5).map { "app./Applications/Example\($0).app" }
        var knowledge = PaletteKnowledge()
        for id in other {
            for _ in 0..<2 { knowledge.record(itemID: id, query: "", now: now) }
        }
        let resolved = store.applicationIDs(among: other + [app], knowledge: knowledge, now: now)
        XCTAssertEqual(resolved.count, 6)
        XCTAssertEqual(Set(resolved), Set(other + [app]))
        XCTAssertTrue(store.applicationIDs(among: [], knowledge: knowledge).isEmpty)
    }

    func testNarrowScopesAndTypedSearchStayUnchanged() {
        let prefs = defaults(), switches = AOMModuleSwitches(defaults: prefs)
        prefs.set([command, app], forKey: Store.key)
        let store = Store(defaults: prefs)
        let live = [row("scratchpad"), row(command), row(app, .applications)]
        for scope in Palette.SearchScope.allCases {
            for query in ["", "app", "entry", "없는결과"] where scope != .all || !query.isEmpty {
                let ordinary = Palette.PaletteSearch.results(for: live, query: query)
                let actual = store.results(for: live, query: query, scope: scope, knowledge: .init(), switches: switches)
                XCTAssertEqual(actual.map(\.id), ordinary.map(\.id))
                XCTAssertFalse(actual.contains { $0.group == Store.heading })
            }
        }
    }

    func testRejectsPayloadRowsDestructiveActionsAndOffModulesEvenOnStaleEdit() {
        let prefs = defaults()
        let file = "files.tool.comparePDFs"
        prefs.set([file], forKey: Store.key)
        prefs.set(["files"], forKey: AOMModuleSwitches.key)
        let switches = AOMModuleSwitches(defaults: prefs), store = Store(defaults: prefs)
        var payload = row(command), pinned = row(command), dimmed = row(command)
        payload.sendText = "example"
        pinned.placement = .pinned
        dimmed.isDimmed = true
        let destructive = Palette.PaletteItem(id: command, title: "Delete", subtitle: "", icon: "trash", section: .commands,
                                             primary: .init(title: "Delete", isDestructive: true) {})
        for invalid in [payload, pinned, dimmed, destructive, row(file), row(app), row(command, .applications),
                        row("ai.screen.ask"), row("clipboard.stack.next"), row("files.latest"), row("trigger.1", .automations),
                        row(command, .clipboard), row(command, .recent), row("system.screen.killProcess")] {
            XCTAssertTrue(store.edits(for: invalid, in: [invalid], switches: switches).isEmpty, invalid.id)
            XCTAssertFalse(store.apply(.add, id: invalid.id, in: [invalid], switches: switches))
        }
        let gated = AOMModuleSwitches.gated([(file, row(file))], isSearching: false, switches: switches,
                                            turnOnRow: { _ in self.row("turnOn") })
        XCTAssertTrue(store.results(for: gated, query: "", scope: .all, knowledge: .init(), switches: switches).isEmpty)
        XCTAssertEqual(store.ids, [file])
    }

    func testMoveSkipsUnavailableEntriesAndRejectsStaleNeighbor() {
        let prefs = defaults(), switches = AOMModuleSwitches(defaults: prefs)
        let missing = "app./Applications/Unavailable.app"
        prefs.set([app, missing, command, "scratchpad"], forKey: Store.key)
        let store = Store(defaults: prefs)
        let live = [row(command), row(app, .applications), row("scratchpad")]
        let rows = store.results(for: live, query: "", scope: .all, knowledge: .init(), switches: switches)
        XCTAssertEqual(store.edits(for: rows[1], in: rows, switches: switches), [.remove, .up(app), .down("scratchpad")])
        XCTAssertFalse(store.apply(.up(app), id: command, in: Array(rows.dropFirst()), switches: switches))
        XCTAssertTrue(store.apply(.up(app), id: command, in: rows, switches: switches))
        XCTAssertEqual(Store(defaults: prefs).ids, [command, missing, app, "scratchpad"])
        let updated = store.results(for: live, query: "", scope: .all, knowledge: .init(), switches: switches)
        XCTAssertTrue(store.apply(.down(app), id: command, in: updated, switches: switches))
        XCTAssertEqual(store.ids, [app, missing, command, "scratchpad"])
    }

    func testSettingsMayReorderAndRemoveMissingOrOffItemsWithoutExecution() throws {
        let prefs = defaults()
        let off = "files.tool.comparePDFs", missing = "app./Applications/Missing.app"
        let second = "app./Other/Missing.app"
        prefs.set([off, missing, second, "app./../bad.app", "clipboard.1"], forKey: Store.key)
        prefs.set(["files"], forKey: AOMModuleSwitches.key)
        let store = Store(defaults: prefs), switches = AOMModuleSwitches(defaults: prefs)
        var invocations = 0
        let disabledCommand = row(off) { invocations += 1 }
        XCTAssertFalse(Store.allows(disabledCommand, switches: switches))
        let saved = store.saved
        XCTAssertEqual(saved.map(\.title), ["Compare PDFs", "Missing", "Missing"])
        XCTAssertEqual(saved.map(\.folder), [nil, "/Applications", "/Other"])
        XCTAssertNotEqual(saved[1].name, saved[2].name)
        XCTAssertEqual(saved[0].reason(listedApps: [], switches: switches), "Files is off")
        XCTAssertEqual(saved[1].reason(listedApps: nil, switches: switches), "Checking apps…")
        XCTAssertEqual(saved[1].reason(listedApps: [second], switches: switches), "Not in launcher list")
        XCTAssertNil(saved[2].reason(listedApps: [second], switches: switches))
        XCTAssertFalse(store.manage(saved[0], .move(to: 0)))
        XCTAssertFalse(store.manage(saved[2], .move(to: 3)))
        XCTAssertTrue(store.manage(saved[1], .move(to: 0)))
        XCTAssertEqual(store.ids, [missing, off, second])
        XCTAssertFalse(store.manage(saved[1], .remove), "old row invalid after the move")
        XCTAssertTrue(store.manage(store.saved[0], .remove))
        XCTAssertTrue(store.manage(store.saved[0], .remove))
        XCTAssertFalse(store.contains(missing))
        XCTAssertTrue(store.contains(second))
        XCTAssertEqual(Store(defaults: prefs).ids, [second])
        XCTAssertFalse(Store.allows(disabledCommand, switches: switches))
        XCTAssertEqual(invocations, 0)
    }

#if DEBUG || AOM_INTERNAL_PREVIEWS
    func testManagerFixtureHasNoPersistenceAndCannotReplaceOtherFavorites() {
        let prefs = defaults()
        prefs.set([command], forKey: Store.key)
        let before = UserDefaults.standard.stringArray(forKey: Store.key)
        let preview = Store(previewIDs: [LauncherFavoritesPreview.unavailable, app, "clipboard.17"])
        XCTAssertEqual(preview.ids, [LauncherFavoritesPreview.unavailable, app])
        XCTAssertTrue(preview.manage(preview.saved[0], .remove))
        XCTAssertEqual(Store(defaults: prefs).ids, [command])
        XCTAssertEqual(UserDefaults.standard.stringArray(forKey: Store.key), before)
    }
#endif

    func testOneClickFavoriteIsBoundToExactDisplayedSourceAndLiveState() throws {
        let prefs = defaults(), switches = AOMModuleSwitches(defaults: prefs)
        let store = Store(defaults: prefs), item = row(app, .applications)
        var key = PaletteResultsCache.Key(query: "Notes", refresh: 1, generation: 1)
        let choice = try XCTUnwrap(Palette.FavoriteChoice(item, source: key, store: store, switches: switches))
        XCTAssertEqual(choice.edit, .add)
        XCTAssertTrue(choice.matches(item, source: key, store: store, switches: switches))
        XCTAssertFalse(choice.matches(row(command), source: key, store: store, switches: switches))
        key.scope = .apps
        XCTAssertFalse(choice.matches(item, source: key, store: store, switches: switches))
        key.scope = .all
        key.route = .uninstallApps
        XCTAssertNil(Palette.FavoriteChoice(item, source: key, store: store, switches: switches))
        key.route = nil
        let differentQuery = PaletteResultsCache.Key(query: "Not", refresh: 1, generation: 1)
        XCTAssertFalse(choice.matches(item, source: differentQuery, store: store, switches: switches))
        var disabled = item
        disabled.isDimmed = true
        XCTAssertFalse(choice.matches(disabled, source: key, store: store, switches: switches))
        XCTAssertTrue(store.apply(choice.edit, id: choice.id, in: [item], switches: switches))
        XCTAssertNil(Palette.FavoriteChoice(item, source: key, store: store, switches: switches))
        key.favoritesRevision = store.revision
        let updated = try XCTUnwrap(Palette.FavoriteChoice(item, source: key, store: store, switches: switches))
        XCTAssertEqual(updated.edit, .remove)
        XCTAssertFalse(choice.matches(item, source: key, store: store, switches: switches))
        XCTAssertTrue(store.manage(store.saved[0], .remove))
        key.favoritesRevision = store.revision
        XCTAssertFalse(choice.matches(item, source: key, store: store, switches: switches), "ABA after settings edit")
    }

    func testFavoriteIndicatorDoesNotDuplicateTheButtonOrCrowdStatusOrKeys() {
        var item = row(app, .applications)
        XCTAssertTrue(Palette.showsFavoriteMark(item, selected: false, quickRun: nil))
        XCTAssertFalse(Palette.showsFavoriteMark(item, selected: true, quickRun: nil))
        XCTAssertFalse(Palette.showsFavoriteMark(item, selected: false, quickRun: 1))
        item.accessory = "Running"
        XCTAssertFalse(Palette.showsFavoriteMark(item, selected: false, quickRun: nil))
        item.accessory = nil
        item.shortcut = "⌘⇧X"
        XCTAssertFalse(Palette.showsFavoriteMark(item, selected: false, quickRun: nil))
        item.shortcut = nil
        item.group = Store.heading
        XCTAssertFalse(Palette.showsFavoriteMark(item, selected: false, quickRun: nil))
    }

    func testFavoriteManagementHasSeparateSearchResultWithoutChangingLauncherShortcut() {
        let index = SettingsSearch.Index(SettingsCatalog.items(sheet: .constant(nil)))
        for phrase in ["Launcher favorites", "런처 즐겨찾기", "런치바 고정", "런처 즐겨찾기 해제"] {
            let hits = index.sections(query: phrase, category: .general).flatMap(\.items)
            XCTAssertEqual(hits.first?.id, "launcherFavorites", phrase)
            XCTAssertEqual(hits.first?.group, "Launcher")
        }
        XCTAssertEqual(index.sections(query: "런처", category: .general).flatMap(\.items).first?.id,
                       "launcherShortcut")
    }

    func testFavoriteActionsFilterByIntentWithoutChangingIndexOrTarget() {
        let item = row(command)
        func action(_ edit: Store.Edit, revision: UInt = 0) -> Palette.PaletteAction {
            .init(title: edit.label.title, effect: .editFavorite(edit, revision: revision), panelGroup: .favorites) {
                XCTFail("Searching must not edit or run a command")
            }
        }
        let actions = [item.primary, action(.remove), action(.up(app)), action(.down("scratchpad")),
                       Palette.PaletteAction(title: "Set Hotkey…", inlineEditor: .hotkey) {},
                       Palette.PaletteAction(title: "Set Alias…", inlineEditor: .alias) {}]
        for (term, expected) in [("즐겨찾기", [1, 2, 3]), ("고정 해제", [1]), ("위로", [2]), ("아래로", [3]),
                                 ("단축키", [4]), ("별칭", [5]), ("unpin", [1]), ("shortcut", [4])] {
            XCTAssertEqual(LauncherActionPanel.rows(actions, query: term).map(\.index), expected, term)
        }
        XCTAssertEqual(LauncherActionPanel.rows([item.primary, action(.add)], query: "고정").map(\.index), [1])
        let target = Palette.ActionTarget(item: item, actions: actions)
        var changed = actions
        changed[2] = action(.up("quickentry"))
        XCTAssertFalse(target.matches(item, actions: changed))
        changed[2] = action(.up(app), revision: 1)
        XCTAssertFalse(target.matches(item, actions: changed))
    }
}
