import AppKit
import SwiftUI
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class ClipboardLibraryInteractionTests: XCTestCase {
    func testOneSelectionBarKeepsGalleryAndListCommandsWithoutCopyingAnything() {
        for gallery in [true, false] {
            var calls: [String] = []
            let actions = ClipboardStudioView.selectionActions(gallery: gallery, copy: { plain in
                calls.append(plain ? "plain" : "copy")
            }, preview: { calls.append("preview") }, queue: { calls.append("queue") })
            XCTAssertTrue(calls.isEmpty)
            XCTAssertEqual(actions.first?.keysText, "⌘↩")
            XCTAssertEqual(actions.prefix(3).map(\.id), ["clip.copy", gallery ? "clip.preview" : "clip.plain", "clip.stack.add"])
            XCTAssertEqual(AOMActionBarModel.overflowActions(actions).map(\.id), gallery ? ["clip.plain"] : [])
            XCTAssertEqual(Set(actions.map(\.id)).count, actions.count)
            for action in actions { action.run() }
            XCTAssertEqual(calls, gallery ? ["copy", "preview", "queue", "plain"] : ["copy", "plain", "queue"])
        }
    }

    func testClearFiltersLeavesTheQueryBoardAndQueueIntact() {
        let state = ClipboardPanelState()
        let board = UUID(), queued = UUID()
        let typed = #"  board:"Project Notes" from:Mail type:text -draft "회의 메모"  "#
        state.board = board
        state.query = typed
        state.source = "Notes"
        state.kind = .image
        state.recentDays = -7
        state.queueSelection([queued])
        XCTAssertEqual(state.searchRelief, .filters)
        state.clear(.filters)
        XCTAssertFalse(state.hasFacetFilters)
        XCTAssertEqual(state.query, typed)
        XCTAssertEqual(state.board, board)
        XCTAssertEqual(state.searchRelief, .search)
        state.clear(.search)
        XCTAssertNil(state.searchRelief)
        XCTAssertEqual(state.board, board)
        XCTAssertEqual(state.stack, [queued])
        XCTAssertEqual(state.stackRouting, .manual)
    }

    func testTransientScopeNeverWidensSavedPreferencesOrLeaksToAnotherBoard() async {
        let store = ClipboardStore()
        await store.ready()
        let a = store.createBoard(name: "Work").id, b = store.createBoard(name: "Home").id
        let state = ClipboardPanelState()
        store.settings.searchesAllLists = true
        state.board = a
        state.query = "회의록"
        state.source = "Notes"
        XCTAssertTrue(state.searchesAllLists(in: store))
        state.setBoardOnly(true, expecting: a, in: store)
        state.query += " 2026"
        XCTAssertEqual(state.scopeBoard(in: store), a)
        XCTAssertEqual(state.source, "Notes")
        XCTAssertTrue(store.settings.searchesAllLists)
        state.board = b
        state.setBoardOnly(true, expecting: a, in: store)
        XCTAssertTrue(state.searchesAllLists(in: store))
        state.setBoardOnly(true, expecting: b, in: store)
        XCTAssertEqual(state.scopeBoard(in: store), b)
        state.clear(.search)
        XCTAssertEqual(state.scopeBoard(in: store), b)
        state.query = "New search"
        XCTAssertTrue(state.searchesAllLists(in: store))
        store.settings.searchesAllLists = false
        state.setBoardOnly(false, expecting: b, in: store)
        XCTAssertFalse(state.searchesAllLists(in: store))
        XCTAssertEqual(state.scopeBoard(in: store), b)
    }

    func testNarrowingSearchRejectsOutstandingCrossBoardResultsAndRetainsWords() async throws {
        let store = ClipboardStore()
        await store.ready()
        store.settings.searchesAllLists = true
        let board = store.createBoard(name: "Notes").id
        let first = try XCTUnwrap(store.createTextItem("Meeting agenda"))
        store.pin(entryID: first.id, boardID: board)
        let other = try XCTUnwrap(store.createTextItem("Meeting minutes"))
        let state = ClipboardPanelState()
        state.board = board
        state.query = "meeting"
        state.kind = .text
        state.selectNeighbor(at: 0, in: store)
        state.setBoardOnly(true, expecting: board, in: store)
        XCTAssertNil(state.displayedSnapshot(in: store))
        XCTAssertTrue(state.displayedIDs.isEmpty)
        let deadline = ContinuousClock.now + .seconds(5)
        while state.isSearchPending {
            if ContinuousClock.now >= deadline { throw POSIXError(.ETIMEDOUT) }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(state.displayedIDs, [first.id])
        XCTAssertTrue(state.selected.isEmpty)
        state.setBoardOnly(false, expecting: board, in: store)
        XCTAssertNil(state.displayedSnapshot(in: store))
        while state.isSearchPending {
            if ContinuousClock.now >= deadline { throw POSIXError(.ETIMEDOUT) }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(Set(state.displayedIDs), [first.id, other.id])
        XCTAssertEqual(state.board, board)
        XCTAssertEqual(state.query, "meeting")
        XCTAssertEqual(state.kind, .text)
    }

    func testClearingTheFieldDoesNotChangeToolbarFilters() {
        let state = ClipboardPanelState()
        state.query = "의미: 영수증"
        state.source = "Preview"
        state.kind = .image
        state.recentDays = -1
        state.clear(.search)
        XCTAssertEqual(state.query, "")
        XCTAssertEqual(state.source, "Preview")
        XCTAssertEqual(state.kind, .image)
        XCTAssertEqual(state.recentDays, -1)
        XCTAssertEqual(state.searchRelief, .filters)
    }

    func testGalleryGridAndCursorUseTheSameCompactPitch() {
        for (width, expected) in [(698, 4), (1038, 5)] {
            let layout = ClipboardBoardCursor.libraryLayout(width: CGFloat(width))
            XCTAssertEqual(layout.columns, expected)
            XCTAssertGreaterThanOrEqual(layout.side, 164)
            let occupied = layout.side * CGFloat(expected) + ClipboardBoardCursor.libraryGap * CGFloat(expected - 1)
            XCTAssertLessThanOrEqual(occupied, CGFloat(width))
            XCTAssertEqual(ClipboardBoardCursor.destination(.downArrow, from: 0, count: 15,
                                                            columns: layout.columns), expected)
            XCTAssertEqual(ClipboardBoardCursor.destination(.downArrow, from: expected - 1, count: expected + 1,
                                                            columns: layout.columns), expected)
        }
        XCTAssertEqual(ClipboardBoardCursor.libraryLayout(width: 0).columns, 1)
    }

    func testListEmphasisIsLiteralAndNeverRevealsAConcealedTitle() {
        let terms = ClipboardCardTitle.highlightTerms(#"from:Mail board:"Project Notes" -skip "회의 메모" cafe"#)
        XCTAssertEqual(terms, ["회의 메모", "cafe"])
        XCTAssertEqual(ClipboardCardTitle.highlightTerms("~ trip ideas"), [])
        let entry = ClipboardEntry(title: "Café 회의 메모", text: "Café 회의 메모", items: [])
        let label = ClipboardCardTitle.list(entry, matching: terms)
        XCTAssertEqual(String(label.characters), "Café 회의 메모")
        XCTAssertTrue(label.runs.contains { $0.inlinePresentationIntent == .stronglyEmphasized })

        let preferences = ClipboardPreferences.shared
        let old = preferences.concealSecrets
        preferences.concealSecrets = true
        defer { preferences.concealSecrets = old }
        let sample = "deploy token ghp_" + String(repeating: "a1", count: 12)
        let secret = ClipboardEntry(title: sample, text: sample, items: [])
        let concealed = ClipboardCardTitle.list(secret, matching: ["deploy"])
        XCTAssertEqual(String(concealed.characters), ClipboardSecretDisplay.rowLabel)
        XCTAssertFalse(concealed.runs.contains { $0.inlinePresentationIntent != nil })
    }

    func testChangingFiltersCancelsDeferredSelectionEvenIfTheQueryReturns() async throws {
        let store = ClipboardStore()
        await store.ready()
        let sample = try XCTUnwrap(store.createTextItem("Sample meeting notes"))
        let state = ClipboardPanelState()
        state.query = "meeting"
        state.kind = .text
        state.selectNeighbor(at: 0, in: store)
        XCTAssertTrue(state.isSearchPending)
        state.clear(.filters)
        _ = state.displayedResults(in: store)
        XCTAssertTrue(state.displayedIDs.isEmpty)
        state.kind = .text
        _ = state.displayedResults(in: store)
        let deadline = ContinuousClock.now + .seconds(5)
        while state.isSearchPending {
            if ContinuousClock.now >= deadline { throw POSIXError(.ETIMEDOUT) }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(state.displayedIDs, [sample.id])
        XCTAssertTrue(state.selected.isEmpty)
        XCTAssertNil(state.keyboardScrollTarget)
    }
}
