import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1: the launcher's first third, read line by line.
@MainActor
final class AOM931Read16Tests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOM931Read16-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    // MARK: Installed apps

    /// Read from the file as it is now, also after an update replaced it.
    func testAnAppsIdentifierIsReadWithoutKeepingItsBundle() throws {
        let app = folder.appendingPathComponent("Tool.app", isDirectory: true)
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        func write(_ id: String) throws {
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL"],
                                               format: .xml, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
        }
        try write("com.example.tool")
        XCTAssertEqual(PaletteApplications.readBundleID(app), "com.example.tool")
        try write("com.example.tool2")
        XCTAssertEqual(PaletteApplications.readBundleID(app), "com.example.tool2")
        XCTAssertNil(PaletteApplications.readBundleID(folder.appendingPathComponent("Gone.app")))
    }

    /// The quick way out for a plain name turns away nothing that was found.
    func testAppNamesAreFoundAsBefore() {
        let names = ["Google Chrome", "Visual Studio Code", "카카오톡", "Pokémon", "Notes"]
        let apps = names.map { PaletteApplications.App(name: $0, url: URL(fileURLWithPath: "/Applications/\($0).app")) }
        func found(_ query: String) -> [String] { PaletteApplications.matching(query, in: apps).map(\.name) }
        XCTAssertEqual(found("chrome"), ["Google Chrome"], "a word of the name")
        XCTAssertEqual(found("STUDIO c"), ["Visual Studio Code"], "across words")
        XCTAssertEqual(found("vsc"), ["Visual Studio Code"], "initials")
        XCTAssertEqual(found("otes"), ["Notes"], "inside a word")
        XCTAssertEqual(found("카카오"), ["카카오톡"])
        XCTAssertEqual(found("pokemon"), ["Pokémon"])
        XCTAssertEqual(found("xyz"), [])
    }

    /// The paths are kept for the same running apps and for no others.
    func testTheRunningAppsPathsFollowTheRunningApps() {
        let own = NSRunningApplication.current
        let expected = Set([PaletteAppControl.runningKey(own)].compactMap { $0 })
        XCTAssertEqual(PaletteAppControl.runningKeys([own]), expected)
        XCTAssertEqual(PaletteAppControl.runningKeys([own]), expected)
        XCTAssertEqual(PaletteAppControl.runningKeys([]), [])
        XCTAssertEqual(PaletteAppControl.runningKeys([own]), expected)
    }

    // MARK: Bookmarks

    /// Kept between two searches, let go after a while without one, and the
    /// same when they are read again.
    func testBookmarksAreLetGoWhenNobodySearches() throws {
        let profile = folder.appendingPathComponent("Library/Application Support/Google/Chrome/Default", isDirectory: true)
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        try Data("""
        {"roots": {"bookmark_bar": {"type": "folder", "name": "Bar", "children": [
            {"type": "url", "guid": "1", "name": "One", "url": "https://one.example/a"},
            {"type": "folder", "name": "Dev", "children": [
                {"type": "url", "guid": "2", "name": "Two", "url": "https://two.example/"},
                {"type": "url", "guid": "3", "name": "Three", "url": "https://three.example/"}]}]}}}
        """.utf8).write(to: profile.appendingPathComponent("Bookmarks"))
        let loader = PaletteBookmarkLoader()
        loader.home = folder
        loader.isInstalled = { $0 == "com.google.Chrome" }

        let first = loader.load().bookmarks
        XCTAssertEqual(first.map(\.title), ["One", "Two", "Three"])
        XCTAssertEqual(first.map(\.folderPath), ["Bar", "Bar › Dev", "Bar › Dev"])
        XCTAssertEqual(first.map(\.folder), [["Bar"], ["Bar", "Dev"], ["Bar", "Dev"]])
        XCTAssertEqual(loader.load().bookmarks, first)
        XCTAssertEqual(loader.keptFiles, 1)
        loader.forget(after: 1)
        XCTAssertEqual(loader.keptFiles, 1, "asked for again since")
        loader.forget(after: 2)
        XCTAssertEqual(loader.keptFiles, 0)
        XCTAssertEqual(loader.load().bookmarks, first)
    }

    // MARK: Answers

    /// 2026-12-24 12:00 in Seoul.
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }
    private var noon: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 12))! }

    private func days(_ question: String) -> String? {
        AOMDateMath.answer(question, now: noon, calendar: calendar, locale: Locale(identifier: "en_US_POSIX"))?.title
    }

    /// Since looks back, until looks ahead, and a day there is none of is no answer.
    func testDaysAreCountedTowardsTheSideAsked() {
        XCTAssertEqual(days("days since 12/25"), "364 days ago")
        XCTAssertEqual(days("since 12/20"), "4 days ago")
        XCTAssertEqual(days("1월 1일부터 며칠"), "357 days ago")
        XCTAssertEqual(days("since 12/24"), "Today")
        XCTAssertEqual(days("until 12/25"), "1 day")
        XCTAssertEqual(days("until 1/1"), "8 days")
        XCTAssertEqual(days("until 25/12"), "1 day", "only 12 can be the month")
        XCTAssertNil(days("until 13/45"))
        XCTAssertNil(days("until 2/30"))
        XCTAssertNil(days("until 2027-0"), "still being typed")
        XCTAssertNil(days("until 2027-01"), "still being typed")
        XCTAssertEqual(days("until 2027-01-01"), "8 days")
        XCTAssertEqual(days("until 2/29"), "\(AOMDateMath.answer("until 2028-02-29", now: noon, calendar: calendar)?.copy ?? "?") days")
        XCTAssertNil(AOMDateMath.pinnableDay("d-day 13/45", now: noon, calendar: calendar))
    }

    /// The system's reading of "jan 5" is moved a year when it is on the
    /// other side of today; one with its year, or with no day, is not.
    func testADayWithoutItsYearIsOnTheSideAsked() {
        func date(_ year: Int, _ month: Int, _ day: Int) -> Date { calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))! }
        func side(_ read: Date, hasYear: Bool = false, hasDay: Bool = true, past: Bool) -> Date {
            AOMDateMath.onTheAskedSide(read, of: calendar.startOfDay(for: noon), hasYear: hasYear, hasDay: hasDay, past: past, calendar: calendar)
        }
        XCTAssertEqual(side(date(2026, 1, 5), past: false), date(2027, 1, 5))
        XCTAssertEqual(side(date(2027, 1, 5), past: true), date(2026, 1, 5))
        XCTAssertEqual(side(date(2026, 12, 24), past: true), date(2026, 12, 24), "today is on both")
        XCTAssertEqual(side(date(2026, 1, 5), hasYear: true, past: false), date(2026, 1, 5))
        XCTAssertEqual(side(date(2026, 12, 23), hasDay: false, past: false), date(2026, 12, 23), "yesterday")
    }

    func testAPlaceOfTwoWordsIsReadWithItsTime() {
        let seoul = TimeZone(identifier: "Asia/Seoul")!, posix = Locale(identifier: "en_US_POSIX")
        func answer(_ text: String) -> AOMWorldAnswer? { AOMWorldClock.answer(text, now: noon, here: seoul, locale: posix) }
        // 3 PM in New York in winter is 5 AM the next day in Seoul.
        for question in ["new york 3pm to seoul", "3pm new york in seoul", "뉴욕 오후 3시 서울"] {
            let found = answer(question)
            XCTAssertEqual(found?.title.hasPrefix("5:00"), true, question)
            XCTAssertEqual(found?.subtitle.contains("New York → Seoul"), true, question)
        }
        XCTAssertNil(answer("notes new york in seoul"))
    }

    /// The ECB has no rate for the đồng: the answer is in dollars, not none.
    func testMoneyIsAnsweredWhereTheRegionsHasNoRate() {
        let rates = ["EUR": 1.0, "USD": 1.25, "KRW": 1500]
        func title(_ from: String, home: String) -> String? {
            AOMCurrency.answer(.init(amount: 100, from: from, to: nil), home: home, rates: rates, date: nil,
                               locale: Locale(identifier: "en_US"))?.title
        }
        XCTAssertEqual(title("EUR", home: "VND"), "$125.00")
        XCTAssertEqual(title("USD", home: "VND"), "€80.00")
        XCTAssertEqual(title("EUR", home: "KRW"), "₩150,000")
        XCTAssertNil(AOMCurrency.answer(.init(amount: 1, from: "EUR", to: nil), home: "KRW", rates: [:], date: nil))
    }

    // MARK: Ask AI

    /// Codex says a lost connection as an error, makes it again and answers.
    func testAnAnswerAfterALostConnectionIsKept() throws {
        let saved = AOMAIConfig.selectedModel
        defer { AOMAIConfig.selectedModel = saved }
        let chat = PaletteAIChat()
        chat.load(.init(id: UUID(), title: "t", date: Date(), model: nil,
                        messages: [.init(role: "user", text: "q"), .init(role: "assistant", text: "First.")]))
        chat.applyAgent([.failure("Reconnecting… 1/5")], from: .codex)
        XCTAssertEqual(chat.messages.count, 2, "not an answer that failed yet")
        XCTAssertEqual(chat.messages.last?.notice, "Reconnecting… 1/5")
        chat.applyAgent([.message("Second."), .done(nil)], from: .codex)
        XCTAssertEqual(chat.lastAnswer, "First.\n\nSecond.")
        XCTAssertNil(chat.messages.last?.notice, "it is connected again")
        // Claude Code's own failure ends the turn at once.
        chat.applyAgent([.failure("Not logged in")], from: .claude)
        XCTAssertEqual(chat.messages.last?.role, .error)
        XCTAssertNil(chat.lastAnswer)
    }

    /// A session belongs to the agent that opened it, whatever model was
    /// chosen meanwhile.
    func testASessionStaysWithItsAgent() {
        let saved = AOMAIConfig.selectedModel
        defer { AOMAIConfig.selectedModel = saved }
        let chat = PaletteAIChat()
        chat.model = AOMAIModelRef(provider: .claudeCode, model: "default")
        chat.applyAgent([.session("thread-of-codex")], from: .codex)
        XCTAssertNil(chat.session)
        chat.applyAgent([.session("of-claude")], from: .claude)
        XCTAssertEqual(chat.session, "of-claude")
        chat.newChat()
        XCTAssertNil(chat.session)
    }

    func testOnlyTheCommandsOwnPlaceholdersAreFilled() {
        let script = "echo {clipboard} {selection}"
        XCTAssertEqual(PaletteAICommand.fill("Explain:\n{selection}", selection: script, clipboard: "secret"), "Explain:\n" + script)
        XCTAssertEqual(PaletteAICommand.fill("Explain:\n{selection}", selection: script, clipboard: nil), "Explain:\n" + script)
        XCTAssertEqual(PaletteAICommand.fill("{selection} and {clipboard}", selection: "{clipboard}", clipboard: "b"), "{clipboard} and b")
        XCTAssertNil(PaletteAICommand.fill("{selection} and {clipboard}", selection: "a", clipboard: " "))
    }

    /// Points under a step, or an empty line between two, don't start the
    /// steps at 1 again.
    func testStepsKeepTheirNumbers() {
        XCTAssertEqual(AOMMarkdown.parse("1. Open\n   - the lid\n2. Press\n3. Wait"),
                       [.list(ordered: true, items: ["Open"]), .list(ordered: false, items: ["the lid"]),
                        .list(ordered: true, start: 2, items: ["Press", "Wait"])])
        XCTAssertEqual(AOMMarkdown.parse("1. Open\n\n2. Press"),
                       [.list(ordered: true, items: ["Open"]), .list(ordered: true, start: 2, items: ["Press"])])
        XCTAssertEqual(AOMMarkdown.parse("12) twelve"), [.list(ordered: true, start: 12, items: ["twelve"])])
        XCTAssertEqual(AOMMarkdown.parse("3. three\n- point"),
                       [.list(ordered: true, start: 3, items: ["three"]), .list(ordered: false, items: ["point"])])
    }
}
