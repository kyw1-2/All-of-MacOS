import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class LauncherTimingComparison: XCTestCase {
    func testRanking() {
        typealias Item = QuickCommandPalette.PaletteItem
        typealias Action = QuickCommandPalette.PaletteAction
        var items = [Item]()
        let titles = ["Window Management", "Switch Window", "Capture Area", "Paste and Match Style", "모니터 제어", "앱 열기", "Open Clipboard", "카카오톡"]
        for n in 0..<400 {
            var item = Item(id:"row-\(n)",title:"\(titles[n % titles.count]) \(n)",subtitle:"Display \(n % 3)",
                icon:"rectangle", section:.commands,primary:Action(title:"Open") {})
            item.aliases = ["action \(n)", "도구 \(n)"]
            item.keywords = "search shortcut \(n % 3)"
            items.append(item)
        }
        let queries = ["", "wi", "window", "pms", "모니터", "ㅋㅋㅇㅌ", "display shortcut", "zzz", "action 23"]
        func run(_ base:Bool) -> [[String]] {
            queries.map { q in
                let rows = base ? QuickCommandPalette.Previous.results(for:items,query:q) :
                                  QuickCommandPalette.PaletteSearch.results(for:items,query:q)
                return rows.map(\.id)
            }
        }
        let expected = run(true)
        XCTAssertEqual(expected, run(false))
        var before=[Double](), after=[Double]()
        for i in 0..<12 {
            for base in [i%2 == 0, i%2 != 0] {
                let t = ProcessInfo.processInfo.systemUptime
                let output = run(base)
                let dt = (ProcessInfo.processInfo.systemUptime-t)*1000
                XCTAssertEqual(output,expected)
                if base {before.append(dt)} else {after.append(dt)}
            }
        }
        func median(_ x: [Double])->Double { let a=x.sorted(); return (a[5]+a[6])/2 }
        print("AOM747_RANKING 400 commands, 9 queries, 12 alternating pairs, debug ms: old",median(before),"new",median(after),"ratio",median(after)/median(before))
    }
}
extension QuickCommandPalette {
    enum Previous {
        enum EscapeOutcome: Equatable {
            /// The query has content: clear it and keep the palette open.
            case clearQuery
            /// The query is empty: dismiss the palette.
            case close
            /// 6.7: on a launcher screen, back to the one below (its search
            /// and selection come back), whatever is typed here.
            case pop
        }

        static func trimmedQuery(_ query: String) -> String {
            query.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        /// Esc backs out one level: clear the query first, then close.
        static func escapeOutcome(query: String) -> EscapeOutcome {
            escapeOutcome(query: query, depth: 0)
        }

        /// Esc on a pushed screen pops it (Raycast); at the root it clears
        /// the query, then closes.
        static func escapeOutcome(query: String, depth: Int) -> EscapeOutcome {
            if depth > 0 { return .pop }
            return trimmedQuery(query).isEmpty ? .close : .clearQuery
        }

        /// Lower rank sorts first; nil means the item does not match.
        static func rank(of item: PaletteItem, matching query: String, matchingSection: Bool = true) -> Int? {
            let needle = query.lowercased()
            if item.aliases.contains(where: { $0.lowercased() == needle }) { return 0 }
            if item.title.lowercased().hasPrefix(needle) { return 0 }
            if needle.count >= 3, item.aliases.contains(where: { $0.lowercased().hasPrefix(needle) }) { return 2 }
            if item.title.localizedCaseInsensitiveContains(query) { return 1 }
            if item.subtitle.localizedCaseInsensitiveContains(query) { return 2 }
            if !item.keywords.isEmpty,
               SettingsSearch.matches(query: query, title: item.title, subtitle: item.subtitle, keywords: [item.keywords]) { return 2 }
            // A screen's rows share one section; its name matching would list them all.
            if matchingSection, item.section.rawValue.localizedCaseInsensitiveContains(query) { return 3 }
            if let score = PaletteFuzzy.score(query, item.title), score >= PaletteFuzzy.subsequenceFloor + 40 { return 4 }
            return nil
        }

        /// `knowledge`: what ⌘K learnt from use. With an empty query up to
        /// five most-used rows move into Suggestions; while searching the
        /// row picked for this exact query comes first (Alfred), and rows of
        /// the same match quality order by use (Raycast).
        static func results(for items: [PaletteItem], query: String,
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
                let rest = ranked.filter { !suggested.contains($0.id) }
                return suggestions + Section.emptyOrder.flatMap { section in rest.filter { $0.section == section } }
            }
            // Fuzzy matches (rank 4) are ordered by how well they match:
            // "pms" puts Paste and Match Style before Pick Color from Screen.
            let pick = knowledge.pick(for: trimmed)
            var ordered = ranked.compactMap { item -> (item: PaletteItem, rank: Int, closeness: Int, use: Double)? in
                guard let level = Self.rank(of: item, matching: trimmed) else { return nil }
                return (item: item, rank: level, closeness: level == 4 ? -(PaletteFuzzy.score(trimmed, item.title) ?? 0) : 0,
                        use: -knowledge.decayedScore(item.id, now: now))
            }
                .enumerated()
                .sorted { ($0.element.rank, $0.element.closeness, $0.element.use, $0.offset)
                    < ($1.element.rank, $1.element.closeness, $1.element.use, $1.offset) }
                .map(\.element.item)
            if let pick, let index = ordered.firstIndex(where: { $0.id == pick }), index > 0 {
                ordered.insert(ordered.remove(at: index), at: 0)
            }
            return items.filter { $0.placement == .pinned } + ordered + items.filter { $0.placement == .fallback }
        }

        /// 6.7: a launcher screen's rows keep their groups in order; within
        /// a group, matches rank like the root's (prefix, contains, keywords,
        /// fuzzy), stable. An empty query lists everything as built.
        static func filtered(_ items: [PaletteItem], query: String) -> [PaletteItem] {
            let trimmed = trimmedQuery(query)
            guard !trimmed.isEmpty else { return items }
            var groupOrder: [String: Int] = [:]
            for item in items where groupOrder[item.group ?? ""] == nil { groupOrder[item.group ?? ""] = groupOrder.count }
            return items.enumerated().compactMap { offset, item -> (item: PaletteItem, key: (Int, Int, Int))? in
                guard let level = rank(of: item, matching: trimmed, matchingSection: false) else { return nil }
                return (item, (groupOrder[item.group ?? ""] ?? 0, level, offset))
            }
            .sorted { $0.key < $1.key }
            .map(\.item)
        }
    }
}
