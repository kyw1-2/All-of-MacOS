import AppKit
import Combine
import Foundation
import UserNotifications

/// Items one rule wants to change, waiting for the person's OK (grouped per
/// rule, so a first run over 30 old files asks once, not 30 times).
// 7.55: handed to the rule queue as before the move to AOMCore, where a
// public type no longer has Sendable inferred. 7.57 (audit F01): checked —
// every field is a Sendable value.
public struct FolderRuleApproval: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let ruleID: UUID
    public var ruleName: String
    public var folderName: String
    public var requests: [FolderRuleApprovalRequest]
    public var created: Date
    /// The approve button ("Move to Trash", "Install", "Optimize").
    public var verb: String
    /// "Move “Old.dmg” to the Trash?"
    public var question: String
    /// 7.53.6 (Astra 7.53.5 review): the rule as it was when it asked. The
    /// card lists its steps, and Approve runs only this — an edit while it
    /// waits withdraws the question instead of approving the new steps.
    public var rule: FolderRule? = nil
    /// Every step, in order: "Optimize Image (original to the Trash) → Move to Trash".
    public var steps: String = ""
}

/// A message for the Folder Rules page's toast.
public struct FolderRulesMessage: Equatable {
    /// 7.54: the page shows it in the matching `AOMTone`, a design token
    /// AOMCore can't name.
    public enum Tone: Equatable { case success, warning, danger, info }

    public let id = UUID()
    public var text: String
    public var tone: Tone
}

/// 9.16: what came of one Run All, file by file, for the window that asked.
public struct FolderRulesRunReport: Equatable, Identifiable {
    public struct Line: Equatable, Identifiable {
        public let id = UUID()
        public var file: String
        public var rule: String
        public var folder: String
        public var reason: String

        public init(file: String, rule: String, folder: String, reason: String) {
            self.file = file
            self.rule = rule
            self.folder = folder
            self.reason = reason
        }
    }

    public let id = UUID()
    public var finished: Date
    public var folders: Int
    public var done: Int
    public var failed: [Line]
    public var skipped: [Line]
    /// Questions that wait for an OK on the page.
    public var waiting: Int
    /// Something in a folder is still being written.
    public var isChanging: Bool
    /// Rules the loop guard turned off in this run.
    public var stopped: [Line]
    /// Folders that couldn't be read: nothing was done there.
    public var unread: [Line]

    public init(finished: Date, folders: Int, done: Int, failed: [Line] = [], skipped: [Line] = [], waiting: Int = 0,
                isChanging: Bool = false, stopped: [Line] = [], unread: [Line] = []) {
        self.finished = finished
        self.folders = folders
        self.done = done
        self.failed = failed
        self.skipped = skipped
        self.waiting = waiting
        self.isChanging = isChanging
        self.stopped = stopped
        self.unread = unread
    }

    public init(_ output: FolderRulePassOutput, config: FolderRulesConfig, waiting: Int, now: Date) {
        var done = 0, failed: [Line] = [], skipped: [Line] = []
        for run in output.runs {
            func line(_ reason: String) -> Line { Line(file: run.fileName, rule: run.ruleName, folder: run.folderName, reason: reason) }
            if run.outcome.failed {
                failed.append(line(run.outcome.failure ?? "It didn’t say why."))
            } else if run.outcome.steps.allSatisfy({ $0.result == .skipped }) {
                skipped.append(line(run.outcome.steps.first?.summary ?? "Nothing had to change."))
            } else {
                done += 1
            }
        }
        let stopped = output.stoppedRules.compactMap { id, reason -> Line? in
            guard let rule = config.rules.first(where: { $0.id == id }) else { return nil }
            return Line(file: "", rule: rule.name, folder: config.folder(rule.folderID)?.name ?? "", reason: reason)
        }
        let unread = output.folderStates.compactMap { id, state -> Line? in
            guard let problem = state.problem, let folder = config.folder(id) else { return nil }
            return Line(file: "", rule: "", folder: folder.name, reason: problem)
        }
        self.init(finished: now, folders: output.folderStates.count, done: done, failed: failed, skipped: skipped,
                  waiting: waiting, isChanging: !output.rechecks.isEmpty, stopped: stopped, unread: unread)
    }
}

/// Folder Rules' coordinator: the rules, the watcher and sweep, the runs,
/// approvals, the activity log with Undo, and the Workspace status. All
/// file work happens on the runner's queue; this class stays on main.
@MainActor
public final class FolderRulesEngine: ObservableObject {
    public static let shared: FolderRulesEngine = {
        let engine = FolderRulesEngine(store: FolderRulesStore(), environment: .live, publishesStatus: true)
        engine.activityJobs = .shared
        return engine
    }()
    var activityJobs: AOMJobs?

    @Published public private(set) var config: FolderRulesConfig {
        didSet { if config.rules != oldValue.rules || config.folders != oldValue.folders { sortRules() } }
    }
    /// Newest first; empty until `readRecords()`.
    @Published public private(set) var activity: [FolderRuleActivity] = []
    @Published public private(set) var approvals: [FolderRuleApproval] = []
    @Published public private(set) var folderStates: [UUID: FolderRuleFolderState] = [:]
    /// A run is on. Set for one that takes longer than `showsRunsAfter`: 9.2
    /// (re-review 10-27), a look at a folder where nothing happened drew the
    /// Folder Rules page and the status several times.
    @Published public private(set) var isRunning = false
    /// Rules the loop guard turned off, with why.
    @Published public private(set) var stoppedRules: [UUID: String] = [:]
    /// Set when rules.json couldn't be read and was set aside.
    @Published public private(set) var setAside: URL?
    /// Why rules.json must not be written this session (see `loadConfig`).
    @Published public private(set) var savesBlocked: String?
    /// 7.35 (P1-04): why automatic runs wait — the handled-items memory
    /// couldn't be read or written, so running could act twice on a file.
    /// Runs the person starts themselves still go.
    @Published public private(set) var memoryProblem: String?
    /// Rules or entries the load skipped or turned off.
    public private(set) var loadLosses = 0
    /// The disk image a manual install is working on.
    @Published private(set) var installing: String?
    @Published public var message: FolderRulesMessage?
    /// 9.16: what the last Run All did.
    @Published public private(set) var runReport: FolderRulesRunReport?
    /// 7.23 (Hazel): the last pass's cloud-only files, by name.
    @Published public private(set) var cloudSkipped: [String] = []
    @Published public private(set) var cloudDownloading: [String] = []
    @Published public private(set) var cloudFailed: [String] = []

    public let store: FolderRulesStore
    public let runner: FolderRulesRunner
    private let publishesStatus: Bool
    private let watcher = FolderRulesWatcher()
    private let saveQueue = DispatchQueue(label: "com.kyw.allofmacos.folder-rules.save", qos: .utility)
    /// Posts a rule's notification (title, body). Replaced in tests.
    public var notify: (String, String) -> Void = { title, body in FolderRulesNotifier.post(title: title, body: body) }
    /// Whether AOM is paused (the master switch or Pause AOM). Replaced in tests.
    public var gateIsOpen: () -> Bool = { AOMAppHooks.automationIsOn() }

    private var started = false
    private var sweepTimer: Timer?
    private var remoteFolders: Set<UUID> = []
    private var lastFullPass = Date.distantPast
    private var scheduledPass: DispatchWorkItem?
    private var scheduledDeadline: Date?
    /// Folders the next pass covers: nil for all, empty for none yet.
    private var scheduledFolders: Set<UUID>? = []
    private var passRunning = false
    private var rerunRequested = false
    private var rerunFolders: Set<UUID>? = []
    private var jobs = 0 { didSet { showRun() } }
    private var runShows: DispatchWorkItem?
    /// Tests change it.
    var showsRunsAfter: TimeInterval = 0.3
    private var grants: [String: Date] = [:]
    private var deferredWhilePaused = false
    // Review availability changes on pause/resume even when no rule,
    // watched folder or preview has changed.
    @Published private var lastGate = true
    private var observers: [NSObjectProtocol] = []
    private var gateObservation: NSKeyValueObservation?
    private var cancellables: Set<AnyCancellable> = []
    private var configSave: DispatchWorkItem?

    /// How often a folder is looked at with nothing said to have changed: where
    /// a rule asks how old an item is, and one macOS doesn't tell about.
    public static let sweepInterval: TimeInterval = 300
    /// The same for every folder, in case a change went unnoticed. 9.2: every
    /// rule had its folder read every five minutes, all day.
    static let fullSweepInterval: TimeInterval = 3_600

    public init(store: FolderRulesStore, environment: FolderRulesEnvironment, publishesStatus: Bool) {
        self.store = store
        self.publishesStatus = publishesStatus
        let loaded = store.loadConfig(defaults: FolderRulesLocations.defaultConfig)
        config = loaded.config
        setAside = loaded.setAside
        savesBlocked = loaded.savesBlocked
        loadLosses = loaded.config.decodeLosses
        let runner = FolderRulesRunner(environment: environment)
        self.runner = runner
        runner.keep = { [unowned runner] in FolderRulesEngine.writeMemory(runner, store) }
        if !loaded.existed, loaded.savesBlocked == nil { saveConfig(immediately: true) }
        sortRules()
        refreshStatus()
    }

    // MARK: What was done before

    private enum Records { case unread, reading, read }
    private var records = Records.unread
    private var activitySaveBlocked = false
    /// Folders of a pass that came before the records: nil for all, empty for none.
    private var foldersWaiting: Set<UUID>? = []

    /// Reads the activity and which items were handled already, away from the
    /// main thread: when the rules are on, and when the page or a preview asks.
    /// 9.2 (re-review 10-32): both were read on the main thread at each launch,
    /// with the rules off too.
    public func readRecords() {
        guard records == .unread else { return }
        records = .reading
        let runner = self.runner
        let store = self.store
        // What is asked of the runner after this finds the items there.
        runner.queue.async { [weak self] in
            let memory = store.loadMemoryReport()
            runner.adopt(memory.memory, isSaved: memory.isSaved, isPartial: memory.problem != nil)
            let lines = store.loadActivity()
            AOMMain.async { self?.recordsAreRead(lines, memoryProblem: memory.problem) }
        }
    }

    private func recordsAreRead(_ lines: [FolderRuleActivity]?, memoryProblem problem: String?) {
        records = .read
        activitySaveBlocked = lines == nil
        if activitySaveBlocked {
            message = FolderRulesMessage(text: "Couldn't read or keep activity.json. New activity won't be saved until you reopen AOM.", tone: .danger)
        }
        if memoryProblem != problem { memoryProblem = problem }
        let added = activity
        if let lines, !lines.isEmpty { activity = FolderRulesStore.trimmed(added + lines, now: runner.environment.now()) }
        if !added.isEmpty { saveActivity() }
        refreshStatus()
        let folders = foldersWaiting
        foldersWaiting = []
        if folders != [] { schedulePass(folders, after: 0) }
    }

    // MARK: Start, watching, sweeps

    /// Launch: observe Pause AOM and wake, watch the active folders and
    /// catch up on what changed while AOM wasn't running.
    public func start() {
        guard !started else { return }
        started = true
        lastGate = gateIsOpen()
        AOMAppHooks.pauseChanges()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.gateMayHaveChanged() } }
            .store(in: &cancellables)
        gateObservation = AOMAppHooks.observeMasterSwitch { [weak self] in self?.gateMayHaveChanged() }
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil,
                                                                          queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.schedulePass(nil, after: 10) }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didMountNotification, object: nil,
                                                                          queue: .main) { [weak self] note in
            guard let volume = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
            MainActor.assumeIsolated { self?.driveCame(volume.path) }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil,
                                                                queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveForQuit() }
        })
        watcher.onChange = { [weak self] changes in
            MainActor.assumeIsolated { self?.foldersChanged(changes) }
        }
        updateActivity()
        schedulePass(nil, after: 3)
    }

    /// 7.3: the module switch (Settings › Modules); off stops watching and sweeping.
    public var moduleOn = true {
        didSet {
            guard moduleOn != oldValue else { return }
            if !moduleOn { withdrawAll() }
            updateActivity()
            if moduleOn { schedulePass(nil, after: 1) }
        }
    }

    /// Active: the module and the master switch are on, AOM isn't paused,
    /// and a folder has a rule that can run.
    public var isActive: Bool { moduleOn && config.isEnabled && gateIsOpen() && !activeRules.isEmpty }

    /// The rules that are on and can run, and their folders. 9.2 (re-review
    /// 10-33): worked out when the rules or folders change; the one line of
    /// status checked every rule three times each time it was written.
    public private(set) var activeRules: [FolderRule] = []
    private(set) var watchedFolders: [FolderRuleFolder] = []
    private var watchedNames: [String] = []

    private func sortRules() {
        activeRules = config.rules.filter { $0.isEnabled && $0.problems.isEmpty }
        let ids = Set(activeRules.map(\.folderID))
        watchedFolders = config.folders.filter { ids.contains($0.id) }
        watchedNames = watchedFolders.map(\.name)
    }

    /// Watches and sweeps only while active: no stream and no timer otherwise.
    private func updateActivity() {
        guard started else { refreshStatus(); return }
        let active = isActive
        if !active || !Set(watcher.paths).isSubset(of: watchedFolders.map(\.path)) {
            // After any pass already queued. No sweep will evict a stopped folder.
            let runner = self.runner
            runner.queue.async { runner.discardReadings() }
        }
        if active {
            readRecords()
            let deep = Set(activeRules.filter(\.looksIntoSubfolders).map(\.folderID))
            watcher.watch(watchedFolders.map(\.path), deep: Set(watchedFolders.filter { deep.contains($0.id) }.map(\.path)))
        } else {
            watcher.stop()
        }
        updateSweep()
        refreshStatus()
    }

    /// The folders to look at every five minutes.
    var sweptFolders: Set<UUID> {
        Set(activeRules.filter(\.changesWithTime).map(\.folderID)).union(watchedFolders.map(\.id).filter {
            remoteFolders.contains($0) || folderStates[$0]?.problem != nil
        })
    }

    private func updateSweep() {
        let interval = started && isActive ? (sweptFolders.isEmpty ? Self.fullSweepInterval : Self.sweepInterval) : nil
        guard sweepTimer?.timeInterval != interval else { return }
        sweepTimer?.invalidate()
        sweepTimer = nil
        guard let interval else { return }
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let isDue = Date().timeIntervalSince(self.lastFullPass) >= Self.fullSweepInterval * 0.9
                self.schedulePass(isDue ? nil : self.sweptFolders, after: 0)
            }
        }
        timer.tolerance = interval / 5
        RunLoop.main.add(timer, forMode: .common)
        sweepTimer = timer
    }

    private func gateMayHaveChanged() {
        let open = gateIsOpen()
        guard open != lastGate else { return }
        lastGate = open
        updateActivity()
        if open, deferredWhilePaused || config.isEnabled {
            deferredWhilePaused = false
            schedulePass(nil, after: 1)
        }
    }

    /// 9.3.1: a drive that a rule moves or copies to is back. The rule had given
    /// up on its files after three tries, and left them where they were for good.
    private func driveCame(_ path: String) {
        guard isActive else { return }
        let inside = path.hasSuffix("/") ? path : path + "/"
        func isThere(_ place: String) -> Bool { place == path || place.hasPrefix(inside) }
        let rules = activeRules.filter { rule in
            rule.actions.contains { [.move, .copy].contains($0.kind) && isThere(($0.folderPath as NSString).expandingTildeInPath) }
        }
        let folders = Set(rules.map(\.folderID)).union(watchedFolders.filter { isThere($0.path) }.map(\.id))
        guard !folders.isEmpty else { return }
        tryAgain(Set(rules.map(\.id)))
        schedulePass(folders, after: 3)
    }

    /// What these rules gave up on is tried again in the next pass.
    private func tryAgain(_ rules: Set<UUID>) {
        guard !rules.isEmpty else { return }
        readRecords()
        let runner = runner
        runner.queue.async { runner.tryAgain(rules) }
    }

    private func foldersChanged(_ changes: FolderRulesWatcher.Changes) {
        let ids = Set(config.folders.filter { changes.keys.contains($0.path) }.map(\.id))
        guard !ids.isEmpty else { return }
        let runner = runner
        runner.queue.async { changes.values.forEach { runner.readings.changed($0) } }
        schedulePass(ids, after: 1.5)
    }

    /// Nil (all folders) absorbs any set; sets merge.
    public static func merge(_ a: Set<UUID>?, _ b: Set<UUID>?) -> Set<UUID>? {
        guard let a, let b else { return nil }
        return a.union(b)
    }

    /// Coalesces requests: folders merge (nil means all) and the earliest
    /// deadline wins, so a long download's steady events never postpone a pass.
    func schedulePass(_ folders: Set<UUID>?, after delay: TimeInterval) {
        scheduledFolders = Self.merge(scheduledFolders, folders)
        let deadline = Date().addingTimeInterval(max(0, delay))
        if scheduledPass != nil, let current = scheduledDeadline, current <= deadline { return }
        scheduledPass?.cancel()
        scheduledDeadline = deadline
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.scheduledPass = nil
                self?.scheduledDeadline = nil
                self?.startPass()
            }
        }
        scheduledPass = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay), execute: work)
    }

    /// "Run Folder Rules Now". `saysResult`: also that nothing had to be done.
    public func runNow(saysResult: Bool = false) {
        if saysResult { resultIsAsked = true }
        schedulePass(nil, after: 0)
    }

    private var resultIsAsked = false
    /// The pass that runs is the one that was asked for.
    private var saysResult = false

    /// Pure: what came of Run All.
    nonisolated static func resultMessage(folders: Int, ran: Int, failed: Int, waiting: Int, isChanging: Bool) -> FolderRulesMessage {
        if ran > 0 { return selectedRunMessage(ran: ran, skipped: 0, failed: failed) }
        if waiting > 0 {
            return FolderRulesMessage(text: "Nothing ran. \(waiting == 1 ? "1 action waits" : "\(waiting) actions wait") for your OK.", tone: .info)
        }
        if isChanging { return FolderRulesMessage(text: "Nothing ran yet: something is still being written there.", tone: .info) }
        return FolderRulesMessage(text: "Checked \(folders) \(folders == 1 ? "folder" : "folders"). Nothing to do.", tone: .info)
    }

    private func showRun() {
        guard jobs > 0 else {
            runShows?.cancel()
            runShows = nil
            if isRunning { isRunning = false }
            return
        }
        guard !isRunning, runShows == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.runShows = nil
                self.isRunning = self.jobs > 0
            }
        }
        runShows = work
        DispatchQueue.main.asyncAfter(deadline: .now() + showsRunsAfter, execute: work)
    }

    private func startPass() {
        let folders = scheduledFolders
        scheduledFolders = []
        guard folders != [] else { return }
        // 7.3: a module switched off runs no pass (a timer or a late event included).
        guard moduleOn, config.isEnabled, !activeRules.isEmpty else { return }
        guard gateIsOpen() else { deferredWhilePaused = true; refreshStatus(); return }
        // Not before it is known what was handled already.
        guard records == .read else {
            foldersWaiting = Self.merge(foldersWaiting, folders)
            readRecords()
            return
        }
        // 7.35 (P1-04): no automatic pass while the memory isn't whole; a
        // memory that was merely unreadable is tried again first.
        guard memoryProblem == nil else {
            // A memory that clears on reading again schedules the pass itself.
            resultIsAsked = false
            retryMemory(quietly: true)
            refreshStatus()
            return
        }
        guard !passRunning else {
            rerunRequested = true
            rerunFolders = Self.merge(rerunFolders, folders)
            return
        }
        passRunning = true
        if folders == nil { (saysResult, resultIsAsked) = (resultIsAsked, false) }
        jobs += 1
        if folders == nil { lastFullPass = Date() }
        let now = runner.environment.now()
        grants = grants.filter { now.timeIntervalSince($0.value) < 86_400 }
        var asked: [UUID: [String: String]] = [:]
        for request in approvals.flatMap(\.requests) { asked[request.folderID, default: [:]][request.key] = request.info.url.path }
        let input = FolderRulesRunner.PassInput(config: config, folderIDs: folders,
                                                pending: Set(asked.values.flatMap(\.keys)),
                                                granted: Set(grants.keys), asked: asked)
        let runner = self.runner
        let store = self.store
        runner.queue.async { [weak self] in
            let output = runner.pass(input)
            Self.saveMemory(runner, store) { [weak self] problem in self?.memoryProblem = problem }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.finishPass(output) }
            }
        }
    }

    private func finishPass(_ output: FolderRulePassOutput, wasPass: Bool = true) {
        jobs = max(0, jobs - 1)
        if wasPass { passRunning = false }
        let states = folderStates.merging(output.folderStates) { $1 }
        if states != folderStates { folderStates = states }
        remoteFolders.subtract(output.folderStates.keys)
        remoteFolders.formUnion(output.remoteFolders)
        updateSweep()
        for key in output.consumedGrants { grants.removeValue(forKey: key) }
        withdraw(output.withdrawn)
        absorb(output)
        scheduleRechecks(output)
        if wasPass, saysResult {
            saysResult = false
            let ran = output.runs.filter { !$0.outcome.steps.allSatisfy { $0.result == .skipped } }
            runReport = FolderRulesRunReport(output, config: config, waiting: waitingCount, now: runner.environment.now())
            message = Self.resultMessage(folders: output.folderStates.count, ran: ran.count,
                                         failed: output.runs.filter(\.outcome.failed).count, waiting: waitingCount,
                                         isChanging: !output.rechecks.isEmpty)
        }
        if wasPass, rerunRequested {
            rerunRequested = false
            let folders = rerunFolders
            rerunFolders = []
            schedulePass(folders, after: 0.5)
        }
        refreshStatus()
    }

    /// One wait for each folder with items that aren't ready. 9.2: a single
    /// download that wasn't finished had every folder read again each time.
    private var rechecks: [UUID: DispatchWorkItem] = [:]

    private func scheduleRechecks(_ output: FolderRulePassOutput) {
        for id in output.folderStates.keys { rechecks.removeValue(forKey: id)?.cancel() }
        for (id, delay) in output.rechecks {
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    self?.rechecks[id] = nil
                    self?.schedulePass([id], after: 0)
                }
            }
            rechecks[id] = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    /// Activity lines, approvals, loop stops and notifications from a pass.
    private func absorb(_ output: FolderRulePassOutput) {
        let now = runner.environment.now()
        if !output.runs.isEmpty {
            let added = output.runs.reversed().map { FolderRuleActivity($0, date: now) }
            activity.insert(contentsOf: added, at: 0)
            let trimmed = FolderRulesStore.trimmed(activity, now: now)
            if let activityJobs, trimmed.count < activity.count {
                activityJobs.removeActivities(Set(activity.map(\.id)).subtracting(trimmed.map(\.id)))
            }
            activity = trimmed
            if activityJobs != nil {
                let kept = Set(activity.map(\.id))
                let recent = added.lazy.filter { kept.contains($0.id) && ($0.canUndo || $0.result == .failed) }
                for entry in recent.prefix(FilesActivityLog.limit).reversed() { recordJob(entry) }
            }
            saveActivity()
        }
        addApprovals(output.approvals, now: now)
        if cloudSkipped != output.cloudSkipped { cloudSkipped = output.cloudSkipped }
        if cloudDownloading != output.cloudDownloading { cloudDownloading = output.cloudDownloading }
        if cloudFailed != output.cloudFailed { cloudFailed = output.cloudFailed }
        for (ruleID, reason) in output.stoppedRules {
            guard let index = config.rules.firstIndex(where: { $0.id == ruleID }) else { continue }
            config.rules[index].isEnabled = false
            approvals.removeAll { $0.ruleID == ruleID }
            stoppedRules[ruleID] = reason
            activity.insert(FolderRuleActivity(date: now, ruleID: ruleID, ruleName: config.rules[index].name,
                                               folderName: config.folder(config.rules[index].folderID)?.name ?? "",
                                               fileName: "", result: .failed, detail: "Turned off: \(reason).", folderID: config.rules[index].folderID), at: 0)
            saveActivity()
            saveConfig()
            updateActivity()
        }
        for (ruleID, texts) in output.notifications where !texts.isEmpty {
            let title = config.rules.first { $0.id == ruleID }?.name ?? "Folder Rules"
            let body = texts.count == 1 ? texts[0] : "\(texts[0]) and \(texts.count - 1) more"
            notify(title, body)
        }
    }

    // MARK: Approvals

    /// Nothing is left to ask about these items.
    private func withdraw(_ keys: Set<String>) {
        guard !keys.isEmpty else { return }
        for index in approvals.indices.reversed() where approvals[index].requests.contains(where: { keys.contains($0.key) }) {
            var approval = approvals[index]
            approval.requests.removeAll { keys.contains($0.key) }
            guard !approval.requests.isEmpty else { approvals.remove(at: index); continue }
            if let rule = approval.rule { Self.describe(&approval, rule: rule) }
            approvals[index] = approval
        }
    }

    /// 9.3.1: with Folder Rules off its questions go, as a rule's do when it is
    /// turned off. The card stayed over the other windows, and its button did
    /// nothing. They are asked again once it is on.
    private func withdrawAll() {
        if !approvals.isEmpty { approvals = [] }
    }

    private func addApprovals(_ requests: [FolderRuleApprovalRequest], now: Date) {
        guard !requests.isEmpty, moduleOn, config.isEnabled else { return }
        var stale = false
        for (ruleID, asked) in Dictionary(grouping: requests, by: \.ruleID) {
            // Turned off, or deleted, while the pass went on.
            guard let rule = activeRules.first(where: { $0.id == ruleID }) else { continue }
            // 7.53.6: a pass that read the rule before an edit asks nothing;
            // the next pass asks with the steps the rule has now.
            let group = asked.filter { $0.rule.map { $0.sameBehaviour(as: rule) } ?? true }
            if group.count < asked.count { stale = true }
            guard !group.isEmpty else { continue }
            if let index = approvals.firstIndex(where: { $0.ruleID == ruleID }) {
                let known = Set(approvals[index].requests.map(\.key))
                approvals[index].requests += group.filter { !known.contains($0.key) }
                Self.describe(&approvals[index], rule: rule)
            } else {
                var approval = FolderRuleApproval(id: UUID(), ruleID: ruleID, ruleName: rule.name,
                                                  folderName: config.folder(rule.folderID)?.name ?? "",
                                                  requests: group, created: now, verb: "", question: "")
                Self.describe(&approval, rule: rule)
                approvals.append(approval)
            }
        }
        if stale { schedulePass(nil, after: 0.5) }
    }

    public static func describe(_ approval: inout FolderRuleApproval, rule: FolderRule) {
        let count = approval.requests.count
        let name = approval.requests.first?.info.name ?? "the item"
        let one = count == 1
        approval.rule = rule
        approval.steps = rule.stepsSummary
        // 7.53.6: more than one step that can't be taken back is asked as
        // the whole run, not as its first step; the card lists them all.
        let asking = rule.actionsNeedingApproval
        if asking.count > 1 {
            approval.verb = "Run \(rule.actions.count) Steps"
            approval.question = one ? "Run all \(rule.actions.count) steps of “\(rule.name)” on “\(name)”?"
                                    : "Run all \(rule.actions.count) steps of “\(rule.name)” on \(count) items?"
            return
        }
        switch asking.first?.kind ?? .moveToTrash {
        case .installApp:
            approval.verb = "Install"
            approval.question = one ? "Install the app from “\(name)”?" : "Install the apps from \(count) disk images?"
        case .optimizeImage:
            approval.verb = "Optimize"
            approval.question = one ? "Optimize “\(name)”?" : "Optimize \(count) images?"
        case .compress:
            approval.verb = "Compress"
            approval.question = one ? "Compress “\(name)” and move the original to the Trash?"
                                    : "Compress \(count) items and move the originals to the Trash?"
        case .extract:
            approval.verb = "Extract"
            approval.question = one ? "Extract “\(name)” and move the archive to the Trash?"
                                    : "Extract \(count) archives and move them to the Trash?"
        default:
            approval.verb = "Move to Trash"
            approval.question = one ? "Move “\(name)” to the Trash?" : "Move \(count) items to the Trash?"
        }
    }

    /// The same group ID can gain requests after it was displayed.
    private func indexOfReviewedApproval(_ reviewed: FolderRuleApproval) -> Int? {
        guard let index = approvals.firstIndex(where: { $0.id == reviewed.id }),
              approvals[index] == reviewed else {
            message = FolderRulesMessage(text: "The approval changed. Review the current items before deciding.",
                                         tone: .warning)
            return nil
        }
        return index
    }

    /// Runs the approved items; `alwaysAllow` makes the rule run without asking from now on.
    public func approve(_ reviewed: FolderRuleApproval, alwaysAllow: Bool = false) {
        guard let index = indexOfReviewedApproval(reviewed) else { return }
        guard moduleOn, config.isEnabled,
              activeRules.contains(where: { $0.id == reviewed.ruleID }) else {
            message = FolderRulesMessage(text: "The rule is off. Turn it on before approving these items.", tone: .warning)
            return
        }
        let approval = approvals.remove(at: index)
        // 7.53.6: only the steps the card showed. A rule edited (or removed)
        // since is asked about again with what it does now.
        guard let current = config.rules.first(where: { $0.id == approval.ruleID }),
              approval.rule.map({ $0.sameBehaviour(as: current) }) ?? true else {
            message = FolderRulesMessage(text: "“\(approval.ruleName)” changed after it asked, so nothing ran. It asks again with its new steps.",
                                         tone: .warning)
            schedulePass(nil, after: 0.3)
            return
        }
        if alwaysAllow, let ruleIndex = config.rules.firstIndex(where: { $0.id == approval.ruleID }) {
            config.rules[ruleIndex].runWithoutAsking = true
            saveConfig()
        }
        guard gateIsOpen() else {
            message = FolderRulesMessage(text: "AOM is paused; the approved items run when it resumes.", tone: .warning)
            for request in approval.requests { grants[request.key] = runner.environment.now() }
            deferredWhilePaused = true
            refreshStatus()
            return
        }
        let config = self.config
        let runner = self.runner
        let store = self.store
        jobs += 1
        refreshStatus()
        runner.queue.async { [weak self] in
            let output = runner.runApproved(approval.requests, config: config)
            Self.saveMemory(runner, store) { [weak self] problem in self?.memoryProblem = problem }
            AOMMain.async {
                self?.finishPass(output, wasPass: false)
                self?.sayTrouble(with: output, of: approval)
            }
        }
    }

    /// 9.3.1: an approval that failed, or whose items had changed, closed its card
    /// and said nothing.
    private func sayTrouble(with output: FolderRulePassOutput, of approval: FolderRuleApproval) {
        let failed = output.runs.filter(\.outcome.failed)
        guard !failed.isEmpty || output.skippedApproved > 0 else { return }
        let summary = Self.selectedRunMessage(ran: output.runs.count, skipped: output.skippedApproved, failed: failed.count, since: "the question")
        message = summary
        let reason = failed.count == 1 && output.skippedApproved == 0 ? failed[0].outcome.failure : nil
        FolderRulesNotifier.hud(title: "“\(approval.ruleName)” Couldn't Finish", detail: reason ?? summary.text)
        // What still matches is asked about again.
        if output.skippedApproved > 0 { schedulePass(Set(approval.requests.map(\.folderID)), after: 5) }
    }

    /// 7.2.2 (audit N03): runs the rule on the preview items the person
    /// picked — the click is the approval, so items that would ask run too.
    /// Each item is re-read and re-matched first; one replaced or changed
    /// since the preview is left alone and counted in the message.
    /// True means accepted for processing, not that any file changed.
    public func runSelected(_ rule: FolderRule, items: [FolderRulePreviewItem]) -> Bool {
        let picked = items.filter { $0.state == .willRun }
        guard !picked.isEmpty else { return false }
        guard gateIsOpen() else {
            message = FolderRulesMessage(text: "AOM is paused. Resume it to run the rule.", tone: .warning)
            return false
        }
        var config = self.config
        if let index = config.rules.firstIndex(where: { $0.id == rule.id }) {
            config.rules[index] = rule
        } else {
            config.rules.append(rule)
        }
        let requests = picked.map {
            FolderRuleApprovalRequest(key: FolderRuleMemory.key(rule: rule.id, $0.info), ruleID: rule.id,
                                      folderID: rule.folderID, info: $0.info)
        }
        let keys = Set(requests.map(\.key))
        for index in approvals.indices.reversed() where approvals[index].ruleID == rule.id {
            var remaining = approvals[index]
            guard let pinned = remaining.rule, pinned.sameBehaviour(as: rule) else { continue }
            remaining.requests.removeAll { keys.contains($0.key) }
            guard remaining.requests.count != approvals[index].requests.count else { continue }
            if remaining.requests.isEmpty {
                approvals.remove(at: index)
            } else {
                Self.describe(&remaining, rule: pinned)
                approvals[index] = remaining
            }
        }
        readRecords()
        let runner = self.runner
        let store = self.store
        jobs += 1
        refreshStatus()
        runner.queue.async { [weak self] in
            let output = runner.runApproved(requests, config: config)
            Self.saveMemory(runner, store) { [weak self] problem in self?.memoryProblem = problem }
            AOMMain.async {
                guard let self else { return }
                self.finishPass(output, wasPass: false)
                self.message = Self.selectedRunMessage(ran: output.runs.count, skipped: output.skippedApproved,
                                                       failed: output.runs.filter(\.outcome.failed).count)
            }
        }
        return true
    }

    /// Pure: the toast after Run Selected.
    nonisolated static func selectedRunMessage(ran: Int, skipped: Int, failed: Int, since: String = "the preview") -> FolderRulesMessage {
        var parts = [ran == 1 ? "Ran on 1 item" : "Ran on \(ran) items"]
        if failed > 0 { parts.append("\(failed) failed") }
        if skipped > 0 { parts.append(skipped == 1 ? "1 changed since \(since) and was left alone" : "\(skipped) changed since \(since) and were left alone") }
        return FolderRulesMessage(text: parts.joined(separator: " · ") + ".", tone: failed > 0 || skipped > 0 ? .warning : .success)
    }

    /// Skip: the rule leaves those items alone from now on.
    public func skip(_ reviewed: FolderRuleApproval) {
        guard let index = indexOfReviewedApproval(reviewed) else { return }
        let approval = approvals.remove(at: index)
        let config = self.config
        let runner = self.runner
        let store = self.store
        runner.queue.async { [self] in
            runner.markSkipped(approval.requests, config: config)
            Self.saveMemory(runner, store) { [weak self] problem in self?.memoryProblem = problem }
        }
        let now = runner.environment.now()
        let names = approval.requests.map(\.info.name)
        activity.insert(FolderRuleActivity(date: now, ruleID: approval.ruleID, ruleName: approval.ruleName,
                                           folderName: approval.folderName,
                                           fileName: names.count == 1 ? names[0] : "\(names.count) items",
                                           result: .skipped, detail: "Skipped by you", folderID: approval.requests.first?.folderID), at: 0)
        saveActivity()
        refreshStatus()
    }

    // MARK: Editing

    public func setMasterEnabled(_ on: Bool) {
        guard config.isEnabled != on else { return }
        config.isEnabled = on
        if !on { withdrawAll() }
        saveConfig()
        updateActivity()
        if on { schedulePass(nil, after: 0.5) }
    }

    /// Adds a folder to watch. Refuses the inside of packages and duplicates.
    @discardableResult
    public func addFolder(_ url: URL) -> Result<FolderRuleFolder, FolderRuleFailure> {
        let standardized = url.standardizedFileURL
        if let existing = config.folders.first(where: { $0.path == standardized.path }) { return .success(existing) }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: standardized.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return .failure(FolderRuleFailure("“\(standardized.lastPathComponent)” isn't a folder."))
        }
        if (try? standardized.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true
            || FolderRuleFileReader.isInsidePackage(standardized) {
            return .failure(FolderRuleFailure("Folder Rules never works inside apps or other packages."))
        }
        if standardized.path == "/" || standardized.path == FolderRulesLocations.home.path {
            return .failure(FolderRuleFailure("Choose a folder inside your home folder, such as Downloads."))
        }
        let folder = FolderRuleFolder(path: standardized.path)
        config.folders.append(folder)
        saveConfig()
        return .success(folder)
    }

    /// Removes a folder with its rules; returns them for Undo.
    public func removeFolder(_ id: UUID) -> (folder: FolderRuleFolder, index: Int, rules: [FolderRule])? {
        guard let index = config.folders.firstIndex(where: { $0.id == id }) else { return nil }
        let folder = config.folders.remove(at: index)
        let rules = config.rules.filter { $0.folderID == id }
        config.rules.removeAll { $0.folderID == id }
        approvals.removeAll { approval in rules.contains { $0.id == approval.ruleID } }
        for rule in rules { stoppedRules.removeValue(forKey: rule.id) }
        folderStates.removeValue(forKey: id)
        saveConfig()
        updateActivity()
        return (folder, index, rules)
    }

    public func restoreFolder(_ folder: FolderRuleFolder, at index: Int, rules: [FolderRule]) {
        guard !config.folders.contains(where: { $0.id == folder.id }) else { return }
        config.folders.insert(folder, at: min(index, config.folders.count))
        config.rules += rules
        saveConfig()
        updateActivity()
        // What came meanwhile, now and not at the next change or in an hour.
        schedulePass([folder.id], after: 1)
    }

    /// A new, empty-ish rule in a folder (off, with one condition and one action to edit).
    public func newRule(in folderID: UUID) -> FolderRule {
        let rule = FolderRule(folderID: folderID, name: "New rule",
                              conditions: [FolderRuleCondition(attribute: .kind, kind: .image)],
                              actions: [FolderRuleAction(kind: .move, folderPath: FolderRulesLocations.pictures.path)])
        config.rules.append(rule)
        saveConfig()
        return rule
    }

    /// Adds a template's rule (off) to its folder, adding the folder if needed.
    public func add(_ template: FolderRuleTemplate) -> FolderRule? {
        let folder: FolderRuleFolder
        switch addFolder(template.folderURL) {
        case .success(let found): folder = found
        case .failure(let failure):
            message = FolderRulesMessage(text: "Couldn't add “\(template.title)”: \(failure.message)", tone: .danger)
            return nil
        }
        let rule = template.make(folder.id)
        config.rules.append(rule)
        saveConfig()
        return rule
    }

    /// 7.23: Leave Them or Download, Then Apply for cloud-only files.
    public func setCloudPolicy(_ policy: FolderRuleCloudPolicy) {
        guard config.cloudFiles != policy else { return }
        config.cloudFiles = policy
        saveConfig()
        schedulePass(nil, after: 0.5)
    }

    /// Saves an edited rule. A change to its conditions lets it look at
    /// items it already handled again (Hazel does the same).
    public func update(_ rule: FolderRule) {
        guard let index = config.rules.firstIndex(where: { $0.id == rule.id }), config.rules[index] != rule else { return }
        let wasActive = config.rules[index].isEnabled
        let changedBehaviour = !config.rules[index].sameBehaviour(as: rule)
        config.rules[index] = rule
        stoppedRules.removeValue(forKey: rule.id)
        if changedBehaviour {
            // 7.53.6 (Astra 7.53.5 review): a question asked by the old rule
            // can't approve the new one — withdraw it, and any approval that
            // waits for AOM to resume; the next pass asks again.
            let prefix = rule.id.uuidString + "|"
            grants = grants.filter { !$0.key.hasPrefix(prefix) }
            // Another folder to move to, say, for what it gave up on.
            tryAgain([rule.id])
            if approvals.contains(where: { $0.ruleID == rule.id }) {
                approvals.removeAll { $0.ruleID == rule.id }
                message = FolderRulesMessage(text: "“\(rule.name)” changed, so its waiting question was withdrawn. It asks again with the new steps.",
                                             tone: .info)
            }
        } else if let approvalIndex = approvals.firstIndex(where: { $0.ruleID == rule.id }) {
            approvals[approvalIndex].ruleName = rule.name
            approvals[approvalIndex].rule = rule
        }
        saveConfig()
        updateActivity()
        if rule.isEnabled || wasActive { schedulePass([rule.folderID], after: 1) }
    }

    public func delete(_ id: UUID) -> (rule: FolderRule, index: Int)? {
        guard let index = config.rules.firstIndex(where: { $0.id == id }) else { return nil }
        let rule = config.rules.remove(at: index)
        approvals.removeAll { $0.ruleID == id }
        stoppedRules.removeValue(forKey: id)
        saveConfig()
        updateActivity()
        return (rule, index)
    }

    public func restore(_ rule: FolderRule, at index: Int) {
        guard !config.rules.contains(where: { $0.id == rule.id }) else { return }
        config.rules.insert(rule, at: min(index, config.rules.count))
        saveConfig()
        updateActivity()
        if rule.isEnabled { schedulePass([rule.folderID], after: 1) }
    }

    public func duplicate(_ id: UUID) -> FolderRule? {
        guard let index = config.rules.firstIndex(where: { $0.id == id }) else { return nil }
        var copy = config.rules[index]
        copy.id = UUID()
        copy.name += " copy"
        copy.isEnabled = false
        config.rules.insert(copy, at: index + 1)
        saveConfig()
        return copy
    }

    /// Moves a rule within its folder (rules run top to bottom).
    public func move(_ id: UUID, by offset: Int) {
        guard let index = config.rules.firstIndex(where: { $0.id == id }) else { return }
        let folderID = config.rules[index].folderID
        let siblings = config.rules.indices.filter { config.rules[$0].folderID == folderID }
        guard let position = siblings.firstIndex(of: index) else { return }
        let target = position + offset
        guard siblings.indices.contains(target) else { return }
        config.rules.swapAt(index, siblings[target])
        saveConfig()
    }

    /// Turns a rule on or off. On comes after the preview: `approving` holds
    /// the items the person saw there, which then run without asking again.
    /// Turning a rule on also turns Folder Rules on.
    public func setRule(_ id: UUID, enabled: Bool, approving keys: Set<String> = []) {
        guard let index = config.rules.firstIndex(where: { $0.id == id }) else { return }
        config.rules[index].isEnabled = enabled
        if enabled {
            stoppedRules.removeValue(forKey: id)
            let now = runner.environment.now()
            for key in keys { grants[key] = now }
            tryAgain([id])
            if !config.isEnabled { config.isEnabled = true }
        } else {
            approvals.removeAll { $0.ruleID == id }
        }
        saveConfig()
        updateActivity()
        if enabled { schedulePass([config.rules[index].folderID], after: 0.3) }
    }

    /// Lets a rule act again on everything that matches (Hazel's "run rules
    /// on all items" after the person asks for it).
    public func forgetHandledItems(of id: UUID) {
        readRecords()
        let runner = self.runner
        let store = self.store
        runner.queue.async { [self] in
            runner.forget(rule: id)
            Self.saveMemory(runner, store) { [weak self] problem in self?.memoryProblem = problem }
        }
        // 9.3.1: "Check Them Again" waited for the next change in the folder.
        if let rule = activeRules.first(where: { $0.id == id }) { schedulePass([rule.folderID], after: 0.3) }
    }

    // MARK: Preview, test, undo

    public func preview(_ rule: FolderRule) async -> FolderRulePreview {
        readRecords()
        let config = self.config
        let runner = self.runner
        // The rules' passes wait for a preview on the same queue: one nobody
        // waits for any more makes room.
        let cancelled = AOMLocked(false)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                runner.queue.async {
                    continuation.resume(returning: runner.preview(rule, config: config, isCancelled: { cancelled.value }))
                }
            }
        } onCancel: { cancelled.value = true }
    }

    public func test(_ rule: FolderRule, file: URL) async -> FolderRulePreviewItem? {
        readRecords()
        let runner = self.runner
        return await withCheckedContinuation { continuation in
            runner.queue.async { continuation.resume(returning: runner.test(rule, file: file)) }
        }
    }

    /// The lines being taken back: a second click found its files gone and said
    /// that Undo had failed.
    private var undoing: Set<UUID> = []

    public func undo(_ id: UUID) {
        guard let index = activity.firstIndex(where: { $0.id == id }), activity[index].canUndo,
              undoing.insert(id).inserted else { return }
        let entry = activity[index]
        let rule = config.rules.first { $0.id == entry.ruleID }
        let runner = self.runner
        let store = self.store
        runner.queue.async { [weak self] in
            let result = runner.undo(entry.steps, of: rule)
            Self.saveMemory(runner, store) { [weak self] problem in self?.memoryProblem = problem }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.finishUndo(id, steps: result.steps, failure: result.failure) }
            }
        }
    }

    private func recordJob(_ entry: FolderRuleActivity, undoFailure: String? = nil) {
        guard let activityJobs else { return }
        let id = entry.id
        let end = AOMJobEnd(undoFailure != nil || entry.result == .failed ? .failed : .done,
                            undoFailure.map { "Couldn't undo: \($0)" } ?? entry.detail)
        var undo: (() -> Void)?
        if entry.canUndo { undo = { [weak self] in self?.undo(id) } }
        activityJobs.recordActivity(id, kind: .transfer, title: "\(entry.ruleName) — \(entry.fileName)", end: end, undo: undo)
    }

    private func finishUndo(_ id: UUID, steps: [FolderRuleStepRecord], failure: String?) {
        undoing.remove(id)
        activityJobs?.removeActivities([id])
        guard let index = activity.firstIndex(where: { $0.id == id }) else { return }
        activity[index].steps = steps
        if failure == nil { activity[index].undone = true }
        else { recordJob(activity[index], undoFailure: failure) }
        let name = activity[index].fileName
        message = failure.map { FolderRulesMessage(text: "Couldn't undo “\(name)”: \($0)", tone: .danger) }
            ?? FolderRulesMessage(text: "Put “\(name)” back", tone: .success)
        saveActivity()
        refreshStatus()
    }

    /// Clears the activity list (files stay where they are) and returns what
    /// it held, so Clear can be undone.
    @discardableResult
    public func clearActivity() -> [FolderRuleActivity] {
        let removed = activity
        activityJobs?.removeActivities(Set(removed.map(\.id)))
        activity.removeAll()
        saveActivity()
        refreshStatus()
        return removed
    }

    /// Undo of Clear: puts the cleared lines back beside any added since.
    public func restoreActivity(_ lines: [FolderRuleActivity]) {
        let known = Set(activity.map(\.id))
        activity = FolderRulesStore.trimmed(activity + lines.filter { !known.contains($0.id) }, now: Date())
        saveActivity()
        refreshStatus()
    }

    // MARK: Manual install

    /// "Install Disk Image…": installs the app from a disk image the person
    /// chose. It asks before replacing an installed app.
    public func installDiskImage(_ image: URL, trashAfter: Bool) {
        guard installing == nil else {
            message = FolderRulesMessage(text: "Another install is still running.", tone: .warning)
            return
        }
        installing = image.lastPathComponent
        refreshStatus()
        var environment = runner.environment
        environment.chooseApp = { apps in FolderRulesLive.chooseApp(apps) }
        let options = FolderRuleInstallOptions(trashDiskImage: trashAfter, openAfterInstall: false)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let outcome = FolderRulesRunner(environment: environment).installManually(image, options: options)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.finishInstall(image, outcome: outcome) }
            }
        }
    }

    private func finishInstall(_ image: URL, outcome: FolderRuleRunOutcome) {
        installing = nil
        let record = FolderRuleRunRecord(ruleID: UUID(), ruleName: "Install Disk Image", folderID: UUID(),
                                         folderName: FolderRulesSafety.display(image.deletingLastPathComponent()),
                                         fileName: image.lastPathComponent, originalPath: image.path, outcome: outcome)
        var line = FolderRuleActivity(record, date: runner.environment.now())
        line.ruleID = nil
        activity.insert(line, at: 0)
        saveActivity()
        let summary = outcome.steps.last?.summary ?? ""
        let tone: FolderRulesMessage.Tone = outcome.failed ? .danger : (line.result == .skipped ? .warning : .success)
        message = FolderRulesMessage(text: outcome.failed ? "Couldn't install: \(summary)" : summary, tone: tone)
        FolderRulesNotifier.hud(title: outcome.failed ? "Install Failed" : (line.result == .skipped ? "Not Installed" : "App Installed"),
                                detail: summary)
        refreshStatus()
    }

    // MARK: Saving

    /// 7.35 (P1-04): writes the handled-items memory (on the runner's queue);
    /// a failure stops automatic runs until it is written.
    nonisolated static func saveMemory(_ runner: FolderRulesRunner, _ store: FolderRulesStore,
                                       report: @escaping @MainActor (String) -> Void) {
        guard let problem = writeMemory(runner, store) else { return }
        AOMMain.async { report(problem) }
    }

    /// On the runner's queue. Why it can't be written, or nil.
    @discardableResult
    nonisolated static func writeMemory(_ runner: FolderRulesRunner, _ store: FolderRulesStore) -> String? {
        // The file holds more than this, once it can be read.
        guard !runner.isPartial else { return nil }
        // 8.19 perf: a pass that changed nothing writes nothing.
        guard runner.savedMemory != runner.memory else { runner.isUnsaved = false; return nil }
        do {
            try store.save(memory: runner.memory)
            runner.savedMemory = runner.memory
            runner.isUnsaved = false
            return nil
        } catch {
            runner.isUnsaved = true
            return "Folder Rules couldn't record which files it handled (\(error.localizedDescription)), so automatic runs wait."
        }
    }

    private var isRetryingMemory = false

    /// Tries again what the memory's problem was, on the runner's queue: writes
    /// it, or reads the file, which the runner then takes. The problem clears and
    /// a pass is scheduled when that works. 9.3.1: a memory that couldn't be
    /// written was read again, without what had just been handled.
    public func retryMemory(quietly: Bool = false) {
        guard !isRetryingMemory else { return }
        isRetryingMemory = true
        let runner = self.runner
        let store = self.store
        runner.queue.async { [weak self] in
            var problem: String?
            if runner.isUnsaved {
                problem = Self.writeMemory(runner, store)
            } else {
                let loaded = store.loadMemoryReport()
                problem = loaded.problem
                if problem == nil { runner.complete(with: loaded.memory, isSaved: loaded.isSaved) }
            }
            AOMMain.async { self?.memoryRetried(problem, quietly: quietly) }
        }
    }

    private func memoryRetried(_ problem: String?, quietly: Bool) {
        isRetryingMemory = false
        if memoryProblem != problem { memoryProblem = problem }
        refreshStatus()
        if let problem {
            if !quietly { message = FolderRulesMessage(text: problem, tone: .danger) }
        } else {
            schedulePass(nil, after: 0)
        }
    }

    /// The person's choice: start a new memory (the damaged one stays as a
    /// copy); rules may then act again on files they handled before.
    public func startNewMemory() {
        let runner = self.runner
        let store = self.store
        runner.queue.async { [weak self] in
            runner.adopt(FolderRuleMemory())
            var failure: String?
            do { try store.save(memory: FolderRuleMemory()) } catch {
                runner.isUnsaved = true
                failure = "Folder Rules couldn't start a new list of handled files: \(error.localizedDescription)"
            }
            AOMMain.async {
                guard let self else { return }
                self.memoryProblem = failure
                self.refreshStatus()
                if failure == nil { self.schedulePass(nil, after: 0) }
            }
        }
    }

    /// AOM quits: a change of the last half second, and lines still on their way
    /// to the disk, are written first.
    private func saveForQuit() {
        if let configSave {
            configSave.cancel()
            writeConfigNow()
        }
        let written = DispatchSemaphore(value: 0)
        saveQueue.async { written.signal() }
        _ = written.wait(timeout: .now() + 1)
    }

    private func saveConfig(immediately: Bool = false) {
        configSave?.cancel()
        configSave = nil
        if immediately { writeConfigNow(); return }
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.writeConfigNow() } }
        configSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func writeConfigNow() {
        configSave = nil
        if let savesBlocked {
            message = FolderRulesMessage(text: savesBlocked, tone: .danger)
            return
        }
        let snapshot = config
        let store = self.store
        saveQueue.async { [weak self] in
            do {
                try store.save(snapshot)
            } catch {
                let text = "Couldn't save the rules: \(error.localizedDescription)"
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.message = FolderRulesMessage(text: text, tone: .danger) }
                }
            }
        }
    }

    private func saveActivity() {
        // The lines of earlier runs aren't here yet: saved together with them.
        guard records == .read else { readRecords(); return }
        guard !activitySaveBlocked else { return }
        let snapshot = activity
        let store = self.store
        saveQueue.async { [weak self] in
            do { try store.save(activity: snapshot) }
            catch {
                let text = "Couldn't save folder activity: \(error.localizedDescription)"
                AOMMain.async { self?.message = FolderRulesMessage(text: text, tone: .danger) }
            }
        }
    }

    // MARK: Status

    /// Successful runs today.
    public var filesToday: Int {
        // The newest line is first.
        let morning = Calendar.current.startOfDay(for: runner.environment.now())
        return activity.prefix { $0.date >= morning }.reduce(0) { $0 + ($1.result == .succeeded ? 1 : 0) }
    }

    public var waitingCount: Int { approvals.reduce(0) { $0 + $1.requests.count } }

    /// The one line Workspace shows when something needs the person.
    public var attention: String? {
        if let denied = watchedFolders.first(where: { folderStates[$0.id] == .denied }) {
            return "Can't read \(denied.name). Allow All of MacOS in System Settings › Privacy & Security › Files and Folders."
        }
        if let missing = watchedFolders.first(where: { folderStates[$0.id] == .missing }) {
            return "\(missing.name) is missing."
        }
        if waitingCount > 0 { return waitingCount == 1 ? "1 action is waiting for your OK" : "\(waitingCount) actions are waiting for your OK" }
        if let stopped = stoppedRules.first, let rule = config.rules.first(where: { $0.id == stopped.key }) {
            return "Turned off “\(rule.name)”: possible loop"
        }
        if let savesBlocked { return savesBlocked }
        if let memoryProblem { return memoryProblem }
        if let setAside {
            return loadLosses > 0 ? "\(loadLosses) damaged \(loadLosses == 1 ? "entry was" : "entries were") skipped; the original was kept as \(setAside.lastPathComponent)"
                : "rules.json couldn't be read and was kept as \(setAside.lastPathComponent)"
        }
        return nil
    }

    public var statusDetail: String {
        if config.rules.isEmpty { return "No rules yet" }
        if !config.isEnabled {
            let ready = config.rules.count
            return "Off · \(ready) \(ready == 1 ? "rule" : "rules") set up"
        }
        if !gateIsOpen() { return "Paused with AOM" }
        if let installing { return "Installing \(installing)…" }
        let watched = watchedNames
        guard !watched.isEmpty else { return "No rules turned on" }
        let names = watched.count <= 2 ? watched.joined(separator: ", ") : "\(watched.count) folders"
        let today = filesToday
        return "Watching \(names) · \(today) \(today == 1 ? "file" : "files") today"
    }

    public func refreshStatus() {
        // 7.54: the app's status board (`AOMAppHooks`); none under unit tests.
        guard publishesStatus, let status = AOMAppHooks.folderRulesStatus() else { return }
        if status.setOn == nil {
            status.setOn = { on in FolderRulesEngine.shared.setMasterEnabled(on) }
        }
        let count = activeRules.count
        // 7.24.1: only what changed, and never inside a view update — the
        // engine is first built by FolderRulesPage.init during MainWindow's
        // body, and publishing then logged 20 SwiftUI faults at launch.
        let apply = { [weak self] in
            guard let self else { return }
            let on = self.config.isEnabled, shown = on ? count : nil, unit = count == 1 ? "rule" : "rules"
            let detail = self.statusDetail, attention = self.attention
            if status.isOn != on { status.isOn = on }
            if status.count != shown { status.count = shown }
            if status.unit != unit { status.unit = unit }
            if status.detail != detail { status.detail = detail }
            if status.attention != attention { status.attention = attention }
        }
        DispatchQueue.main.async { MainActor.assumeIsolated { apply() } }
    }
}

/// Folder Rules' notifications: one per rule and pass, a HUD instead while
/// AOM is in front (design-3.4.0 #111, #112). Never in previews or tests.
public enum FolderRulesNotifier {
    static var isQuiet: Bool { AOMSupportDirectory.isRunningTests || AOMUIPreview.isActive }

    public static func post(title: String, body: String) {
        guard !isQuiet else { return }
        if NSRunningApplication.current.isActive { hud(title: title, detail: body); return }
        // UNUserNotificationCenter needs a real app bundle; bare executables trap.
        guard Bundle.main.bundleURL.pathExtension == "app", Bundle.main.bundleIdentifier != nil else {
            hud(title: title, detail: body)
            return
        }
        let center = UNUserNotificationCenter.current()
        func send() {
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.threadIdentifier = "folder-rules"
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)) { error in
                if error != nil { DispatchQueue.main.async { hud(title: title, detail: body) } }
            }
        }
        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral: send()
            case .notDetermined:
                center.requestAuthorization(options: [.alert]) { granted, _ in
                    if granted { send() } else { DispatchQueue.main.async { hud(title: title, detail: body) } }
                }
            default:
                DispatchQueue.main.async { hud(title: title, detail: body) }
            }
        }
    }

    public static func hud(title: String, detail: String) {
        guard !isQuiet else { return }
        AOMAppHooks.showHUD(title, detail.isEmpty ? nil : detail)
    }
}
