import AOMCore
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
}
