import XCTest
@testable import AllOfMacOS
@testable import AOMCore

final class ClipboardBatchSpeedTests: XCTestCase {
    private func history(_ n: Int) -> [ClipboardEntry] {
        (0..<n).map { i in
            var entry = ClipboardEntry(title: "item \(i)", items: [])
            entry.burnAfterPaste = i.isMultiple(of: 3)
            return entry
        }
    }

    private func original(_ ids: [UUID], _ entries: [ClipboardEntry]) -> [ClipboardEntry] {
        let indexed = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { indexed[$0] }
    }

    private func once(_ ids: [UUID], _ entries: [ClipboardEntry]) -> [UUID] {
        ids.filter { id in entries.contains { $0.id == id && $0.pastesOnce } }
    }

    func testFirstVersionOrderMissingAndDuplicates() {
        var rows = history(12)
        var changed = rows[1]
        changed.contentRevision = UUID()
        changed.burnAfterPaste = true
        rows.append(changed)
        let ids = [rows[5].id, UUID(), rows[1].id, rows[3].id, rows[5].id, rows[1].id]
        for n in 0...ids.count {
            let selection = Array(ids.prefix(n))
            XCTAssertEqual(ClipboardStore.selection(selection, in: rows).map(\.contentVersion),
                           original(selection, rows).map(\.contentVersion))
            XCTAssertEqual(ClipboardStore.stillOnce(selection, in: rows), once(selection, rows))
        }
    }

    func testChooseOriginalBeforeCopies() {
        var rows = history(6)
        let excluded = rows[0].id
        rows[1].duplicatedFrom = rows[3].id
        rows[2].duplicatedFrom = rows[3].id
        var hashes = Dictionary(uniqueKeysWithValues: rows.map { ($0.id,"a") })
        for (target, expected) in [("a", 3), ("b", 1), ("c", nil)] as [(String, Int?)] {
            if target == "b" { for i in 0...2 { hashes[rows[i].id] = target } }
            XCTAssertEqual(ClipboardStore.deduplicationIndex(in: rows, digests: hashes, digest: target, excluding: excluded), expected)
        }
    }

    func testSelectionAndExpiryCost() {
        let rows = history(3000)
        for indexes in [[1, 3, 8], [10, 1600, 2999], Array(2400..<2700)] {
            let ids = indexes.map { rows[$0].id }
            Speed99.compare("clip-select-3000-end\(indexes.last!)",
                            before: { self.original(ids, rows).map(\.contentVersion) },
                            after: { ClipboardStore.selection(ids, in: rows).map(\.contentVersion) })
        }
        let onceIDs = rows.suffix(300).filter(\.pastesOnce).map(\.id)
        Speed99.compare("clip-once-3000x100", before: { self.once(onceIDs, rows) },
                        after: { ClipboardStore.stillOnce(onceIDs, in: rows) })
    }

    func testCreditCost() {
        let rows = history(3000)
        let hashes = Dictionary(uniqueKeysWithValues: rows.enumerated().map { ($1.id, String($0)) })
        let excluded = rows[0].id
        for key in ["2", "missing"] {
            Speed99.compare("clip-credit-3000-\(key)", before: {
                let matches = rows.indices.filter { rows[$0].id != excluded && hashes[rows[$0].id] == key }
                return matches.first(where: { rows[$0].duplicatedFrom == nil }) ?? matches.first
            }, after: {
                ClipboardStore.deduplicationIndex(in: rows, digests: hashes, digest: key, excluding: excluded)
            })
        }
    }
}
