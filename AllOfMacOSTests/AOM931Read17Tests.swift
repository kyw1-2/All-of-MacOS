import AppKit
import ApplicationServices
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1: the launcher's second third, read line by line.
@MainActor
final class AOM931Read17Tests: XCTestCase {
    // MARK: Menus and menu bar items

    /// A command that opens a dialog answers when the dialog is closed: the
    /// press got there and isn't sent again. An old element fails at once.
    func testAMenuItemIsChosenOnce() {
        XCTAssertEqual(PaletteMenuReader.outcome(.success, waited: 0.01), .success)
        XCTAssertEqual(PaletteMenuReader.outcome(.cannotComplete, waited: PaletteMenuReader.pressSeconds), .success)
        XCTAssertEqual(PaletteMenuReader.outcome(.cannotComplete, waited: 0.01), .cannotComplete)
        XCTAssertEqual(PaletteMenuReader.outcome(.invalidUIElement, waited: PaletteMenuReader.pressSeconds), .invalidUIElement)
    }

    /// An app answers when its menu is closed again; that isn't a failure.
    func testAMenuThatStaysOpenWasOpened() {
        XCTAssertTrue(PaletteMenuBarItems.opened(.success))
        XCTAssertTrue(PaletteMenuBarItems.opened(.cannotComplete))
        XCTAssertFalse(PaletteMenuBarItems.opened(.actionUnsupported))
        XCTAssertFalse(PaletteMenuBarItems.opened(.invalidUIElement))
    }


    // MARK: Search

    /// A file's name comes with its Korean syllables taken apart.
    func testAKoreanFileNameIsFoundHoweverItsLettersAreWritten() throws {
        let name = "보고서 최종.hwp"
        let apart = name.decomposedStringWithCanonicalMapping
        XCTAssertNotEqual(Array(apart.unicodeScalars), Array(name.unicodeScalars))
        for query in ["보고", "최종", "ㅂㄱㅅ", "ㅊㅈ", "보고서 최종.hwp", "hwp"] {
            let score = try XCTUnwrap(PaletteFuzzy.score(query, name), query)
            XCTAssertEqual(PaletteFuzzy.score(query, apart), score, query)
            let typedApart = query.decomposedStringWithCanonicalMapping
            XCTAssertEqual(PaletteFuzzy.score(typedApart, name), score, query)
        }
        XCTAssertNil(PaletteFuzzy.score("회의", apart))
        let prepared = try XCTUnwrap(PaletteFuzzy.Query("ㅂㄱ"))
        XCTAssertEqual(PaletteFuzzy.score(prepared, text: apart), PaletteFuzzy.score(prepared, PaletteFuzzy.Candidate(apart)))
    }


    // MARK: Events

    private func event(_ title: String, from start: Date, hours: Double, allDay: Bool = false) -> PaletteSchedule.Event {
        PaletteSchedule.Event(id: PaletteSchedule.occurrenceID("LECTURE", start: start), title: title, start: start,
                              end: start.addingTimeInterval(hours * 3600), isAllDay: allDay, calendar: "School", location: nil,
                              meetingLink: nil, calendarID: "LECTURE")
    }

    /// Two lectures of one repeating event are two rows, each with its own time.
    func testEachOccurrenceOfARepeatingEventIsItsOwnRow() {
        let monday = Date(timeIntervalSince1970: 1_800_000_000)
        let first = event("Algorithms", from: monday, hours: 1.5), second = event("Algorithms", from: monday.addingTimeInterval(2 * 86_400), hours: 1.5)
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertEqual(first.calendarID, second.calendarID)
        XCTAssertEqual(first.id, event("Algorithms", from: monday, hours: 1.5).id, "the same after the week is read again")
    }

    func testASearchFindsTheEventsStillToComeFirst() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let over = event("Standup today", from: now.addingTimeInterval(-7_200), hours: 0.5)
        let on = event("standup now", from: now.addingTimeInterval(-600), hours: 1)
        let next = event("Weekly Standup", from: now.addingTimeInterval(86_400), hours: 0.5)
        let other = event("Lunch", from: now.addingTimeInterval(3_600), hours: 1)
        let week = [over, on, other, next]
        XCTAssertEqual(PaletteSchedule.matching("standup", in: week, now: now, limit: 3), [on, next, over])
        XCTAssertEqual(PaletteSchedule.matching("standup", in: week, now: now, limit: 1), [on])
        XCTAssertEqual(PaletteSchedule.matching("up stand", in: week, now: now, limit: 1), [on], "word by word")
    }

    /// A trip that began on Monday is listed today while it goes on.
    func testAnEventThatBeganEarlierIsListedToday() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Seoul"))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 15)))
        let today = calendar.startOfDay(for: now)
        let trip = event("Trip", from: today.addingTimeInterval(-3 * 86_400), hours: 6 * 24, allDay: true)
        XCTAssertEqual(PaletteSchedule.listedDay(trip, now: now, calendar: calendar), today)
        let lecture = event("Lecture", from: today.addingTimeInterval(34 * 3600), hours: 1)
        XCTAssertEqual(PaletteSchedule.listedDay(lecture, now: now, calendar: calendar), lecture.start)
        let morning = event("Morning", from: today.addingTimeInterval(9 * 3600), hours: 1)
        XCTAssertEqual(PaletteSchedule.listedDay(morning, now: now, calendar: calendar), morning.start)
    }

    /// The rows of one week teach the launcher nothing for the next.
    func testAnEventIsNotLearnt() {
        XCTAssertFalse(PaletteKnowledge.isLearnable("event.LECTURE|1800000000"))
        XCTAssertTrue(PaletteKnowledge.isLearnable("schedule.screen"))
    }


    // MARK: What stays in memory

    /// Read from the file as it is now, not as it was at the first look.
    func testAnAppsVersionIsReadAgainAfterAnUpdate() throws {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("AOM931Read17-\(UUID().uuidString).app", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: app) }
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        for version in ["1.0", "2.0"] {
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.example.tool", "CFBundleShortVersionString": version],
                                               format: .xml, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
            XCTAssertEqual(PaletteAppInfo.value("CFBundleShortVersionString", of: app), version)
        }
        XCTAssertNil(PaletteAppInfo.value("LSApplicationCategoryType", of: app))
    }


    // MARK: Search Files

    private func hit(_ name: String) -> PaletteFileHit {
        PaletteFileHit(url: URL(fileURLWithPath: "/tmp/" + name, isDirectory: false), date: nil, isFolder: false)
    }

    /// Until Spotlight answers, only files that fit what is typed stay.
    func testRowsOfTheLastFileSearchStayOnlyIfTheyFitTheNewOne() {
        let files = [hit("Report 2025.pdf"), hit("report.key"), hit("Weekly REPORT 2.pdf"), hit("Rapport.pdf")]
        func kept(_ next: String, after last: String) -> [String] {
            PaletteLauncherData.stillFound(files, by: .parse(next), after: .parse(last)).map(\.name)
        }
        XCTAssertEqual(kept("report 2", after: "rep"), ["Report 2025.pdf", "Weekly REPORT 2.pdf"])
        XCTAssertEqual(kept("r", after: "re"), files.map(\.name), "a shorter search finds them all")
        XCTAssertEqual(kept("kind:pdf rep", after: "kind:pdf re"), ["Report 2025.pdf", "report.key", "Weekly REPORT 2.pdf"])
        XCTAssertEqual(kept("rep kind:pdf", after: "rep"), [], "a name doesn't say its kind")
        XCTAssertEqual(kept("rep in:~/Documents", after: "rep"), [])
        XCTAssertEqual(PaletteLauncherData.stillFound([hit("보고서.hwp".decomposedStringWithCanonicalMapping)], by: .parse("보고"), after: .parse("보")).count, 1)
    }

    func testAFolderWithoutAPathIsTheOneAtHome() {
        let home = NSHomeDirectory()
        XCTAssertEqual(PaletteFileQuery.parse("in:Downloads kind:pdf").folderURL?.path, home + "/Downloads")
        XCTAssertEqual(PaletteFileQuery.parse("in:~/Downloads").folderURL?.path, home + "/Downloads")
        XCTAssertEqual(PaletteFileQuery.parse("in:/Applications").folderURL?.path, "/Applications")
        XCTAssertNil(PaletteFileQuery.parse("report").folderURL)
    }

    /// The same folder and filter, saved again, moves up instead of standing twice.
    func testAFolderFavoriteIsKeptOnce() throws {
        let suite = "AOM931Read17-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let favorites = PaletteFolderFavorites(defaults: defaults)
        favorites.add(URL(fileURLWithPath: "/tmp/one/../two", isDirectory: true), query: "pdf")
        favorites.add(URL(fileURLWithPath: "/tmp/three", isDirectory: true), query: "")
        favorites.add(URL(fileURLWithPath: "/tmp/one/../two", isDirectory: true), query: "pdf ")
        XCTAssertEqual(favorites.items.map(\.name), ["two · pdf", "three"])
    }


    // MARK: Script commands

    /// The output screen says why a script ended, also when it wrote nothing.
    func testAScriptsOutputSaysHowItEnded() {
        func report(_ status: Int32, _ output: String = "", timedOut: Bool = false, cancelled: Bool = false) -> String {
            PaletteScripts.Outcome(status: status, output: output, timedOut: timedOut, cancelled: cancelled).report
        }
        XCTAssertEqual(report(0, "done"), "done")
        XCTAssertEqual(report(0), "No output")
        XCTAssertEqual(report(15, "half", timedOut: true), "half\nStopped after two minutes")
        XCTAssertEqual(report(15, cancelled: true), "Stopped")
        XCTAssertEqual(report(2), "Failed with exit code 2")
        XCTAssertEqual(report(-1, "No such file"), "No such file\nIt didn't start")
    }


    // MARK: Quicklinks

    /// Spaces typed or pasted with a keyword or an address don't break it.
    func testAQuicklinkWorksWithSpacesAroundItsFields() throws {
        let suite = "AOM931Read17-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let typed = PaletteQuicklink(keyword: "dict ", name: " Dictionary", template: " https://example.com/?q={query}\n")
        XCTAssertNil(PaletteQuicklinks.validationProblem(typed))
        XCTAssertEqual(PaletteQuicklinks.url(for: typed, query: "a b")?.absoluteString, "https://example.com/?q=a%20b")
        let store = PaletteQuicklinkStore(defaults: defaults)
        store.replace(with: [typed])
        XCTAssertEqual(PaletteQuicklinks.match("dict word", in: store.links)?.query, "word")
        XCTAssertEqual(PaletteQuicklinkStore(defaults: defaults).links.first?.name, "Dictionary")
        let twin = PaletteQuicklink(keyword: "DICT", name: "Twin", template: "https://example.org/")
        XCTAssertEqual(PaletteQuicklinks.validationProblem(twin, among: [typed, twin]), .duplicateKeyword)
    }
}
