import AOMCore
import XCTest
@testable import AllOfMacOS

// Reference implementation from 9.10. Both paths use the same text matcher.
private extension QuickCommandPalette.PaletteSearch {
    typealias PaletteItem = QuickCommandPalette.PaletteItem
    typealias Section = QuickCommandPalette.Section
    static func oldResults(for items: [PaletteItem], query: String,
                        knowledge: PaletteKnowledge = PaletteKnowledge(), now: Date = Date()) -> [PaletteItem] {
        let trimmed = trimmedQuery(query)
        let ranked = items.filter { $0.placement == .ranked }
        guard !trimmed.isEmpty else {
            let suggested = knowledge.suggestions(among: ranked.map(\.id), limit: 5, now: now)
            let suggestions = suggested.compactMap { id -> PaletteItem? in
                guard var item = ranked.first(where: { $0.id == id }) else { return nil }
                item.isSuggestion = true
                return item
            }
            let groups = Dictionary(grouping: ranked.lazy.filter { !suggested.contains($0.id) }, by: \.section)
            return suggestions + Section.emptyOrder.flatMap { groups[$0] ?? [] }
        }
        // Fuzzy matches (rank 4) are ordered by how well they match:
        // "pms" puts Paste and Match Style before Pick Color from Screen.
        let matcher = Matcher(trimmed)
        let pick = knowledge.pick(for: trimmed)
        var ordered = ranked.compactMap { item -> (item: PaletteItem, rank: Int, closeness: Int, use: Double)? in
            guard let result = matcher.match(item, matchingSection: true) else { return nil }
            return (item: item, rank: result.rank, closeness: result.closeness,
                    use: -knowledge.decayedScore(item.id, now: now))
        }
            .enumerated()
            .sorted { ($0.element.rank, $0.element.closeness, $0.element.use, $0.offset)
                < ($1.element.rank, $1.element.closeness, $1.element.use, $1.offset) }
            .map(\.element.item)
        let exactAlias = ordered.first?.userAlias == LauncherAliasStore.canonical(trimmed)
        if !exactAlias, let pick, let index = ordered.firstIndex(where: { $0.id == pick }), index > 0 {
            ordered.insert(ordered.remove(at: index), at: 0)
        }
        return items.filter { $0.placement == .pinned } + ordered + items.filter { $0.placement == .fallback }
    }

    /// 6.7: a launcher screen's rows keep their groups in order; within
    /// a group, matches rank like the root's (prefix, contains, keywords,
    /// fuzzy), stable. An empty query lists everything as built.
    static func oldFiltered(_ items: [PaletteItem], query: String) -> [PaletteItem] {
        let trimmed = trimmedQuery(query)
        guard !trimmed.isEmpty else { return items }
        let matcher = Matcher(trimmed)
        var groupOrder: [String: Int] = [:]
        for item in items where groupOrder[item.group ?? ""] == nil { groupOrder[item.group ?? ""] = groupOrder.count }
        return items.enumerated().compactMap { offset, item -> (item: PaletteItem, key: (Int, Int, Int))? in
            guard let level = matcher.match(item, matchingSection: false)?.rank else { return nil }
            return (item, (groupOrder[item.group ?? ""] ?? 0, level, offset))
        }
        .sorted { $0.key < $1.key }
        .map(\.item)
    }
}

final class PaletteOrder911Tests: XCTestCase {
    typealias Search = QuickCommandPalette.PaletteSearch
    typealias Row = QuickCommandPalette.PaletteItem

    func testRootAndGroups() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        var knowledge = PaletteKnowledge()
        var rows: [Row] = []
        for i in 0..<560 {
            let id = "tool.\(i % 553)"
            let title = ["Open", "Move Window", "Edit", "Café", "설정", "File Open", "Google Chrome"][i % 7]
            var row = Row(id: id, title: title, subtitle: "Group \(i)", icon: "circle",
                          section: QuickCommandPalette.Section.allCases[i % 10], primary: .init(title: "Run") {})
            row.placement = i % 51 == 0 ? .pinned : (i % 37 == 0 ? .fallback : .ranked)
            row.group = i % 3 == 0 ? nil : "Set \(i % 11)"
            if i % 5 == 0 { row.aliases = ["Options", "설정"] }
            if i == 1 { row.userAlias = "open" }
            if i % 13 == 0 {
                knowledge.record(itemID: id, query: "o", now: now)
                knowledge.record(itemID: id, query: "open", now: now)
            }
            rows.append(row)
        }
        func root(_ query: String, _ old: Bool) -> [Row] {
            old ? Search.oldResults(for: rows, query: query, knowledge: knowledge, now: now)
                : Search.results(for: rows, query: query, knowledge: knowledge, now: now)
        }
        func check(_ lhs: [Row], _ rhs: [Row]) {
            XCTAssertEqual(lhs.map(\.subtitle), rhs.map(\.subtitle))
            XCTAssertEqual(lhs.map(\.isSuggestion), rhs.map(\.isSuggestion))
        }
        for q in ["", " ", "o", "open", "설정", "ㅅㅈ", "gc", "Cafe", "zzz", "set 4", "oPt"] {
            check(root(q, true), root(q, false))
            check(Search.oldFiltered(rows, query: q), Search.filtered(rows, query: q))
        }
        for q in ["", "o", "open"] {
            Speed99.compare("launcher-560-length-\(q.count)", before: { root(q, true).map(\.subtitle) },
                            after: { root(q, false).map(\.subtitle) })
        }
        Speed99.compare("launcher-grouped-560", before: { Search.oldFiltered(rows, query: "o").map(\.subtitle) },
                        after: { Search.filtered(rows, query: "o").map(\.subtitle) })
    }
}
