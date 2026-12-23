import AOMCore
import Combine
@testable import AllOfMacOS
import XCTest

/// 9.2: what VoiceOver says of the Focus ring (the 9.1 review: it read
/// "42:10" and nothing else).
final class AOM92FocusTests: XCTestCase {
    func testTheClockIsASentence() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        var run = FocusRun(plan: FocusSessionPlan(), start: start, minutes: 45)
        let now = start.addingTimeInterval(170)
        let left = FocusDurationFormat.spoken(45 * 60 - 170)
        XCTAssertEqual(FocusSessionSection.spoken(run, now: now, awaits: false), "Focus, \(left) left")
        run.pausedUntil = now.addingTimeInterval(300)
        XCTAssertEqual(FocusSessionSection.spoken(run, now: now, awaits: false), "Focus, paused, \(left) left")
        run.round = 2
        XCTAssertEqual(FocusSessionSection.spoken(run, now: now, awaits: true), "Break over. Round 2 waits for its start")
    }

    func testAPauseIsAMomentOfItsOwn() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        var run = FocusRun(plan: FocusSessionPlan(), start: start, minutes: 25)
        XCTAssertEqual(run.nextMoment(after: start), run.phaseEnd)
        let until = start.addingTimeInterval(600)
        run.pausedUntil = until
        XCTAssertEqual(run.nextMoment(after: start.addingTimeInterval(300)), until)
        XCTAssertEqual(run.nextMoment(after: until), run.phaseEnd, "it is over")
        run.pausedUntil = run.phaseEnd.addingTimeInterval(60)
        XCTAssertEqual(run.nextMoment(after: start), run.phaseEnd, "a pause ends with its round")
    }

    /// 11-22: what macOS or AOM tells of isn't looked for.
    @MainActor func testIdleAppsAreLookedAtOnlyForWhatNothingTells() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000)
        let app = FocusRunningApp(pid: 7, bundleID: "com.example.editor", name: "Editor")
        let rule = FocusIdleRule(bundleID: app.bundleID, name: app.name)
        func next(_ exclusion: FocusIdleExclusion?, due: Bool = true, at threshold: Date? = nil, from: Date? = nil, isAsking: Bool = false) -> TimeInterval? {
            let decision = FocusIdleDecision(app: app, rule: rule, idleSeconds: 9_000, exclusion: exclusion, isDue: due, nextThreshold: threshold)
            return FocusIdleAppsController.nextLook([decision], now: now, mayActFrom: from, isAsking: isAsking)?.timeIntervalSince(now)
        }
        XCTAssertEqual(next(.playingAudio), 60, "nothing tells when a sound ends")
        for told in [FocusIdleExclusion.waitingToQuit, .aomPaused, .pausedForApp, .ruleOff] { XCTAssertNil(next(told)) }
        XCTAssertEqual(next(.waitingToQuit, isAsking: true), 30, "asked a moment ago: said once that it is still open")
        XCTAssertEqual(next(nil, due: false, at: now.addingTimeInterval(600)), 600)
        XCTAssertEqual(next(.waitingToQuit, at: now.addingTimeInterval(600)), 600)
        XCTAssertEqual(next(nil, from: now.addingTimeInterval(120)), 121)
    }

    @MainActor private final class StillMac: FocusSystem {
        var apps: [FocusRunningApp] = []
        func runningApps() -> [FocusRunningApp] { apps }
        var frontmostBundleID: String?
        func hide(pid: pid_t) -> Bool { false }
        func terminate(pid: pid_t) -> Bool { false }
        func isRunning(pid: pid_t) -> Bool { true }
        func audioActivity() -> FocusAudioActivity? { nil }
        func appFootprints(for pids: [pid_t], completion: @escaping ([pid_t: UInt64]) -> Void) {
            completion(Dictionary(uniqueKeysWithValues: pids.map { ($0, 1_000) }))
        }
        func memoryPressure() -> FocusMemoryPressure { .normal }
        func showHUD(symbol: String, title: String, detail: String?, seconds: TimeInterval) {}
        var isAOMPaused = false
        var pausedApps: Set<String> = []
        var secondsSinceLastInput: TimeInterval = 0
        var holdsReminders = false
    }

    /// 11-27: what the Focus page shows is read together and drawn when it differs.
    @MainActor func testTheFocusPageIsReadTogether() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOM92-focus-\(UUID().uuidString)", isDirectory: true)
        defer { FocusStorage.flush(); try? FileManager.default.removeItem(at: folder) }
        let mac = StillMac()
        mac.apps = [FocusRunningApp(pid: 7, bundleID: "com.example.editor", name: "Editor")]
        let lists = FocusListsStore(directory: folder)
        let idle = FocusIdleAppsController(system: mac, settings: FocusSettingsStore(defaults: TriggerSuppression.defaultsForCurrentProcess(tag: "AOM92Focus")),
                                           lists: lists, activity: FocusActivityStore(directory: folder),
                                           clock: { Date(timeIntervalSinceReferenceDate: 1_000) }, schedules: false)
        lists.onChange = { _, _ in idle.refresh() }
        idle.lookForPage()
        XCTAssertTrue(idle.shownRows.isEmpty)
        lists.addIdleRule(for: FocusAppRef(bundleID: "com.example.editor", name: "Editor"))
        XCTAssertEqual(idle.shownRows.map(\.app?.pid), [7], "a new rule shows at once")
        idle.lookForPage()
        XCTAssertEqual(idle.shownRows.first?.memoryBytes, 1_000)
        var drawn = 0
        let token = idle.$shownRows.dropFirst().sink { _ in drawn += 1 }
        idle.lookForPage()
        XCTAssertEqual(drawn, 0)
        mac.apps = []
        idle.lookForPage()
        XCTAssertEqual(drawn, 1)
        XCTAssertNil(idle.shownRows.first?.app)
        token.cancel()
    }

    /// 12-22: the plan is decoded once for what is saved, and a plan saved by something else is seen.
    @MainActor func testTheSavedPlanIsReadAgainOnlyWhenItChanged() {
        let defaults = UserDefaults.standard, key = FocusSessionPlan.storageKey, before = defaults.object(forKey: key)
        defer { defaults.set(before, forKey: key) }
        var plan = FocusSessionPlan()
        plan.focusMinutes = 45
        FocusSession.plan = plan
        XCTAssertEqual(FocusSession.plan.focusMinutes, 45)
        XCTAssertEqual(FocusSession.plan, plan)
        plan.focusMinutes = 60
        defaults.setEncoded(plan, forKey: key)
        XCTAssertEqual(FocusSession.plan.focusMinutes, 60, "a restored backup writes the defaults directly")
    }

    /// 12-18: a list of rounds that can't be read is kept and said, not saved over.
    @MainActor func testFocusRoundsThatCannotBeReadAreKept() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOM92-rounds-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(FocusNotes.fileName)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            try? FileManager.default.removeItem(at: folder)
        }
        try Data("[]".utf8).write(to: file)
        let fine = FocusNotes(directory: folder)
        fine.load()
        XCTAssertNil(fine.problem)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        let locked = FocusNotes(directory: folder)
        locked.load()
        XCTAssertEqual(locked.problem?.blocksSaving, true)
        XCTAssertEqual(locked.problem?.title, "Your list of focus rounds can't be saved")
    }
}
