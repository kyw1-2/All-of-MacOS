import Foundation

extension PaletteTextDiff {
    public enum Comparison: Equatable, Sendable {
        case complete(Report)
        case tooLarge
    }

    /// The summary and bounded, marked excerpts are prepared on the same
    /// worker as the diff. Copy always uses the original, not the excerpt.
    public struct Report: Equatable, Sendable {
        public struct Row: Equatable, Sendable {
            public let change: LineChange
            public let preview: String
            public let before: String?

            var source: String {
                switch change {
                case .changed(_, let new, _, _): return new
                case .added(let line), .removed(let line), .same(let line): return line
                }
            }

            public var isLineBreak: Bool { source.hasSuffix("\n") }
            var copy: String { isLineBreak ? "\n" : source }
        }

        public let rows: [Row]
        public let tally: String

        init(_ changes: [LineChange], shouldStop: () -> Bool) throws {
            var counts = (changed: 0, added: 0, removed: 0)
            var rows: [Row] = []
            rows.reserveCapacity(changes.count)
            for change in changes {
                if rows.count % 64 == 0 { try PaletteTextDiff.check(shouldStop) }
                switch change {
                case .changed(let old, let new, let oldSpan, let newSpan):
                    counts.changed += 1
                    rows.append(Row(change: change, preview: Self.excerpt(new, span: newSpan),
                                    before: Self.excerpt(old, span: oldSpan)))
                case .added(let line), .removed(let line):
                    if case .added = change { counts.added += 1 } else { counts.removed += 1 }
                    rows.append(Row(change: change, preview: Self.excerpt(line), before: nil))
                case .same: break
                }
            }
            self.rows = rows
            tally = [counts.changed > 0 ? "\(counts.changed) changed" : nil,
                     counts.added > 0 ? "\(counts.added) added" : nil,
                     counts.removed > 0 ? "\(counts.removed) removed" : nil]
                .compactMap { $0 }.joined(separator: ", ")
        }

        static func excerpt(_ line: String, span: Range<Int>? = nil) -> String {
            if line.isEmpty && span == nil { return "(empty line)" }
            if line.hasSuffix("\n") { return PaletteTextDiff.display(line) }
            let limit = 240
            let skip = max(0, (span?.lowerBound ?? 0) - 48)
            // Keep the start of a change visible even on a single long line.
            let start = line.utf8.count > limit && line.prefix(limit).endIndex < line.endIndex ? skip : 0
            let slice = line.dropFirst(start).prefix(limit)
            let excerpt = String(slice)
            let prefix = start > 0 ? "…" : ""
            let suffix = slice.endIndex == line.endIndex ? "" : "…"
            guard let span else { return prefix + excerpt + suffix }
            let local = (span.lowerBound - start)..<min(span.upperBound - start, slice.count)
            return prefix + PaletteTextDiff.marked(excerpt, local) + suffix
        }
    }

    static func review(_ old: String, _ new: String, interactive: Bool = true,
                       shouldStop: () -> Bool = { false }) -> Comparison? {
        do {
            let changes = try compare(old, new, includeSame: false, interactive: interactive, shouldStop: shouldStop)
            return .complete(try Report(changes, shouldStop: shouldStop))
        } catch Stop.tooLarge {
            return .tooLarge
        } catch {
            return nil // Superseded, never "same".
        }
    }
}

/// One running comparison and one replaceable request. Leaving the screen
/// releases the report, invalidates its page actions and cancels the worker.
@MainActor
public final class PaletteDiffJob {
    public static let shared = PaletteDiffJob()
    public static let inlineLimit = 8 * 1024

    public struct Page: Equatable, Sendable {
        fileprivate let ticket: Int
        fileprivate let start: Int
        fileprivate let total: Int
        static let size = 100
        public var range: Range<Int> { start..<min(total, start + Self.size) }
        public var previous: Int? { start > 0 ? max(0, start - Self.size) : nil }
        public var next: Int? { range.upperBound < total ? range.upperBound : nil }
    }

    private var request: (old: String, new: String, interactive: Bool)?
    private var result: PaletteTextDiff.Comparison?
    private var pageStart = 0
    private var workerBusy = false
    private var pendingReady: (@MainActor () -> Void)?
    private let worker = DispatchQueue(label: "aom.palette.diff", qos: .userInitiated)
    nonisolated private static let generationLock = NSLock()
    nonisolated(unsafe) private static var generation = 0

    nonisolated private static func currentGeneration() -> Int {
        generationLock.lock(); defer { generationLock.unlock() }
        return generation
    }

    private static func bump() {
        generationLock.lock(); defer { generationLock.unlock() }
        generation &+= 1
    }

    /// Both size and shape matter: even short texts can have thousands of lines.
    static func inline(_ old: String, _ new: String) -> Bool {
        guard old.utf8.count <= 3 * inlineLimit, new.utf8.count <= 3 * inlineLimit,
              old.utf16.count + new.utf16.count <= inlineLimit else { return false }
        var remaining = 128 - 2
        for text in [old, new] {
            for byte in text.utf8 where byte == 10 {
                remaining -= 1
                if remaining < 0 { return false }
            }
        }
        return true
    }

    /// Compatibility for non-UI callers: exact edits, never a budget sentinel.
    public func changes(_ old: String, _ new: String, ready: @escaping @MainActor () -> Void) -> [PaletteTextDiff.LineChange]? {
        guard case .complete(let report)? = load(old, new, interactive: false, ready: ready) else { return nil }
        return report.rows.map(\.change)
    }

    public func comparison(_ old: String, _ new: String,
                           ready: @escaping @MainActor () -> Void) -> PaletteTextDiff.Comparison? {
        load(old, new, interactive: true, ready: ready)
    }

    /// Swift equality treats composed and decomposed text as equivalent.
    /// A cached row must still copy the original bytes of the *current* pair.
    /// Repeated redraws normally share both backing buffers, so avoid a scan.
    private static func identical(_ a: String, _ b: String) -> Bool {
        guard a.utf8.count == b.utf8.count else { return false }
        if a.utf8.isEmpty { return true }
        let match = a.utf8.withContiguousStorageIfAvailable { lhs in
            b.utf8.withContiguousStorageIfAvailable { rhs in
                guard let l = lhs.baseAddress, let r = rhs.baseAddress else { return false }
                return l == r || memcmp(l, r, lhs.count) == 0
            }
        }
        if let inner = match, let equal = inner { return equal }
        return a.utf8.elementsEqual(b.utf8)
    }

    private func load(_ old: String, _ new: String, interactive: Bool,
                      ready: @escaping @MainActor () -> Void) -> PaletteTextDiff.Comparison? {
        if let request, request.interactive == interactive, Self.identical(request.old, old), Self.identical(request.new, new) { return result }
        clear()
        request = (old, new, interactive)
        if Self.inline(old, new) {
            result = PaletteTextDiff.review(old, new, interactive: interactive)
            return result
        }
        pendingReady = ready
        launchPending()
        return nil
    }

    private func launchPending() {
        guard !workerBusy, let request, let ready = pendingReady else { return }
        let ticket = Self.currentGeneration()
        pendingReady = nil
        workerBusy = true
        worker.async {
            let comparison = PaletteTextDiff.review(request.old, request.new, interactive: request.interactive) {
                Self.currentGeneration() != ticket
            }
            AOMMain.async {
                let job = PaletteDiffJob.shared
                job.workerBusy = false
                if Self.currentGeneration() == ticket, let comparison {
                    job.result = comparison
                    ready()
                }
                job.launchPending()
            }
        }
    }

    public var page: Page? {
        guard case .complete(let report)? = result else { return nil }
        return Page(ticket: Self.currentGeneration(), start: pageStart, total: report.rows.count)
    }

    public func move(to start: Int, from source: Page) -> Bool {
        guard source == page, source.next == start || source.previous == start else { return false }
        pageStart = start
        return true
    }

    /// A stale action cannot copy from an old page, a replaced pair or a
    /// canonically equivalent replacement with different underlying bytes.
    func line(at index: Int, on source: Page, old: String, new: String) -> String? {
        guard page == source, source.range.contains(index), let request,
              Self.identical(request.old, old), Self.identical(request.new, new),
              case .complete(let report)? = result else { return nil }
        return report.rows[index].copy
    }

    public enum CopyOutcome: Equatable { case copied, failed, changed, singleUse }

    /// Partial copies cannot use the normal whole-item Paste Once receipt.
    /// Keep that policy intact instead of copying part of a protected item.
    public func copy(at index: Int, on source: Page, left: ClipboardEntry, right: ClipboardEntry,
                     now: Date, visibleText: (ClipboardEntry) -> String?,
                     write: (String) -> Bool) -> CopyOutcome {
        guard !left.hasExpired(at: now), !right.hasExpired(at: now),
              let old = visibleText(left), let new = visibleText(right),
              let text = line(at: index, on: source, old: old, new: new),
              case .complete(let report)? = result else { return .changed }
        let fromLeft: Bool
        if case .removed = report.rows[index].change { fromLeft = true } else { fromLeft = false }
        guard !(fromLeft ? left : right).pastesOnce else { return .singleUse }
        return write(text) ? .copied : .failed
    }

    public func clear() {
        Self.bump()
        request = nil
        pendingReady = nil
        result = nil
        pageStart = 0
    }
}
