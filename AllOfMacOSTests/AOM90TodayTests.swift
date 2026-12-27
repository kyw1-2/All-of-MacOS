@testable import AOMCore
@testable import AllOfMacOS
import XCTest

/// 9.0-e: the Today home (redesign spec, "Today" acceptance criteria).
@MainActor
final class AOM90TodayTests: XCTestCase {
    /// Two lists side by side in the wide window and one under the other in the
    /// smallest, where the Mac's instruments still stand in one row (9.4).
    func testTheTwoListsFoldWithTheWidth() {
        let margins = AOMSize.sidebarIdeal + 2 * AOMSpace.pageMargin
        XCTAssertTrue(AOMTodayLayout(width: 1_320 - margins).listsSideBySide)
        XCTAssertFalse(AOMTodayLayout(width: AOMSize.windowMinWidth - margins).listsSideBySide)
        XCTAssertTrue(AOMTodayLayout(width: AOMSize.windowMinWidth - margins).cardsSideBySide)
        XCTAssertFalse(AOMTodayLayout(width: 420).cardsSideBySide)
    }

    func testPanelRibbonKeepsMidnightInsideTheLastPixel() {
        XCTAssertEqual(AOMDayRibbonView.offset(hour: 6, width: 300, mark: 4), 0)
        XCTAssertEqual(AOMDayRibbonView.offset(hour: 15, width: 300, mark: 4), 150)
        XCTAssertEqual(AOMDayRibbonView.offset(hour: 23.99, width: 300, mark: 4), 296)
        XCTAssertEqual(AOMDayRibbonView.offset(hour: 24, width: 300, mark: 2), 298)
    }

    func testASingleRequestSharesOnlyAWideHeadline() {
        let narrow = AOMTodayLayout(width: AOMSize.todayTwoColumns - 1)
        let wide = AOMTodayLayout(width: AOMSize.todayTwoColumns)
        XCTAssertFalse(narrow.inlineRequest(count: 1))
        XCTAssertFalse(wide.inlineRequest(count: 0))
        XCTAssertTrue(wide.inlineRequest(count: 1))
        XCTAssertFalse(wide.inlineRequest(count: 2))
    }

    func testTheAgendaHasAColumnFromThreeLinesOn() {
        XCTAssertFalse(AOMTodayLayout.agendaLeads(rows: 2, hasLive: false))
        XCTAssertTrue(AOMTodayLayout.agendaLeads(rows: 2, hasLive: true))
        XCTAssertTrue(AOMTodayLayout.agendaLeads(rows: 3, hasLive: false))
    }

    /// Everything on now, then three things to come; what waits has a list of
    /// its own, and the rest is one click away.
    func testNowAndNextIsWhatIsOnAndThree() {
        func row(_ id: String, _ status: AOMBoardItem.Status) -> AOMBoardItem {
            AOMBoardItem(id: id, kind: .event, date: Date(timeIntervalSince1970: 0), title: id, status: status)
        }
        let rows = [row("agent", .waiting), row("call", .now), row("focus", .now), row("due", .due)]
            + (1...4).map { row("next \($0)", .planned) } + [row("past", .past)]
        let shown = AOMTodayBoard.nowAndNext(rows)
        XCTAssertEqual(shown.rows.map(\.id), ["call", "focus", "due", "next 1", "next 2"])
        XCTAssertEqual(shown.more, 3, "two more to come and one past; the agent isn't among them")
        XCTAssertEqual(AOMTodayBoard.nowAndNext([]).rows, [])
    }

    /// A line ends with how far off it is, or its state in a word; never blank.
    func testEveryLineEndsInWords() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func item(_ status: AOMBoardItem.Status, minutes: Double = 35, allDay: Bool = false, detail: String = "Room 204") -> AOMBoardItem {
            AOMBoardItem(id: "a", kind: .event, date: now.addingTimeInterval(minutes * 60), title: "A", detail: detail, status: status, allDay: allDay)
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        XCTAssertEqual(AOMTodayBoard.ending(of: item(.planned), now: now, calendar: calendar), "in 35 min")
        XCTAssertEqual(AOMTodayBoard.ending(of: item(.planned, allDay: true, detail: "D-19"), now: now, calendar: calendar), "D-19")
        XCTAssertEqual(AOMTodayBoard.ending(of: item(.now), now: now, calendar: calendar), "Now")
        XCTAssertEqual(AOMTodayBoard.ending(of: item(.past, minutes: -90), now: now, calendar: calendar), "Past")
        for status in AOMBoardItem.Status.allCases {
            XCTAssertFalse(AOMTodayBoard.ending(of: item(status, minutes: 0, detail: ""), now: now, calendar: calendar).isEmpty)
        }
    }

    // MARK: Sky

    /// White type reads on the sky at every hour, clear or covered, on short
    /// winter days and long summer ones: 4.5:1 as far down as a card shows
    /// (N001, N419).
    func testWhiteReadsOnTheSkyAtEveryHour() {
        let white = AOMRGB(1, 1, 1)
        func under(_ ground: AOMRGB, _ ink: Double, _ share: Double) -> AOMRGB {
            func part(_ value: Double) -> Double { value + (ink - value) * share }
            return AOMRGB(part(ground.r), part(ground.g), part(ground.b))
        }
        for daylight in [AOMDaySky.daylight, 7.7...17.3, 5.2...19.9] {
            for cover in [0, 0.35, 0.8, 1] {
                for step in 0...96 {
                    let hour = Double(step) / 4
                    let sky = AOMDaySky.at(hour: hour, daylight: daylight, cover: cover)
                    XCTAssertGreaterThanOrEqual(AOMColorMath.contrast(white, sky.plain), 7, "plain at \(hour), cover \(cover)")
                    for share in stride(from: 0, through: AOMDaySky.wordsReach, by: 0.1) {
                        // The light at its strongest, all the way down.
                        let ground = under(sky.ground(at: share), 1, AOMDaySky.light)
                        XCTAssertGreaterThanOrEqual(AOMColorMath.contrast(white, ground), 4.5, "words at \(hour), \(share) down, cover \(cover)")
                    }
                }
            }
        }
        let darkCard = AOMTheme.standard.rgb(.group, dark: true)
        for kind in AOMTint.Day.allCases {
            let value = kind.rgb
            let fill = AOMRGB(Double(value >> 16 & 0xFF) / 255, Double(value >> 8 & 0xFF) / 255, Double(value & 0xFF) / 255)
            XCTAssertGreaterThanOrEqual(AOMColorMath.contrast(white, fill), 4.5, "\(kind)")
            XCTAssertGreaterThanOrEqual(AOMColorMath.contrast(fill, darkCard), 3, "\(kind) on a dark card")
        }
    }

    /// 9.2: one thing is one colour on the board, in The Day and in the
    /// panel's ribbon. A class was orange on the first and blue on the others.
    func testAKindIsOneColourEverywhere() {
        XCTAssertEqual(Set(AOMTint.Day.allCases.map(\.rgb)).count, AOMTint.Day.allCases.count, "no two kinds look alike")
        // 9.3.1: 10:40 in UTC. By the clock of a Mac in New York the ribbon hadn't begun.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_766_400_000)
        let lecture = AOMDayEvent(id: "a", title: "English class", start: now.addingTimeInterval(600), end: now.addingTimeInterval(1_200))
        let call = AOMDayEvent(id: "b", title: "Team call", start: now.addingTimeInterval(600), end: now.addingTimeInterval(1_200))
        for (event, kind) in [(lecture, AOMTint.Day.classwork), (call, .event)] {
            let row = AOMTodayBoard.rows(events: [event], now: now, calendar: calendar).first
            let block = AOMDayRibbon.blocks(events: [event], day: now, calendar: calendar).first
            XCTAssertEqual(row.map { AOMTint.Day($0.kind) }, kind)
            XCTAssertEqual(block.map { AOMTint.Day($0.kind) }, kind)
        }
        XCTAssertEqual(AOMTint.Day(AOMBoardItem.Kind.automation), AOMTint.Day(AOMRibbonBlock.Kind.automation))
        XCTAssertEqual(AOMTint.Day(AOMBoardItem.Kind.focus), AOMTint.Day(AOMRibbonBlock.Kind.focus))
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
        XCTAssertEqual(AOMDaySky.at(hour: 1, cover: 1).starlight, 0, "no stars through cloud")
        XCTAssertEqual(AOMDaySky.at(hour: .nan).phase, .day, "a broken clock reads as noon")
        XCTAssertEqual(AOMDaySky.stars.count, 56)
    }

    /// Dusk falls at the day's own sunset, and the clock never runs backwards.
    func testSkyUsesTheRealSunriseAndSunset() {
        let winter = 7.72...17.28
        XCTAssertFalse(AOMDaySky.at(hour: 18, daylight: winter).isSun)
        XCTAssertTrue(AOMDaySky.at(hour: 18).isSun)
        XCTAssertEqual(AOMDaySky.canonical(17.28, daylight: winter), 19, accuracy: 0.001)
        XCTAssertEqual(AOMDaySky.canonical(7.72, daylight: winter), 6, accuracy: 0.001)
        XCTAssertEqual(AOMDaySky.canonical(24, daylight: winter), 24, accuracy: 0.001)
        let hours = stride(from: 0.0, through: 24, by: 0.5).map { AOMDaySky.canonical($0, daylight: winter) }
        XCTAssertEqual(hours, hours.sorted())
        XCTAssertEqual(AOMDaySky.canonical(5, daylight: 0...24), 5, "a day without a sunset keeps the clock")
    }

    // MARK: The day's bar

    /// A short event's capsule is as long as its name needs, from where it
    /// begins; at the end of the day it moves in, what is over ends where it
    /// did, and nothing overlaps.
    func testBarPlacesNamesWithoutOverlaps() {
        func block(_ id: String, _ start: Double, _ end: Double) -> AOMRibbonBlock {
            AOMRibbonBlock(id: id, kind: .event, title: id, start: start, end: end)
        }
        let width = 950.0 // 50 a column
        let placed = AOMDayRibbon.place([block("long", 10, 13), block("short", 14, 14.5), block("late", 23.5, 24)], width: width) { _ in 60 }
        XCTAssertEqual(AOMDayRibbon.x(6, width: width), 25)
        XCTAssertEqual(AOMDayRibbon.x(24, width: width), 925)
        XCTAssertEqual(placed.map(\.width), [150, 78, 78])
        XCTAssertEqual(placed.map(\.length), [150, 25, 25], "how long each really is")
        XCTAssertEqual(placed.map(\.from), [0, 0, 28])
        XCTAssertEqual(placed[1].x, AOMDayRibbon.x(14, width: width))
        XCTAssertEqual(placed[2].x + placed[2].width, width, "no room after midnight")
        XCTAssertEqual(placed.map(\.lane), [0, 0, 0])
        let over = AOMDayRibbon.place([block("over", 10, 10.5)], width: width, nowHour: 10.6) { _ in 60 }
        XCTAssertEqual(over[0].x + over[0].width, AOMDayRibbon.x(10.5, width: width), "the line at now stands clear of its name")
        let crowded = AOMDayRibbon.place([block("a", 10, 11), block("b", 10.2, 11), block("c", 10.4, 11)], width: width) { _ in 60 }
        XCTAssertEqual(Set(crowded.map(\.lane)), [0, 1])
        XCTAssertTrue(crowded.allSatisfy { $0.lane < AOMDayRibbon.laneLimit })
        XCTAssertFalse(crowded[2].isNamed, "a third at once has no room for its name")
        XCTAssertTrue(AOMDayRibbon.place([block("a", 10, 11)], width: 0) { _ in 60 }.isEmpty)
    }

    // MARK: Weather

    private var seoul: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }

    private func hour(_ time: String, code: Int = 0, _ temperature: Double = 1) -> WeatherHour {
        WeatherHour(time: time, temperature: temperature, code: code, isDay: true)
    }

    func testTimelineLandsOnThisMacsClock() {
        let day = seoul.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 9))!
        let rows = [hour("2026-12-21T23:00", 9), hour("2026-12-22T00:00", 1), hour("2026-12-22T14:00", 5), hour("2026-12-23T00:00", 2), hour("broken")]
        let here = WeatherTimeline.hours(rows, zone: seoul.timeZone, day: day, calendar: seoul)
        XCTAssertEqual(here.keys.sorted(), [0, 14, 24], "yesterday is not today, and midnight closes the day")
        XCTAssertEqual(here[14]?.temperature, 5)
        let there = WeatherTimeline.hours([hour("2026-12-22T05:00", 7)], zone: TimeZone(identifier: "UTC")!, day: day, calendar: seoul)
        XCTAssertEqual(there[14]?.temperature, 7, "05:00 in UTC is 14:00 here")
        XCTAssertEqual(WeatherTimeline.hour(of: "2026-12-22T07:45"), 7.75)
        XCTAssertNil(WeatherTimeline.hour(of: nil))
    }

    func testOutlookSaysTheOneThingThatMatters() {
        let rain = [14: hour("", code: 61), 15: hour("", code: 61), 16: hour("", code: 3), 17: hour("", code: 0)]
        XCTAssertEqual(WeatherTimeline.outlook(rain, now: 10, code: 0), "Rain at 14:00")
        XCTAssertEqual(WeatherTimeline.outlook(rain, now: 14.2, code: 61), "Rain until 16:00")
        XCTAssertEqual(WeatherTimeline.outlook([20: hour("", code: 73)], now: 9, code: 71), "Snow all day")
        XCTAssertEqual(WeatherTimeline.outlook([20: hour("", code: 73)], now: 19, code: 71), "Snow all evening", "it says nothing of the day before that")
        XCTAssertEqual(WeatherTimeline.outlook([12: hour("", code: 0)], now: 9, code: 1), "Dry today")
        XCTAssertEqual(WeatherTimeline.outlook([22: hour("", code: 0)], now: 21, code: 1), "Dry tonight")
        XCTAssertNil(WeatherTimeline.outlook([:], now: 9, code: 0))
        XCTAssertGreaterThan(WeatherTimeline.cover(61), WeatherTimeline.cover(2))
    }

    /// The answer starts yesterday; the menu's card still starts now.
    func testForecastKeepsTheWholeDayAndStartsTheCardNow() throws {
        let times = (0..<30).map { String(format: "\"2026-12-22T%02d:00\"", $0 % 24) }.prefix(24).joined(separator: ",")
        let warmth = (0..<24).map { "\($0)" }.joined(separator: ",")
        let json = "{\"current\":{\"time\":\"2026-12-22T14:15\",\"temperature_2m\":14,\"weather_code\":0,\"is_day\":1},"
            + "\"hourly\":{\"time\":[\(times)],\"temperature_2m\":[\(warmth)]}}"
        let city = WeatherCity(id: 1, name: "Seoul", timezone: "Asia/Seoul", latitude: 37.5, longitude: 127)
        let reading = try MenuBarWeather.parseForecast(Data(json.utf8), city: city, unit: .celsius, now: Date())
        XCTAssertEqual(reading.timeline?.count, 24)
        XCTAssertEqual(reading.hours?.first?.time, "2026-12-22T14:00")
        XCTAssertEqual(reading.nextHours?.first, 14)
        XCTAssertEqual(reading.converted(to: .fahrenheit).timeline?.first?.temperature, 32)
    }

    func testDegreesUseATrueMinusSign() {
        XCTAssertEqual(AOMSkyNow.degrees(-2.4), "\u{2212}2°")
        XCTAssertEqual(AOMSkyNow.degrees(-0.3), "0°")
        XCTAssertEqual(AOMSkyNow.degrees(21.6), "22°")
    }

    func testGreetingUsesARealNameOnly() {
        XCTAssertEqual(WorkspaceGreeting.name("Mina Park"), "Mina")
        XCTAssertEqual(WorkspaceGreeting.name("민아"), "민아")
        XCTAssertNil(WorkspaceGreeting.name("mina-park"))
        XCTAssertNil(WorkspaceGreeting.name("user1"))
        XCTAssertNil(WorkspaceGreeting.name(""))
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
        XCTAssertEqual(WorkspaceHeroState.paused(detail: nil).sentence, "AOM is paused")
        XCTAssertEqual(WorkspaceHeroState.blocked(.accessibility, count: 2).sentence, "AOM needs 2 permissions")
        XCTAssertTrue(WorkspaceHeroState.blocked(.accessibility, count: 2).detail.hasSuffix("Then 1 more."))
        XCTAssertTrue(WorkspaceHeroState.blocked(.accessibility, count: 1).isBlocked)
        XCTAssertFalse(WorkspaceHeroState.running.isBlocked)
        for status in AOMBoardItem.Status.allCases { XCTAssertFalse(status.word.isEmpty) }
    }

    /// One row, or two where a row holds few; Show All appears only when
    /// something is folded away.
    func testQuickActionsFillWholeRows() {
        XCTAssertEqual(AOMTodayActionGrid.columns(width: 1_040), 5, "six names wrapped to two lines and hid their keys")
        XCTAssertEqual(AOMTodayActionGrid.columns(width: 1_100), 6)
        XCTAssertEqual(AOMTodayActionGrid.columns(width: 972), 5, "room for the disclosure and the whole title")
        XCTAssertEqual(AOMTodayActionGrid.columns(width: 924), 5)
        XCTAssertEqual(AOMTodayActionGrid.columns(width: 740), 4)
        XCTAssertEqual(AOMTodayActionGrid.columns(width: 200), 2)
        XCTAssertEqual(AOMTodayActionGrid.foldedCount(columns: 6), 6)
        XCTAssertEqual(AOMTodayActionGrid.foldedCount(columns: 4), 8)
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
