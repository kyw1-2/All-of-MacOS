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
            completion(Dictionary(uniqueKeysWithValues: pids.map { ($0, 1_000) }))
        }
        func memoryPressure() -> FocusMemoryPressure { level }
        func showHUD(symbol: String, title: String, detail: String?, seconds: TimeInterval) { shown.append(title) }
        var isAOMPaused = false
        var pausedApps: Set<String> = []
        var secondsSinceLastInput: TimeInterval = 0
        var holdsReminders = false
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

    // MARK: Time tracking

    func testALineBreakInATitleStaysInItsField() {
        let titles = ["One\r\nTwo", "One\rTwo", "One\nTwo", "One, two", "Say \"hi\""]
        let segments = titles.enumerated().map { index, title in
            TimeSegment(start: t0.addingTimeInterval(Double(index) * 60), end: t0.addingTimeInterval(Double(index) * 60 + 30),
                        bundleID: "app", app: "App", title: title)
        }
        let csv = TimeReport.csv(segments, projects: [])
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
}
