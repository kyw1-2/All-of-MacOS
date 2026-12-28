import AOMCore
import XCTest
@testable import AllOfMacOS

@MainActor
final class VisiblePrefix911Tests: XCTestCase {
    func testBothScopesApplyVisibilityBeforeTheirLimit() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let a = UUID(), b = UUID()
        var rows = [ClipboardEntry]()
        for i in 0..<3000 {
            var row = ClipboardEntry(title: "Item \(i)", items: [])
            if i % 2 == 0 { row.pinboardIDs.insert(a) }
            if i % 3 == 0 { row.pinboardIDs.insert(b) }
            if i % 5 == 1 { row.expiresAt = now }
            rows.append(row)
        }
        for hidden: Set<UUID> in [[], [a], [a, b]] {
            for limit in [3, 20] {
                func old() -> [ClipboardEntry] {
                    let visible = ClipboardStore.withoutLocked(rows, locked: hidden)
                    if limit == 3 { return AOMMenuBarPanelClips.rows(visible, now: now) }
                    return Array(visible.prefix(limit))
                }
                func new() -> [ClipboardEntry] {
                    ClipboardStore.visiblePrefix(rows, locked: hidden, limit: limit, unexpiredAt: limit == 3 ? now : nil)
                }
                XCTAssertEqual(old(), new())
                if hidden.count == 1 {
                    Speed99.compare("visible-prefix-\(limit)-3000-locked", before: old, after: new)
                }
            }
        }
        XCTAssertTrue(ClipboardStore.visiblePrefix(Array(rows.prefix(1)), locked: [b], limit: 3, unexpiredAt: now).isEmpty)
    }
}
