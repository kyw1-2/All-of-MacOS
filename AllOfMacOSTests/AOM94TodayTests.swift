import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.4: the day as a ruler — where things stand on it, and what it says.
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
