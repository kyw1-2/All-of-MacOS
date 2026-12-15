import Foundation
import SwiftUI
import XCTest
@testable import AllOfMacOS

// CI-only measurement. Exact matching code and category aliases from
// 99b8a111, with only its index/row type names changed. Query is identical.
extension SettingsSearch {
    struct OriginalRow811 {
        let item: SettingItem
        private let title: String
        private let subtitle: String
        private let keywords: String
        let path: String

        private static let controlNames: [String: Set<String>] = [
            "launcherShortcut": SettingsSearch.launcherNames,
            "quickEntryShortcut": ["빠른 입력", "빠른입력", "빠른 메모", "퀵엔트리"],
            "shortcutRecorder": ["캡처 단축키", "캡쳐 단축키", "스크린샷 단축키"]
        ]

        init(_ item: SettingItem) {
            self.item = item
            title = item.title.lowercased()
            subtitle = item.subtitle.lowercased()
            keywords = (item.keywords + [SettingsSearch.aliases[item.id] ?? ""]).joined(separator: " ").lowercased()
            path = [item.category.title, item.category.sidebarTitle, item.group ?? "", item.category.searchAliases]
                .joined(separator: " ").lowercased()
        }

        /// Match every word, even when a phrase spans the path and title.
        /// A full title beats a prefix, then a phrase, then individual words.
        func rank(_ query: Query) -> (Int, Int)? {
            var score = 0
            for word in query.terms {
                if title.contains(word) { score += 8 }
                else if keywords.contains(word) { score += 4 }
                else if path.contains(word) { score += 2 }
                else if subtitle.contains(word) { score += 1 }
                else { return nil }
            }
            // A named control comes before a passing reference to it
            // (launcher before its theme, capture keys before save options).
            // Exact English titles still win; do not hide other matches.
            if Self.controlNames[item.id]?.contains(query.phrase) == true {
                return (2, score + 1)
            }
            let tier = title == query.phrase ? 3 : title.hasPrefix(query.phrase) ? 2 : title.contains(query.phrase) ? 1 : 0
            return (tier, score)
        }
    }

    struct OriginalIndex811 {
        private let rows: [OriginalRow811]

        init(_ items: [SettingItem]) {
            rows = items.map(OriginalRow811.init)
        }

        func sections(query: String, category: SettingsCategory) -> [SettingsSectionGroup] {
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let pane = rows.compactMap { $0.item.category == category ? $0.item : nil }
                return pane.isEmpty ? [] : [SettingsSectionGroup(category: category, items: pane)]
            }
            if let target = SettingsSearch.literalShortcutID(query),
               let row = rows.first(where: { $0.item.id == target && $0.item.category == .shortcuts }) {
                return [SettingsSectionGroup(category: .shortcuts, items: [row.item])]
            }
            guard let search = Query(query) else { return [] }
            var matches: [(rank: (Int, Int), offset: Int)] = []
            for (offset, row) in rows.enumerated() {
                if let rank = row.rank(search) { matches.append((rank, offset)) }
            }
            matches.sort { a, b in
                a.rank == b.rank ? a.offset < b.offset : a.rank > b.rank
            }

            // Keep adjacent matches together, not every row from the same
            // pane: regrouping after sorting would undo the ranking.
            var result: [SettingsSectionGroup] = []
            for match in matches {
                let item = rows[match.offset].item
                if let last = result.indices.last, result[last].category == item.category,
                   result[last].items.first?.group == item.group {
                    result[last].items.append(item)
                } else {
                    result.append(SettingsSectionGroup(category: item.category, items: [item]))
                }
            }
            return result
        }
    }
}

private extension SettingsCategory {
    /// Pane names only. A specific feature (e.g. weather) must still match
    /// its own row, not every setting in the same pane.
    var searchAliases: String {
        switch self {
        case .general: "일반"
        case .menuBar: "메뉴 막대 메뉴바"
        case .windows: "윈도우 제스처"
        case .input: "타이핑 입력"
        case .capture: "캡처 캡쳐"
        case .clipboard: "클립보드"
        case .automation: "자동화"
        case .ai: "인공지능"
        case .shortcuts: "단축키"
        case .permissions: "권한"
        case .data: "데이터"
        case .about: "앱 정보"
        }
    }
}

// First candidate 79bc305c before sharing path checks.
extension SettingsSearch {
    struct BeforeIndex811 {
        private let rows: [OriginalRow811]

        init(_ items: [SettingItem]) {
            rows = items.map(OriginalRow811.init)
        }

        func sections(query: String, category: SettingsCategory) -> [SettingsSectionGroup] {
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let pane = rows.compactMap { $0.item.category == category ? $0.item : nil }
                return pane.isEmpty ? [] : [SettingsSectionGroup(category: category, items: pane)]
            }
            return sections(at: rankedOffsets(for: query))
        }

        fileprivate func rankedOffsets(for query: String) -> [Int] {
            if let target = SettingsSearch.literalShortcutID(query),
               let offset = rows.firstIndex(where: { $0.item.id == target && $0.item.category == .shortcuts }) {
                return [offset]
            }
            guard let search = Query(query) else { return [] }
            var matches: [(rank: (Int, Int), offset: Int)] = []
            for (offset, row) in rows.enumerated() {
                if let rank = row.rank(search) { matches.append((rank, offset)) }
            }
            matches.sort { a, b in
                a.rank == b.rank ? a.offset < b.offset : a.rank > b.rank
            }

            return matches.map(\.offset)
        }

        fileprivate func category(at offset: Int) -> SettingsCategory { rows[offset].item.category }

        fileprivate func sections(at offsets: [Int]) -> [SettingsSectionGroup] {
            // Keep adjacent matches together, not every row from the same
            // pane: regrouping after sorting would undo the ranking.
            var result: [SettingsSectionGroup] = []
            for offset in offsets {
                let item = rows[offset].item
                if let last = result.indices.last, result[last].category == item.category,
                   result[last].items.first?.group == item.group {
                    result[last].items.append(item)
                } else {
                    result.append(SettingsSectionGroup(category: item.category, items: [item]))
                }
            }
            return result
        }
    }

    @MainActor
    final class BeforeWindow811 {
        private struct Plan {
            let query: String
            let all: [Int]
            let byPane: [SettingsCategory: [Int]]
            let counts: [SettingsCategory: Int]
        }

        private let index: BeforeIndex811
        private var plan: Plan?
        /// Number of actual scans; independent of SwiftUI redraw frequency.
        private(set) var rankingPasses = 0

        init(_ items: [SettingItem]) { index = BeforeIndex811(items) }

        func results(query: String, category: SettingsCategory, scope: SettingsCategory?) -> Results {
            guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                plan = nil
                return Results(sections: index.sections(query: "", category: category),
                               scope: nil, total: 0, counts: [:])
            }
            let current: Plan
            if let plan, plan.query == query {
                current = plan
            } else {
                rankingPasses += 1
                let all = index.rankedOffsets(for: query)
                let byPane = Dictionary(grouping: all, by: index.category(at:))
                current = Plan(query: query, all: all, byPane: byPane, counts: byPane.mapValues(\.count))
                plan = current
            }
            let visible = scope.map { current.byPane[$0, default: []] } ?? current.all
            return Results(sections: index.sections(at: visible), scope: scope,
                           total: current.all.count, counts: current.counts)
        }
    }
}

@MainActor
final class SettingsSearchProfile811Tests: XCTestCase {
    private struct Trial {
        let queryNS: UInt64
        let movesNS: UInt64
        let initial: [String]
        let final: [String]
        let trail: [String]
    }
    private let moves = 128
    private let query = "런처"

    /// Ordinary search input and an up/down traversal of the result list.
    /// Indexing takes place before the first query in *both* windows.
    /// This excludes UI drawing, focus management, scrolling and key dispatch.
    private func trial(_ sections: () -> [SettingsSectionGroup]) -> Trial {
        let start = DispatchTime.now().uptimeNanoseconds
        var hits = sections().flatMap(\.items)
        var selected = SettingsSearchNavigation.row(in: hits, selected: nil)?.id
        let queryNS = DispatchTime.now().uptimeNanoseconds - start
        let initial = hits.map(\.id)
        var trail: [String] = []
        trail.reserveCapacity(moves)
        var direction = 1
        let then = DispatchTime.now().uptimeNanoseconds
        for _ in 0..<moves {
            if selected == hits.last?.id { direction = -1 }
            if selected == hits.first?.id { direction = 1 }
            selected = SettingsSearchNavigation.row(in: hits, selected: selected, step: direction)?.id
            hits = sections().flatMap(\.items)
            trail.append(SettingsSearchNavigation.row(in: hits, selected: selected)?.id ?? "")
        }
        let movesNS = DispatchTime.now().uptimeNanoseconds - then
        return Trial(queryNS: queryNS, movesNS: movesNS, initial: initial, final: hits.map(\.id), trail: trail)
    }

    func testColdSearchAndArrowPath() {
        let items = SettingsCatalog.items(sheet: .constant(nil))
        var checksum = 0
        for round in -2..<21 {
            let previous = SettingsSearch.OriginalIndex811(items)
            let current = SettingsSearch.WindowIndex(items)
            let before = { previous.sections(query: self.query, category: .general) }
            let after = { current.results(query: self.query, category: .general, scope: nil).sections }
            let a: Trial, b: Trial
            if round.isMultiple(of: 2) {
                a = trial(before)
                b = trial(after)
            } else {
                b = trial(after)
                a = trial(before)
            }
            XCTAssertGreaterThan(a.initial.count, 2)
            XCTAssertEqual(a.initial.first, "launcherShortcut")
            XCTAssertEqual(a.initial, b.initial)
            XCTAssertEqual(a.initial, a.final)
            XCTAssertEqual(b.initial, b.final)
            XCTAssertEqual(a.trail, b.trail)
            XCTAssertEqual(Set(a.trail), Set(a.initial))
            XCTAssertEqual(current.rankingPasses, 1)
            for (position, id) in b.trail.enumerated() {
                checksum &+= (position + 1) &* id.utf8.reduce(0) { $0 + Int($1) }
            }
            if round >= 0 {
                print("AOM811_PALETTE round=\(round) rows=\(items.count) hits=\(a.initial.count) moves=\(moves) oldColdNS=\(a.queryNS) newColdNS=\(b.queryNS) oldMovesNS=\(a.movesNS) newMovesNS=\(b.movesNS) scans=\(moves + 1):\(current.rankingPasses)")
            }
        }
        XCTAssertGreaterThan(checksum, 0)
        print("AOM811_PALETTE checksum=\(checksum)")
    }

    func testColdPathAcrossLanguagesAndSelectivity() {
        let items = SettingsCatalog.items(sheet: .constant(nil))
        let queries = ["런처", "launcher", "캡처 단축키", "메뉴바 CPU", "입력", "a", "not-an-aom-setting"]
        let repeats = 5
        func series(_ lookup: (String) -> [SettingsSectionGroup]) -> ([Int], [[String]]) {
            var times = Array(repeating: 0, count: queries.count)
            var ordered: [[String]] = []
            for _ in 0..<repeats {
                for (i, query) in queries.enumerated() {
                    let start = DispatchTime.now().uptimeNanoseconds
                    let hits = lookup(query).flatMap(\.items)
                    let selection = SettingsSearchNavigation.row(in: hits, selected: nil)
                    times[i] += Int(DispatchTime.now().uptimeNanoseconds - start)
                    ordered.append(hits.map(\.id) + [selection?.id ?? ""])
                }
            }
            return (times, ordered)
        }
        let original = SettingsSearch.OriginalIndex811(items)
        let candidate = SettingsSearch.WindowIndex(items)
        let prior = SettingsSearch.BeforeWindow811(items)
        let paths = items.map { SettingsSearch.OriginalRow811($0).path }
        let runs = zip(paths, paths.dropFirst()).filter { $0.0 != $0.1 }.count + 1
        print("AOM811_COLD rows=\(items.count) paths=\(Set(paths).count) groups=\(runs)")
        for round in -2..<21 {
            let before = { (query: String) in original.sections(query: query, category: .general) }
            let after = { (query: String) in candidate.results(query: query, category: .general, scope: nil).sections }
            let previous = { (query: String) in prior.results(query: query, category: .general, scope: nil).sections }
            let a: ([Int], [[String]]), b: ([Int], [[String]]), p: ([Int], [[String]])
            switch round % 6 {
            case 0: a = series(before); p = series(previous); b = series(after)
            case 1: b = series(after); p = series(previous); a = series(before)
            case 2: p = series(previous); a = series(before); b = series(after)
            case 3: b = series(after); a = series(before); p = series(previous)
            case 4: a = series(before); b = series(after); p = series(previous)
            default: p = series(previous); b = series(after); a = series(before)
            }
            XCTAssertEqual(a.1, b.1)
            XCTAssertEqual(a.1, p.1)
            if round >= 0 {
                for i in queries.indices {
                    print("AOM811_COLD round=\(round) query=\(i) repeats=\(repeats) oldNS=\(a.0[i]) priorNS=\(p.0[i]) newNS=\(b.0[i])")
                }
            }
        }
        XCTAssertEqual(candidate.rankingPasses, queries.count * repeats * 23)
    }
}
