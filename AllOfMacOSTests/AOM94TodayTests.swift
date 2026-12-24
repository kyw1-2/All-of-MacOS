import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.4: Today — the day as a ruler, what AOM did, and the Mac in ticks.
@MainActor
final class AOM94TodayTests: XCTestCase {
    private let white = AOMRGB(1, 1, 1)

    func testAnHourAndItsPlaceGoBothWays() {
        for hour in stride(from: 6.0, through: 24, by: 0.75) {
            XCTAssertEqual(AOMDayRuler.hour(at: AOMDayRibbon.x(hour, width: 940), width: 940), hour, accuracy: 1e-9)
        }
        XCTAssertEqual(AOMDayRuler.hour(at: -50, width: 940), 6)
        XCTAssertEqual(AOMDayRuler.hour(at: 5_000, width: 940), 24)
        XCTAssertEqual(AOMDayRuler.hour(at: 10, width: 0), 6)
    }

    func testOnlyWhatHasHappenedIsLookedBackAt() {
        XCTAssertEqual(AOMDayRuler.look(at: 9, now: 15.4), 9)
        XCTAssertNil(AOMDayRuler.look(at: 15.4, now: 15.4))
        XCTAssertNil(AOMDayRuler.look(at: 20, now: 15.4))
        XCTAssertNil(AOMDayRuler.look(at: 7, now: 5), "before six there is no line to move")
        XCTAssertEqual(AOMDayRuler.look(at: 2, now: 15.4), 6)
    }

    func testAnArrowMovesToARoundFive() throws {
        let back = try XCTUnwrap(AOMDayRuler.moved(15 + 26.0 / 60, by: -5, now: 15 + 26.0 / 60))
        XCTAssertEqual(AOMDayRibbon.clock(back), "15:20")
        XCTAssertEqual(AOMDayRibbon.clock(try XCTUnwrap(AOMDayRuler.moved(back, by: -60, now: 15.43))), "14:20")
        XCTAssertNil(AOMDayRuler.moved(back, by: 60, now: 15.43), "past now is now")
    }

    func testMarksThatWouldTouchAreOne() {
        let ids = (0..<4).map { _ in UUID() }
        let marks = [(id: ids[0], hour: 9.0), (id: ids[1], hour: 9.1), (id: ids[2], hour: 9.2), (id: ids[3], hour: 14.0)]
        let found = AOMDayRuler.clusters(marks, width: 940, side: 28)
        XCTAssertEqual(found.map(\.count), [3, 1])
        XCTAssertEqual(found.map(\.id), [ids[2], ids[3]], "the newest of a heap shows")
        XCTAssertEqual(found[0].x, AOMDayRibbon.x(9, width: 940))
        XCTAssertTrue(AOMDayRuler.clusters([(id: ids[0], hour: 3)], width: 940, side: 28).isEmpty)
    }

    func testARowShowsTheLastThingsByThen() {
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        let marks = (0..<5).map { AOMMadeMark(id: UUID(), kind: $0 == 2 ? .capture : .clip, date: day.addingTimeInterval(Double($0) * 600)) }
        XCTAssertEqual(AOMDayRuler.made(marks, by: day.addingTimeInterval(1_250), limit: 2).map(\.id), [marks[2].id, marks[1].id])
        XCTAssertTrue(AOMDayRuler.made(marks, by: day.addingTimeInterval(-1), limit: 2).isEmpty)
    }

    func testAppsAreTheOnesThatHadMostOfTenMinutes() {
        func run(_ app: String, _ start: Double, _ end: Double) -> AOMDayAppRun { AOMDayAppRun(bundleID: app, app: app, start: start, end: end) }
        let runs = AOMDayRuler.runs([run("Xcode", 9, 9.10), run("Safari", 9.10, 9.12), run("Xcode", 9.12, 9.5), run("Mail", 11, 11.02)])
        XCTAssertEqual(runs.map(\.app), ["Xcode"], "a glance at another app is no bar, nor is a minute of one")
        XCTAssertEqual(runs[0].start, 9, accuracy: 1e-9)
        XCTAssertEqual(runs[0].end, 9.5, accuracy: 1e-9)
        XCTAssertEqual(AOMDayRuler.runs([run("A", 9, 9.5), run("B", 9.5, 10)]).map(\.app), ["A", "B"])
        XCTAssertTrue(AOMDayRuler.runs([run("A", 9, 9)]).isEmpty)
    }

    func testTheHeadlineIsTheNextEventAndHowFarOffItIs() {
        let now = Calendar.current.startOfDay(for: Date()).addingTimeInterval(15 * 3600)
        func event(_ title: String, _ hours: Double, _ length: Double = 1) -> AOMDayEvent {
            AOMDayEvent(id: title, title: title, start: now.addingTimeInterval(hours * 3600), end: now.addingTimeInterval((hours + length) * 3600))
        }
        let next = AOMDayRuler.headline(AOMTodayBoard.rows(events: [event("Review", 5), event("Dinner", 3.5)], now: now), now: now)
        XCTAssertEqual(next?.title, "Dinner")
        XCTAssertEqual(next?.when, "in 3 h 30 min")
        XCTAssertEqual(AOMDayRuler.headline(AOMTodayBoard.rows(events: [event("Class", -0.5), event("Dinner", 3.5)], now: now), now: now)?.when, "now")
        XCTAssertNil(AOMDayRuler.headline(AOMTodayBoard.rows(events: [event("Class", -3)], now: now), now: now))
        let soon = AOMTodayBoard.rows(events: [event("Dinner", 0.5)], now: now), late = AOMTodayBoard.rows(events: [event("Dinner", 2)], now: now)
        XCTAssertEqual(AOMDayRuler.headline(soon, now: now, within: 3_600)?.title, "Dinner")
        XCTAssertNil(AOMDayRuler.headline(late, now: now, within: 3_600), "two hours off is no headline")
    }

    // MARK: What AOM did

    func testTheSameWorkIsOneLineWithHowOften() {
        let morning = Date(timeIntervalSince1970: 1_800_000_000)
        func at(_ title: String, _ minutes: Double, failed: Bool = false) -> AOMTodayWork.Entry { .init(title: title, date: morning.addingTimeInterval(minutes * 60), failed: failed) }
        let entries: [AOMWorkLine.Kind: [AOMTodayWork.Entry]] = [
            .automation: [at("Left half", 10), at("Left half", 95), at("Mute", 40), at("Left half", -30)],
            .files: [at("Screenshots", 60), at("Screenshots", 61, failed: true)],
            .clip: [at("Clipboard", 80)],
        ]
        let lines = AOMTodayWork.lines(entries, since: morning)
        XCTAssertEqual(lines.map(\.title), ["Left half", "Clipboard", "Screenshots", "Mute"], "the latest first")
        XCTAssertEqual(lines.map(\.count), [2, 1, 2, 1], "yesterday's isn't among them")
        XCTAssertEqual(lines[2].failed, 1)
        XCTAssertEqual(lines.map(AOMTodayWorkCard.detail), ["2 times", "1 copy", "2 files, 1 failed", "once"])
        XCTAssertEqual(AOMTodayWork.tally(entries, since: morning), AOMWorkTally(runs: 3, files: 2, captures: 0, clips: 1))
        XCTAssertEqual(AOMTodayWork.tally(entries, since: morning).sentence, "3 runs, 2 files sorted and 1 copy")
        XCTAssertNil(AOMWorkTally().sentence)
        XCTAssertEqual(AOMWorkTally(clips: 26).sentence, "26 copies")
    }

    /// On a day without any yet, the week's; the headline counts today's.
    func testAnEmptyMorningShowsTheWeek() {
        let now = Calendar.current.startOfDay(for: Date()).addingTimeInterval(7 * 3600)
        let entries: [AOMWorkLine.Kind: [AOMTodayWork.Entry]] = [.automation: [
            .init(title: "Yesterday", date: now.addingTimeInterval(-20 * 3600)), .init(title: "Long ago", date: now.addingTimeInterval(-12 * 86_400))]]
        let work = AOMWorkToday.work(entries, now: now)
        XCTAssertFalse(work.isToday)
        XCTAssertEqual(work.lines.map(\.title), ["Yesterday"])
        XCTAssertEqual(work.tally, AOMWorkTally())
        XCTAssertTrue(AOMWorkToday.work([:], now: now).lines.isEmpty)
    }

    func testTheHeadlineSaysWhatMattersMost() {
        var facts = AOMTodayHeadline.Facts()
        XCTAssertEqual(AOMTodayHeadline.words(facts).title, "AOM is on and ready")
        facts.tally = AOMWorkTally(runs: 14, clips: 2)
        XCTAssertEqual(AOMTodayHeadline.words(facts).title, "14 runs and 2 copies today")
        facts.next = ("Dinner", "in 20 min")
        XCTAssertEqual(AOMTodayHeadline.words(facts).title, "Dinner in 20 min")
        XCTAssertEqual(AOMTodayHeadline.words(facts).detail, "14 runs and 2 copies today")
        facts.doing = ("Copy 12 Items to Desktop", "42%")
        XCTAssertEqual(AOMTodayHeadline.words(facts).title, "Copy 12 Items to Desktop, 42%")
        facts.waiting = ["Codex is waiting for you"]
        XCTAssertEqual(AOMTodayHeadline.words(facts).title, "Codex is waiting for you")
        facts.waiting.append("The break is over")
        XCTAssertEqual(AOMTodayHeadline.words(facts).title, "2 things need you")
        facts.blocker = ("AOM is paused", "Gestures are off")
        XCTAssertEqual(AOMTodayHeadline.words(facts).title, "AOM is paused")
    }

    // MARK: This Mac in ticks

    func testTicksFillTheirWidthAndEndAtTheNewestReading() {
        XCTAssertEqual(AOMTickRow.count(width: 42), 11)
        XCTAssertEqual(AOMTickRow.count(width: 0), 1)
        XCTAssertEqual(AOMTickRow.last([1, 2, 3], 2), [2, 3])
        XCTAssertEqual(AOMTickRow.last([1], 3), [nil, nil, 1])
    }

    func testAnInstrumentSaysWhatIsUnusual() {
        let hot = AOMMacInstrument.cpu(96, history: [150, -4], degrees: 91.4)
        XCTAssertTrue(hot.isHigh)
        XCTAssertEqual(hot.note, "91°")
        XCTAssertEqual(hot.ticks, .history([1, 0]))
        XCTAssertEqual(AOMMacInstrument.cpu(12, history: [], degrees: nil).note, "Light load")
        XCTAssertEqual(AOMMacInstrument.cpu(12, history: [], degrees: 0).note, "Light load", "a sensor that says nothing")
        XCTAssertEqual(AOMMacInstrument.battery(.init(percent: 76, charging: false, limit: 80)).ticks, .share(0.76, limit: 0.8))
        XCTAssertEqual(AOMMacInstrument.storage(nil).figure, AOMPanelStatus.measuring)
        XCTAssertTrue(AOMMacInstrument.network([], name: nil).isHigh)
        XCTAssertEqual(AOMMacInstrument.network([.init(received: AOMMacInstrument.quiet / 4, sent: 0)], name: "Wi-Fi").ticks, .flow(down: [0.25], up: [0]),
                       "a trickle isn't drawn as a flood")
    }

    /// White figures and names stand anywhere on the strip.
    func testWhiteReadsOnTheWholeDay() {
        let days: [ClosedRange<Double>] = [AOMDaySky.daylight, 7.75...17.3, 5.2...19.9]
        for sun in days {
            for cover in [0.0, 0.5, 1] {
                let strip = AOMDaySky.strip(daylight: sun, cover: cover)
                XCTAssertEqual(strip.first?.hour, 6)
                XCTAssertEqual(strip.last?.hour, 24)
                for part in strip { XCTAssertGreaterThanOrEqual(AOMColorMath.contrast(white, part.color), 4.5, "\(part.hour) with \(sun), cover \(cover)") }
            }
        }
        for glow in [AOMDaySky.sunriseGlow, AOMDaySky.sunsetGlow] { XCTAssertGreaterThanOrEqual(AOMColorMath.contrast(white, glow), 4.5) }
    }

    // MARK: A copied item as itself

    func testCodeIsToldFromProse() {
        XCTAssertTrue(AOMClipWords.looksLikeCode("func run() {\n    let a = 1\n}"))
        XCTAssertTrue(AOMClipWords.looksLikeCode("ffmpeg -i in.mov \\\n  -c:v hevc \\\n  out.mov"))
        XCTAssertFalse(AOMClipWords.looksLikeCode("회의 자료는 금요일 오전까지 올려 주세요.\n표지는 지난번 것을 써요."))
        XCTAssertFalse(AOMClipWords.looksLikeCode("It rained; we stayed in, and read for an hour."))
        XCTAssertFalse(AOMClipWords.looksLikeCode(""))
    }

    func testAnItemOpensWithItsFirstWords() {
        XCTAssertEqual(AOMClipWords.opening("\n\n   Hello"), "Hello")
        XCTAssertEqual(AOMClipWords.opening(String(repeating: "a", count: 900)).count, 600)
        XCTAssertEqual(AOMClipWords.site("https://www.apple.com/kr/"), "apple.com")
        XCTAssertNil(AOMClipWords.site("not a link"))
        XCTAssertTrue(AOMClipWords.prefersWhite(on: .black))
        XCTAssertFalse(AOMClipWords.prefersWhite(on: .white))
    }
}

/// 9.4: a length of time on a ruler.
final class AOM94TimeRulerTests: XCTestCase {
    private let range = 5...240

    func testPullingItLeftGoesForwardAndStopsAtItsEnds() {
        XCTAssertEqual(AOMTimeRulerModel.position(start: 25, moved: -90, step: 9, range: range), 35)
        XCTAssertEqual(AOMTimeRulerModel.position(start: 25, moved: 900, step: 9, range: range), 5)
        XCTAssertEqual(AOMTimeRulerModel.position(start: 25, moved: 9, step: 0, range: range), 25)
    }

    func testTheFivesHoldIt() {
        XCTAssertEqual(AOMTimeRulerModel.minute(29.5, range: range), 30)
        XCTAssertEqual(AOMTimeRulerModel.minute(30.55, range: range), 30)
        XCTAssertEqual(AOMTimeRulerModel.minute(37.2, range: range), 37)
        XCTAssertEqual(AOMTimeRulerModel.minute(1, range: range), 5)
    }

    func testArrowsGoAMinuteOrToARoundFive() {
        XCTAssertEqual(AOMTimeRulerModel.moved(37, forward: true, byFive: false, range: range), 38)
        XCTAssertEqual(AOMTimeRulerModel.moved(37, forward: true, byFive: true, range: range), 40)
        XCTAssertEqual(AOMTimeRulerModel.moved(37, forward: false, byFive: true, range: range), 35)
        XCTAssertEqual(AOMTimeRulerModel.moved(40, forward: false, byFive: true, range: range), 35)
        XCTAssertEqual(AOMTimeRulerModel.moved(5, forward: false, byFive: false, range: range), 5)
    }

    func testTypedFiguresAreMinutes() {
        let three = AOMTimeRulerModel.typed("", "3", range: range)
        XCTAssertEqual(three.digits, "3")
        XCTAssertNil(three.minutes, "3 is on the way to 37")
        XCTAssertEqual(AOMTimeRulerModel.typed("3", "7", range: range).minutes, 37)
        XCTAssertEqual(AOMTimeRulerModel.typed("90", "0", range: range).digits, "0", "900 begins again")
        XCTAssertEqual(AOMTimeRulerModel.typed("24", "9", range: range).minutes, 9)
    }
}
