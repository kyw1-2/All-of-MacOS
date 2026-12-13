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

/// A keyboard reveal only navigates to a setting. It must never run the
/// selected row's action, flip a switch or send a command to another app.
enum SettingsSearchNavigation {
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
