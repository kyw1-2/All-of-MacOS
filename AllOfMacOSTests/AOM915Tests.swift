@testable import AllOfMacOS
@testable import AOMCore
import XCTest

/// 9.15: one clock for the app, and rows that say what they are.
@MainActor
final class AOM915Tests: XCTestCase {
    private func date(_ hour: Int, _ minute: Int, second: Int = 0) throws -> Date {
        try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: hour, minute: minute, second: second)))
    }

    func testOneClockForTheApp() throws {
        let evening = try date(18, 30, second: 59)
        XCTAssertEqual(evening.aomTime, "18:30", "not yet 18:31")
        XCTAssertTrue(evening.aomStamp.hasSuffix(", 18:30"), evening.aomStamp)
        XCTAssertEqual(evening.aomTimeSeconds, "18:30:59")
        XCTAssertTrue(evening.aomStampSeconds.hasSuffix(", 18:30:59"), evening.aomStampSeconds)
        XCTAssertEqual(evening.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: .aomClock)), "18:30", "the fields a time is typed in")
        XCTAssertEqual(evening.aomTime, AgentLimitsMonitor.clock(evening, now: evening), "Focus and the limits beside it")
        XCTAssertEqual(AOMDayRibbon.clock(of: try date(9, 10)..<(try date(10, 25))), "09:10–10:25")
        XCTAssertEqual(AOMRecapHeatmap.hourLabel(15), "15:00")
    }

    func testAnArchiveIsListedAsFinderWould() {
        let packed = ["work/docs/note-10.txt", "work/docs/note-9.txt", "work/docs-old/a.txt", "work/docs/", "work/", "readme.md"]
        let entries = packed.map { AOMArchive.Entry(path: $0, size: 1, isDirectory: $0.hasSuffix("/"), encrypted: false) }
        XCTAssertEqual(ArchiveToolModel.ordered(entries).map(\.path),
                       ["readme.md", "work/", "work/docs/", "work/docs/note-9.txt", "work/docs/note-10.txt", "work/docs-old/a.txt"])
        XCTAssertEqual(ArchiveToolModel.split("work/docs/").folder, "work/")
        XCTAssertEqual(ArchiveToolModel.split("work/docs/").name, "docs")
        XCTAssertEqual(ArchiveToolModel.split("readme.md").name, "readme.md")
    }

    /// While mixing is off the strip alone says the saved effects.
    func testTheSignalPathSaysBothBoosts() {
        func boost(_ magic: Bool, _ percent: Int) -> String? {
            AudioSignalStrip.blocks(.init(appName: "Music", mode: .saved, canInspect: true, volumePercent: 80, muted: false,
                                          overdrivePercent: percent, magicBoost: magic, balanceLabel: "Center", balanceCentered: true,
                                          equalizer: nil, outputEffect: nil, outputName: "System"))
                .first { $0.kind == .boost }?.value
        }
        XCTAssertEqual(boost(true, 100), "Magic Boost")
        XCTAssertEqual(boost(true, 150), "Magic Boost, 150%")
        XCTAssertEqual(boost(false, 150), "150%")
    }

    /// A day pressed in the panel's month says its busy times, never a title.
    func testAPickedDaySaysItsTimes() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        func at(_ day: Int, _ hour: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: 5, day: day, hour: hour))! }
        func busy(_ start: Date, _ end: Date, allDay: Bool = false) -> PaletteFreeSlots.Busy { .init(start: start, end: end, isAllDay: allDay, isFree: false) }
        let events = [busy(at(14, 15), at(14, 16)), busy(at(14, 9), at(14, 10)), busy(at(14, 22), at(15, 2)), busy(at(20, 0), at(20, 23), allDay: true)]
        func said(_ day: Int) -> String {
            PanelCalendar.summary(of: at(day, 12), events, calendar: calendar) { "\(calendar.component(.hour, from: $0))" }
        }
        XCTAssertEqual(said(14), "9–10, 15–16, From 22")
        XCTAssertEqual(said(15), "Until 2")
        XCTAssertEqual(said(20), "All day")
        XCTAssertEqual(said(21), "Nothing planned")
    }
}

final class FileOpeningTests: XCTestCase {
    private func file(_ name: String) -> URL { URL(fileURLWithPath: "/tmp/aom-none/\(name)") }

    func testAFileThatDidNotOpenIsNamed() {
        XCTAssertNil(AOMFileOpening.problem([], exists: { _ in true }))
        XCTAssertEqual(AOMFileOpening.problem([file("a.pdf")], exists: { _ in false }), "“a.pdf” was moved or deleted.")
        XCTAssertEqual(AOMFileOpening.problem([file("a.xyz")], exists: { _ in true }), "No app on this Mac opened “a.xyz”.")
        XCTAssertEqual(AOMFileOpening.problem([file("a.pdf"), file("b.pdf")], exists: { _ in false }),
                       "“a.pdf” and 1 more did not open. They may have been moved or deleted.")
    }
}

/// 9.16: a rule that failed and could not put the original back says where it is.
final class LeftInTrashTests: XCTestCase {
    func testTheOriginalIsNamedOnlyWhenItStayedInTheTrash() {
        let full = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)
        let plain = FolderRuleFailure.wrapping(full, "Couldn't save the optimized image.")
        XCTAssertEqual(FolderRuleFailure.wrapping(full, "Couldn't save the optimized image.", leftInTrash: nil), plain)
        XCTAssertEqual(FolderRuleFailure.wrapping(full, "Couldn't save the optimized image.", leftInTrash: "photo.png").message,
                       plain.message + " “photo.png” is still in the Trash.")
    }
}

/// 9.16: the launcher's sums read numbers the way they are said in Korean.
final class KoreanSumTests: XCTestCase {
    private func answer(_ text: String) -> String? { AOMCalculator.evaluate(text, locale: Locale(identifier: "ko_KR"))?.display }

    func testKoreanNumbers() {
        for (text, expected) in [("3만 5천 + 2만", "55000"), ("2억 5000만 * 4%", "10000000"), ("1.5만+2천", "17000"), ("2천만/12*12", "20000000"),
                                 ("1억 2천3백만 - 3백만", "120000000"), ("3만5000원 * 3", "105000"), ("3만원의 10%", "3000"), ("(3만 + 2만)원 + 1", "50001"),
                                 ("1조 / 1억", "10000"), ("2억 5,000만 + 0", "250000000"), ("12만 - 3만 20", "89980"), ("30평", "99.1736 m²"), ("10인치", "25.4 cm")] {
            XCTAssertEqual(answer(text), expected, text)
        }
    }

    func testLongAnswersHaveMarksToLookAt() {
        for (plain, shown) in [("20000000", "20,000,000"), ("-12345.678 km", "-12,345.678 km"), ("12345,5", "12.345,5"), ("1234", "1234"),
                               ("123456e+3", "123456e+3"), ("0xFFFFFF", "0xFFFFFF")] {
            XCTAssertEqual(AOMCalculator.grouped(plain), shown)
        }
    }

    func testKoreanUnitsAndQuestions() {
        for (text, expected) in [("10킬로를 파운드로", "22.0462 lb"), ("10킬로 파운드로", "22.0462 lb"), ("30평은 몇 제곱미터", "99.1736 m²"), ("100제곱미터는 몇 평이야?", "30.25 평"),
                                 ("섭씨 30도", "86 °F"), ("30도", "86 °F"), ("30도를 화씨로", "86 °F"), ("30도는 화씨로 몇 도", "86 °F"), ("화씨 100도를 섭씨로", "37.7778 °C"),
                                 ("시속 100킬로", "62.1371 mph"), ("시속 60마일", "96.5606 km/h"), ("초속 10미터", "36 km/h"), ("2시간 30분은 몇 분", "150 min"),
                                 ("30평의 10%", "3 평"), ("sin(30도)", "0.5"), ("되 2", nil), ("2되", "3.60781 L"), ("5기가바이트를 메가로", "5000 MB"), ("3만 킬로미터는 몇 마일", "18641.1 mi")] {
            XCTAssertEqual(answer(text), expected, text)
        }
    }

    func testWordsAreNotSums() {
        for text in ["섭씨", "3층 회의실로", "몇 시", "5분 뒤로", "2일 여행", "회의는 3시", "시속 100", "서울로 3", "3도 화상", "10킬로를 분으로"] { XCTAssertNil(answer(text), text) }

        for text in ["3만 5억 + 1", "3만원", "5만개", "만원", "10만원 to usd", "3의 배수", "천 + 만"] { XCTAssertNil(answer(text), text) }
    }
}

/// 9.16: days named in Korean, from Friday, January 1, 2027.
final class KoreanDayTests: XCTestCase {
    private var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Seoul")!; return c }
    private func day(_ text: String, past: Bool = false) -> String? {
        let today = calendar.date(from: DateComponents(year: 2027, month: 1, day: 1))!
        return AOMKoreanDays.day(text, today: today, calendar: calendar, past: past).map { AOMDateMath.isoDay($0, calendar: calendar) }
    }

    func testDays() {
        for (text, expected) in [("오늘", "2027-01-01"), ("모레", "2027-01-03"), ("금요일", "2027-01-01"), ("월요일", "2027-01-04"),
                                 ("다음 주 금요일", "2027-01-08"), ("이번 주 월요일", "2026-12-28"), ("다다음주 수", "2027-01-13"), ("지난주 일요일", "2026-12-27"),
                                 ("설날", "2027-02-07"), ("추석", "2027-09-15"), ("부처님 오신 날", "2027-05-13"), ("신정", "2027-01-01"), ("크리스마스", "2027-12-25")] {
            XCTAssertEqual(day(text), expected, text)
        }
        XCTAssertEqual(day("추석", past: true), "2026-09-25")
        XCTAssertEqual(day("크리스마스", past: true), "2026-12-25")
        XCTAssertEqual(day("월요일", past: true), "2026-12-28")
        for text in ["", "금", "월", "주말", "다음 주", "추석 선물"] { XCTAssertNil(day(text), text) }
    }

    func testTheLauncherAnswers() {
        let now = calendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 9))!
        func answer(_ text: String) -> AOMWorldAnswer? { AOMDateMath.answer(text, now: now, calendar: calendar, locale: Locale(identifier: "en_US")) }
        XCTAssertEqual(answer("설날까지")?.title, "37 days")
        XCTAssertEqual(answer("다음 주 금요일까지 며칠")?.copy, "7")
        XCTAssertEqual(answer("다음 주 금요일")?.copy, "2027-01-08")
        XCTAssertEqual(answer("크리스마스까지")?.copy, "358")
        XCTAssertEqual(AOMDateMath.pinnableDay("추석까지", now: now, calendar: calendar)?.name, "추석")
    }
}

/// 9.16: a search typed with the other input source on.
@MainActor
final class OtherLayoutSearchTests: XCTestCase {
    func testOnlyWhenNothingWasFound() {
        XCTAssertEqual(HangulLayoutConverter.otherLayout("skfTl"), "날씨")
        XCTAssertEqual(HangulLayoutConverter.otherLayout("ㅊ메"), "cap")
        XCTAssertNil(HangulLayoutConverter.otherLayout("a"))
        XCTAssertNil(HangulLayoutConverter.otherLayout("12:30"))
        let names = ["Google Chrome", "카카오톡", "Notes"]
        let apps = names.map { PaletteApplications.App(name: $0, url: URL(fileURLWithPath: "/Applications/\($0).app")) }
        XCTAssertEqual(PaletteApplications.matching("ㅊㅗ개ㅡㄷ", in: apps).map(\.name), ["Google Chrome"])
        XCTAssertEqual(PaletteApplications.matching("zkzkdh", in: apps).map(\.name), ["카카오톡"])
        XCTAssertEqual(PaletteApplications.matching("notes", in: apps).map(\.name), ["Notes"])
        XCTAssertEqual(SwitcherFilter.filtered(names, query: "ㅜㅐㅅㄷㄴ", appName: { $0 }, title: { _ in "" }), ["Notes"])
        XCTAssertEqual(SwitcherFilter.filtered(names, query: "", appName: { $0 }, title: { _ in "" }), names)
    }
}
