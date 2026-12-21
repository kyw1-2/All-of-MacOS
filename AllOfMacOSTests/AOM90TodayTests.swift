import AOMCore
@testable import AllOfMacOS
import XCTest

/// 9.0-e: the Today home (redesign spec, "Today" acceptance criteria).
@MainActor
final class AOM90TodayTests: XCTestCase {
    /// At 980 × 600 the header and three rows fit without scrolling: the
    /// window's content (600 less the toolbar) holds the page top, the 96 pt
    /// header, the board's title and three 52 pt rows.
    func testHeaderAndThreeRowsFitAtTheMinimumWindow() {
        let toolbar: CGFloat = 52
        let boardTitle: CGFloat = 30
        let needed = AOMSpace.pageTop + AOMSize.todayHeader + AOMSpace.x5 + boardTitle + AOMSpace.x1
            + AOMSize.boardRow * 3 + AOMSpace.x1 * 2
        XCTAssertLessThanOrEqual(needed, 600 - toolbar)
        // The ribbon steps aside below 900 pt, so it never pushes the rows down there.
        XCTAssertFalse(AOMDayRibbon.shows(width: 899))
    }

    func testSpecSizes() {
        XCTAssertEqual(AOMSize.todayHeader, 96)
        XCTAssertEqual(AOMSize.dayRibbon, 64)
        XCTAssertEqual(AOMSize.boardRow, 52)
        XCTAssertEqual(AOMSize.boardRowLimit, AOMTodayBoard.todayLimit)
        XCTAssertEqual(AOMTodayBoard.todayLimit, 6)
    }

    func testStatusIsAlwaysAWord() {
        XCTAssertEqual(AOMHomeView.todayStatus(.running(on: 11, total: 13, automations: 2, last: nil)), "Running")
        XCTAssertEqual(AOMHomeView.todayStatus(.paused(detail: nil)), "Paused")
        XCTAssertEqual(AOMHomeView.modulesOn(.running(on: 11, total: 13, automations: 2, last: nil)), 11)
        XCTAssertEqual(AOMHomeView.modulesOn(.paused(detail: nil)), 0)
        for status in AOMBoardItem.Status.allCases { XCTAssertFalse(status.word.isEmpty) }
    }

    func testGreetingFollowsTheHour() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        let day = calendar.date(from: DateComponents(year: 2026, month: 12, day: 21))!
        XCTAssertEqual(WorkspaceGreeting.greeting(at: day.addingTimeInterval(9 * 3600), calendar: calendar), "Good morning")
        XCTAssertEqual(WorkspaceGreeting.greeting(at: day.addingTimeInterval(14 * 3600), calendar: calendar), "Good afternoon")
        XCTAssertEqual(WorkspaceGreeting.greeting(at: day.addingTimeInterval(22 * 3600), calendar: calendar), "Good evening")
    }

    /// Previews show sample events, never the person's calendar.
    func testPreviewSamplesAreFixed() {
        let now = Date(timeIntervalSince1970: 1_766_300_000)
        let events = AOMTodaySource.sampleEvents(now: now)
        XCTAssertEqual(events.count, 4)
        XCTAssertTrue(events.contains { $0.title == "English class" })
        XCTAssertEqual(AOMTodaySource.samplePins(now: now).first?.name, "Final video")
    }
}
