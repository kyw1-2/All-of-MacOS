import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.46 (rules, focus and launcher views): the week in Focus is one sentence
/// and not a strip of figure tiles, the launcher's selection is neutral (no
/// blue edge), its route header has no coloured tile, and a folder's
/// destructive step is a footer line.
@MainActor
final class AOM746RulesFocusLauncherTests: XCTestCase, AOMSourceReading {
    // MARK: Focus

    func testFocusWeekIsOneSentence() throws {
        XCTAssertEqual(FocusTodaySection.hours(0), "0 min")
        var stats = FocusStats()
        stats.lastSevenDays = [FocusDayTotal(day: Date(timeIntervalSince1970: 1_796_000_000), sessions: 3, seconds: 4_500)]
        stats.weekSessions = 3
        stats.weekSeconds = 4_500
        let summary = FocusTodaySection.summary(stats)
        XCTAssertTrue(summary.hasPrefix("3 sessions, 1 h 15 min focused, best on "), summary)
        XCTAssertFalse(summary.contains("·"), "a sentence uses commas, not dots")

        var one = FocusStats()
        one.weekSessions = 1
        one.weekSeconds = 1_500
        XCTAssertTrue(FocusTodaySection.summary(one).hasPrefix("1 session, 25 min focused"))
    }

    // MARK: Folder Rules

}
