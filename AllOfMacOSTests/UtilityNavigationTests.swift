import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class UtilityNavigationTests: XCTestCase {
    func testClearFiltersKeepsThePinboardAndHistory() {
        let state = ClipboardPanelState()
        let board = UUID()
        state.board = board
        state.query = "~receipt"
        state.kind = .image
        state.source = "Preview"
        state.recentDays = 7
        state.recentSearches = ["invoice"]
        state.clearLibraryFilters()
        XCTAssertEqual(state.board, board)
        XCTAssertEqual(state.query, "")
        XCTAssertNil(state.kind)
        XCTAssertNil(state.source)
        XCTAssertEqual(state.recentDays, 0)
        XCTAssertEqual(state.recentSearches, ["invoice"])
    }

    func testProcessorRangeNeverCountsMissingSamplesAsZero() {
        let first = SystemCPUChart.Point(secondsAgo: -40, percent: 71.6, run: 0)
        let last = SystemCPUChart.Point(secondsAgo: 0, percent: 18.1, run: 1)
        XCTAssertNil(SystemCPUChart.rangeLabel([]))
        XCTAssertNil(SystemCPUChart.rangeLabel([first]))
        XCTAssertEqual(SystemCPUChart.rangeLabel([first, last]), "Low 18 %, peak 72 %, with gaps")
    }
}
