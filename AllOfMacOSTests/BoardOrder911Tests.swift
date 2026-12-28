import AOMCore
import XCTest
@testable import AllOfMacOS

final class BoardOrder911Tests: XCTestCase {
    private func previous(_ entries: [ClipboardEntry], _ order: [UUID]) -> [ClipboardEntry] {
        let positions = Dictionary(order.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        return entries.enumerated().sorted {
            let left = positions[$0.element.id] ?? (order.count + $0.offset)
            let right = positions[$1.element.id] ?? (order.count + $1.offset)
            return left < right
        }.map(\.element)
    }

    func testPinsKeepTheirOrderAcrossSearches() {
        var rows = (0..<3000).map { ClipboardEntry(title: "Item \($0)", items: []) }
        rows[13].id = rows[3].id
        rows[67].id = rows[3].id
        rows[11].id = rows[7].id
        let order = (0..<3000).map { rows[($0 * 787) % 3000].id }
        for ids in [[], [UUID()], [rows[3].id, UUID(), rows[3].id], order, Array(order.reversed())] {
            let board = ClipboardPinboard(name: "Board", itemOrder: ids)
            for slice in [rows, Array(rows.prefix(14)), [], [rows[7]]] {
                XCTAssertEqual(ClipboardStore.ordered(slice, board: board.id, boards: [board]), previous(slice, ids))
            }
        }
        let board = ClipboardPinboard(name: "Board", itemOrder: order)
        for slice in [rows, Array(rows.prefix(30))] {
            Speed99.compare("board-\(slice.count)-of-3000", before: {
                self.previous(slice, order)
            }, after: {
                ClipboardStore.ordered(slice, board: board.id, boards: [board])
            })
        }
    }
}
