import SwiftUI
import XCTest
@testable import AllOfMacOS

@MainActor
final class SettingsWindowSearchTests: XCTestCase {
    private typealias Window = SettingsSearch.WindowIndex
    private typealias Navigation = SettingsSearchNavigation

    private func row(_ id: String, _ category: SettingsCategory, _ title: String,
                     group: String? = nil, aliases: [String] = []) -> SettingItem {
        SettingItem(id: id, category: category, title: title, subtitle: "", keywords: aliases,
                    content: AnyView(EmptyView()), group: group)
    }

    func testFilteringKeepsRankMergesOnlyAdjacentPathsAndRestoresTheOriginalList() {
        let window = Window([
            row("A", .general, "Launcher theme", group: "Appearance"),
            row("B", .shortcuts, "Launcher key", group: "Keys"),
            row("C", .general, "Launcher size", group: "Appearance"),
            row("D", .general, "Launcher menu", group: "Menu"),
            row("E", .general, "Launcher display", group: "Appearance")
        ])
        let all = window.results(query: "launcher", category: .about, scope: nil)
        XCTAssertTrue(all.offersFilter)
        XCTAssertEqual(all.counts, [.general: 4, .shortcuts: 1])
        let scoped = window.results(query: "launcher", category: .about, scope: .general)
        XCTAssertEqual(scoped.total, 5)
        XCTAssertEqual(scoped.count, 4)
        XCTAssertEqual(scoped.sections.map { $0.items.map(\.id) }, [["A", "C"], ["D"], ["E"]])
        let restored = window.results(query: "launcher", category: .general, scope: nil)
        XCTAssertEqual(restored.sections.flatMap(\.items).map(\.id), ["A", "B", "C", "D", "E"])
        XCTAssertEqual(window.rankingPasses, 1)
    }

    func testKoreanScopeNeverRevealsAnotherPanesShortcutAndAnEmptyScopeHasNoReturnTarget() {
        let window = Window(SettingsCatalog.items(sheet: .constant(nil)))
        let all = window.results(query: "런처", category: .menuBar, scope: nil)
        XCTAssertEqual(all.sections.first?.items.first?.id, "launcherShortcut")
        let scoped = window.results(query: "런처", category: .menuBar, scope: .general)
        let hits = scoped.sections.flatMap(\.items)
        XCTAssertTrue(scoped.offersFilter)
        guard hits.count > 1 else { return XCTFail("Expected multiple General controls") }
        XCTAssertLessThan(hits.count, all.count)
        XCTAssertEqual(hits.map(\.id), all.sections.flatMap(\.items).filter { $0.category == .general }.map(\.id))
        XCTAssertEqual(Navigation.row(in: hits, selected: "launcherShortcut")?.id, hits.first?.id)
        let selection = Navigation.row(in: hits, selected: nil, step: 1)?.id
        XCTAssertEqual(Navigation.row(in: hits, selected: selection)?.id, hits[1].id)
        let empty = window.results(query: "⌘Space", category: .menuBar, scope: .general)
        XCTAssertTrue(empty.offersFilter)
        XCTAssertEqual(empty.total, 1)
        XCTAssertEqual(empty.count, 0)
        XCTAssertNil(Navigation.row(in: empty.sections.flatMap(\.items), selected: selection))
        let unfiltered = window.results(query: "⌘Space", category: .menuBar, scope: nil)
        XCTAssertEqual(unfiltered.sections.first?.items.first?.id, "launcherShortcut")
        XCTAssertEqual(window.rankingPasses, 2)
    }

    func testDelayedMenuAndSectionRevealRequireTheRenderedQueryScopeAndCatalog() {
        let control = row("launcherShortcut", .shortcuts, "Launcher shortcut")
        let catalog = Window([control])
        let fresh = Window([control])
        let display = Navigation.Context(query: "런처", scope: .shortcuts, generation: catalog.generation)
        XCTAssertEqual(display.target(for: control, current: display, sheetOpen: false)?.rowID, control.id)
        XCTAssertNil(display.target(for: control, current: display, sheetOpen: true))
        XCTAssertNil(display.target(for: row("size", .general, "Size"), current: display, sheetOpen: false))
        for stale in [
            Navigation.Context(query: "런처 크기", scope: .shortcuts, generation: catalog.generation),
            Navigation.Context(query: "런처", scope: nil, generation: catalog.generation),
            Navigation.Context(query: "런처", scope: .shortcuts, generation: fresh.generation)
        ] {
            XCTAssertNil(display.target(for: control, current: stale, sheetOpen: false))
        }
    }

    func testQueryClearAndCatalogReplacementCannotReuseOldOffsetsOrLabels() {
        let first = Window([row("one", .general, "Theme"), row("two", .input, "Layout", aliases: ["키보드"])])
        let second = Window([row("two", .input, "Changed"), row("one", .general, "색", aliases: ["키보드"])])
        XCTAssertEqual(first.results(query: "키보드", category: .ai, scope: nil).sections.first?.items.first?.id, "two")
        let after = second.results(query: "키보드", category: .ai, scope: nil)
        XCTAssertEqual(after.sections.first?.items.first?.id, "one")
        XCTAssertEqual(after.sections.first?.items.first?.title, "색")
        XCTAssertTrue(second.results(query: "layout", category: .ai, scope: nil).sections.isEmpty)
        let cleared = first.results(query: "   ", category: .general, scope: .input)
        XCTAssertNil(cleared.scope)
        XCTAssertEqual(cleared.sections.flatMap(\.items).map(\.id), ["one"])
        _ = first.results(query: "키보드", category: .ai, scope: .general)
        XCTAssertEqual(first.rankingPasses, 2)
        XCTAssertEqual(second.rankingPasses, 2)
    }

    func testRepeatedSelectionUsesOneRankingPassWithIdenticalDestinations() {
        let items = SettingsCatalog.items(sheet: .constant(nil))
        let query = "런처"
        let expected = SettingsSearch.Index(items).sections(query: query, category: .general).flatMap(\.items).map(\.id)
        guard expected.count >= 2 else { return XCTFail("Expected several launcher controls") }

        // The pane behind the search cannot change its order. Check every
        // movement, not wall-clock limits or just the final highlighted row.
        for pane: SettingsCategory in [.general, .shortcuts, .clipboard] {
            let window = Window(items)
            var selected: String?
            for move in 0..<128 {
                let hits = window.results(query: query, category: pane, scope: nil).sections.flatMap(\.items)
                XCTAssertEqual(hits.map(\.id), expected)
                let down = move.isMultiple(of: 2)
                selected = Navigation.row(in: hits, selected: selected, step: down ? 1 : -1)?.id
                XCTAssertEqual(selected, expected[down ? 1 : 0])
            }
            XCTAssertEqual(window.rankingPasses, 1)
        }
    }

    func testEachPaneProjectsTheCurrentGlobalRankingIncludingMissingPanes() {
        let items = SettingsCatalog.items(sheet: .constant(nil))
        let window = Window(items)
        let index = SettingsSearch.Index(items)
        let queries = ["launcher", "런처", "캡처 단축키", "cmd + space", "⌃⌥N", "typing", "CPU/RAM", "없는항목", "+/,"]
        for query in queries {
            let all = index.sections(query: query, category: .general).flatMap(\.items)
            for pane in SettingsCategory.allCases {
                let scoped = window.results(query: query, category: .about, scope: pane)
                let expected = all.filter { $0.category == pane }.map(\.id)
                XCTAssertEqual(scoped.sections.flatMap(\.items).map(\.id), expected)
                XCTAssertEqual(scoped.count, expected.count)
                XCTAssertEqual(scoped.total, all.count)
            }
        }
        XCTAssertEqual(window.rankingPasses, queries.count)
    }
}
