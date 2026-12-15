import AOMCore
import Foundation
import XCTest
@testable import AllOfMacOS

// Temporary CI-only comparison. The shipping lane keeps only the correctness tests.
// Keep the 8.1.1 grouping classifier too. The production version now uses
// four fixed buckets, so a shared classifier would skew cold comparisons.
private enum PriorPartition {
    typealias Section = ClipboardLibraryAge.Section
    typealias Row = ClipboardLibraryAge.Row
    typealias Zone = ClipboardLibraryAge.Zone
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

// Baseline: ClipboardLibraryAgeCache from 99b8a111 with only the type name changed.
@MainActor
private final class PriorAgeCache {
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
        let result = PriorPartition.sections(entries, today: range.today, recentStart: range.recentStart)
        cached = (key, result)
        return result
    }

    nonisolated static func addresses(_ sections: [ClipboardLibraryAge.Section], _ entries: [ClipboardEntry]) -> Bool {
        sections.allSatisfy { section in
            section.rows.allSatisfy { entries.indices.contains($0.offset) && entries[$0.offset].id == $0.id }
        }
    }
}

@MainActor
final class ClipboardSelectionABTests: XCTestCase {
    private struct Outcome: Equatable {
        let ids: [UUID]
        let groups: [ClipboardLibraryAge.Section]
        let preview: ClipboardEntry?
        let selected: ClipboardEntry?
    }

    private let date = Date(timeIntervalSince1970: 1_797_406_200)

    // The old grouped List reader + one selection command lookup. No SwiftUI,
    // paging/search, decoding, disk or pasteboard work in either timing.
    private func old(_ rows: [ClipboardEntry], _ cachedIDs: [UUID]?, _ cache: PriorAgeCache,
                     selected: UUID?, revision: Int) -> Outcome {
        let ids = cachedIDs ?? rows.map(\.id)
        let groups = cache.sections(rows, revision: revision, age: .oneDay, now: date)
        let target = AOMActionTarget<UUID>(selected: selected)
        let previewID = target.preview(in: ids, autoHighlight: false) ?? groups.first?.rows.first?.id
        let preview = previewID.flatMap { id in rows.first { $0.id == id } }
        let item = target.resolve(in: rows, pending: false, id: \.id)
        return Outcome(ids: ids, groups: groups, preview: preview, selected: item)
    }

    private func new(_ rows: [ClipboardEntry], _ cached: ClipboardResultSnapshot?, _ cache: ClipboardLibraryAgeCache,
                     selected: UUID?, revision: Int) -> Outcome {
        let page = cached ?? ClipboardResultSnapshot(rows, revision: revision)
        let groups = cache.sections(page, age: .oneDay, now: date)
        let target = AOMActionTarget<UUID>(selected: selected)
        let preview = page.preview(selected: selected, fallback: groups.first?.rows.first?.id)
        let item = page.resolve(target, addressedTo: nil, expecting: nil)
        return Outcome(ids: page.ids, groups: groups, preview: preview, selected: item)
    }

    private func stamp(_ action: () -> Outcome) -> (UInt64, Outcome) {
        let start = DispatchTime.now().uptimeNanoseconds
        let result = action()
        return (DispatchTime.now().uptimeNanoseconds - start, result)
    }

    private func trial(_ label: String, rows: [ClipboardEntry], ids: [UUID], snapshot: ClipboardResultSnapshot,
                       offsets: [Int], warm: Bool) {
        let a = PriorAgeCache(), b = ClipboardLibraryAgeCache()
        if warm {
            let key = rows[offsets[0]].id
            XCTAssertEqual(old(rows, ids, a, selected: key, revision: 0),
                           new(rows, snapshot, b, selected: key, revision: 0))
        }
        var before: [UInt64] = [], after: [UInt64] = []
        for (n, index) in offsets.enumerated() {
            let key = rows[index].id
            let rev = warm ? 0 : n + 1
            let lhs: (UInt64, Outcome), rhs: (UInt64, Outcome)
            if n.isMultiple(of: 2) {
                lhs = stamp { old(rows, warm ? ids : nil, a, selected: key, revision: rev) }
                rhs = stamp { new(rows, warm ? snapshot : nil, b, selected: key, revision: rev) }
            } else {
                rhs = stamp { new(rows, warm ? snapshot : nil, b, selected: key, revision: rev) }
                lhs = stamp { old(rows, warm ? ids : nil, a, selected: key, revision: rev) }
            }
            XCTAssertTrue(lhs.1 == rhs.1, "Order, sections, selected row and preview must all agree.")
            before.append(lhs.0)
            after.append(rhs.0)
        }
        // Keep complete ordered paired timings for tail and outlier analysis.
        let paired = zip(before, after).map { "\($0.0):\($0.1)" }.joined(separator: ",")
        print("AOM_LIBRARY_RAW mode=\(label) rows=\(rows.count) pairs_ns=\(paired)")
        before.sort()
        after.sort()
        let median = before.count / 2
        let tail = (before.count * 95 + 99) / 100 - 1
        print("AOM_LIBRARY_BENCH mode=\(label) rows=\(rows.count) pairs=\(before.count) unit=ns old50=\(before[median]) old95=\(before[tail]) new50=\(after[median]) new95=\(after[tail])")
    }

    func testModelAB() {
        for n in [100, 1_000, 10_000] {
            let board = UUID()
            var rows: [ClipboardEntry] = []
            for i in 0..<n {
                let text = "Fixture \(i)"
                let at = date.addingTimeInterval(-Double(60 * 30 * i))
                let pinned: Set<UUID> = i.isMultiple(of: 23) ? [board] : []
                let entry = ClipboardEntry(title: text, text: text, sourceName: "Sample",
                    createdAt: at, pinboardIDs: pinned, items: [["public.utf8-plain-text": Data(text.utf8)]])
                rows.append(entry)
            }
            let ids = rows.map(\.id)
            let page = ClipboardResultSnapshot(rows, revision: 0)
            let first = (0..<101).map { $0 % 31 }
            let middle = (0..<101).map { ($0 % 31) + n / 2 }
            trial("first-warm", rows: rows, ids: ids, snapshot: page, offsets: first, warm: true)
            trial("middle-warm", rows: rows, ids: ids, snapshot: page, offsets: middle, warm: true)
            trial("new-revision-first", rows: rows, ids: ids, snapshot: page, offsets: first, warm: false)
            trial("new-revision-middle", rows: rows, ids: ids, snapshot: page, offsets: middle, warm: false)
            // A distinct result with the same IDs and reverse order is not a cache hit.
            // Include a duplicate to verify first-match semantics and missing-selection fallback.
            var other = Array(rows.reversed())
            other[n - 1].id = other[1].id
            let aa = PriorAgeCache(), bb = ClipboardLibraryAgeCache()
            let otherSnapshot = ClipboardResultSnapshot(other, revision: 0)
            for key in [nil, UUID(), other[1].id, other[n / 2].id] as [UUID?] {
                XCTAssertTrue(old(rows, ids, aa, selected: key, revision: 0)
                    == new(rows, page, bb, selected: key, revision: 0))
                XCTAssertTrue(old(other, nil, aa, selected: key, revision: 0)
                    == new(other, otherSnapshot, bb, selected: key, revision: 0))
            }
        }
    }
}
