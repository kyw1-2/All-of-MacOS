import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1, reader 27: the first half of the day pages and AI: Today and its
/// calendar, Recap, timers, what Ask AI reads and how its chats are kept, and
/// the automation list.
@MainActor
final class AOM931Read27Tests: XCTestCase {
    private func calendar(_ zone: String) throws -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
        return calendar
    }

    private func date(_ calendar: Calendar, _ day: Int, _ hour: Int, _ minute: Int = 0, _ second: Int = 0, month: Int = 12) throws -> Date {
        try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute, second: second)))
    }

    // MARK: Today

    func testTheHourIsTheClocksOnADayTheClocksChange() throws {
        let newYork = try calendar("America/New_York")
        // 8 March 2026: two o'clock is three.
        let afternoon = try date(newYork, 8, 14, 30, month: 3)
        XCTAssertEqual(AOMDayRibbon.hour(afternoon, day: afternoon, calendar: newYork), 14.5)
        let seoul = try calendar("Asia/Seoul")
        let noon = try date(seoul, 24, 12)
        XCTAssertEqual(AOMDayRibbon.hour(try date(seoul, 23, 22), day: noon, calendar: seoul), -2)
        XCTAssertEqual(AOMDayRibbon.hour(try date(seoul, 25, 1, 30), day: noon, calendar: seoul), 25.5)
        XCTAssertEqual(AOMDayRibbon.clock(-2), "22:00")
        XCTAssertEqual(AOMDayRibbon.clock(25.5), "01:30")
        XCTAssertEqual(AOMDayRibbon.clock(7.75), "07:45")
        XCTAssertEqual(AOMDayRibbon.clock(of: try date(seoul, 24, 14, 29, 45), calendar: seoul), "14:29", "not yet 14:30")
    }

    func testAnEventThatBeganYesterdayIsOnTodaysRibbonWithItsOwnTimes() throws {
        let seoul = try calendar("Asia/Seoul")
        let noon = try date(seoul, 24, 12)
        func event(_ id: String, _ from: Date, _ to: Date) -> AOMDayEvent { AOMDayEvent(id: id, title: id, start: from, end: to) }
        let blocks = AOMDayRibbon.blocks(events: [
            event("night", try date(seoul, 23, 22), try date(seoul, 24, 8)),
            event("early", try date(seoul, 24, 5), try date(seoul, 24, 7)),
            event("over", try date(seoul, 23, 9), try date(seoul, 23, 10)),
            event("tomorrow", try date(seoul, 25, 9), try date(seoul, 25, 10)),
        ], day: noon, calendar: seoul)
        XCTAssertEqual(Set(blocks.map(\.title)), ["night", "early"])
        let night = try XCTUnwrap(blocks.first { $0.title == "night" })
        XCTAssertEqual([night.start, night.end], [6, 8], "drawn from the ribbon's first hour")
        XCTAssertEqual([night.begins, night.ends], [-2, 8])
        XCTAssertEqual(blocks.first { $0.title == "early" }?.begins, 5)
        XCTAssertEqual(AOMDayRibbon.blocks(events: [], focus: [(try date(seoul, 24, 13), try date(seoul, 24, 14))], focusTitle: "Break",
                                           day: noon, calendar: seoul).map(\.title), ["Break"])
    }

    func testTheCalendarIsReadAgainOnAnotherDay() {
        let day = Date(timeIntervalSince1970: 1_800_000_000), late = day.addingTimeInterval(86_390)
        let next = day.addingTimeInterval(86_400)
        func isDue(_ now: Date, on day: Date) -> Bool { AOMTodaySource.isDue(loadedAt: late, loadedDay: self.day0, day: day, now: now) }
        XCTAssertTrue(AOMTodaySource.isDue(loadedAt: nil, loadedDay: nil, day: day, now: late))
        XCTAssertFalse(isDue(late.addingTimeInterval(5), on: day))
        XCTAssertTrue(isDue(late.addingTimeInterval(20), on: next), "midnight went by")
        XCTAssertTrue(isDue(late.addingTimeInterval(300), on: day))
        XCTAssertTrue(isDue(late.addingTimeInterval(-3_600), on: day), "the clock was set back")
        XCTAssertTrue(isDue(late.addingTimeInterval(5), on: day.addingTimeInterval(-3_600)), "another time zone")
    }

    private let day0 = Date(timeIntervalSince1970: 1_800_000_000)

    func testABreakHasItsOwnLengthAndIsNotPaused() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var plan = FocusSessionPlan(focusMinutes: 90, breakMinutes: 15, rounds: 4)
        let round = FocusRun(plan: plan, start: now)
        func line(_ run: FocusRun, awaits: Bool = false) -> [String] {
            let line = AOMTodaySource.focusLine(run, awaits: awaits, now: now)
            return [line.title, line.detail]
        }
        XCTAssertEqual(line(round), ["Focus round 1 of 4", "90 min · can pause"])
        var paused = round
        paused.pausedUntil = now.addingTimeInterval(60)
        XCTAssertEqual(line(paused), ["Focus round 1 of 4", "90 min · paused"])
        let rest = try XCTUnwrap(round.next(at: now))
        XCTAssertEqual(line(rest), ["Break", "15 min"])
        let second = try XCTUnwrap(rest.next(at: now))
        XCTAssertEqual(line(second, awaits: true), ["Focus round 2 of 4", "90 min"])
        plan.rounds = 1
        plan.protection = .untilEnd
        XCTAssertEqual(line(FocusRun(plan: plan, start: now, minutes: 50)), ["Focus", "50 min · until it ends"])
    }

    func testTheNextHoursBeginWithTheOneItIsInTheCity() throws {
        let hours = (13...20).map { WeatherHour(time: "2026-12-24T\($0):00", temperature: Double($0), code: 0, isDay: true) }
        let utc = try calendar("UTC")
        let now = try date(utc, 24, 6, 10) // ten past three in Seoul
        let zone = try XCTUnwrap(TimeZone(identifier: "Asia/Seoul"))
        XCTAssertEqual(AOMSkyNow.ahead(hours, zone: zone, now: now).first?.temperature, 15)
        XCTAssertEqual(AOMSkyNow.ahead(hours, zone: zone, now: now).count, 6)
        XCTAssertEqual(AOMSkyNow.ahead(hours, zone: utc.timeZone, now: now).count, 8, "all still to come")
        XCTAssertTrue(AOMSkyNow.ahead(hours, zone: zone, now: now.addingTimeInterval(86_400)).isEmpty)
    }

    // MARK: Recap

    /// The columns add up to the sentence above them, and last week is the
    /// seven days before, up to the same hour.
    func testTheWeekIsTheSevenDaysOnThePoster() throws {
        let seoul = try calendar("Asia/Seoul")
        let now = try date(seoul, 24, 10)
        let runs = [try date(seoul, 24, 9), try date(seoul, 18, 0, 5), // the first of the seven days
                    try date(seoul, 17, 9), try date(seoul, 11, 8), // last week, up to ten o'clock
                    try date(seoul, 17, 20), try date(seoul, 10, 23)] // neither
        func recap(since: Date? = nil) -> AOMRecap {
            AOMRecap.make(runs: runs, focus: [], made: [], firstSeen: .distantPast, runsSince: since, now: now, calendar: seoul)
        }
        XCTAssertEqual(recap().total, 2)
        XCTAssertEqual(recap().days.map(\.count).reduce(0, +), recap().total)
        XCTAssertEqual(recap().figures.first?.previous, 2)
        let full = recap(since: try date(seoul, 14, 0))
        XCTAssertNil(full.figures.first?.change, "the log no longer has all of last week")
        XCTAssertEqual(full.figures.last?.previous, 0, "copies and captures are another list")
        XCTAssertEqual(recap(since: try date(seoul, 1, 0)).figures.first?.previous, 2)
    }

    func testThePostersFileHasTheDateHere() throws {
        let seoul = try calendar("Asia/Seoul")
        XCTAssertEqual(AOMRecapPoster.fileName(for: try date(seoul, 24, 1), calendar: seoul), "Recap 2026-12-24.png")
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = seoul.timeZone
        XCTAssertEqual(AOMRecapPoster.fileName(for: try date(seoul, 24, 1), calendar: buddhist), "Recap 2026-12-24.png")
    }

    // MARK: Ask AI

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aom-read27-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func chat(_ title: String, _ answer: String, model: String = "apple:on-device") -> AOMAIChatHistory.Record {
        AOMAIChatHistory.Record(id: UUID(), title: title, date: Date(timeIntervalSince1970: 1_800_000_000), model: model,
                                messages: [.init(role: "user", text: title), .init(role: "assistant", text: answer)])
    }

    func testAChatThatWasOnlyOpenedStaysInItsPlace() {
        let history = AOMAIChatHistory(url: nil)
        let first = chat("first", "a"), second = chat("second", "b")
        history.save(first)
        history.save(second)
        var again = first
        again.date = first.date.addingTimeInterval(3_600)
        again.model = "ollama:llama"
        history.save(again)
        XCTAssertEqual(history.records.map(\.id), [second.id, first.id])
        XCTAssertEqual(history.records.last?.date, first.date)
        XCTAssertEqual(history.records.last?.model, "ollama:llama", "the model chosen for it is kept")
        again.messages.append(.init(role: "user", text: "more"))
        history.save(again)
        XCTAssertEqual(history.records.map(\.id), [first.id, second.id], "something was said")
    }

    func testAskAIFindsTheMessageInTheChatsNotOnlyTheFile() throws {
        let home = try folder()
        let url = home.appendingPathComponent("Library/Application Support/AllOfMacOS/AI/chats.json")
        let history = AOMAIChatHistory(url: url)
        let filler = String(repeating: "something else entirely ", count: 60)
        history.save(chat("How do I reach the oracle server?", filler + "ssh oracle, port 2222"))
        history.save(chat("Lunch", filler + "noodles"))
        history.save(chat("Tailscale", filler + "the oracle server is on tailscale"))
        history.flush()
        XCTAssertEqual(AOMAIChatHistory(url: url).records.count, 3, "read as before")
        let found = AOMAILocalTools.search("oracle server", sources: [.aom_chats], home: home)
        XCTAssertTrue(found.text.hasPrefix("3 line(s)"), found.text) // the title, the question and the answer
        XCTAssertFalse(found.text.contains("noodles"), found.text)
        let port = AOMAILocalTools.search("oracle 2222", sources: [.aom_chats], home: home)
        XCTAssertTrue(port.text.hasPrefix("1 line(s)"), port.text)
    }

    func testALongFileIsReadInParts() throws {
        let home = try folder()
        let long = String(repeating: "word ", count: 4_000) // 20,000 characters
        try ((1...30).map { "\($0) \(long)" } + ["the end"]).joined(separator: "\n")
            .write(to: home.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8)
        let first = AOMAILocalTools.readFile("~/log.txt", start: 1, count: 400, home: home)
        XCTAssertFalse(first.isError)
        XCTAssertLessThan(first.text.count, AOMAILocalTools.answerLimit + 2 * AOMAILocalTools.lineLimit)
        XCTAssertTrue(first.text.contains("the line goes on"))
        XCTAssertTrue(first.text.contains("31 lines in all; read on with start_line 1"), String(first.text.suffix(80)))
        let last = AOMAILocalTools.readFile("~/log.txt", start: 31, count: 400, home: home)
        XCTAssertTrue(last.text.contains("31\tthe end"))
        XCTAssertFalse(last.text.contains("read on"))
        XCTAssertTrue(AOMAILocalTools.readFile("~/log.txt", start: 90, count: 5, home: home).isError)
    }

    func testAnErrorThatIsOnlyASentenceIsSaid() {
        XCTAssertEqual(AOMAISSE.errorMessage(#"{"error":"model 'llama9' not found"}"#, status: 404), "model 'llama9' not found")
        XCTAssertTrue(AOMAISSE.errorMessage(#"{"error":{}}"#, status: 401).contains("401"))
    }

    /// What Settings copies for Claude Code is JSON, and says "waiting" only of a permission.
    func testClaudesHookWaitsOnlyForAPermission() throws {
        let settings = try XCTUnwrap(JSONSerialization.jsonObject(with: Data("{\(AgentAlerts.claudeHooks())}".utf8)) as? [String: Any])
        let hooks = try XCTUnwrap(settings["hooks"] as? [String: [[String: Any]]])
        XCTAssertEqual(Set(hooks.keys), ["Notification", "UserPromptSubmit", "Stop"])
        XCTAssertEqual(hooks["Notification"]?.first?["matcher"] as? String, "permission_prompt")
        XCTAssertNil(hooks["Stop"]?.first?["matcher"])
    }

    // MARK: Automation

    func testYesterdayIsADayOfTheCalendar() throws {
        let seoul = try calendar("Asia/Seoul")
        let morning = try date(seoul, 24, 9)
        func text(_ ran: Date) -> String? { AOMAutomationRun.text(ran, now: morning, calendar: seoul) }
        XCTAssertEqual(text(try date(seoul, 23, 8)), "Ran yesterday")
        XCTAssertEqual(text(try date(seoul, 22, 12)), "Ran 2 days ago", "45 hours, and not yesterday")
        XCTAssertEqual(text(try date(seoul, 23, 22)), "Ran 11 h ago")
    }

    func testAnAIToolCannotSaveAStepThatNeverRuns() throws {
        let steps = try JSONSerialization.jsonObject(with: JSONEncoder().encode([TriggerAction(actionType: .pressAccessibilityElement)]))
        XCTAssertThrowsError(try AutomationMCP.call("automation_save_named_trigger", ["name": "Read27", "actions": steps])) { error in
            XCTAssertTrue("\(error)".contains("exact UI title"), "\(error)")
        }
    }

    /// Everything that runs a script or can't be taken back is called out
    /// when a link asks to run it.
    func testALinksQuestionWarnsOfEveryKindOfScript() {
        for type in [ActionType.runShellScript, .runAppleScript, .runJavaScript, .runSwiftScript, .runAppleShortcut, .emptyTrash, .logOut, .forceQuitApplication] {
            XCTAssertEqual(AOMLinkConsent.steps([TriggerAction(actionType: type)]).map(\.risky), [true], type.rawValue)
        }
        XCTAssertEqual(AOMLinkConsent.steps([TriggerAction(actionType: .maximizeWindow)]).map(\.risky), [false])
        var other = TriggerAction(actionType: .triggerNamedTrigger)
        other.parameters.namedTriggerName = "Clean"
        // It runs a script, and itself again, which the runner refuses.
        let named = { (name: String) in name == "Clean" ? [TriggerAction(actionType: .runShellScript), other] : [] }
        XCTAssertEqual(AOMLinkConsent.steps([other], named: named).map(\.risky), [false, true, false])
    }
}
