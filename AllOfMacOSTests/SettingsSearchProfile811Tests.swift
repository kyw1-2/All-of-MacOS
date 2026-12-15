import Foundation
import SwiftUI
import XCTest
@testable import AllOfMacOS

// CI-only measurement. Original index copied from 99b8a111; only its type
// name changes. Both variants share the unchanged Query and IndexedRow.
extension SettingsSearch {
    struct OriginalIndex811 {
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

@MainActor
final class SettingsSearchProfile811Tests: XCTestCase {
    private struct Trial {
        let queryNS: UInt64
        let movesNS: UInt64
        let initial: [String]
        let final: [String]
        let trail: [String]
    }
    private let moves = 128
    private let query = "런처"

    /// Ordinary search input and an up/down traversal of the result list.
    /// Indexing takes place before the first query in *both* windows.
    /// This excludes UI drawing, focus management, scrolling and key dispatch.
    private func trial(_ sections: () -> [SettingsSectionGroup]) -> Trial {
        let start = DispatchTime.now().uptimeNanoseconds
        var hits = sections().flatMap(\.items)
        var selected = SettingsSearchNavigation.row(in: hits, selected: nil)?.id
        let queryNS = DispatchTime.now().uptimeNanoseconds - start
        let initial = hits.map(\.id)
        var trail: [String] = []
        trail.reserveCapacity(moves)
        var direction = 1
        let then = DispatchTime.now().uptimeNanoseconds
        for _ in 0..<moves {
            if selected == hits.last?.id { direction = -1 }
            if selected == hits.first?.id { direction = 1 }
            selected = SettingsSearchNavigation.row(in: hits, selected: selected, step: direction)?.id
            hits = sections().flatMap(\.items)
            trail.append(SettingsSearchNavigation.row(in: hits, selected: selected)?.id ?? "")
        }
        let movesNS = DispatchTime.now().uptimeNanoseconds - then
        return Trial(queryNS: queryNS, movesNS: movesNS, initial: initial, final: hits.map(\.id), trail: trail)
    }

    func testColdSearchAndArrowPath() {
        let items = SettingsCatalog.items(sheet: .constant(nil))
        var checksum = 0
        for round in -2..<21 {
            let previous = SettingsSearch.OriginalIndex811(items)
            let current = SettingsSearch.WindowIndex(items)
            let before = { previous.sections(query: self.query, category: .general) }
            let after = { current.results(query: self.query, category: .general, scope: nil).sections }
            let a: Trial, b: Trial
            if round.isMultiple(of: 2) {
                a = trial(before)
                b = trial(after)
            } else {
                b = trial(after)
                a = trial(before)
            }
            XCTAssertGreaterThan(a.initial.count, 2)
            XCTAssertEqual(a.initial.first, "launcherShortcut")
            XCTAssertEqual(a.initial, b.initial)
            XCTAssertEqual(a.initial, a.final)
            XCTAssertEqual(b.initial, b.final)
            XCTAssertEqual(a.trail, b.trail)
            XCTAssertEqual(Set(a.trail), Set(a.initial))
            XCTAssertEqual(current.rankingPasses, 1)
            for (position, id) in b.trail.enumerated() {
                checksum &+= (position + 1) &* id.utf8.reduce(0) { $0 + Int($1) }
            }
            if round >= 0 {
                print("AOM811_PALETTE round=\(round) rows=\(items.count) hits=\(a.initial.count) moves=\(moves) oldColdNS=\(a.queryNS) newColdNS=\(b.queryNS) oldMovesNS=\(a.movesNS) newMovesNS=\(b.movesNS) scans=\(moves + 1):\(current.rankingPasses)")
            }
        }
        XCTAssertGreaterThan(checksum, 0)
        print("AOM811_PALETTE checksum=\(checksum)")
    }
}
