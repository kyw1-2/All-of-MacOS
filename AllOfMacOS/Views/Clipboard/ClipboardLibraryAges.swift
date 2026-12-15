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

/// The ordered result and its identity always travel together. A new query,
/// suggestion order or store revision creates a new snapshot, even if the
/// count (or every visible title) stays the same. The snapshot owns no
/// payload beyond the array that ClipboardPanelState already keeps.
@MainActor
final class ClipboardResultSnapshot {
    let entries: [ClipboardEntry]
    let ids: [UUID]
    let revision: Int
    private var positions: [UUID: Int]?

    init(_ entries: [ClipboardEntry], revision: Int) {
        self.entries = entries
        self.ids = entries.map(\.id)
        self.revision = revision
    }

    /// Don't allocate an index on a fresh query, a small list or the common
    /// case of visiting the first few rows. A deep selection needs the same
    /// lookup for the reader, the action bar and the next keyboard move.
    func index(of id: UUID) -> Int? {
        if let positions { return positions[id] }
        if ids.count <= 256 { return ids.firstIndex(of: id) }
        if let recent = ids.prefix(32).firstIndex(of: id) { return recent }
        var offsets: [UUID: Int] = [:]
        offsets.reserveCapacity(ids.count)
        for (index, candidate) in ids.enumerated() where offsets[candidate] == nil {
            offsets[candidate] = index
        }
        positions = offsets
        return offsets[id]
    }

    func entry(_ id: UUID) -> ClipboardEntry? {
        guard let offset = index(of: id) else { return nil }
        return entries[offset]
    }

    /// Previewing the first item is not an implicit selection for commands.
    func preview(selected: UUID?, fallback: UUID?) -> ClipboardEntry? {
        if let selected, let item = entry(selected) { return item }
        if let fallback { return entry(fallback) }
        return nil
    }

    /// The action policy remains the same. It only needs to examine the one
    /// candidate from the *current* page, never a highlighted preview.
    func resolve(_ target: AOMActionTarget<UUID>, addressedTo row: UUID?, expecting id: UUID?) -> ClipboardEntry? {
        guard let candidate = row ?? target.selected, let item = entry(candidate) else { return nil }
        return target.resolve(in: [item], pending: false, id: \.id, addressedTo: row, expecting: id)
    }
}

/// Cache only IDs and offsets, with a weak owner. Different windows, pin
/// changes, reordered suggestions and async searches may all have identical
/// counts. A store revision alone cannot certify this order.
@MainActor
final class ClipboardLibraryAgeCache {
    private struct Key: Equatable {
        let revision: Int
        let count: Int
        let today: Date
        let recentStart: Date
    }
    private var cached: (key: Key, sections: [ClipboardLibraryAge.Section])?
    private weak var owner: ClipboardResultSnapshot?
    private var boundaries: (age: ClipboardLibraryAge, now: Date, calendar: Calendar)?

    func sections(_ result: ClipboardResultSnapshot, age: ClipboardLibraryAge,
                  now: Date, calendar: Calendar = .current) -> [ClipboardLibraryAge.Section] {
        // The studio updates its date on activation, midnight and time-zone
        // changes. A different calendar must also invalidate this fast path.
        if owner === result, let cached, let boundaries,
           boundaries.age == age, boundaries.now == now, boundaries.calendar == calendar {
            return cached.sections
        }
        if owner !== result { cached = nil }
        let sections = self.sections(result.entries, revision: result.revision, age: age, now: now, calendar: calendar)
        owner = result
        boundaries = (age, now, calendar)
        return sections
    }

    /// A raw array has no order guarantee. Keep checking the row identities
    /// for this entry point, and never use its offsets as an issued snapshot.
    func sections(_ entries: [ClipboardEntry], revision: Int, age: ClipboardLibraryAge,
                  now: Date = Date(), calendar: Calendar = .current) -> [ClipboardLibraryAge.Section] {
        owner = nil
        boundaries = nil
        let range = age.sectionRange(now: now, calendar: calendar)
        let key = Key(revision: revision, count: entries.count, today: range.today, recentStart: range.recentStart)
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
