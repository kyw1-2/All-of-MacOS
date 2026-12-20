import Foundation

/// 8.17 (utility spec v2, U02): one rule for tags. A tag keeps the case it
/// was typed in for display and compares without case or width; a leading
/// "#" is a typing convenience and is never stored. Commas split a typed list.
public enum ClipboardTags {
    public static let tagLimit = 40
    public static let noteLimit = 2_000
    public static let perItemLimit = 20

    public static func normalize(_ raw: String) -> String {
        var tag = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while tag.hasPrefix("#") { tag.removeFirst() }
        tag = tag.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        return String(tag.prefix(tagLimit))
    }

    public static func key(_ tag: String) -> String {
        normalize(tag).folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
    }

    public static func same(_ lhs: String, _ rhs: String) -> Bool { key(lhs) == key(rhs) }

    /// "receipt, #refund ,  card receipt" → ["receipt", "refund", "card receipt"].
    public static func parse(_ typed: String) -> [String] {
        typed.split(whereSeparator: { $0 == "," || $0 == "\n" }).map { normalize(String($0)) }.filter { !$0.isEmpty }
    }

    /// `existing` plus `adding`, without repeats (first spelling wins), at most `perItemLimit`.
    public static func merge(_ existing: [String], adding: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for tag in existing + adding {
            let clean = normalize(tag)
            guard !clean.isEmpty, seen.insert(key(clean)).inserted else { continue }
            result.append(clean)
            if result.count == perItemLimit { break }
        }
        return result
    }

    /// Tags with how many items carry each, most used first, then A to Z.
    public static func counts(_ lists: [[String]]) -> [(tag: String, count: Int)] {
        var counts: [String: (tag: String, count: Int)] = [:]
        for list in lists {
            for tag in Set(list.map(key)) {
                let display = list.first { key($0) == tag } ?? tag
                counts[tag, default: (display, 0)].count += 1
            }
        }
        return counts.values.sorted {
            $0.count != $1.count ? $0.count > $1.count : $0.tag.localizedCaseInsensitiveCompare($1.tag) == .orderedAscending
        }
    }

    /// Suggestions for a half-typed tag: tags that start with it first, then ones containing it.
    public static func suggestions(for typed: String, from counts: [(tag: String, count: Int)], limit: Int = 8) -> [String] {
        let wanted = key(typed)
        guard !wanted.isEmpty else { return Array(counts.prefix(limit).map(\.tag)) }
        let starts = counts.filter { key($0.tag).hasPrefix(wanted) }
        let contains = counts.filter { !key($0.tag).hasPrefix(wanted) && key($0.tag).contains(wanted) }
        return Array((starts + contains).prefix(limit).map(\.tag))
    }

    /// What VoiceOver reads: "Tags, receipt, refund, 2 items".
    public static func accessibilityLabel(_ tags: [String]) -> String {
        guard !tags.isEmpty else { return "No tags" }
        return "Tags, " + tags.joined(separator: ", ") + ", \(tags.count) " + (tags.count == 1 ? "item" : "items")
    }
}
