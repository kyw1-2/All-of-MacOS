import AOMCore
import XCTest
@testable import AllOfMacOS

@MainActor
final class PanelExpiry911Tests: XCTestCase {
    private func previous(_ entries: [ClipboardEntry], _ date: Date, _ interval: TimeInterval) -> Int {
        return entries.reduce(0) { count, entry in
            guard let expiry = entry.expiresAt else { return count + (entry.pastesOnce ? 1 : 0) }
            return count + (expiry.timeIntervalSince(date) <= interval ? 1 : 0)
        }
    }

    func testExpiryCountsTrackTimeEditsAndPasteOnce() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        var rows = (0..<3000).map { i in
            var row = ClipboardEntry(title: "Item \(i)", items: [])
            if i % 30 == 0 { row.expiresAt = now.addingTimeInterval(Double(i * 4)) }
            row.burnAfterPaste = i % 100 == 0
            return row
        }
        var counter = ClipboardStore.ExpiryCounts()
        for revision in 0...2 {
            rows[1].expiresAt = revision == 0 ? now : nil
            rows[2].burnAfterPaste = revision == 2
            for shift: TimeInterval in [0, 1200, -600, 7200] {
                let date = now.addingTimeInterval(shift)
                for look: TimeInterval in [0, 3600, 86400] {
                    XCTAssertEqual(counter.count(rows, revision: revision, at: date, within: look), previous(rows, date, look))
                }
            }
        }
        let large = rows + rows + rows + rows
        XCTAssertEqual(counter.count(large, revision: 3, at: now, within: 3600), previous(large, now, 3600))
        let times = (0..<20).map { now.addingTimeInterval(Double($0)) }
        Speed99.compare("panel-expiry-3000-first", before: { self.previous(rows, now, 3600) }, after: {
            var fresh = ClipboardStore.ExpiryCounts()
            return fresh.count(rows, revision: 4, at: now, within: 3600)
        })
        Speed99.compare("panel-expiry-3000-x20", before: { times.map { self.previous(rows, $0, 3600) } },
                        after: { times.map { counter.count(rows, revision: 4, at: $0, within: 3600) } })
    }
}
