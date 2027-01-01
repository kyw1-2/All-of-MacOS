import AOMCore
import AppKit
import Combine
import SwiftUI

/// Which capture Quick Look is about to show large: the chosen one, or the
/// first while none is. A choice nobody sees any more, and several, must never
/// turn into the first one.
struct CaptureLibraryPreview {
    private let selection: AOMListSelection<UUID>
    private let key: CaptureReadingKey

    init?(in entries: [CaptureHistoryEntry], selection: AOMListSelection<UUID>) {
        guard let item = Self.candidate(in: entries, selection) else { return nil }
        self.selection = selection
        key = CaptureReadingKey(item)
    }

    func resolve(in entries: [CaptureHistoryEntry], selection: AOMListSelection<UUID>) -> CaptureHistoryEntry? {
        guard selection == self.selection, let item = Self.candidate(in: entries, selection),
              CaptureReadingKey(item) == key else { return nil }
        return item
    }

    private static func candidate(in entries: [CaptureHistoryEntry], _ selection: AOMListSelection<UUID>) -> CaptureHistoryEntry? {
        guard !selection.chosen.isEmpty else { return entries.first }
        return selection.single.flatMap { id in entries.first { $0.id == id } }
    }
}

extension CaptureHistoryEntry {
    /// A recording's history thumbnail is not editable/copyable media.
    /// This is the cached UI decision; editor/copy reverify on dispatch.
    var studioMediaAvailable: Bool { kind != .videoRecording || hasExternalCopy }
}

/// Consecutive ranges over the filtered history, not new copies or a
/// second sort. Even a backwards clock change cannot reorder a range
/// selection. Use local day boundaries (including DST), not 24-hour spans.
struct CaptureLibraryTimeline {
    enum Period: String { case today = "Today", yesterday = "Yesterday", recent = "Earlier This Week", older = "Earlier" }

    struct Group: Identifiable, Equatable {
        let period: Period
        let range: Range<Int>
        var id: Int { range.lowerBound }
    }
    let groups: [Group]

    init<Item>(_ items: [Item], date: KeyPath<Item, Date>, now: Date = Date(), calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        let week = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? yesterday
        var sections: [Group] = []
        var previous: Period?
        var start = 0
        for index in items.indices {
            let time = items[index][keyPath: date]
            let period: Period = time >= today ? .today : time >= yesterday ? .yesterday : time >= week ? .recent : .older
            if period != previous {
                if let previous { sections.append(Group(period: previous, range: start..<index)) }
                start = index
                previous = period
            }
        }
        if let previous { sections.append(Group(period: previous, range: start..<items.count)) }
        groups = sections
    }

    /// Start each section on a fresh row. At a short row, clamp to its
    /// last tile rather than skipping a day or selecting the wrong object.
    func verticalTarget(from index: Int, columns: Int, down: Bool) -> Int {
        guard columns > 0, let section = groups.firstIndex(where: { $0.range.contains(index) }) else { return index }
        let range = groups[section].range
        let column = (index - range.lowerBound) % columns
        if down {
            let next = index - column + columns
            if next < range.upperBound { return min(next + column, range.upperBound - 1) }
            guard groups.indices.contains(section + 1) else { return index }
            let following = groups[section + 1].range
            return min(following.lowerBound + column, following.upperBound - 1)
        }
        if index - columns >= range.lowerBound { return index - columns }
        guard section > 0 else { return index }
        let prior = groups[section - 1].range
        let lastRow = prior.lowerBound + (prior.count - 1) / columns * columns
        return min(lastRow + column, prior.upperBound - 1)
    }
}

/// The gallery, scope chips, inspector and key handlers all ask for the same
/// search. Index metadata once, not once per chip or consumer. Never decode a
/// thumbnail or keep an entry (and its pixels) alive after it leaves history.
@MainActor
final class CaptureGallerySearch {
    typealias Scope = CaptureStudioView.CaptureFilter

    struct Results {
        let query: String
        fileprivate let history: [CaptureHistoryEntry]
        fileprivate let indices: [Scope: [Int]]

        func count(_ scope: Scope) -> Int { indices[scope]?.count ?? 0 }

        func entries(in scope: Scope) -> [CaptureHistoryEntry] {
            if scope == .all && query.isEmpty { return history }
            return (indices[scope] ?? []).map { history[$0] }
        }

        func showAllAction(from scope: Scope) -> String? {
            let total = count(.all)
            guard !query.isEmpty, count(scope) == 0, total > 0 else { return nil }
            return total == 1 ? "See 1 match" : "See all \(total) matches"
        }
    }

    // Identity covers immutable title/kind. Save, edit and Keep can change
    // these two fields in place without changing a capture's ID or order.
    private struct Source {
        weak var entry: CaptureHistoryEntry?
        let kept: Bool
        /// 7.53.7 (A23): the copy-state generation the Unsaved scope was
        /// built from; a file deleted in Finder moves it, so the scope and
        /// its count follow the badges.
        let copies: Int
        /// Moves with the file too: comparing the addresses of every capture for
        /// every consumer was most of the work (9.3.1).
        let copyRevision: Int

        func represents(_ other: CaptureHistoryEntry) -> Bool {
            entry === other && kept == other.isPinned
                && copies == CaptureHistoryEntry.copyGeneration && copyRevision == other.copyRevision
        }
    }

    private var sources: [Source] = []
    private var needle = ""
    private var indices: [Scope: [Int]] = [:]
    private(set) var scans = 0
    // Cache boundaries only. A selection change doesn't recalculate every
    // date, and changing query, scope, locale, or day can't reuse old ranges.
    private var periods: (scan: Int, scope: Scope, calendar: Calendar, day: Date, timeline: CaptureLibraryTimeline)?

    /// One view evaluation owns a frame. It is never stored by the search
    /// cache, so evicted media are not retained, and an action cannot use
    /// this as a substitute for checking current history and file identity.
    struct Library {
        let results: Results
        let entries: [CaptureHistoryEntry]
        let timeline: CaptureLibraryTimeline

        func focus(_ selection: AOMListSelection<UUID>) -> CaptureLibraryFocus? {
            let visible = selection.cursor.flatMap { id in entries.contains(where: { $0.id == id }) ? id : nil }
            return CaptureLibraryFocus.target(selected: visible, first: entries.first?.id, isPicking: selection.isPicking)
        }

        /// The ranges describe this render only. Refuse replaced or reordered
        /// items, filter changes and a date boundary that moved the heading.
        func ids(of group: CaptureLibraryTimeline.Group, live: Self) -> [UUID]? {
            guard timeline.groups.contains(group), live.timeline.groups.contains(group),
                  entries.elementsEqual(live.entries, by: { $0 === $1 }) else { return nil }
            return entries[group.range].map(\.id)
        }
    }

    func library(in entries: [CaptureHistoryEntry], query: String, scope: Scope,
                 now: Date = Date(), calendar: Calendar = .current) -> Library {
        let results = results(in: entries, query: query)
        let shown = results.entries(in: scope)
        let day = calendar.startOfDay(for: now)
        if let periods, periods.scan == scans, periods.scope == scope, periods.calendar == calendar, periods.day == day {
            return Library(results: results, entries: shown, timeline: periods.timeline)
        }
        let timeline = CaptureLibraryTimeline(shown, date: \.capturedAt, now: now, calendar: calendar)
        periods = (scans, scope, calendar, day, timeline)
        return Library(results: results, entries: shown, timeline: timeline)
    }

    func results(in entries: [CaptureHistoryEntry], query: String) -> Results {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if term != needle || sources.count != entries.count
            || !entries.indices.allSatisfy({ sources[$0].represents(entries[$0]) }) {
            scans += 1
            needle = term
            sources.removeAll(keepingCapacity: true)
            indices.removeAll(keepingCapacity: true)
            // 9.16: word by word ("area png"), in Korean, with either input source on.
            func has(_ entry: CaptureHistoryEntry, _ term: String) -> Bool {
                let words = term.split(whereSeparator: \.isWhitespace)
                let text = [entry.displayName, entry.kind.displayName, entry.fileURL?.lastPathComponent ?? "", entry.kind.korean].joined(separator: " ")
                return words.allSatisfy { text.localizedStandardContains($0) }
            }
            var wanted = term
            if !term.isEmpty, !entries.contains(where: { has($0, term) }), let other = HangulLayoutConverter.otherLayout(term) { wanted = other }
            for (index, entry) in entries.enumerated() {
                sources.append(Source(entry: entry, kept: entry.isPinned,
                                      copies: CaptureHistoryEntry.copyGeneration, copyRevision: entry.copyRevision))
                guard term.isEmpty || has(entry, wanted) else { continue }
                indices[.all, default: []].append(index)
                let kind: Scope = entry.kind == .videoRecording ? .recordings : .screenshots
                indices[kind, default: []].append(index)
                // 7.53.6: a saved file deleted in Finder counts as unsaved.
                if entry.kind != .videoRecording && !entry.hasExternalCopy {
                    indices[.unsaved, default: []].append(index)
                }
                if entry.isPinned { indices[.kept, default: []].append(index) }
            }
        }
        return Results(query: term, history: entries, indices: indices)
    }
}

/// Use cached file status without reading media, decoding thumbnails, or
/// retaining captures. Even an unavailable file association identifies a row.
struct CaptureSelectionSnapshot: Equatable {
    struct Item: Equatable {
        let id: UUID
        let identity: ObjectIdentifier
        let revision: Int
        let association: URL?
        let fileIdentity: String?
        let file: URL?
        let kept: Bool
        let recording: Bool
        var canSaveImage: Bool { !recording && file == nil }

        init(_ entry: CaptureHistoryEntry) {
            id = entry.id
            identity = ObjectIdentifier(entry)
            revision = entry.imageRevision
            association = entry.fileURL
            fileIdentity = entry.fileIdentity
            file = entry.savedCaptureURL
            kept = entry.isPinned
            recording = entry.kind == .videoRecording
        }
    }

    private let items: [Item]
    let title: String
    /// Beside the title in the bar, the one that says most first.
    let details: [String]
    var count: Int { items.count }
    var single: Item? { items.count == 1 ? items.first : nil }
    var allKept: Bool { items.allSatisfy(\.kept) }
    /// Each has a file of its own.
    var allSaved: Bool { items.allSatisfy { $0.file != nil } }
    var unsaved: Int { items.lazy.filter(\.canSaveImage).count }
    var recordings: Int { items.lazy.filter(\.recording).count }
    var missingRecording: Bool { items.contains { $0.recording && $0.file == nil } }

    init?(_ entries: [CaptureHistoryEntry]) {
        guard let first = entries.first else { return nil }
        let rows = entries.map(Item.init)
        items = rows
        guard rows.count > 1 else {
            title = first.displayName
            let file = rows[0].file?.lastPathComponent ?? (rows[0].recording ? "Recording file unavailable" : "Not saved")
            details = [file, "\(first.pixelWidth) × \(first.pixelHeight)", first.capturedAt.aomStamp]
            return
        }
        title = "\(rows.count.formatted()) captures"
        guard !rows.contains(where: { $0.recording && $0.file == nil }) else {
            details = ["A recording file is unavailable"]
            return
        }
        let unsaved = rows.filter(\.canSaveImage).count, kept = rows.filter(\.kept).count
        details = [unsaved > 0 ? "\(unsaved.formatted()) not saved" : nil, kept > 0 ? "\(kept.formatted()) kept" : nil].compactMap { $0 }
    }

    func matches(_ current: [CaptureHistoryEntry]) -> Bool {
        current.count == items.count && current.map(Item.init) == items
    }
}

/// Freeze only the metadata the user is agreeing to remove. A capture
/// arriving while Clear All is on screen must never be cleared unseen.
/// A single-entry question instead follows its ID, not the current row; a
/// question about several chosen captures (7.48) follows exactly those.
struct CaptureRemovalReview: Identifiable {
    private struct Target: Equatable {
        let id: UUID
        let object: ObjectIdentifier
        let revision: Int
        let fileURL: URL?
        let fileIdentity: String?
        /// 7.53.6: read again when the removal is confirmed — a file
        /// deleted while the question was open changes what is lost.
        let copy: CaptureHistoryEntry.SavedCopy
        let pinned: Bool

        init(_ entry: CaptureHistoryEntry) {
            id = entry.id
            object = ObjectIdentifier(entry)
            revision = entry.imageRevision
            fileURL = entry.fileURL
            fileIdentity = entry.fileIdentity
            copy = entry.currentSavedCopy
            pinned = entry.isPinned
        }
    }

    let id = UUID()
    let singleID: UUID?
    /// 7.48: the captures chosen together in the gallery; nil for one capture
    /// or for all of them.
    let selectionIDs: [UUID]?
    let title: String
    let message: String
    let action: String
    private let targets: [Target]

    init(single entry: CaptureHistoryEntry) {
        singleID = entry.id
        selectionIDs = nil
        action = "Remove from History"
        targets = [Target(entry)]
        let time = entry.capturedAt.aomStampSeconds
        let description = "“\(entry.displayName)” (\(time))"
        if entry.kind == .videoRecording && entry.savedCopy != .external {
            title = "Remove this recording from history?"
            message = "\(description) has no verified MP4. History holds only a preview. Removing it can’t be undone. Cancel to review the original folder in Finder."
            return
        }
        switch (entry.savedCopy, entry.fileURL) {
        case (.external, let file?):
            title = "Remove this capture from history?"
            message = "\(description) will leave history. This can’t be undone. The file “\(file.lastPathComponent)” won’t be deleted."
        case (.missing, let file?):
            // 7.53.6 (Astra 7.53.5 review): saved once, but that file is gone.
            title = "Remove the last copy of this capture?"
            message = "\(description) was saved as “\(file.lastPathComponent)”, but that file is no longer there, so history holds the only copy. Removing it can’t be undone. Cancel, then Save As… to keep it."
        case (.unverified, let file?):
            // 7.53.7 (A22): something else is at the path, or its disk is away.
            title = "Remove what may be the last copy?"
            message = "\(description) was saved as “\(file.lastPathComponent)”, but the file there now can’t be confirmed as this capture (it was replaced, is empty, or its disk isn’t connected). Removing it can’t be undone. Cancel, then Save As… to keep it."
        default:
            title = "Remove this unsaved capture?"
            message = "\(description) has no saved file. Removing it from history can’t be undone. Cancel to keep or copy it."
        }
    }

    init(all entries: [CaptureHistoryEntry], unavailableCount: Int = 0) {
        singleID = nil
        selectionIDs = nil
        action = unavailableCount > 0 ? "Clear Available" : "Clear All"
        targets = entries.map(Target.init)
        if unavailableCount > 0 {
            title = entries.count == 1 ? "Clear the available capture?" : "Clear \(entries.count) available captures?"
        } else {
            title = entries.count == 1 ? "Clear the only capture?" : "Clear all \(entries.count) captures?"
        }
        let unsaved = entries.filter { !$0.hasExternalCopy }.count
        let warning = unsaved == 0 ? "" : (unsaved == 1 ? "One capture has no saved file. " : "\(unsaved) captures have no saved file. ")
        let scope = entries.contains(where: { $0.isPinned }) ? "Kept captures are included. " : ""
        let kept = unavailableCount > 0 ? "Unavailable records will be kept. " : ""
        message = "\(warning)\(scope)\(kept)Clearing history can’t be undone. Saved files won’t be deleted."
    }

    /// 7.48: the captures chosen with ⌘- or ⇧-click, and only those.
    init(selection entries: [CaptureHistoryEntry]) {
        singleID = nil
        selectionIDs = entries.map(\.id)
        action = "Remove \(entries.count) Captures"
        targets = entries.map(Target.init)
        title = "Remove \(entries.count) captures from history?"
        let unsaved = entries.filter { !$0.hasExternalCopy }.count
        let warning = unsaved == 0 ? "" : (unsaved == 1 ? "One of them has no saved file. " : "\(unsaved) of them have no saved file. ")
        let scope = entries.contains(where: { $0.isPinned }) ? "Kept captures are included. " : ""
        message = "\(warning)\(scope)This can’t be undone. Saved files won’t be deleted."
    }

    func stillMatches(_ entries: [CaptureHistoryEntry]) -> Bool {
        if let singleID {
            guard let entry = entries.first(where: { $0.id == singleID }) else { return false }
            return targets.first == Target(entry)
        }
        if let selectionIDs {
            // Every chosen capture is still there, unchanged; the others may differ.
            let ids = Set(selectionIDs)
            return ids.count > 1 && ids.count == targets.count
                && entries.filter { ids.contains($0.id) }.map(Target.init) == targets
        }
        return !targets.isEmpty && targets == entries.map(Target.init)
    }
}

/// A keyboard cue is not a selection. Distinguish the two even when the
/// first arrow selects the same item that Tab previously highlighted. While
/// several are picked the cue goes ahead of what is chosen.
enum CaptureLibraryFocus: Equatable {
    case placeholder(UUID)
    case selected(UUID)

    static func target(selected: UUID?, first: UUID?, isPicking: Bool = false) -> Self? {
        guard let first else { return nil }
        if let selected { return isPicking ? .placeholder(selected) : .selected(selected) }
        return .placeholder(first)
    }

    var id: UUID {
        switch self {
        case .placeholder(let id), .selected(let id): return id
        }
    }
}
