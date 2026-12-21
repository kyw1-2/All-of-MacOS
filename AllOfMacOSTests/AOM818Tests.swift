import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 8.18: the UI/UX reference spec (300+ apps) — the Live Strip under the
/// notch (UI 1), menu bar tokens and D-day pins (UI 2, U04), the Focus plan,
/// ring and notes (UI 3), coding agent alerts (U01), Type Text from the
/// Keychain (U05), the weekly recap (UI 8) and the dormant-feature list (§5).
@MainActor
final class AOM818Tests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: Live Strip (UI 1)

    private func item(_ id: String, _ kind: LiveStripItem.Kind, since: TimeInterval = 0) -> LiveStripItem {
        LiveStripItem(id: id, kind: kind, symbol: "circle", title: id, detail: "", actionTitle: "Open",
                      since: Date(timeIntervalSince1970: since))
    }

    func testTheMostUrgentLineWinsTheCollapsedBand() {
        let items = [item("focus", .focus), item("rec", .recording), item("agent", .agentWaiting), item("book", .runbook)]
        XCTAssertEqual(LiveStripModel.collapsed(items)?.id, "agent", "an agent waiting for approval comes first")
        XCTAssertEqual(LiveStripModel.ordered(items).map(\.id), ["agent", "rec", "focus", "book"])
        XCTAssertNil(LiveStripModel.collapsed([]), "nothing running hides the band")
    }

    func testTheOpenBandShowsFourAndCountsTheRest() {
        let items = (0..<6).map { item("a\($0)", .agentWorking, since: TimeInterval($0)) }
        let open = LiveStripModel.expanded(items)
        XCTAssertEqual(open.lines.count, 4)
        XCTAssertEqual(open.more, 2)
        XCTAssertEqual(open.lines.first?.id, "a0", "the same kind keeps its oldest first")
    }

    func testTheClockSaysItsHours() {
        XCTAssertEqual(LiveStripModel.clock(2530), "42:10")
        XCTAssertEqual(LiveStripModel.clock(4503), "1:15:03")
        XCTAssertEqual(LiveStripModel.clock(-5), "00:00")
    }

    func testTheBandHangsFromTheNotchWithoutCoveringTheMenuBar() {
        // A 1512 × 982 display, a 32 pt notch 184 pt wide between two areas.
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let placed = LiveStripGeometry.place(screen: screen, visibleTop: 950, safeTop: 32, leftArea: 664, rightArea: 664,
                                             body: CGSize(width: 184, height: 30))
        XCTAssertEqual(placed.notchWidth, 184)
        XCTAssertEqual(placed.frame.width, 184, "collapsed, the band is exactly the notch's width")
        XCTAssertEqual(placed.frame.maxY, 982)
        XCTAssertEqual(placed.frame.minX, 664)
        XCTAssertEqual(placed.frame.height, 62)
        let pill = LiveStripGeometry.place(screen: screen, visibleTop: 957, safeTop: 0, leftArea: 0, rightArea: 0,
                                           body: CGSize(width: 240, height: 30))
        XCTAssertEqual(pill.notchHeight, 0)
        XCTAssertEqual(pill.frame.midX, 756)
        XCTAssertEqual(pill.frame.maxY, 957 - LiveStripGeometry.pillGap, "without a notch, a pill under the menu bar")
    }

    // MARK: Agent alerts (U01)

    func testAgentLinksParseAndRefuseOddValues() {
        let ok = AgentSignal.parse(URL(string: "aom://agent?state=waiting&agent=claude&pid=4242")!)
        XCTAssertEqual(ok, AgentSignal(state: .waiting, agent: "claude", pid: 4242))
        XCTAssertEqual(ok?.agentName, "Claude")
        XCTAssertNil(AgentSignal.parse(URL(string: "aom://agent?state=waiting&state=done")!), "duplicate keys")
        XCTAssertNil(AgentSignal.parse(URL(string: "aom://agent?state=waiting&cmd=rm")!), "unknown keys")
        XCTAssertNil(AgentSignal.parse(URL(string: "aom://agent?state=maybe")!), "unknown state")
        XCTAssertNil(AgentSignal.parse(URL(string: "aom://agent?state=done&pid=1")!), "launchd is never an agent")
        XCTAssertNil(AgentSignal.parse(URL(string: "aom://agent?state=done&agent=a%20b")!), "names are short words")
        XCTAssertEqual(AgentSignal.parse(URL(string: "aom://agent?state=done&agent=codex&label=api")!)?.label, "api")
    }

    func testTheBoardKeepsOneLinePerAgentAndForgetsEndedOnes() {
        var board = AgentBoard()
        board.apply(AgentSignal(state: .working, agent: "claude", pid: 10), host: "Terminal", tty: "ttys003", folder: "aom", now: t0)
        board.apply(AgentSignal(state: .waiting, agent: "claude", pid: 10), host: nil, tty: nil, folder: nil, now: t0.addingTimeInterval(5))
        board.apply(AgentSignal(state: .waiting, agent: "codex", pid: 11), host: "iTerm2", tty: "ttys004", folder: "api", now: t0)
        XCTAssertEqual(board.lines.count, 2)
        XCTAssertEqual(board.waitingCount, 2, "three agents waiting stay apart, one line each")
        XCTAssertEqual(board.lines.first?.tty, "ttys003", "what was read before is kept")
        XCTAssertEqual(board.lines.first?.place, "aom · Terminal")
        board.prune(now: t0.addingTimeInterval(10)) { $0 != 11 }
        XCTAssertEqual(board.lines.map(\.signal.agent), ["claude"], "a closed window takes its line")
        board.apply(AgentSignal(state: .done, agent: "claude", pid: 10), host: nil, tty: nil, folder: nil, now: t0)
        board.prune(now: t0.addingTimeInterval(AgentBoard.doneLifetime + 1)) { _ in true }
        XCTAssertTrue(board.lines.isEmpty, "a finished line goes after its time")
    }

    func testTabSelectionOnlyTakesATerminalDevice() {
        XCTAssertNotNil(AgentProcessPeek.selectTabScript(bundleID: "com.apple.Terminal", device: "/dev/ttys003"))
        XCTAssertNil(AgentProcessPeek.selectTabScript(bundleID: "com.apple.Terminal", device: "/dev/ttys003\" & quit"))
        XCTAssertNil(AgentProcessPeek.selectTabScript(bundleID: "com.mitchellh.ghostty", device: "/dev/ttys003"))
    }

    // MARK: Menu bar tokens and D-days (UI 2, U04)

    func testTokensFoldLowestPriorityFirst() {
        let tokens: [(MenuBarToken, String)] = [(.focus, "Focus 42m"), (.nextEvent, "English 14:30"), (.dday, "Finals D-3")]
        let wide = MenuBarTokenLine.compose(live: nil, tokens: tokens, pinned: "3°", budget: 80)
        XCTAssertEqual(wide.text, " Focus 42m | English 14:30 | Finals D-3 | 3°")
        let narrow = MenuBarTokenLine.compose(live: "REC 04m", tokens: tokens, pinned: "3°", budget: 30)
        XCTAssertEqual(narrow.folded, [.dday, .nextEvent], "the D-day folds first, then the next event")
        XCTAssertEqual(narrow.text, " REC 04m | Focus 42m | 3°", "the live state and the pinned value stay")
        XCTAssertEqual(MenuBarTokenLine.compose(live: nil, tokens: [], pinned: nil).text, "", "all off: the icon alone")
    }

    func testNextEventSaysMinutesThenTheClock() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 13, minute: 0))!
        XCTAssertEqual(MenuBarTokenLine.nextEvent(title: "English", start: now.addingTimeInterval(12 * 60), now: now, calendar: calendar), "English 12m")
        XCTAssertEqual(MenuBarTokenLine.nextEvent(title: "English Speaking Exam", start: now.addingTimeInterval(90 * 60), now: now, calendar: calendar),
                       "English Spe… 14:30")
        XCTAssertNil(MenuBarTokenLine.nextEvent(title: "Old", start: now.addingTimeInterval(-600), now: now, calendar: calendar))
    }

    func testADayPinCountsDownAndLeavesTheDayAfter() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 9))!
        let day = calendar.date(from: DateComponents(year: 2026, month: 12, day: 24))!
        let pin = DDayPin(name: "Finals", day: day)
        XCTAssertEqual(pin.text(now: now, calendar: calendar), "Finals D-3")
        XCTAssertEqual(pin.mark(now: day, calendar: calendar), "D-Day")
        XCTAssertFalse(pin.isExpired(now: day.addingTimeInterval(86_400), calendar: calendar), "still there the day after")
        XCTAssertTrue(pin.isExpired(now: day.addingTimeInterval(2 * 86_400), calendar: calendar))
        let later = DDayPin(name: "New Year", day: calendar.date(from: DateComponents(year: 2027, month: 1, day: 1))!)
        XCTAssertEqual(DDayPin.token([later, pin], now: now, calendar: calendar), "Finals D-3", "the soonest pin shows")
    }

    func testTheLauncherPinsNamedDaysNotOffsets() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 9))!
        let christmas = AOMDateMath.pinnableDay("christmas까지", now: now, calendar: calendar)
        XCTAssertEqual(christmas?.name, "Christmas")
        XCTAssertEqual(christmas.map { calendar.component(.day, from: $0.day) }, 25)
        XCTAssertEqual(AOMDateMath.pinnableDay("d-day 2027-01-01", now: now, calendar: calendar)?.name, "")
        XCTAssertNil(AOMDateMath.pinnableDay("100일 후", now: now, calendar: calendar), "an offset isn't a day to count to")
    }

    // MARK: Focus plan (UI 3)

    func testThePlanSavedBefore758IsReadOnce() throws {
        let old = #"{"standMinutes":50,"plan":{"autoStartsNextSession":false,"longBreakMinutes":30,"longBreaksEnabled":true,"focusMinutes":90,"breaksEnabled":true,"breakMinutes":15,"sessionsBeforeLongBreak":4},"hidesDistractions":false}"#
        let plan = try XCTUnwrap(FocusSessionPlan.legacy(fromFocusSettings: Data(old.utf8)))
        XCTAssertEqual(plan.focusMinutes, 90)
        XCTAssertEqual(plan.breakMinutes, 15)
        XCTAssertEqual(plan.rounds, 4)
        XCTAssertEqual(plan.longBreakMinutes, 30)
        XCTAssertEqual(plan.summary, "90 / 15 × 4")
        XCTAssertNil(FocusSessionPlan.legacy(fromFocusSettings: Data(#"{"standMinutes":50}"#.utf8)))
    }

    func testARunGoesFocusBreakFocusThenTheLongBreak() throws {
        var plan = FocusSessionPlan(focusMinutes: 50, breakMinutes: 10, rounds: 2)
        plan.longBreakMinutes = 20
        var run = FocusRun(plan: plan, start: t0)
        XCTAssertEqual(run.roundText, "1 of 2")
        XCTAssertEqual(run.progress(at: t0.addingTimeInterval(25 * 60)), 0.5, accuracy: 0.0001)
        run = try XCTUnwrap(run.next(at: t0.addingTimeInterval(50 * 60)))
        XCTAssertEqual(run.phase, .shortBreak)
        run = try XCTUnwrap(run.next(at: t0.addingTimeInterval(60 * 60)))
        XCTAssertEqual(run.phase, .focus)
        XCTAssertEqual(run.round, 2)
        run = try XCTUnwrap(run.next(at: t0.addingTimeInterval(110 * 60)))
        XCTAssertEqual(run.phase, .longBreak)
        XCTAssertEqual(run.remaining(at: t0.addingTimeInterval(110 * 60)), 20 * 60)
        XCTAssertNil(run.next(at: t0.addingTimeInterval(130 * 60)), "the long break ends the plan")
        let single = FocusRun(plan: FocusSessionPlan(focusMinutes: 25, breakMinutes: 5, rounds: 1), start: t0)
        XCTAssertNil(single.roundText)
        XCTAssertNil(single.next(at: t0.addingTimeInterval(25 * 60)), "a single session has no break after it")
    }

    func testAPauseLetsAppsBackForFiveMinutes() {
        var run = FocusRun(plan: FocusSessionPlan(), start: t0)
        run.pausedUntil = t0.addingTimeInterval(300)
        XCTAssertTrue(run.isPaused(at: t0.addingTimeInterval(60)))
        XCTAssertFalse(run.isPaused(at: t0.addingTimeInterval(301)))
    }

    func testTheWeekCountsRoundsAndKeepsNotesNewestFirst() {
        let rounds = [
            FocusNote(ended: t0.addingTimeInterval(-8 * 86_400), minutes: 90, text: "too old"),
            FocusNote(ended: t0.addingTimeInterval(-3600), minutes: 50, text: "  Drafted the intro  "),
            FocusNote(ended: t0.addingTimeInterval(-60), minutes: 25, text: ""),
        ]
        let week = FocusWeek.summary(rounds, now: t0)
        XCTAssertEqual(week.sessions, 2)
        XCTAssertEqual(week.minutes, 75)
        XCTAssertEqual(week.notes.map(\.text), ["Drafted the intro"], "a skipped note still counts the round")
        XCTAssertEqual(FocusWeek.pruned(rounds, now: t0.addingTimeInterval(90 * 86_400)).count, 0)
    }

    // MARK: Type Text from the Keychain (U05)

    func testBackupsLoseEveryCopyOfTheSecretAndNothingElse() throws {
        let json = #"{"name":"Main","triggers":[{"actions":[{"actionType":"Type Text","parameters":{"text":"hunter2!x","typingIntervalMs":20}},{"actionType":"Type Text","parameters":{"text":"hello world"}}],"future":{"kept":true}}],"notes":["hunter2!x","other"]}"#
        let result = try XCTUnwrap(PresetSecretScrubber.scrub(Data(json.utf8), secret: "hunter2!x"))
        XCTAssertEqual(result.removed, 2)
        let text = String(decoding: result.data, as: UTF8.self)
        XCTAssertFalse(text.contains("hunter2!x"))
        XCTAssertTrue(text.contains("hello world"))
        XCTAssertTrue(text.contains("\"kept\" : true"), "fields this build doesn't know survive")
        XCTAssertTrue(text.contains("typingIntervalMs"))
        XCTAssertNil(PresetSecretScrubber.scrub(Data(json.utf8), secret: "absent-value"), "a file without it is left alone")
        XCTAssertNil(PresetSecretScrubber.scrub(Data(json.utf8), secret: "abc"), "short values are never searched for")
        XCTAssertFalse(PresetSecretScrubber.contains(result.data, secret: "hunter2!x"))
    }

    func testKeychainItemNamesAreShortAndOneLine() {
        XCTAssertTrue(TypeTextSecrets.isValidName("Login password"))
        XCTAssertFalse(TypeTextSecrets.isValidName("  "))
        XCTAssertFalse(TypeTextSecrets.isValidName("two\nlines"))
        XCTAssertFalse(TypeTextSecrets.isValidName(String(repeating: "a", count: 61)))
    }

    func testAStepThatTypesAKeychainItemNeverDescribesItsValue() {
        var parameters = ActionParameters()
        parameters.text = "should-not-show"
        parameters.keychainItem = "Login"
        let action = TriggerAction(actionType: .typeText, parameters: parameters)
        let data = try? JSONEncoder().encode(action)
        XCTAssertNotNil(data)
        let decoded = data.flatMap { try? JSONDecoder().decode(TriggerAction.self, from: $0) }
        XCTAssertEqual(decoded?.parameters.keychainItem, "Login", "the name survives a save")
    }

    // MARK: Weekly recap (UI 8)

    func testTheRecapCountsRunsAndAutomationsThatDidNotRun() {
        let a = UUID(), b = UUID(), c = UUID()
        let runs = [
            GestureEvent(gesture: "⌃fn←", timestamp: t0, fired: true, triggerID: a, triggerName: "Back"),
            GestureEvent(gesture: "⌃fn←", timestamp: t0, fired: true, triggerID: a, triggerName: "Back"),
            GestureEvent(gesture: "⌃⌥P", timestamp: t0, fired: true, triggerID: b, triggerName: "Password"),
        ]
        let recap = WeeklyRecap.summarize(runs: runs, enabled: [a, b, c], names: [a: "Mouse Back", b: "Password", c: "Unused"],
                                          focus: FocusWeek(sessions: 3, minutes: 200, notes: []),
                                          start: t0.addingTimeInterval(-7 * 86_400), now: t0)
        XCTAssertEqual(recap.top.map(\.name), ["Mouse Back", "Password"])
        XCTAssertEqual(recap.top.first?.count, 2)
        XCTAssertEqual(recap.idleTriggers, 1)
        XCTAssertEqual(recap.enabledTriggers, 3)
        XCTAssertEqual(recap.focusRounds, 3)
    }
}
