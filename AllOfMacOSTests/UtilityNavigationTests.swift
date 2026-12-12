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

    func testPreviewUsesTheNextBreakWithoutStartingATimer() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var timer = FocusTimer()
        timer.completedInCycle = 3
        timer.lastFocusEndedAt = now.addingTimeInterval(-900)
        let plan = timer.plan.applying(.flow)
        let preview = try XCTUnwrap(FocusSchedule(timer: timer, plan: plan, now: now))
        XCTAssertEqual(preview.focusEnd, now.addingTimeInterval(50 * 60))
        XCTAssertEqual(preview.rest, .longBreak)
        XCTAssertEqual(preview.restEnd, now.addingTimeInterval(80 * 60))
        XCTAssertTrue(timer.isIdle)
        XCTAssertEqual(timer.completedInCycle, 3)
        XCTAssertEqual(timer.plan.focusMinutes, 25)

        let later = now.addingTimeInterval(FocusTimer.cycleResetGap)
        let fresh = try XCTUnwrap(FocusSchedule(timer: timer, plan: plan, now: later))
        XCTAssertEqual(fresh.rest, .shortBreak)
        XCTAssertEqual(fresh.restEnd, later.addingTimeInterval(60 * 60))
    }

    func testFocusOnlyAndAlreadyRunning() throws {
        var timer = FocusTimer()
        var plan = timer.plan
        plan.breaksEnabled = false
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let preview = try XCTUnwrap(FocusSchedule(timer: timer, plan: plan, now: now))
        XCTAssertEqual(preview.focusEnd, now.addingTimeInterval(25 * 60))
        XCTAssertNil(preview.rest)
        XCTAssertNil(preview.restEnd)
        _ = timer.start(plan: plan, at: now)
        XCTAssertNil(FocusSchedule(timer: timer, plan: plan, now: now))
    }

    func testProcessorRangeNeverCountsMissingSamplesAsZero() {
        let first = SystemCPUChart.Point(secondsAgo: -40, percent: 71.6, run: 0)
        let last = SystemCPUChart.Point(secondsAgo: 0, percent: 18.1, run: 1)
        XCTAssertNil(SystemCPUChart.rangeLabel([]))
        XCTAssertNil(SystemCPUChart.rangeLabel([first]))
        XCTAssertEqual(SystemCPUChart.rangeLabel([first, last]), "Low 18 %, peak 72 %, with gaps")
    }
}
