@testable import AllOfMacOS
import XCTest

/// 9.2 (the 9.1 review, item 14): a report whose window was covered threw its
/// finished days away and showed short sums while it read them again.
@MainActor
final class AOM92TimeReportTests: XCTestCase {
    func testACoveredReportKeepsItsDays() async {
        let tracker = TimeTracker.shared
        await tracker.readPastDays(7)
        XCTAssertEqual(tracker.unreadDays(7), 0)
        tracker.reportShows(false, keeping: 0.05)
        tracker.reportShows(true)
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(tracker.unreadDays(7), 0, "back in a moment: nothing is read again")
        tracker.reportShows(false, keeping: 0.05)
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertGreaterThan(tracker.unreadDays(7), 0, "out of sight for long: the days are let go")
        await tracker.readPastDays(7)
        XCTAssertEqual(tracker.unreadDays(7), 0)
    }

    // MARK: Re-review 13-1

    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func ledger(_ samples: [(seconds: Double, app: String, title: String?)]) -> TimeLedger {
        var ledger = TimeLedger()
        for sample in samples {
            ledger.record(bundleID: sample.app, app: sample.app, title: sample.title, at: start.addingTimeInterval(sample.seconds), idle: false)
        }
        return ledger
    }

    func testATitleThatKeepsChangingIsStillTimeWithItsApp() {
        let player = ledger(stride(from: 0.0, through: 3_600, by: 5).map { ($0, "player", "Song \($0)") })
        XCTAssertEqual(TimeReport.total(player.kept), 3_600)
        XCTAssertLessThanOrEqual(player.segments.count, 2, "the day's list doesn't grow with it")
        // A title that stays gets a row of its own.
        let mixed = ledger((0..<4).map { (Double($0) * 5, "a", "x\($0)") } + (4...10).map { (Double($0) * 5, "a", "Report") })
        XCTAssertEqual(TimeReport.total(mixed.kept), 50)
        XCTAssertEqual(mixed.kept.last?.title, "Report")
    }

    func testAGlanceAtAnotherAppIsNobodysTime() {
        let work = (0...6).map { (Double($0) * 5, "editor", "doc" as String?) }
        let after = (8...12).map { (Double($0) * 5, "editor", "doc" as String?) }
        let day = ledger(work + [(35, "chat", nil)] + after)
        XCTAssertEqual(day.kept.map(\.bundleID), ["editor", "editor"])
        XCTAssertEqual(TimeReport.total(day.kept), 30 + 25, "the five seconds of the glance aren't the editor's")
    }

    func testTimeAsleepIsNotTimeWithTheAppInFront() {
        let night = ledger((0...6).map { (Double($0) * 5, "editor", nil) } + [(28_800, "editor", nil), (28_805, "editor", nil), (28_810, "editor", nil)])
        XCTAssertEqual(TimeReport.total(night.kept), 40)
    }
}
