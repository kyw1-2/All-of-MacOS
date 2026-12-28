import AOMCore
import XCTest
@testable import AllOfMacOS

final class HistoryPage911Tests: XCTestCase {
    private func previous(_ visible: [ClipboardEntry], search: ClipboardSearchQuery?,
                          boards: [ClipboardPinboard], kind: ClipboardEntry.Kind?) -> [ClipboardEntry] {
        let matching = search.map { query in
            visible.lazy.filter { query.matches($0, boards: boards) }
        }
        // 7.2 (report 05 §3-E): the kind filter of the chips (⇥).
        let source: LazyFilterSequence<[ClipboardEntry]> = matching
            ?? visible.lazy.filter { _ in true }
        let entries: [ClipboardEntry] = Array(source.filter { kind == nil || $0.kind == kind }.prefix(300))
        return entries
    }

    func testHistoryPageMatchesThePriorFilter() {
        let board = ClipboardPinboard(name: "Work")
        let boards = [board]
        let rows = (0..<3000).map { i in
            ClipboardEntry(title: i % 5 == 0 ? "Work \(i)" : "Note", kind: i % 20 == 0 ? .image : .text,
                           pinboardIDs: i % 3 == 0 ? [board.id] : [], items: [])
        }
        for q in ["", "work", "board:work -note", "type:image", "missing"] {
            let search = q.isEmpty ? nil : ClipboardSearchQuery(q, boards: boards)
            for kind: ClipboardEntry.Kind? in [nil, .image, .text] {
                func old() -> [ClipboardEntry] { previous(rows, search: search, boards: boards, kind: kind) }
                func new() -> [ClipboardEntry] { QuickCommandPalette.historyPage(rows, search: search, boards: boards, kind: kind) }
                XCTAssertEqual(old(), new())
                if q == "work", kind != .text {
                    Speed99.compare("clip-page-3000-\(kind?.rawValue ?? "any")", before: old, after: new)
                }
            }
        }
    }

    private final class Action {}
    private final class WeakRef {
        weak var action: Action?
        init(_ action: Action) { self.action = action }
    }

    func testOnlyTwoPagesOfActionsStayAlive() {
        let cache = PaletteResultsCache()
        let key = PaletteResultsCache.ClipKey(revision: 1, minute: 5, pasteTitle: "Copy", target: nil)
        var old: [UUID: QuickCommandPalette.PaletteItem] = [:]
        var earlier: [WeakRef] = [], current: [WeakRef] = []
        func row(_ entry: ClipboardEntry, _ refs: inout [WeakRef]) -> QuickCommandPalette.PaletteItem {
            let token = Action()
            refs.append(WeakRef(token))
            return .init(id: entry.title, title: entry.title, subtitle: "", icon: "doc", section: .clipboard,
                         primary: .init(title: "Copy") { withExtendedLifetime(token) {} })
        }
        for page in 0..<10 {
            let entries = (0..<300).map { ClipboardEntry(title: "\(page)-\($0)", items: []) }
            for entry in entries { old[entry.id] = row(entry, &earlier) }
            let ids = cache.rows(for: entries, key: key) { row($0, &current) }.map(\.id)
            XCTAssertEqual(ids, entries.compactMap { old[$0.id]?.id })
            _ = cache.rows(for: entries, key: key) { XCTFail("rebuilt current page"); return row($0, &current) }
        }
        withExtendedLifetime((cache, old)) {
            let a = earlier.filter { $0.action != nil }.count
            let b = current.filter { $0.action != nil }.count
            print("PROBE clip-actions before=\(a) after=\(b)")
            XCTAssertEqual(a, 3000)
            XCTAssertEqual(b, 600)
        }
    }
}
