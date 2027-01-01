import AOMCore
import AppKit

/// 8.7 (from 8.5, Raycast Focus): a timed session that keeps distracting apps away.
/// While it runs, a messaging, social or video app that comes to the front
/// is hidden at once, with a HUD saying how long is left; those already
/// open are hidden when it starts. Nothing is quit.
///
/// 8.18 (spec UI 3, R02; Session, Focused Work, Opal): a session follows a
/// plan — focus, a break, again, a long break after the last round — with a
/// ring and "2 of 4" in the HUD, the band under the notch and the Focus page.
/// Breaks let every app come forward. Its protection is chosen when it
/// starts: "Can pause" keeps Pause 5 Minutes and End in the launcher and the
/// band; "Until it ends" offers neither, but quitting AOM or turning Focus off
/// still ends it. After each focus round a one-line note can be written
/// (skippable, kept on this Mac only). It belongs to the Focus module.
@MainActor
final class FocusSession {
    static let shared = FocusSession()

    /// Posted on start, every phase change, a pause and the end.
    static let didChange = Notification.Name("AOMFocusSessionDidChange")

    /// Bundle IDs kept away during a session.
    static let blockedApps: Set<String> = [
        // Messaging
        "com.apple.MobileSMS", "com.kakao.KakaoTalkMac", "com.tinyspeck.slackmacgap", "com.hnc.Discord",
        "ru.keepcoder.Telegram", "net.whatsapp.WhatsApp", "jp.naver.line.mac", "com.facebook.archon",
        // Social and news
        "com.apple.news", "maccatalyst.com.atebits.Tweetie2", "com.reddit.Reddit", "com.burbn.instagram",
        // Video, music and games
        "com.apple.TV", "com.apple.Music", "com.spotify.client", "com.netflix.Netflix", "com.apple.podcasts",
        "com.valvesoftware.steam", "com.apple.Arcade",
    ]

    static let pauseMinutes = 5

    private(set) var run: FocusRun?
    /// A break ended and the plan waits for the next round to be started.
    private(set) var awaitsNextRound = false
    private var observers: [NSObjectProtocol] = []
    private var timer: Timer?

    /// The end of the running phase (nil while none runs or a round waits).
    var endsAt: Date? { awaitsNextRound ? nil : run?.phaseEnd }

    /// The plan last read and what it was read from. 9.2 (re-review 12-22):
    /// the Focus page decoded it whenever something around it was drawn.
    private static var planRead: (data: Data, plan: FocusSessionPlan)?

    /// The saved plan (the 90/15 plan saved before 7.58 is its first value).
    static var plan: FocusSessionPlan {
        get {
            let defaults = UserDefaults.standard
            if let data = defaults.data(forKey: FocusSessionPlan.storageKey) {
                if let planRead, planRead.data == data { return planRead.plan }
                if let stored = try? JSONDecoder().decode(FocusSessionPlan.self, from: data) {
                    planRead = (data, stored)
                    return stored
                }
            }
            if let old = defaults.data(forKey: FocusSettingsStore.defaultsKey), let legacy = FocusSessionPlan.legacy(fromFocusSettings: old) {
                return legacy
            }
            return FocusSessionPlan()
        }
        set {
            UserDefaults.standard.setEncoded(newValue, forKey: FocusSessionPlan.storageKey)
            NotificationCenter.default.post(name: didChange, object: nil)
        }
    }

    /// Starts the saved plan. 9.5.9: never over a session that runs or waits for
    /// its next round; a button that was drawn before it began ended it.
    func startPlan() {
        guard run == nil else { return }
        begin(FocusRun(plan: Self.plan, start: Date()))
    }

    /// One session of `minutes` (the launcher's "focus 50m"), with the saved protection.
    func start(minutes: Int) {
        var plan = Self.plan
        plan.focusMinutes = FocusSettings.clamp(minutes, FocusSessionPlan.focusRange)
        plan.rounds = 1
        begin(FocusRun(plan: plan, start: Date(), minutes: minutes))
    }

    private func begin(_ newRun: FocusRun) {
        stop(announce: false, force: true)
        run = newRun
        awaitsNextRound = false
        hideBlockedApps()
        let center = NSWorkspace.shared.notificationCenter
        observers = [center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { FocusSession.shared.activated(app) }
        }, center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            // The timer's clock stands still while the Mac sleeps.
            MainActor.assumeIsolated { FocusSession.shared.reached() }
        }]
        schedule()
        // 9.3.1: how long this round lasts. "focus 3m" said five minutes, the
        // plan's shortest, and ended after three.
        let minutes = newRun.phaseMinutes
        FocusEnvironment.shared.system.showHUD(
            symbol: "moon.fill", title: "Focus for \(KeepAwakeDurationQuery.title(minutes: minutes))",
            detail: ["Until \(newRun.phaseEnd.aomTime)", newRun.roundText.map { "round \($0)" },
                     newRun.plan.protection == .untilEnd ? "until it ends" : nil].compactMap { $0 }.joined(separator: " · "),
            seconds: 2)
        changed()
    }

    /// Minutes left in the running phase, rounded up; nil when no session runs.
    var minutesLeft: Int? {
        endsAt.map { max(1, Int(($0.timeIntervalSinceNow / 60).rounded(.up))) }
    }

    /// Whether Pause and End are offered (a running "Can pause" session).
    var canInterrupt: Bool { run.map { $0.plan.protection == .snoozable } ?? false }

    /// Blocked apps may come forward for five minutes; the timer keeps running.
    func pause() {
        guard var current = run, canInterrupt, !current.phase.isBreak else { return }
        current.pausedUntil = Date().addingTimeInterval(TimeInterval(Self.pauseMinutes * 60))
        run = current
        schedule()
        FocusEnvironment.shared.system.showHUD(symbol: "pause.circle", title: "Apps Open for \(Self.pauseMinutes) Minutes",
                                               detail: "The timer goes on", seconds: 1.6)
        changed()
    }

    /// 9.5.9: the five minutes end early.
    func resumeBlocking() {
        guard var current = run, current.pausedUntil != nil else { return }
        current.pausedUntil = nil
        run = current
        hideBlockedApps()
        schedule()
        changed()
    }

    /// Ends the session. `force` (quitting AOM, Focus turned off, a new
    /// session) also ends one started "Until it ends".
    func stop(announce: Bool, force: Bool = false) {
        guard force || run == nil || canInterrupt else {
            FocusEnvironment.shared.system.showHUD(symbol: "lock.fill", title: "Focus Runs Until It Ends",
                                                   detail: "Quit AOM or turn Focus off to end it now", seconds: 1.8)
            return
        }
        let wasRunning = run != nil
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers = []
        timer?.invalidate()
        timer = nil
        run = nil
        awaitsNextRound = false
        if announce, wasRunning {
            FocusEnvironment.shared.system.showHUD(symbol: "moon.zzz", title: "Focus Session Ended",
                                                   detail: "Every app opens as usual", seconds: 1.6)
        }
        if wasRunning { changed() }
    }

    /// Starts the round a finished break left waiting.
    func startNextRound() {
        guard awaitsNextRound, var current = run else { return }
        let now = Date()
        current.phaseStart = now
        current.phaseEnd = now.addingTimeInterval(TimeInterval(current.plan.focusMinutes * 60))
        run = current
        awaitsNextRound = false
        hideBlockedApps()
        schedule()
        FocusEnvironment.shared.system.showHUD(symbol: "moon.fill", title: "Round \(current.round) of \(current.plan.rounds)",
                                               detail: "Until \(current.phaseEnd.aomTime)", seconds: 1.6)
        changed()
    }

    // MARK: Phases

    private func schedule() {
        timer?.invalidate()
        guard let current = run, !awaitsNextRound else { timer = nil; return }
        let timer = Timer(fire: current.nextMoment(after: Date()), interval: 0, repeats: false) { _ in
            MainActor.assumeIsolated { FocusSession.shared.reached() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// The phase is over, or the pause inside it. 9.2: a pause that ended was
    /// noticed by nothing: what was opened in those five minutes stayed until
    /// the end of the round, and the menu bar went on saying Paused.
    private func reached(now: Date = Date()) {
        guard let current = run, !awaitsNextRound else { return }
        guard current.phaseEnd > now else { phaseEnded(); return }
        if current.pausedUntil != nil, !current.isPaused(at: now) {
            run?.pausedUntil = nil
            hideBlockedApps()
            changed()
        }
        schedule()
    }

    private func phaseEnded() {
        guard let current = run else { return }
        let now = Date()
        if current.phase == .focus {
            // 9.3.1: the round's own length and end. A Mac that slept through
            // the end counted until it woke: 25 minutes were eight hours of
            // focus, on the next day.
            let minutes = current.phaseMinutes
            let asksForNote = current.plan.asksForNote && !FocusEnvironment.shared.isolated
            FocusNotes.shared.recordRound(ended: min(now, current.phaseEnd), minutes: minutes, asksForNote: asksForNote)
            if asksForNote {
                FocusNotePrompt.shared.ask(minutes: minutes)
            }
        }
        guard let next = current.following(at: now) else {
            stop(announce: false, force: true)
            FocusEnvironment.shared.system.showHUD(symbol: "checkmark.circle", title: "Focus Plan Done",
                                                   detail: current.plan.rounds > 1 ? "\(current.plan.rounds) rounds" : "Every app opens as usual",
                                                   seconds: 2)
            return
        }
        if next.phase == .focus, !next.plan.autoStartsNext {
            run = next
            awaitsNextRound = true
            timer?.invalidate()
            timer = nil
            FocusEnvironment.shared.system.showHUD(symbol: "cup.and.saucer", title: "Break Over",
                                                   detail: "Start round \(next.round) from the launcher or the island",
                                                   seconds: 2.5)
            changed()
            return
        }
        run = next
        if next.phase == .focus { hideBlockedApps() }
        schedule()
        FocusEnvironment.shared.system.showHUD(
            symbol: next.phase.isBreak ? "cup.and.saucer" : "moon.fill",
            title: next.phase.isBreak ? "\(next.phase.title) · \(KeepAwakeDurationQuery.title(minutes: Int((next.remaining(at: now) / 60).rounded(.up))))"
                : "Round \(next.round) of \(next.plan.rounds)",
            detail: next.phase.isBreak ? "Every app opens until the break ends" : "Until \(next.phaseEnd.aomTime)",
            seconds: 2)
        changed()
    }

    // MARK: Apps

    /// Apps stay hidden only in a focus phase that isn't paused.
    private var blocks: Bool {
        guard let current = run, !awaitsNextRound, current.phase == .focus else { return false }
        return !current.isPaused(at: Date())
    }

    private func hideBlockedApps() {
        guard blocks else { return }
        let system = FocusEnvironment.shared.system
        for app in system.runningApps() where Self.blockedApps.contains(app.bundleID) && !app.isHidden {
            _ = system.hide(pid: app.pid)
        }
    }

    private func activated(_ app: NSRunningApplication?) {
        guard blocks, let app, let id = app.bundleIdentifier, Self.blockedApps.contains(id) else { return }
        let system = FocusEnvironment.shared.system
        guard system.hide(pid: app.processIdentifier) else { return }
        let hint = canInterrupt ? "Open Blocked Apps is in the launcher" : "Focus runs until it ends"
        system.showHUD(symbol: "moon.fill", title: "\(app.localizedName ?? "This app") waits for Focus",
                       detail: "\(KeepAwakeDurationQuery.title(minutes: minutesLeft ?? 1)) left · \(hint)",
                       seconds: 1.6)
    }

    private func changed() {
        NotificationCenter.default.post(name: Self.didChange, object: nil)
        AOMMenuBarStatus.changed()
    }
}

/// The rounds that ended and their notes (`focus-rounds-v1.json` in the Focus
/// folder; 90 days kept). Nothing leaves the Mac.
@MainActor
final class FocusNotes: ObservableObject {
    static let shared = FocusNotes()
    static let fileName = "focus-rounds-v1.json"

    @Published private(set) var rounds: [FocusNote] = []
    /// The file couldn't be read. 9.2 (re-review 12-18): the next round was
    /// saved over it.
    @Published private(set) var problem: FocusDataProblem?
    private let directory: URL
    private var loaded = false
    private var promptedRound: UUID?

    init(directory: URL = FocusStorage.defaultDirectory) { self.directory = directory }

    func load() {
        guard !loaded else { return }
        loaded = true
#if DEBUG || AOM_INTERNAL_PREVIEWS
        if PresetManager.isUIPreview {
            rounds = Self.sample(now: Date())
            return
        }
#endif
        let loaded = FocusStorage.loadChecked([FocusNote].self, named: Self.fileName, in: directory)
        problem = loaded.problem("Your list of focus rounds")
        rounds = FocusWeek.pruned(loaded.value ?? [], now: Date())
    }

    var week: FocusWeek {
        load()
        return FocusWeek.summary(rounds, now: Date())
    }

    func recordRound(ended: Date, minutes: Int, asksForNote: Bool = true) {
        load()
        let round = FocusNote(ended: ended, minutes: minutes, text: "")
        if asksForNote { promptedRound = round.id }
        rounds = FocusWeek.pruned(rounds + [round], now: ended)
        save()
    }

    /// A later round without a prompt leaves the earlier card open.
    func note(_ text: String) {
        load()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let last = rounds.firstIndex(where: { $0.id == promptedRound }) else { return }
        promptedRound = nil
        rounds[last] = FocusNote(id: rounds[last].id, ended: rounds[last].ended, minutes: rounds[last].minutes, text: trimmed)
        save()
    }

    func clear() {
        load()
        promptedRound = nil
        rounds = []
        save()
    }

    private func save() {
        guard problem?.blocksSaving != true, !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        FocusStorage.save(rounds, named: Self.fileName, in: directory)
    }

#if DEBUG || AOM_INTERNAL_PREVIEWS
    /// Isolated previews: a week with a day off and two notes.
    private static func sample(now: Date) -> [FocusNote] {
        let today = Calendar.current.startOfDay(for: now)
        let week: [(back: Double, minutes: [Int])] = [(6, [50, 50]), (5, [25, 25, 50]), (4, [90]), (2, [50, 50, 50]), (1, [25, 50])]
        var rounds = week.flatMap { day in
            day.minutes.enumerated().map { index, minutes in
                FocusNote(ended: today.addingTimeInterval(-day.back * 86_400 + Double(10 + index * 2) * 3600), minutes: minutes, text: "")
            }
        }
        for (index, text) in [(rounds.count - 1, "Finished the problem set"), (rounds.count - 4, "Read chapter 6")] {
            rounds[index] = FocusNote(id: rounds[index].id, ended: rounds[index].ended, minutes: rounds[index].minutes, text: text)
        }
        return rounds
    }
#endif
}
