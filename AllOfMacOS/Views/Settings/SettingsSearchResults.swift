import AppKit

extension SettingsSearch {
    static let launcherNames: Set<String> = [
        "런처", "런치바", "실행기", "launcher", "launchbar", "런처 단축키", "런치바 단축키"
    ]

    struct Query {
        let terms: [String]
        let phrase: String

        init?(_ text: String) {
            let words = text.lowercased().split { $0.isWhitespace || "+/,".contains($0) }.map(String.init)
            guard !words.isEmpty else { return nil }
            terms = words
            phrase = words.joined(separator: " ")
        }
    }

    /// Build once per Settings window. A match in a control's name should
    /// never be buried below a passing reference to it in another pane.
    struct IndexedRow {
        let item: SettingItem
        private let title: String
        private let subtitle: String
        private let keywords: String
        private let path: String

        private static let controlNames: [String: Set<String>] = [
            "launcherShortcut": SettingsSearch.launcherNames,
            "quickEntryShortcut": ["빠른 입력", "빠른입력", "빠른 메모", "퀵엔트리"],
            "shortcutRecorder": ["캡처 단축키", "캡쳐 단축키", "스크린샷 단축키"],
            "agentLimitsNow": ["manage accounts", "manage codex accounts", "codex accounts", "codex account",
                               "switch codex account", "change codex account", "코덱스 계정", "코덱스 계정 변경", "코덱스 계정 전환", "계정 변경", "계정 전환", "계정 관리"],
            "agentLimits": ["agent usage", "agent limits", "usage limits", "코덱스 사용량", "클로드 사용량", "사용량 한도"]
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

    struct Index {
        private let rows: [IndexedRow]

        init(_ items: [SettingItem]) {
            rows = items.map(IndexedRow.init)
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

    /// The scope changes which ranked rows are visible, not their order.
    /// An empty scope is intentional: Return must not go to a hidden row.
    struct Results {
        let sections: [SettingsSectionGroup]
        let scope: SettingsCategory?
        let total: Int
        let counts: [SettingsCategory: Int]

        var count: Int { scope.map { counts[$0, default: 0] } ?? total }
        var offersFilter: Bool { scope != nil || counts.count > 1 }
    }

    /// The catalog is immutable and belongs to one Settings window. Its
    /// searchable names and paths are static; live permissions, custom key
    /// bindings and values are displayed by the controls, not ranking inputs.
    /// Cache *only* offsets into this index, never rendered controls, targets
    /// or callbacks. A new catalog (including locale changes) starts cold.
    @MainActor
    final class WindowIndex {
        private struct Plan {
            let query: String
            let all: [Int]
            let byPane: [SettingsCategory: [Int]]
            let counts: [SettingsCategory: Int]
        }

        let generation = UUID()
        private let index: Index
        private var plan: Plan?
        /// Number of actual scans; independent of SwiftUI redraw frequency.
        private(set) var rankingPasses = 0

        init(_ items: [SettingItem]) { index = Index(items) }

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
                let all = HangulLayoutConverter.found(query, index.rankedOffsets(for:))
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

private extension SettingsCategory {
    /// Pane names only. A specific feature (e.g. weather) must still match
    /// its own row, not every setting in the same pane.
    var searchAliases: String {
        switch self {
        case .changed: "바꾼 설정 변경"
        case .general: "일반"
        case .appearance: "모양 테마"
        case .contexts: "컨텍스트 맥락"
        case .modules: "모듈 도구"
        case .menuBar: "메뉴 막대 메뉴바"
        case .windows: "윈도우 제스처"
        case .input: "타이핑 입력"
        case .capture: "캡처 캡쳐"
        case .clipboard: "클립보드"
        case .automation: "자동화"
        case .ai: "인공지능"
        case .shortcuts: "단축키"
        case .permissions: "권한 개인정보"
        case .data: "데이터 고급 advanced backup"
        case .about: "앱 정보"
        }
    }
}

/// A keyboard reveal only navigates to a setting. It must never run the
/// selected row's action, flip a switch or send a command to another app.
enum SettingsSearchNavigation {
    /// The menu, section header, row and Return must all navigate within
    /// the same visible results. Don't keep a closure or a catalog alive.
    struct Context: Equatable {
        let query: String
        let scope: SettingsCategory?
        let generation: UUID?

        func target(for row: SettingItem, current: Self, sheetOpen: Bool) -> SettingsSearchReveal.Target? {
            guard self == current, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  scope == nil || scope == row.category else { return nil }
            return SettingsSearchReveal.target(category: row.category, rowID: row.id, sheetOpen: sheetOpen)
        }
    }

    struct Selection {
        let query: String
        let id: String

        func rowID(for currentQuery: String) -> String? {
            query == currentQuery ? id : nil
        }
    }

    enum Action: Equatable { case move(Int), reveal }
    enum Escape: Equatable { case results, clear }

    static func escape(searching: Bool, hasReturn: Bool, blocked: Bool) -> Escape? {
        guard !blocked else { return nil }
        if searching { return .clear }
        return hasReturn ? .results : nil
    }

    static func action(keyCode: UInt16, modifiers: NSEvent.ModifierFlags,
                       isRepeat: Bool, composing: Bool) -> Action? {
        guard !composing, modifiers.intersection([.shift, .control, .option, .command]).isEmpty else { return nil }
        switch keyCode {
        case 125: return .move(1)
        case 126: return .move(-1)
        case 36, 76: return isRepeat ? nil : .reveal
        default: return nil
        }
    }

    static func row(in items: [SettingItem], selected: String?, step: Int = 0) -> SettingItem? {
        guard !items.isEmpty else { return nil }
        let index = items.firstIndex { $0.id == selected } ?? 0
        return items[min(max(0, index + step), items.count - 1)]
    }
}
