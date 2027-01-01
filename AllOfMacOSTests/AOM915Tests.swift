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

    func testScaleCannotBeDroppedOrHideMoreArithmetic() {
        for bad in ["시속 100 + 2", "섭씨 10킬로", "화씨 30미터", "시속 20도", "30도는 화씨로 몇 도 + 10", "10킬로를 파운드로 몇 미터"] {
            XCTAssertNil(answer(bad), bad)
        }
        XCTAssertEqual(answer("섭씨 -40도"), "-40 °F")
        XCTAssertEqual(answer("30도는 화씨로 몇 도인가요?"), "86 °F")
        XCTAssertEqual(answer("2만 5천 - 3만"), "-5000")
        XCTAssertEqual(answer("10 km in mi"), "6.21371 mi")
        XCTAssertNil(answer(String(repeating: "9", count: 300) + "억 + 1"))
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

    func testTwoRelativeDatesShareTodayAndKeepTheCalendarZone() throws {
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 12, day: 31)))
        func answer(_ text: String) -> AOMWorldAnswer? {
            AOMDateMath.answer(text, now: now, calendar: calendar, locale: Locale(identifier: "en_US"))
        }
        XCTAssertEqual(answer("내일부터 모레까지")?.copy, "1")
        XCTAssertEqual(answer("다음 주 월요일부터 다음 주 금요일까지")?.copy, "4")
        XCTAssertEqual(answer("12월 31일부터 1월 2일까지")?.copy, "2")
        XCTAssertEqual(answer("다다음 달 말일")?.copy, "2028-02-29")
        XCTAssertEqual(answer("in 1 day")?.copy, "2028-01-01")
        XCTAssertTrue(try XCTUnwrap(answer("내일")).title.contains("2028"))
        XCTAssertNil(answer("13월 2일까지"))
        XCTAssertNil(answer("2027년 2월 29일은 무슨 요일"))
        XCTAssertNil(answer("999999999999999999999999년 2월 3일까지"))
    }

    func testCurrencyNameEndingInRoIsNotAParticle() {
        let codes: Set<String> = ["KRW", "USD", "EUR"]
        for query in ["10만원 유로", "10만원 유로로", "10만원은 몇 유로야", "10만원은 몇 유로", "100000 KRW to EUR"] {
            XCTAssertEqual(AOMCurrency.parse(query, known: codes), .init(amount: 100000, from: "KRW", to: "EUR"), query)
        }
        XCTAssertNil(AOMCurrency.convert(.init(amount: .greatestFiniteMagnitude, from: "USD", to: "KRW"),
                                         to: "KRW", rates: ["USD": 1, "KRW": 2]))
        XCTAssertNil(AOMCurrency.parse("-10만원", known: codes))
    }

    func testDaysAskedInKorean() {
        let now = calendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 9))!
        for (text, copy) in [("두 달 뒤", "2027-03-01"), ("일주일 뒤", "2027-01-08"), ("보름 전", "2026-12-17"), ("5월 5일은 무슨 요일이야?", "2027-05-05"),
                             ("이틀 뒤는 무슨 요일", "2027-01-03"), ("크리스마스까지 며칠 남았어", "358"), ("추석 며칠 남았지", "257"), ("3월 1일부터 며칠 지났어", "306"),
                             ("1월 1일부터 3월 1일까지", "59"), ("다음 달 5일", "2027-02-05"), ("월말", "2027-01-31"), ("연말까지", "364")] {
            XCTAssertEqual(AOMDateMath.answer(text, now: now, calendar: calendar)?.copy, copy, text)
        }
        for text in ["서울에서 부산까지", "3일부터 5일까지", "가나다 뒤", "무슨 요일", "다음 달 32일", "오늘"] {
            XCTAssertNil(AOMDateMath.answer(text, now: now, calendar: calendar), text)
        }
        XCTAssertEqual(AOMDateMath.pinnableDay("추석 며칠 남았지", now: now, calendar: calendar)?.name, "추석")
        XCTAssertEqual(AOMWeekdayAnswer.answer("5영업일 뒤", now: now, calendar: calendar)?.copy, "2027-01-08")
    }

    func testWorldClockDoesNotNormalizeImpossibleTimes() throws {
        let seoul = try XCTUnwrap(TimeZone(identifier: "Asia/Seoul"))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 15)))
        func answer(_ text: String) -> String? { AOMWorldClock.answer(text, now: now, here: seoul)?.copy }
        XCTAssertEqual(answer("서울 오전 12시 뉴욕"), "10:00")
        XCTAssertEqual(answer("서울 오후 12시 뉴욕"), "22:00")
        XCTAssertEqual(answer("3pm in tokyo"), "15:00")
        for input in ["서울 오전 15시 뉴욕", "서울 오후 0시 뉴욕", "서울 3시-1분 뉴욕", "서울 3시30분반 뉴욕"] {
            XCTAssertNil(answer(input), input)
        }
        let gap = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 3, day: 14, hour: 20)))
        XCTAssertNil(AOMWorldClock.answer("뉴욕 02:30 서울", now: gap, here: seoul))
    }

    func testTimesAndMoneyAskedInKorean() {
        let seoul = TimeZone(identifier: "Asia/Seoul")!, now = calendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 9))!
        for (text, copy) in [("뉴욕 몇 시", "19:00"), ("지금 하와이는 몇 시야?", "14:00"), ("뉴욕 오후 3시는 한국 몇 시", "05:00"), ("한국시간 오후 3시 뉴욕", "01:00")] {
            XCTAssertEqual(AOMWorldClock.answer(text, now: now, here: seoul)?.copy, copy, text)
        }
        for text in ["몇 시", "회의 몇 시", "지금 몇 시"] { XCTAssertNil(AOMWorldClock.answer(text, now: now, here: seoul), text) }
        for (text, amount, from, to) in [("3만 5천원 달러로", 35_000.0, "KRW", "USD"), ("100달러는 한국 돈으로 얼마야?", 100, "USD", "KRW"),
                                         ("1만 엔은 몇 원이야", 10_000, "JPY", "KRW"), ("1억 2천만원을 유로로", 120_000_000, "KRW", "EUR"), ("100달러 얼마", 100, "USD", nil)] {
            XCTAssertEqual(AOMCurrency.parse(text, known: ["USD", "KRW", "JPY", "EUR"]), .init(amount: amount, from: from, to: to), text)
        }
        for text in ["사진 얼마", "5만개", "몇 원", "얼마"] { XCTAssertNil(AOMCurrency.parse(text, known: ["USD", "KRW"]), text) }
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

    /// 9.16: macOS's settings pages, and not all of them for "설정".
    func testSystemSettingsPagesAreFound() {
        func found(_ query: String) -> [String] {
            let items = PaletteSystemSettings.pages(for: query).map { page in
                var item = QuickCommandPalette.PaletteItem(id: page.id, title: page.title, subtitle: "macOS · \(page.korean)", icon: page.symbol,
                                                           section: .navigation, primary: QuickCommandPalette.PaletteAction(title: "Open") {})
                item.keywords = page.keywords(besideAnother: query.contains(" "))
                return item
            }
            return QuickCommandPalette.PaletteSearch.results(for: items, query: query).map(\.title)
        }
        XCTAssertEqual(found("블루투스 설정"), ["Bluetooth"])
        XCTAssertEqual(found("해상도"), ["Displays"])
        XCTAssertEqual(found("재설정"), ["Transfer or Reset"])
        XCTAssertEqual(found("전체 디스크").first, "Full Disk Access")
        XCTAssertEqual(found("설정"), [])
        XCTAssertEqual(found("시스템 설정"), [])
        XCTAssertTrue(PaletteSystemSettings.all.allSatisfy { $0.url != nil && NSImage(systemSymbolName: $0.symbol, accessibilityDescription: nil) != nil },
                      "\(PaletteSystemSettings.all.filter { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: nil) == nil }.map(\.symbol))")
        XCTAssertEqual(Set(PaletteSystemSettings.all.map(\.id)).count, PaletteSystemSettings.all.count)
    }

    /// 9.16: "구글 고양이" is "g 고양이", unless an app is called that.
    func testQuicklinksByTheirKoreanNames() {
        let links = PaletteQuicklinks.defaults
        func found(_ text: String) -> [String] {
            QuickCommandPalette.spokenQuicklink(text, in: links) { "구글 크롬".hasPrefix($0) }.map { [$0.link.keyword, $0.query] } ?? []
        }
        XCTAssertEqual(found("구글 고양이 사진"), ["g", "고양이 사진"])
        XCTAssertEqual(found("네이버 환율"), ["n", "환율"])
        XCTAssertEqual(found("rnrmf news"), ["g", "news"], "typed with English on")
        XCTAssertEqual(found("spdlqj skfTl"), ["n", "날씨"])
        XCTAssertEqual(found("구글 크"), [], "Google Chrome, half typed")
        XCTAssertEqual(found("구글"), [])
        XCTAssertEqual(found("google maps"), [])
        func host(_ keyword: String, _ query: String) -> String? {
            links.first { $0.keyword == keyword }.flatMap { PaletteQuicklinks.url(for: $0, query: query)?.absoluteString }
        }
        XCTAssertEqual(host("w", "Seoul"), "https://en.wikipedia.org/w/index.php?search=Seoul")
        XCTAssertEqual(host("w", "서울")?.hasPrefix("https://ko.wikipedia.org/"), true)
        XCTAssertEqual(host("p", "hello"), "https://papago.naver.com/?sk=auto&tk=ko&st=hello")
        XCTAssertEqual(host("p", "안녕")?.contains("sk=ko&tk=en"), true, "not Korean into Korean")
    }

    /// 9.16: an app with an English name by its Korean one.
    func testAppsAreFoundByTheirKoreanNames() throws {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("Sums \(UUID().uuidString).app")
        defer { try? FileManager.default.removeItem(at: app) }
        let resources = app.appendingPathComponent("Contents/Resources")
        try FileManager.default.createDirectory(at: resources.appendingPathComponent("ko.lproj"), withIntermediateDirectories: true)
        try Data("CFBundleName = \"셈틀\";".utf8).write(to: resources.appendingPathComponent("ko.lproj/InfoPlist.strings"))
        XCTAssertEqual(PaletteAppNames.own(app), "셈틀")
        let table = ["en": ["CFBundleName": "Sums"], "ko": ["CFBundleName": "셈", "CFBundleDisplayName": "셈 도우미"]]
        try PropertyListSerialization.data(fromPropertyList: table, format: .binary, options: 0)
            .write(to: resources.appendingPathComponent("InfoPlist.loctable"))
        XCTAssertEqual(PaletteAppNames.own(app), "셈 도우미")

        XCTAssertEqual(PaletteAppNames.others("Sums", own: "셈 도우미"), ["셈 도우미", "셈도우미"])
        XCTAssertEqual(PaletteAppNames.others("Keynote", own: "Keynote"), ["키노트"], "an English name is no Korean one")
        XCTAssertEqual(PaletteAppNames.others("Adobe Photoshop 2026"), ["포토샵"])
        XCTAssertEqual(PaletteAppNames.others("카카오톡", own: "카카오톡"), [])

        let owns = ["Calculator": "계산기", "System Settings": "시스템 설정", "Notes": "메모"]
        let apps = ["Calculator", "System Settings", "Notes", "Google Chrome", "Mail"].map {
            PaletteApplications.App(name: $0, url: URL(fileURLWithPath: "/Applications/\($0).app"), others: PaletteAppNames.others($0, own: owns[$0]))
        }
        for (query, name) in [("계산기", "Calculator"), ("rPtksrl", "Calculator"), ("ㄱㅅㄱ", "Calculator"), ("시스템설정", "System Settings"),
                              ("메모", "Notes"), ("크롬", "Google Chrome"), ("메일", "Mail"), ("calc", "Calculator")] {
            XCTAssertEqual(PaletteApplications.matching(query, in: apps).first?.name, name, query)
        }
        XCTAssertEqual(SwitcherFilter.filtered(["Google Chrome", "Notes"], query: "크롬", appName: { $0 }, title: { _ in "" },
                                               others: { PaletteAppNames.others($0) }), ["Google Chrome"])
    }

    /// 9.16: the values of a clipboard filter in Korean.
    func testClipboardFiltersTakeKoreanValues() {
        XCTAssertEqual(ClipboardSearchQuery.kind(named: "이미지"), .image)
        XCTAssertEqual(ClipboardSearchQuery.kind(named: "링크"), .link)
        XCTAssertEqual(ClipboardSearchQuery.kind(named: "파일"), .file)
        for (korean, english) in [("오늘", "today"), ("어제", "yesterday"), ("그제", "2d")] {
            XCTAssertNotNil(ClipboardSearchQuery.date(from: korean))
            XCTAssertEqual(ClipboardSearchQuery.date(from: korean), ClipboardSearchQuery.date(from: english), korean)
        }
    }

    /// 9.16: the event log, by a gesture's Korean words.
    func testTheEventLogIsFilteredInKorean() {
        let now = Date()
        let events = ["3 Finger Swipe Up", "Button 4"].map { GestureEvent(gesture: $0, timestamp: now.addingTimeInterval(-60), fired: true) }
        func found(_ query: String) -> [String] {
            AOMActivityLog.events(events, now: now, within: nil, bucketStart: nil, hourly: true, runsOnly: false, query: query).map(\.gesture)
        }
        XCTAssertEqual(found("세 손가락 위"), ["3 Finger Swipe Up"])
        XCTAssertEqual(found("button"), ["Button 4"])
        XCTAssertEqual(found("").count, 2)
    }
}
