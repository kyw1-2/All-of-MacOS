import AOMCore
@testable import AllOfMacOS
import XCTest

/// 9.0-e: the Today home (redesign spec, "Today" acceptance criteria).
@MainActor
final class AOM90TodayTests: XCTestCase {
    /// At the minimum window the page has one column; the wide one puts
    /// Focus and This Mac beside the board, which keeps room for its rows.
    func testColumnsLeaveTheBoardRoom() {
        let widest = AOMSize.contentMaxWidth - AOMSize.todaySide - AOMSpace.x4
        XCTAssertGreaterThan(widest, AOMSize.todaySide)
        XCTAssertGreaterThan(AOMSize.todayTwoColumns - AOMSize.todaySide - AOMSpace.x4, 440)
        XCTAssertEqual(AOMSize.boardRow, 52)
        XCTAssertEqual(AOMTodayBoard.todayLimit, 6)
    }

    /// White type reads on the sky at every hour: 4.5:1 where the greeting
    /// is and, over its dark well, where the ribbon's hours are.
    func testWhiteReadsOnTheSkyAtEveryHour() {
        let white = AOMRGB(1, 1, 1)
        for step in 0...96 {
            let hour = Double(step) / 4
            let sky = AOMDaySky.at(hour: hour)
            XCTAssertGreaterThanOrEqual(AOMColorMath.contrast(white, sky.top), 4.5, "greeting at \(hour)")
            let well = AOMRGB(sky.bottom.r * 0.68, sky.bottom.g * 0.68, sky.bottom.b * 0.68)
            XCTAssertGreaterThanOrEqual(AOMColorMath.contrast(white, well), 4.5, "ribbon at \(hour)")
            XCTAssertTrue((0...1).contains(sky.x) && (0...1).contains(sky.y), "the sun or moon stays on the card at \(hour)")
        }
    }

    func testSkyFollowsTheDay() {
        XCTAssertEqual(AOMDaySky.at(hour: 2).phase, .night)
        XCTAssertEqual(AOMDaySky.at(hour: 7).phase, .dawn)
        XCTAssertEqual(AOMDaySky.at(hour: 12).phase, .day)
        XCTAssertEqual(AOMDaySky.at(hour: 17.5).phase, .golden)
        XCTAssertEqual(AOMDaySky.at(hour: 23).phase, .night)
        XCTAssertTrue(AOMDaySky.at(hour: 12).isSun)
        XCTAssertFalse(AOMDaySky.at(hour: 23).isSun)
        XCTAssertEqual(AOMDaySky.at(hour: 12).starlight, 0)
        XCTAssertEqual(AOMDaySky.at(hour: 1).starlight, 1)
        XCTAssertEqual(AOMDaySky.at(hour: .nan).phase, .day, "a broken clock reads as noon")
        XCTAssertEqual(AOMDaySky.stars.count, 56)
    }

    /// "in 5 min", "in 2 h 20 min"; nothing for a date, a running or a past row.
    func testCountdownWords() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 9))!
        func item(_ minutes: Double, _ status: AOMBoardItem.Status = .planned, allDay: Bool = false) -> AOMBoardItem {
            AOMBoardItem(id: "a", kind: .event, date: now.addingTimeInterval(minutes * 60), title: "A", status: status, allDay: allDay)
        }
        XCTAssertEqual(AOMTodayBoard.countdown(to: item(5), now: now, calendar: calendar), "in 5 min")
        XCTAssertEqual(AOMTodayBoard.countdown(to: item(120), now: now, calendar: calendar), "in 2 h")
        XCTAssertEqual(AOMTodayBoard.countdown(to: item(140), now: now, calendar: calendar), "in 2 h 20 min")
        XCTAssertNil(AOMTodayBoard.countdown(to: item(5, .now), now: now, calendar: calendar))
        XCTAssertNil(AOMTodayBoard.countdown(to: item(5, allDay: true), now: now, calendar: calendar))
        XCTAssertNil(AOMTodayBoard.countdown(to: item(24 * 60), now: now, calendar: calendar))
    }

    // MARK: Mac Health

    func testHealthyMacScoresFullMarks() {
        let health = AOMMacHealth.assess(.init(diskFree: 0.4, memoryPressure: 1, thermal: 0, batteryHealth: 95, uptime: 86_400))
        XCTAssertEqual(health.score, 100)
        XCTAssertEqual(health.word, "Excellent")
        XCTAssertTrue(health.findings.isEmpty)
        // A Mac without a battery loses nothing for it.
        XCTAssertEqual(AOMMacHealth.assess(.init(diskFree: 0.4)).score, 100)
    }

    /// Every point lost is explained, the costliest first, and never below 0.
    func testHealthExplainsEveryPoint() {
        let health = AOMMacHealth.assess(.init(diskFree: 0.03, memoryPressure: 4, thermal: 3, batteryHealth: 60, uptime: 40 * 86_400))
        XCTAssertEqual(health.findings.map(\.area), [.storage, .memory, .heat, .battery, .uptime])
        XCTAssertEqual(health.score, 0)
        XCTAssertEqual(health.word, "Needs attention")
        XCTAssertTrue(health.findings.allSatisfy { !$0.title.isEmpty && !$0.detail.isEmpty })
        let fair = AOMMacHealth.assess(.init(diskFree: 0.08, memoryPressure: 2))
        XCTAssertEqual(fair.score, 100 - fair.findings.reduce(0) { $0 + $1.points })
        XCTAssertEqual(fair.word, "Fair")
    }

    func testStatusIsAlwaysAWord() {
        XCTAssertEqual(WorkspaceHeroState.running(on: 11).line, "11 modules on")
        XCTAssertEqual(WorkspaceHeroState.running(on: 1).line, "1 module on")
        XCTAssertEqual(WorkspaceHeroState.paused(detail: nil).line, "Paused")
        XCTAssertEqual(WorkspaceHeroState.blocked(.accessibility, count: 2).line, "Needs access")
        XCTAssertTrue(WorkspaceHeroState.running(on: 0).isRunning)
        XCTAssertTrue(WorkspaceHeroState.blocked(.accessibility, count: 1).isBlocked)
        for status in AOMBoardItem.Status.allCases { XCTAssertFalse(status.word.isEmpty) }
    }

    /// One row, or two where a row holds few; Show All appears only when
    /// something is folded away.
    func testQuickActionsFillWholeRows() {
        XCTAssertEqual(AOMTodayActions<EmptyView>.columns(width: 1_040), 6)
        XCTAssertEqual(AOMTodayActions<EmptyView>.columns(width: 700), 4)
        XCTAssertEqual(AOMTodayActions<EmptyView>.columns(width: 200), 2)
        XCTAssertEqual(AOMTodayActions<EmptyView>.foldedCount(columns: 6), 6)
        XCTAssertEqual(AOMTodayActions<EmptyView>.foldedCount(columns: 4), 8)
        XCTAssertEqual(Array(WorkspaceQuickActionKind.allCases.prefix(6)),
                       [.captureArea, .recordScreen, .copyText, .clipboardHistory, .windowSwitcher, .dropShelf])
    }

    func testUtilitiesHaveTheirOwnIconsAndPlaces() {
        XCTAssertEqual(Set(AOMUtilityLink.all.map(\.id)).count, AOMUtilityLink.all.count)
        for link in AOMUtilityLink.all {
            XCTAssertNotNil(NSImage(systemSymbolName: link.symbol, accessibilityDescription: nil), link.title)
            XCTAssertFalse(link.detail.contains("·"))
        }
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
