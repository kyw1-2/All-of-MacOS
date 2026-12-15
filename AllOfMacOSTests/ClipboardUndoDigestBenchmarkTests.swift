import AOMCore
import Foundation
import XCTest
@testable import AllOfMacOS

/// Isolated benchmark branch, not a release suite. Mirrors the restored + live
/// history shape, without a pasteboard, a vault, IO, or timing the SHA-256.
final class ClipboardUndoDigestBenchmarkTests: XCTestCase {
    private typealias Item = (id: UUID, version: UUID, digest: String)
    private typealias Cache = [UUID: String]
    private enum Method: String, CaseIterable {
        case old, fullIndex, requested
    }

    @inline(never)
    private func apply(_ method: Method, _ batch: [Item], _ live: [ClipboardEntry], edited: Bool) -> Cache {
        var cache = Cache()
        switch method {
        case .old:
            if edited {
                // The 8.0.2 ID-only loop is not a valid oracle for edits;
                // use the same linear lookup with revision checks in that case.
                for value in batch where live.first(where: { $0.id == value.id })?.contentVersion == value.version {
                    cache[value.id] = value.digest
                }
            } else {
                for value in batch where live.contains(where: { $0.id == value.id }) {
                    cache[value.id] = value.digest
                }
            }
        case .fullIndex:
            if batch.count == 1 {
                if let first = batch.first, live.first(where: { $0.id == first.id })?.contentVersion == first.version {
                    cache[first.id] = first.digest
                }
            } else {
                let versions = Dictionary(live.lazy.map { ($0.id, $0.contentVersion) }, uniquingKeysWith: { first, _ in first })
                for value in batch where versions[value.id] == value.version { cache[value.id] = value.digest }
            }
        case .requested:
            ClipboardStore.mergeDigests(batch, live: live, into: &cache)
        }
        return cache
    }

    private func measureCase(_ base: [ClipboardEntry], count: Int, edited: Bool) {
        var live = base
        let batch = base.prefix(count).enumerated().map { index, row in
            (id: row.id, version: row.contentVersion, digest: "synthetic-\(index)")
        }
        var expected = Dictionary(uniqueKeysWithValues: batch.map { ($0.id, $0.digest) })
        if edited {
            // A moved copy, newer edit and deletion while work was pending.
            live.swapAt(0, base.count - 1)
            live[1].contentRevision = UUID()
            expected.removeValue(forKey: batch[1].id)
            live[2] = ClipboardEntry(title: "replacement", items: [])
            expected.removeValue(forKey: batch[2].id)
        }
        let unchanged = live.map { ($0.id, $0.contentVersion) }
        func validate(_ output: Cache) {
            XCTAssertTrue(output == expected, "digest ID/value or stale publication mismatch")
            XCTAssertTrue(unchanged.elementsEqual(live, by: { $0.0 == $1.id && $0.1 == $1.contentVersion }),
                          "ordered live revisions changed")
        }

        let forward: [Method] = [.old, .fullIndex, .requested]
        let backward: [Method] = Array(forward.reversed())
        for method in forward { validate(apply(method, batch, live, edited: edited)) }
        var times: [String: [UInt64]] = [:]
        for pass in 0..<8 {
            for method in (pass.isMultiple(of: 2) ? forward : backward) {
                let start = DispatchTime.now().uptimeNanoseconds
                let result = apply(method, batch, live, edited: edited)
                let nanos = DispatchTime.now().uptimeNanoseconds - start
                validate(result)
                times[method.rawValue, default: []].append(nanos)
            }
        }
        let kind = edited ? "reordered-revision-reference" : "prefix-802"
        print("UNDO_AB_NANO n=\(base.count) r=\(count) kind=\(kind) matched=\(expected.count) old=\(times["old"] ?? []) fullIndex=\(times["fullIndex"] ?? []) requested=\(times["requested"] ?? [])")
    }

    func testOrderedDigestPublication() {
        let now = Date(timeIntervalSince1970: 1)
        for n in [1_000, 10_000, 50_000] {
            let base: [ClipboardEntry] = (0..<n).map { i in
                var row = ClipboardEntry(title: "Fixture", createdAt: now, items: [])
                if i.isMultiple(of: 3) { row.contentRevision = UUID() }
                return row
            }
            for restored in [1, 2, 32, 1_000] { measureCase(base, count: restored, edited: false) }
            if n > 1_000 { measureCase(base, count: 5_000, edited: false) }
            measureCase(base, count: 128, edited: true)
        }
    }
}
