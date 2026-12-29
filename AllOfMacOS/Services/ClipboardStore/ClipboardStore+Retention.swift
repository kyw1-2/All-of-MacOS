import AOMCore
import Foundation

extension ClipboardStore {
    /// The unpinned items that `limits` removes, oldest-copied last: first
    /// everything past the age limit, then the oldest of the rest until both
    /// the item and storage limits hold. Pinned items are never included.
    nonisolated static func removalPlan(_ entries: [ClipboardEntry], limits: Settings, now: Date) -> [UUID] {
        var removed: [UUID] = []
        var kept: [ClipboardEntry] = []
        let cutoff = limits.retentionDays > 0 ? now.addingTimeInterval(-Double(limits.retentionDays) * 86_400) : nil
        // 7.22: an item's own expiry applies even on a pinboard — the user set it.
        for entry in entries where !entry.pinboardIDs.isEmpty && entry.hasExpired(at: now) { removed.append(entry.id) }
        for entry in entries where entry.pinboardIDs.isEmpty {
            if entry.hasExpired(at: now) { removed.append(entry.id); continue }
            if let cutoff, entry.lastCopiedAt < cutoff { removed.append(entry.id); continue }
            kept.append(entry)
        }
        var bytes = kept.reduce(0) { $0 + $1.byteCount }
        while kept.count > limits.maxEntries || bytes > limits.maxBytes, let oldest = kept.popLast() {
            bytes -= oldest.byteCount
            removed.append(oldest.id)
        }
        return removed
    }

    /// How long a pasted "Paste Once" item stays before it is deleted, so the
    /// paste keystroke that follows a write still finds it.
    nonisolated static let burnDelay: TimeInterval = 1
    /// How long the system clipboard keeps a "Paste Once" copy.
    nonisolated static let burnClipboardDelay: TimeInterval = 60

    /// Re-check the live flag after the existing delay. A bulk paste needs
    /// one pass through history, even when some items have already gone.
    nonisolated static func stillOnce(_ ids: [UUID], in entries: [ClipboardEntry]) -> [UUID] {
        if ids.count < 4 {
            return ids.filter { id in entries.contains { $0.id == id && $0.pastesOnce } }
        }
        var remaining = Set(ids)
        for i in entries.indices where entries[i].pastesOnce {
            remaining.remove(entries[i].id)
            if remaining.isEmpty { return ids }
        }
        return ids.filter { !remaining.contains($0) }
    }

    enum Lifetime: String, CaseIterable, Identifiable {
        case hour, tomorrow, week, pasteOnce, never
        var title: String {
            switch self {
            case .hour: return "In 1 Hour"
            case .tomorrow: return "Tomorrow"
            case .week: return "In a Week"
            case .pasteOnce: return "After Pasting Once"
            case .never: return "Never"
            }
        }
        func expiry(from now: Date, calendar: Calendar = .current) -> Date? {
            switch self {
            case .hour: return now.addingTimeInterval(3_600)
            case .tomorrow:
                let start = calendar.startOfDay(for: now)
                return calendar.date(byAdding: .day, value: 1, to: start).flatMap { calendar.date(byAdding: .hour, value: 9, to: $0) }
            case .week: return now.addingTimeInterval(7 * 86_400)
            case .pasteOnce, .never: return nil
            }
        }
    }

    // The menu refreshes for events unrelated to copies. Store no rows,
    // only dates and a count. Re-evaluate time even when the revision is
    // unchanged (including a clock change or a different lookahead).
    struct ExpiryCounts {
        private var revision: Int?
        private var dates: [Date] = []
        private var once = 0

        mutating func count(_ entries: [ClipboardEntry], revision: Int, at date: Date, within interval: TimeInterval) -> Int {
            if entries.count > 10_000 {
                return entries.reduce(0) { count, entry in
                    guard let expiry = entry.expiresAt else { return count + (entry.pastesOnce ? 1 : 0) }
                    return count + (expiry.timeIntervalSince(date) <= interval ? 1 : 0)
                }
            }
            if self.revision != revision {
                dates.removeAll(keepingCapacity: true)
                once = 0
                // Borrow the contiguous rows just for this scan. Copying the
                // whole entry per field also retains every payload and tag.
                entries.withUnsafeBufferPointer { rows in
                    for i in rows.indices {
                        if let expiry = rows[i].expiresAt { dates.append(expiry) }
                        else if rows[i].burnAfterPaste == true { once += 1 }
                    }
                }
                self.revision = revision
            }
            var total = once
            for expiry in dates where expiry.timeIntervalSince(date) <= interval { total += 1 }
            return total
        }
    }
}
