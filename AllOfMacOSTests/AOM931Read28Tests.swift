import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1 (line reading, part 28): Focus, time tracking, Recap, the tools for
/// presenting and what automations hand on.
@MainActor
final class AOM931Read28Tests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: Focus rounds and a Mac that sleeps

    func testARoundTheMacSleptThroughIsAsLongAsItWasPlanned() throws {
        var plan = FocusSessionPlan(focusMinutes: 25, breakMinutes: 5, rounds: 2)
        plan.longBreakMinutes = 20
        let run = FocusRun(plan: plan, start: t0)
        XCTAssertEqual(run.phaseMinutes, 25)
        XCTAssertEqual(FocusRun(plan: plan, start: t0, minutes: 3).phaseMinutes, 3, "the length asked for, not the plan's")
        // On time, or two minutes into the break.
        let onTime = try XCTUnwrap(run.following(at: run.phaseEnd))
        XCTAssertEqual(onTime.phase, .shortBreak)
        XCTAssertEqual(onTime.phaseMinutes, 5)
        let late = try XCTUnwrap(run.following(at: run.phaseEnd.addingTimeInterval(120)))
        XCTAssertEqual(late.phase, .shortBreak)
        XCTAssertEqual(late.remaining(at: run.phaseEnd.addingTimeInterval(120)), 180, "it began when the round ended")
        // Back after the break: the next round, from now.
        let morning = run.phaseEnd.addingTimeInterval(8 * 3600)
        let next = try XCTUnwrap(run.following(at: morning))
        XCTAssertEqual(next.phase, .focus)
        XCTAssertEqual(next.round, 2)
        XCTAssertEqual(next.phaseStart, morning)
        XCTAssertNil(next.following(at: next.phaseEnd.addingTimeInterval(3600)), "the long break is over too: the plan is done")
        XCTAssertEqual(next.following(at: next.phaseEnd)?.phase, .longBreak)
    }

    // MARK: Break reminders

    @MainActor private final class Desk: FocusSystem {
        var apps: [FocusRunningApp] = []
        var hides = true, quits = true
        var asked: [pid_t] = []
        var shown: [String] = []
        var level = FocusMemoryPressure.normal
        var duringMeasurement: (() -> Void)?
        var holdsMeasurements = false
        var measurements: [() -> Void] = []
        func runningApps() -> [FocusRunningApp] { apps }
        var frontmostBundleID: String?
        func hide(pid: pid_t) -> Bool { asked.append(pid); return hides }
        func terminate(pid: pid_t) -> Bool {
            asked.append(pid)
            if quits { apps.removeAll { $0.pid == pid } }
            return true
        }
        func isRunning(pid: pid_t) -> Bool { apps.contains { $0.pid == pid } }
        func audioActivity() -> FocusAudioActivity? { FocusAudioActivity() }
        func appFootprints(for pids: [pid_t], completion: @escaping ([pid_t: UInt64]) -> Void) {
            duringMeasurement?()
            let reply = { completion(Dictionary(uniqueKeysWithValues: pids.map { ($0, UInt64(1_000)) })) }
            if holdsMeasurements { measurements.append(reply) } else { reply() }
        }
        func memoryPressure() -> FocusMemoryPressure { level }
        func showHUD(symbol: String, title: String, detail: String?, seconds: TimeInterval) { shown.append(title) }
        var isAOMPaused = false
        var pausedApps: Set<String> = []
        var secondsSinceLastInput: TimeInterval = 0
        var holdsReminders = false
    }

    func testBreakRemindersWaitForBothScreenAndSessionAfterWake() {
        let settings = FocusSettingsStore(defaults: TriggerSuppression.defaultsForCurrentProcess(tag: "BreakWake913"))
        settings.settings = FocusSettings()
        settings.settings.eyeBreaksEnabled = true
        settings.settings.standBreaksEnabled = true
        let desk = Desk()
        var now = t0
        let reminders = FocusReminderController(system: desk, settings: settings, clock: { now }, schedules: false)
        reminders.refresh()
        reminders.wentAway(.session)
        reminders.wentAway(.screens)
        reminders.wentAway(.system)
        now = t0.addingTimeInterval(8 * 3600)
        XCTAssertNil(reminders.check(.eyes), "a queued timer must not present a late HUD")
        reminders.returned(.system)
        reminders.refresh()
        XCTAssertNil(reminders.nextDue(.stand))
        reminders.returned(.screens)
        now = now.addingTimeInterval(3600)
        XCTAssertNil(reminders.check(.stand))
        XCTAssertTrue(desk.shown.isEmpty)
        reminders.returned(.session)
        for kind in FocusReminderKind.allCases {
            XCTAssertEqual(reminders.nextDue(kind), now.addingTimeInterval(reminders.interval(for: kind)))
        }
        now = now.addingTimeInterval(20 * 60)
        XCTAssertEqual(reminders.check(.eyes), .remind)
    }

    func testAlreadyLockedScreenResetsBreakClockOnlyOnUnlock() {
        let settings = FocusSettingsStore(defaults: TriggerSuppression.defaultsForCurrentProcess(tag: "BreakLocked"))
        settings.settings = FocusSettings()
        settings.settings.eyeBreaksEnabled = true
        let session = NotificationCenter()
        let screen = AOMScreenUse(workspace: NotificationCenter(), session: session, locked: true)
        var now = t0
        let reminders = FocusReminderController(system: Desk(), settings: settings, clock: { now }, schedules: false)
        reminders.refresh()
        reminders.followScreen(screen)
        now = now.addingTimeInterval(3600)
        XCTAssertNil(reminders.check(.eyes))
        session.post(name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
        XCTAssertEqual(reminders.nextDue(.eyes), now.addingTimeInterval(FocusReminderController.eyeInterval))
    }

    func testABreakTakenBeforeTheReminderCounts() throws {
        XCTAssertEqual(FocusReminderClock.nextLook(due: t0.addingTimeInterval(1_200), now: t0, secondsSinceInput: 0), t0.addingTimeInterval(300))
        XCTAssertEqual(FocusReminderClock.nextLook(due: t0.addingTimeInterval(1_200), now: t0, secondsSinceInput: 100), t0.addingTimeInterval(200),
                       "the moment nobody can have been here for five minutes")
        XCTAssertEqual(FocusReminderClock.nextLook(due: t0.addingTimeInterval(60), now: t0, secondsSinceInput: 0), t0.addingTimeInterval(60))
        XCTAssertEqual(FocusReminderClock.nextLook(due: t0.addingTimeInterval(1_200), now: t0, secondsSinceInput: 900), t0.addingTimeInterval(300))

        let settings = FocusSettingsStore(defaults: TriggerSuppression.defaultsForCurrentProcess(tag: "AOM931Read28Reminders"))
        settings.settings = FocusSettings()
        settings.settings.eyeBreaksEnabled = true
        let desk = Desk()
        var now = t0
        let reminders = FocusReminderController(system: desk, settings: settings, clock: { now }, schedules: false)
        reminders.refresh()
        now = t0.addingTimeInterval(600)
        desk.secondsSinceLastInput = 320
        XCTAssertEqual(reminders.check(.eyes), .rested, "ten minutes in, five of them away")
        XCTAssertEqual(reminders.nextDue(.eyes), now.addingTimeInterval(FocusReminderController.eyeInterval))
        desk.secondsSinceLastInput = 0
        now = t0.addingTimeInterval(1_200)
        XCTAssertEqual(reminders.check(.eyes), .wait(until: t0.addingTimeInterval(1_800)))
        // A film without a key pressed is no break, and it isn't interrupted.
        desk.holdsReminders = true
        desk.secondsSinceLastInput = 700
        XCTAssertEqual(reminders.check(.eyes), .wait(until: t0.addingTimeInterval(1_800)))
        now = t0.addingTimeInterval(1_800)
        XCTAssertEqual(reminders.check(.eyes), .wait(until: now.addingTimeInterval(60)))
        XCTAssertEqual(desk.shown, [])
        desk.holdsReminders = false
        desk.secondsSinceLastInput = 1
        XCTAssertEqual(reminders.check(.eyes), .remind)
        XCTAssertEqual(desk.shown, ["Eye Break"])
    }

    // MARK: Idle apps

    @MainActor private struct Bench {
        let desk = Desk()
        let lists: FocusListsStore
        let settings: FocusSettingsStore
        let activity: FocusActivityStore
        let folder: URL

        init(_ name: String) {
            folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOM931-\(name)-\(UUID().uuidString)", isDirectory: true)
            lists = FocusListsStore(directory: folder)
            activity = FocusActivityStore(directory: folder)
            settings = FocusSettingsStore(defaults: TriggerSuppression.defaultsForCurrentProcess(tag: "AOM931Read28\(name)"))
            settings.settings = FocusSettings()
            desk.apps = [FocusRunningApp(pid: 7, bundleID: "com.example.editor", name: "Editor")]
            lists.addIdleRule(for: FocusAppRef(bundleID: "com.example.editor", name: "Editor"))
        }

        func close() {
            FocusStorage.flush()
            try? FileManager.default.removeItem(at: folder)
        }
    }

    func testIdleQuitsWaitForUnlockAndSessionGraceAfterWake() {
        let bench = Bench("away")
        defer { bench.close() }
        bench.settings.settings.idleAppsEnabled = true
        var now = t0
        let idle = FocusIdleAppsController(system: bench.desk, settings: bench.settings, lists: bench.lists,
                                          activity: bench.activity, clock: { now }, schedules: false)
        let workspace = NotificationCenter(), session = NotificationCenter()
        let screen = AOMScreenUse(workspace: workspace, session: session)
        idle.refresh()
        idle.followScreen(screen)
        session.post(name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        workspace.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        now = t0.addingTimeInterval(7200)
        idle.evaluate()
        workspace.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        now = now.addingTimeInterval(300)
        idle.evaluate()
        session.post(name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
        idle.evaluate()
        XCTAssertTrue(bench.desk.asked.isEmpty)
        now = now.addingTimeInterval(FocusIdleAppsController.wakeGrace + 1)
        idle.evaluate()
        XCTAssertEqual(bench.desk.asked, [7])
    }

    func testAnAppThatDoesNotHideIsAskedOnce() {
        let bench = Bench("hide")
        defer { bench.close() }
        bench.settings.settings.idleAppsEnabled = true
        bench.desk.hides = false
        var now = t0
        let idle = FocusIdleAppsController(system: bench.desk, settings: bench.settings, lists: bench.lists, activity: bench.activity,
                                           clock: { now }, schedules: false)
        idle.refresh()
        now = t0.addingTimeInterval(20 * 60)
        for _ in 0..<3 { idle.evaluate() }
        XCTAssertEqual(bench.desk.asked, [7])
        XCTAssertEqual(bench.activity.items.map(\.kind), [.failed])
        idle.appActivated(bundleID: "com.example.editor", pid: 7)
        idle.appActivated(bundleID: "com.example.mail", pid: 8)
        now = now.addingTimeInterval(20 * 60)
        idle.evaluate()
        XCTAssertEqual(bench.desk.asked, [7, 7], "used and left again: a new turn")
    }

    /// Memory runs low while the listed app was used a moment ago.
    func testLowMemoryIsLookedAtForAsLongAsItLasts() {
        let bench = Bench("memory")
        defer { bench.close() }
        bench.settings.settings.idleAppsEnabled = true
        bench.settings.settings.memoryPressureEnabled = true
        bench.lists.lists.idleRules[0].hideAfterMinutes = nil
        bench.lists.lists.idleRules[0].quitAfterMinutes = nil
        bench.desk.level = .warning
        var now = t0
        let idle = FocusIdleAppsController(system: bench.desk, settings: bench.settings, lists: bench.lists, activity: bench.activity,
                                           clock: { now }, schedules: false)
        idle.refresh()
        now = t0.addingTimeInterval(60)
        idle.pressureChanged(.warning)
        XCTAssertEqual(bench.desk.asked, [], "a minute is too short")
        now = t0.addingTimeInterval(301)
        idle.evaluate()
        XCTAssertEqual(bench.desk.asked, [7])
        idle.appTerminated(bundleID: "com.example.editor", pid: 7)
        XCTAssertEqual(bench.activity.items.first?.kind, .quitUnderPressure)
    }

    func testPressureSkipsAppUsedDuringMeasurementAndContinues() {
        let bench = Bench("pressureReuse")
        defer { bench.close() }
        bench.settings.settings.idleAppsEnabled = true
        bench.settings.settings.memoryPressureEnabled = true
        bench.desk.level = .warning
        bench.desk.apps.append(FocusRunningApp(pid: 8, bundleID: "com.example.mail", name: "Mail"))
        bench.lists.addIdleRule(for: FocusAppRef(bundleID: "com.example.mail", name: "Mail"))
        var now = t0
        let idle = FocusIdleAppsController(system: bench.desk, settings: bench.settings, lists: bench.lists,
                                           activity: bench.activity, clock: { now }, schedules: false)
        idle.refresh()
        now = t0.addingTimeInterval(301)
        bench.desk.duringMeasurement = {
            bench.desk.duringMeasurement = nil
            idle.appActivated(bundleID: "com.example.editor", pid: 7)
            idle.appActivated(bundleID: "com.example.browser", pid: 9)
        }
        idle.pressureChanged(.warning)
        XCTAssertEqual(bench.desk.asked, [8], "only Mail has still been idle five minutes")
    }

    func testTheNextLookWhileMemoryIsLow() {
        let app = FocusRunningApp(pid: 7, bundleID: "com.example.editor", name: "Editor")
        func next(idle: TimeInterval, allowed: Bool = true, exclusion: FocusIdleExclusion? = nil, after: TimeInterval = -1) -> TimeInterval? {
            let rule = FocusIdleRule(bundleID: app.bundleID, name: app.name, quitsUnderMemoryPressure: allowed)
            let decision = FocusIdleDecision(app: app, rule: rule, idleSeconds: idle, exclusion: exclusion)
            return FocusIdleAppsController.nextRelief([decision], now: t0, minimumIdle: 300, allowedAfter: t0.addingTimeInterval(after))?
                .timeIntervalSince(t0)
        }
        XCTAssertEqual(next(idle: 60), 241)
        XCTAssertNil(next(idle: 400), "it was asked now")
        XCTAssertEqual(next(idle: 400, after: 600), 601, "the pause after five quits")
        XCTAssertNil(next(idle: 60, allowed: false))
        XCTAssertNil(next(idle: 60, exclusion: .frontmost), "macOS says when it leaves the front")
    }

    /// Review Apps to Quit works with the rules off, and so does what follows it.
    func testAQuitAskedByHandIsFollowedWithTheRulesOff() throws {
        let bench = Bench("manual")
        defer { bench.close() }
        var now = t0
        let idle = FocusIdleAppsController(system: bench.desk, settings: bench.settings, lists: bench.lists, activity: bench.activity,
                                           clock: { now }, schedules: false)
        bench.desk.quits = false
        idle.quit(idle.quitNowCandidates())
        XCTAssertEqual(idle.quitNowCandidates().count, 0, "it may be asking to save")
        now = t0.addingTimeInterval(65)
        idle.settleQuits()
        XCTAssertEqual(bench.activity.items.first?.kind, .quitDeclined)
        XCTAssertEqual(idle.quitNowCandidates().count, 1, "it can be asked again")
        bench.desk.quits = true
        idle.quit(idle.quitNowCandidates())
        idle.settleQuits()
        let quit = try XCTUnwrap(bench.activity.items.first)
        XCTAssertEqual(quit.kind, .quit)
        XCTAssertEqual(quit.freedBytes, 1_000)
        XCTAssertNil(quit.idleSeconds, "nothing watched how long it was idle")
    }

    func testIdleQuitStaleMeasurementCannotConsumeNewReservation() {
        let bench = Bench("quitReservation")
        defer { bench.close() }
        bench.settings.settings.idleAppsEnabled = true
        bench.desk.holdsMeasurements = true
        var now = t0
        let idle = FocusIdleAppsController(system: bench.desk, settings: bench.settings, lists: bench.lists,
                                          activity: bench.activity, clock: { now }, schedules: false)
        idle.refresh()
        now = t0.addingTimeInterval(7_200)
        idle.evaluate()
        XCTAssertEqual(bench.desk.measurements.count, 1)
        bench.settings.settings.idleAppsEnabled = false
        idle.refresh()
        bench.settings.settings.idleAppsEnabled = true
        idle.refresh()
        now = now.addingTimeInterval(7_200)
        idle.evaluate()
        XCTAssertEqual(bench.desk.measurements.count, 2)
        bench.desk.measurements.removeFirst()()
        XCTAssertTrue(bench.desk.asked.isEmpty)
        bench.desk.measurements.removeFirst()()
        XCTAssertEqual(bench.desk.asked, [7])
    }

    func testIdleQuitDoesNotReportAUserQuitOrDeclineBeforeAsking() {
        let bench = Bench("measuringQuit")
        defer { bench.close() }
        bench.settings.settings.idleAppsEnabled = true
        bench.desk.holdsMeasurements = true
        var now = t0
        let idle = FocusIdleAppsController(system: bench.desk, settings: bench.settings, lists: bench.lists,
                                          activity: bench.activity, clock: { now }, schedules: false)
        idle.refresh()
        now = t0.addingTimeInterval(7_200)
        idle.evaluate()
        now = now.addingTimeInterval(90)
        idle.evaluate()
        XCTAssertTrue(bench.activity.items.isEmpty, "a measurement is not a quit request")
        bench.desk.apps = []
        idle.appTerminated(bundleID: "com.example.editor", pid: 7)
        bench.desk.measurements.removeFirst()()
        XCTAssertTrue(bench.activity.items.isEmpty, "the app quit independently")
        XCTAssertTrue(bench.desk.asked.isEmpty)
    }

    func testIdlePageCoalescesFootprintsAndRejectsReusedPID() {
        let bench = Bench("pageMeasurement")
        defer { bench.close() }
        bench.desk.holdsMeasurements = true
        let idle = FocusIdleAppsController(system: bench.desk, settings: bench.settings, lists: bench.lists,
                                          activity: bench.activity, clock: { self.t0 }, schedules: false)
        for _ in 0..<20 { idle.lookForPage() }
        XCTAssertEqual(bench.desk.measurements.count, 1)
        bench.desk.apps[0].launchDate = t0
        bench.desk.measurements.removeFirst()()
        XCTAssertNil(idle.memory[7], "measurement belongs to a replaced process")
        idle.lookForPage()
        bench.desk.measurements.removeFirst()()
        XCTAssertEqual(idle.memory[7], 1_000)
    }

    func testReviewedManualQuitIsCancelledWhenRuleChanges() {
        let bench = Bench("editedManualQuit")
        defer { bench.close() }
        bench.desk.holdsMeasurements = true
        let idle = FocusIdleAppsController(system: bench.desk, settings: bench.settings, lists: bench.lists,
                                          activity: bench.activity, clock: { self.t0 }, schedules: false)
        idle.quit(idle.quitNowCandidates())
        XCTAssertEqual(bench.desk.measurements.count, 1)
        bench.lists.lists.idleRules[0].isEnabled = false
        bench.desk.measurements.removeFirst()()
        XCTAssertTrue(bench.desk.asked.isEmpty)
    }

    func testPressureEpisodeFromBeforeSleepCannotQuitAfterNewEpisode() {
        let bench = Bench("pressureEpisode")
        defer { bench.close() }
        bench.settings.settings.idleAppsEnabled = true
        bench.settings.settings.memoryPressureEnabled = true
        bench.lists.lists.idleRules[0].hideAfterMinutes = nil
        bench.lists.lists.idleRules[0].quitAfterMinutes = nil
        bench.desk.level = .warning
        bench.desk.holdsMeasurements = true
        var now = t0
        let idle = FocusIdleAppsController(system: bench.desk, settings: bench.settings, lists: bench.lists,
                                          activity: bench.activity, clock: { now }, schedules: false)
        idle.refresh()
        now = t0.addingTimeInterval(600)
        idle.pressureChanged(.warning)
        XCTAssertEqual(bench.desk.measurements.count, 1)
        idle.wentAway()
        idle.cameBack()
        now = now.addingTimeInterval(FocusIdleAppsController.wakeGrace + 1)
        idle.pressureChanged(.warning)
        XCTAssertEqual(bench.desk.measurements.count, 2)
        bench.desk.measurements.removeFirst()()
        XCTAssertTrue(bench.desk.asked.isEmpty)
        bench.desk.measurements.removeFirst()()
        XCTAssertEqual(bench.desk.asked, [7])
    }

    func testPressureReturningToNormalRetiresOldMeasurement() {
        let bench = Bench("pressureRecovery")
        defer { bench.close() }
        bench.settings.settings.idleAppsEnabled = true
        bench.settings.settings.memoryPressureEnabled = true
        bench.lists.lists.idleRules[0].hideAfterMinutes = nil
        bench.lists.lists.idleRules[0].quitAfterMinutes = nil
        bench.desk.level = .warning
        bench.desk.holdsMeasurements = true
        var now = t0
        let idle = FocusIdleAppsController(system: bench.desk, settings: bench.settings, lists: bench.lists,
                                          activity: bench.activity, clock: { now }, schedules: false)
        idle.refresh()
        now = t0.addingTimeInterval(600)
        idle.pressureChanged(.warning)
        XCTAssertEqual(bench.desk.measurements.count, 1)
        idle.pressureChanged(.normal)
        idle.pressureChanged(.warning)
        XCTAssertEqual(bench.desk.measurements.count, 2)
        bench.desk.measurements.removeFirst()()
        XCTAssertTrue(bench.desk.asked.isEmpty)
        bench.desk.measurements.removeFirst()()
        XCTAssertEqual(bench.desk.asked, [7])
    }

    /// One rule that can't be read doesn't take the others along unsaid.
    func testRulesThatCannotBeReadAreKept() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOM931-rules-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { FocusStorage.flush(); try? FileManager.default.removeItem(at: folder) }
        let written = Data(#"{"version":1,"idleRules":[{"bundleID":"com.example.editor","name":"Editor"}]}"#.utf8)
        try written.write(to: folder.appendingPathComponent(FocusListsStore.fileName))
        let lists = FocusListsStore(directory: folder)
        XCTAssertEqual(lists.lists.idleRules, [])
        let kept = try XCTUnwrap(lists.problem?.file)
        lists.addIdleRule(for: FocusAppRef(bundleID: "com.example.mail", name: "Mail"))
        FocusStorage.flush()
        XCTAssertEqual(try Data(contentsOf: kept), written)
        XCTAssertNil(FocusListsStore(directory: folder).problem)
        // An older file without the list is no damage.
        try Data(#"{"version":1}"#.utf8).write(to: folder.appendingPathComponent(FocusListsStore.fileName))
        XCTAssertNil(FocusListsStore(directory: folder).problem)
    }

    // MARK: Time tracking

    func testALineBreakInATitleStaysInItsField() {
        let titles = ["One\r\nTwo", "One\rTwo", "One\nTwo", "One, two", "Say \"hi\""]
        let segments = titles.enumerated().map { index, title in
            TimeSegment(start: t0.addingTimeInterval(Double(index) * 60), end: t0.addingTimeInterval(Double(index) * 60 + 30),
                        bundleID: "app", app: "App", title: title)
        }
        let csv = TimeReport.csv(segments, projects: [], titles: true)
        for title in titles {
            XCTAssertTrue(csv.contains("\"" + title.replacingOccurrences(of: "\"", with: "\"\"") + "\""), title.debugDescription)
        }
    }

    func testAnAppLeftOutCanBeTrackedAgain() {
        let defaults = UserDefaults.standard, key = TimeTracker.Key.excluded, before = defaults.object(forKey: key)
        defer { defaults.set(before, forKey: key) }
        defaults.removeObject(forKey: key)
        let tracker = TimeTracker.shared
        tracker.setExcluded("com.example.player", true)
        tracker.setExcluded("com.example.player", true)
        tracker.setExcluded("com.example.mail", true)
        XCTAssertEqual(defaults.stringArray(forKey: key), ["com.example.player", "com.example.mail"])
        tracker.setExcluded("com.example.player", false)
        XCTAssertEqual(tracker.excluded, ["com.example.mail"])
    }

    // MARK: Automations

    /// The pointer pushed against the top of a display is at the top of it.
    func testThePointerAtTheTopIsOnItsDisplay() {
        let main = CGRect(x: 0, y: 0, width: 1_000, height: 800), above = CGRect(x: 0, y: 800, width: 2_000, height: 1_000)
        func place(_ x: CGFloat, _ y: CGFloat, _ displays: [CGRect]) -> [Double] {
            let at = WorkflowBranchCondition.fraction(of: CGPoint(x: x, y: y), on: displays)
            return [at.x, at.y]
        }
        XCTAssertEqual(place(500, 800, [main]), [0.5, 0])
        XCTAssertEqual(place(500, 800, [main, above]), [0.5, 0], "not the bottom of the display above")
        XCTAssertEqual(place(500, 800, [above, main]), [0.5, 0])
        XCTAssertEqual(place(500, 200, [main, above]), [0.5, 0.75])
        XCTAssertEqual(place(500, 1_800, [main, above]), [0.25, 0])
        XCTAssertEqual(place(-5, 10, [main, above]), [-1, -1])
    }

    func testAValueComesOnlyFromAStepThatRuns() {
        func set(_ name: String, on: Bool = true) -> TriggerAction {
            var action = TriggerAction(actionType: .setVariable)
            action.parameters.variableName = name
            action.isEnabled = on
            return action
        }
        let inThen = set("then"), inElse = set("else"), again = set("first"), last = set("last")
        var branch = TriggerAction(actionType: .ifElse)
        branch.parameters.children = [inThen]
        branch.parameters.elseChildren = [again, inElse]
        let steps = [set("first"), set("off", on: false), branch, last]
        XCTAssertEqual(WorkflowValues.before(inElse.id, in: steps).map(\.name), ["first"], "Then doesn't run before Else")
        var toggle = branch
        toggle.actionType = .toggleOnOff
        XCTAssertEqual(WorkflowValues.before(inElse.id, in: [set("first"), toggle]).map(\.name), ["first", "then"], "On ran before Off")
        let after = WorkflowValues.before(last.id, in: steps)
        XCTAssertEqual(Set(after.map(\.name)), ["first", "then", "else"], "one of the two has run by then")
        XCTAssertEqual(after.first { $0.name == "first" }?.from, "Step 5 · \(ActionType.setVariable.rawValue)")
        var off = branch
        off.isEnabled = false
        XCTAssertEqual(WorkflowValues.before(last.id, in: [set("first"), off, last]).map(\.name), ["first"])
    }

    // MARK: Weather

    /// The night the clock is put forward has no two o'clock.
    func testAnHourOfWeatherIsTheOneTheClockShows() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let day = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 3, day: 14, hour: 12)))
        let rows = ["2027-03-14T00:00", "2027-03-14T14:00", "2027-03-14T23:00", "2027-03-15T00:00", "2027-03-15T01:00"].enumerated().map {
            WeatherHour(time: $1, temperature: Double($0), code: 0, isDay: true)
        }
        let hours = WeatherTimeline.hours(rows, zone: calendar.timeZone, day: day, calendar: calendar)
        XCTAssertEqual(hours.mapValues(\.temperature), [0: 0, 14: 1, 23: 2, 24: 3])
    }
}
