import AOMCore
import Foundation

/// This is presentation only. It doesn't archive, delete, reorder on disk,
/// or change which items a search or pinboard can find.
enum ClipboardLibraryAge: Int, CaseIterable, Identifiable {
    case ungrouped = 0
    case oneDay = 1
    case sevenDays = 7
    case thirtyDays = 30

    var id: Int { rawValue }
    var label: String {
        switch self {
        case .ungrouped: "Don't Group"
        case .oneDay: "Today & Archive"
        case .sevenDays: "Last 7 Days & Archive"
        case .thirtyDays: "Last 30 Days & Archive"
        }
    }

    enum Zone: String, CaseIterable, Identifiable {
        case pinned = "Pinned"
        case today = "Today"
        case recent = "Recent"
        case archive = "Archive"
        var id: Self { self }
    }

    struct Row: Identifiable, Equatable {
        let id: UUID
        let offset: Int
    }

    struct Section: Identifiable, Equatable {
        let id: Zone
        let rows: [Row]
    }

    static func usesSections(_ age: Self, hasQueryOrFilters: Bool, hasPinboard: Bool) -> Bool {
        age != .ungrouped && !hasQueryOrFilters && !hasPinboard
    }

    func sectionRange(now: Date, calendar: Calendar) -> (today: Date, recentStart: Date) {
        let today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: -max(0, rawValue - 1), to: today) ?? today
        return (today, start)
    }

    static func sections(_ entries: [ClipboardEntry], today: Date, recentStart: Date) -> [Section] {
        var groups: [Zone: [Row]] = [:]
        for (offset, entry) in entries.enumerated() {
            let zone: Zone
            if !entry.pinboardIDs.isEmpty { zone = .pinned }
            else if entry.lastCopiedAt >= today { zone = .today }
            else if entry.lastCopiedAt >= recentStart { zone = .recent }
            else { zone = .archive }
            groups[zone, default: []].append(Row(id: entry.id, offset: offset))
        }
        return Zone.allCases.compactMap { zone in groups[zone].map { Section(id: zone, rows: $0) } }
    }
}

/// An unfiltered history at one revision already has a stable order. Cache
/// only UUIDs and offsets, never text, image payloads, or search results.
@MainActor
final class ClipboardLibraryAgeCache {
    private struct Key: Equatable {
        let revision: Int
        let count: Int
        let today: Date
        let recentStart: Date
    }
    private var cached: (key: Key, sections: [ClipboardLibraryAge.Section])?

    func sections(_ entries: [ClipboardEntry], revision: Int, age: ClipboardLibraryAge,
                  now: Date = Date(), calendar: Calendar = .current) -> [ClipboardLibraryAge.Section] {
        let range = age.sectionRange(now: now, calendar: calendar)
        let key = Key(revision: revision, count: entries.count, today: range.today, recentStart: range.recentStart)
        // Suggestions reorder the same history without a new revision or
        // count, so a hit must still address the same identities.
        if let cached, cached.key == key, Self.addresses(cached.sections, entries) { return cached.sections }
        let result = ClipboardLibraryAge.sections(entries, today: range.today, recentStart: range.recentStart)
        cached = (key, result)
        return result
    }

    nonisolated static func addresses(_ sections: [ClipboardLibraryAge.Section], _ entries: [ClipboardEntry]) -> Bool {
        sections.allSatisfy { section in
            section.rows.allSatisfy { entries.indices.contains($0.offset) && entries[$0.offset].id == $0.id }
        }
    }
}
