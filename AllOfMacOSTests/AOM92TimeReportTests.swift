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
}
