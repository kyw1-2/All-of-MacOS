import SwiftUI
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class ClipboardBoardNavigationTests: XCTestCase {
    func testColumnBreakpointsIncludeOnlyInternalGaps() {
        XCTAssertEqual(ClipboardBoardCursor.columns(width: 100, side: 232, gap: 24), 1)
        XCTAssertEqual(ClipboardBoardCursor.columns(width: 487, side: 232, gap: 24), 1)
        XCTAssertEqual(ClipboardBoardCursor.columns(width: 488, side: 232, gap: 24), 2)
        XCTAssertEqual(ClipboardBoardCursor.columns(width: 744, side: 232, gap: 24), 3)
    }

    func testRegularAndCompactCardSizesMatchTheKeyboardGrid() {
        let compact = ClipboardBoardCursor.layout(width: 698, gap: 24)
        XCTAssertEqual(compact.columns, 3)
        XCTAssertEqual(compact.side, 216)
        let wide = ClipboardBoardCursor.layout(width: 1038, gap: 24)
        XCTAssertEqual(wide.columns, 4)
        XCTAssertEqual(wide.side, 232)
    }

    func testCursorLandsOnTheShortLastRowAndStopsAtTheEdges() {
        func move(_ key: KeyEquivalent, _ index: Int?) -> Int? {
            ClipboardBoardCursor.destination(key, from: index, count: 7, columns: 3)
        }
        XCTAssertEqual(move(.downArrow, nil), 0)
        XCTAssertEqual(move(.upArrow, 2), 2)
        XCTAssertEqual(move(.downArrow, 2), 5)
        XCTAssertEqual(move(.downArrow, 5), 6)
        XCTAssertEqual(move(.downArrow, 6), 6)
        XCTAssertEqual(move(.rightArrow, 6), 6)
        XCTAssertEqual(move(.leftArrow, 0), 0)
        XCTAssertEqual(move(.upArrow, 6), 3)
        XCTAssertEqual(move(.end, nil), 6)
        XCTAssertEqual(move(.home, 5), 0)
        XCTAssertEqual(move(.rightArrow, 45), 0)
        XCTAssertEqual(ClipboardBoardCursor.destination(.leftArrow, from: 2, count: 7, columns: 3, rtl: true), 3)
        XCTAssertNil(ClipboardBoardCursor.destination(.end, from: nil, count: 0, columns: 1))
    }

    func testDisplayedIDsFollowTheCurrentHistoryAndNeverExposePendingResults() async throws {
        let store = ClipboardStore()
        await store.ready()
        let state = ClipboardPanelState()
        let first = try XCTUnwrap(store.createTextItem("Board sample"))
        XCTAssertEqual(state.displayedResults(in: store).map(\.id), [first.id])
        XCTAssertEqual(state.displayedIDs, [first.id])
        _ = try XCTUnwrap(store.createTextItem("Second sample"))
        let current = state.displayedResults(in: store).map(\.id)
        XCTAssertEqual(state.displayedIDs, current)
        XCTAssertEqual(current.count, 2)
        state.kind = .image
        XCTAssertTrue(state.displayedResults(in: store).isEmpty)
        XCTAssertTrue(state.displayedIDs.isEmpty)
        state.clearLibraryFilters()
        _ = state.displayedResults(in: store)
        XCTAssertEqual(state.displayedIDs, current)
        state.query = "sample"
        _ = state.displayedResults(in: store)
        XCTAssertTrue(state.isSearchPending)
        XCTAssertTrue(state.displayedIDs.isEmpty)
        state.clearLibraryFilters()
        _ = state.displayedResults(in: store)
        XCTAssertEqual(state.displayedIDs, current)
    }

    func testResetKeepsThePinboardOpen() {
        let state = ClipboardPanelState()
        let board = UUID()
        state.board = board
        state.query = "notes"
        state.source = "Notes"
        state.kind = .text
        state.recentDays = -7
        state.clearLibraryFilters()
        XCTAssertEqual(state.board, board)
        XCTAssertEqual(state.query, "")
        XCTAssertNil(state.source)
        XCTAssertNil(state.kind)
        XCTAssertEqual(state.recentDays, 0)
    }
}
