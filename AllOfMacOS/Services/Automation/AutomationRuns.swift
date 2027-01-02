import AOMCore
import AppKit
import Combine

/// 9.4 (U13): what became of one time an automation's input came. Its history
/// had only runs, so an automation that did nothing didn't say why.
struct AutomationRun: Codable, Equatable, Identifiable {
    enum Outcome: String, Codable, CaseIterable {
        case ran
        /// Left alone: it ran the last time ("Run to Here").
        case kept
        /// Its conditions weren't met.
        case noMatch
        /// Another app was in front.
        case otherApp
        /// On purpose: by the person, a newer press or a cancelled question.
        case stopped
        case busy, paused, noPermission, failed
    }

    struct Step: Codable, Equatable {
        let id: UUID
        var outcome: Outcome
    }

    var id = UUID()
    var trigger: UUID
    var at = Date()
    var seconds = 0.0
    /// The app in front, by name.
    var app: String?
    /// "ac" or "battery", where nothing ran.
    var power: String?
    var outcome: Outcome
    /// Which step, or why.
    var note: String?
    var steps: [Step] = []
    /// How often in a row the same thing kept it from running.
    var times = 1

    /// Nothing of it ran, for a reason outside it: the next one that is the
    /// same is counted, not listed.
    var isMiss: Bool { steps.isEmpty && [.otherApp, .paused, .busy].contains(outcome) }

    // MARK: In words

    /// How things were first, then what came of it: "Safari was in front, on
    /// battery. No step's conditions were met."
    var line: String {
        var words = [context, result].compactMap { $0 }.joined(separator: " ")
        if times > 1 { words += " \(times) times in a row." }
        return words
    }

    private var context: String? {
        guard let app, !app.isEmpty else { return nil }
        return "\(app) was in front\(power == "battery" ? ", on battery" : "")."
    }

    private func count(_ outcome: Outcome) -> Int { steps.filter { $0.outcome == outcome }.count }

    private var result: String {
        switch outcome {
        case .ran, .kept:
            let ran = count(.ran), skipped = count(.noMatch), failed = count(.failed) + count(.noPermission), all = ran + skipped + failed
            let took = seconds < 0.05 ? "" : " in \(seconds.formatted(.number.precision(.fractionLength(seconds < 10 ? 1 : 0)))) s"
            if all == 0 { return "Nothing to do." }
            if ran == all { return (all == 1 ? "It ran" : "All \(all) steps ran") + took + "." }
            var words = "\(ran) of \(all) steps ran\(took)."
            if skipped > 0 { words += skipped == 1 ? " One had conditions that weren't met." : " \(skipped) had conditions that weren't met." }
            if failed > 0 { words += " \(note ?? "One") failed, and the rest went on." }
            return words
        case .noMatch: return steps.count == 1 ? "Its step's conditions weren't met." : "No step's conditions were met."
        case .otherApp: return "This automation runs only in \(note ?? "other apps")."
        case .stopped: return note.map { "Stopped at \($0)." } ?? "Stopped before it was done."
        case .busy: return note.map { "\($0)." } ?? "It was still running from the time before."
        case .paused: return note.map { "\($0)." } ?? "AOM was paused."
        case .noPermission: return "\(note ?? "A step") needs Accessibility, which AOM doesn't have."
        case .failed: return "\(note ?? "A step") failed."
        }
    }
}

extension AutomationRun.Outcome {
    /// Of several times one step ran in a run, what counts for it.
    fileprivate var weight: Int {
        switch self {
        case .failed, .noPermission: 4
        case .stopped: 3
        case .ran: 2
        case .kept: 1
        default: 0
        }
    }
}

/// Follows one run from its first step to its last.
final class AutomationRunRecorder {
    private var run: AutomationRun
    private let began = ProcessInfo.processInfo.systemUptime
    private var lastBad: (step: String, outcome: AutomationRun.Outcome)?
    private var isOver = false
    private var positions: [UUID: Int] = [:]

    init(trigger: UUID, app: String?, kept: [UUID] = []) {
        run = AutomationRun(trigger: trigger, app: app, outcome: .ran)
        run.steps = kept.map { .init(id: $0, outcome: .kept) }
        for (index, id) in kept.enumerated() where positions[id] == nil { positions[id] = index }
    }

    func step(_ action: TriggerAction, _ outcome: AutomationRun.Outcome) {
        if let index = positions[action.id] {
            if outcome.weight > run.steps[index].outcome.weight { run.steps[index].outcome = outcome }
        } else {
            positions[action.id] = run.steps.count
            run.steps.append(.init(id: action.id, outcome: outcome))
        }
        // What a group holds says it before the group does.
        if [.failed, .noPermission, .stopped].contains(outcome), !action.actionType.canContainChildren { lastBad = (action.displayName, outcome) }
    }

    /// Pure but for the clock: what the whole run was.
    func finished(ok: Bool, cancelled: Bool, power: @autoclosure () -> String?) -> AutomationRun? {
        guard !isOver else { return nil }
        isOver = true
        run.seconds = ProcessInfo.processInfo.systemUptime - began
        run.note = cancelled ? nil : lastBad?.step
        if cancelled { run.outcome = .stopped } else if ok {
            let known = run.steps.map(\.outcome)
            run.outcome = known.contains(.noMatch) && !known.contains(where: { $0.weight > 1 }) ? .noMatch : .ran
        } else { run.outcome = lastBad?.outcome ?? .failed }
        if run.outcome != .ran { run.power = power() }
        return run
    }
}

/// The last runs of each automation, kept over a restart: only what is new is
/// added to the file, every 30 seconds at the most.
@MainActor
final class AutomationRuns {
    static let shared = AutomationRuns(file: PresetManager.isRunningTests || PresetManager.isUIPreview ? nil : AOMSupportDirectory.file("automation-runs-v1.jsonl"))
    static let kept = 25

    /// One automation's runs changed.
    let changed = PassthroughSubject<UUID, Never>()

    private let file: URL?
    /// Oldest first.
    private var runs: [UUID: [AutomationRun]] = [:]
    private var unsaved: Set<UUID> = []
    private var dirtyTriggers: Set<UUID> = []
    /// What each step was when it last ran, for "Run to Here". Not kept: the
    /// values steps hand on aren't either.
    private var lastSteps: [UUID: [UUID: TriggerAction]] = [:]
    private var lastRecorded: [UUID: UUID] = [:]
    private var recordedOrder: [UUID: [UUID]] = [:]

    /// Older history stores step IDs and outcomes only. Never attribute a
    /// new action's parameters to that older record.
    func matchesEditor(_ run: AutomationRun, actions: [TriggerAction]) -> Bool? {
        guard lastRecorded[run.trigger] == run.id, let recorded = lastSteps[run.trigger] else { return nil }
        let current = ActionTree.rows(actions)
        return current.map(\.id) == recordedOrder[run.trigger] && current.allSatisfy { recorded[$0.id] == $0.action }
    }
    private var saving: DispatchWorkItem?
    private var isLoaded = false
    /// The file was read, or there is none to read.
    private(set) var isReady = false
    private var waiting: [() -> Void] = []
    /// Counts the times it was cleared: what was read before one is dropped.
    private var epoch = 0
    nonisolated private static let queue = DispatchQueue(label: "com.kyw.allofmacos.automation-runs", qos: .utility)

    init(file: URL?) { self.file = file }

    /// The newest first.
    func runs(of trigger: UUID) -> [AutomationRun] {
        load()
        return (runs[trigger] ?? []).reversed()
    }

    func add(_ run: AutomationRun, steps: [TriggerAction] = [], countedAtInput: Bool = false) {
        load()
        var list = runs[run.trigger] ?? []
        // Keys that are held run it many times in a second.
        if let last = list.last, last.outcome == run.outcome, last.app == run.app, last.power == run.power,
           last.note == run.note, last.steps == run.steps,
           run.isMiss || (0..<1).contains(run.at.timeIntervalSince(last.at)) {
            list[list.count - 1].times += 1
            list[list.count - 1].at = run.at
            unsaved.insert(last.id)
        } else {
            list.append(run)
            unsaved.insert(run.id)
        }
        dirtyTriggers.insert(run.trigger)
        if list.count > Self.kept {
            for gone in list.prefix(list.count - Self.kept) { unsaved.remove(gone.id) }
            list.removeFirst(list.count - Self.kept)
        }
        runs[run.trigger] = list
        if !steps.isEmpty {
            // A step that was kept stays as it was known.
            var known = Dictionary(ActionTree.rows(steps).map { ($0.id, $0.action) }, uniquingKeysWith: { first, _ in first })
            for step in run.steps where step.outcome == .kept { known[step.id] = lastSteps[run.trigger]?[step.id] }
            lastSteps[run.trigger] = known
            lastRecorded[run.trigger] = list.last?.id
            recordedOrder[run.trigger] = ActionTree.rows(steps).map(\.id)
        } else if let id = lastRecorded[run.trigger], !list.contains(where: { $0.id == id }) {
            lastSteps[run.trigger] = nil
            lastRecorded[run.trigger] = nil
            recordedOrder[run.trigger] = nil
        }
        // Direct runs (including Run Now for a keyboard or trackpad binding)
        // and nested calls have no input event of their own.
        if self === Self.shared, !countedAtInput, !run.isMiss, let trigger = ActionExecutor.triggersByID[run.trigger] {
            GestureStatistics.shared.recordFire(trigger.input.displayName, triggerID: run.trigger)
        }
        changed.send(run.trigger)
        // An app where it doesn't run isn't worth a write of its own.
        if !run.isMiss || run.outcome == .busy { save(after: 30) }
    }

    /// Something outside the automation kept it from running. After the event
    /// itself: a tap answers at once.
    nonisolated static func missed(_ triggers: [UUID], _ outcome: AutomationRun.Outcome, note: String? = nil) {
        guard !triggers.isEmpty else { return }
        AOMMain.async {
            let app = NSWorkspace.shared.frontmostApplication?.localizedName
            for id in triggers { shared.add(AutomationRun(trigger: id, app: app, outcome: outcome, note: note)) }
        }
    }

    /// Those that would have run in another app. Where an automation for this
    /// app took the input, none is missed.
    nonisolated static func missedScope(_ triggers: [(id: UUID, app: String?, group: UUID?)]) {
        guard !triggers.isEmpty else { return }
        let diagnostic = ShortcutDiagnosticSession.shared
        for trigger in triggers { diagnostic.note(diagnostic.forAutomation(trigger.id), .wrongScope) }
        AOMMain.async {
            let app = NSWorkspace.shared.frontmostApplication?.localizedName
            for trigger in triggers {
                let scope = trigger.group == nil ? trigger.app.flatMap { $0.isEmpty ? nil : AOMAppDisplayName.name($0) } : "its group of apps"
                shared.add(AutomationRun(trigger: trigger.id, app: app, outcome: .otherApp, note: scope))
            }
        }
    }

    /// Of the steps before `step`, those that ran well the last time and are
    /// still the same; the others run again.
    func stepsToKeep(before step: UUID, in actions: [TriggerAction], of trigger: UUID) -> [UUID] {
        guard let last = runs[trigger]?.last(where: { !$0.isMiss }), let known = lastSteps[trigger] else { return [] }
        let successful = Set(last.steps.lazy.filter { $0.outcome == .ran || $0.outcome == .kept }.map(\.id))
        return actions.prefix { $0.id != step }.filter { action in
            known[action.id] == action && successful.contains(action.id)
        }.map(\.id)
    }

    /// 9.5.9: of the steps "Run to Here" would run, those before `step` that ran
    /// well the last time and run once more, because AOM started since or they
    /// were changed. A file they moved is moved again, so it is asked first.
    func stepsToRepeat(before step: UUID, in actions: [TriggerAction], of trigger: UUID) -> [UUID] {
        load()
        guard let last = runs[trigger]?.last(where: { !$0.isMiss }) else { return [] }
        let successful = Set(last.steps.lazy.filter { $0.outcome == .ran || $0.outcome == .kept }.map(\.id))
        let kept = Set(stepsToKeep(before: step, in: actions, of: trigger))
        return actions.prefix { $0.id != step }.filter { action in
            action.isEnabled && !kept.contains(action.id) && successful.contains(action.id)
        }.map(\.id)
    }

    /// 9.6.2: asked right after a start, "Run to Here" saw no runs at all and
    /// moved a file again without a word.
    func whenReady(_ body: @escaping () -> Void) {
        load()
        if isReady { body() } else { waiting.append(body) }
    }

    private func becomeReady() {
        isReady = true
        let bodies = waiting
        waiting = []
        bodies.forEach { $0() }
    }

    var reportClearFailure: () -> Void = {
        GestureHUD.shared.show(title: "Automation History Not Cleared", detail: "Check storage and permissions, then try again.", kind: .failure)
    }

    func clear() {
        epoch &+= 1
        lastRecorded = [:]
        recordedOrder = [:]
        runs = [:]
        lastSteps = [:]
        unsaved = []
        dirtyTriggers = []
        saving?.cancel()
        saving = nil
        isLoaded = true
        if let file {
            let generation = epoch
            Self.queue.async { [weak self] in
                guard unlink(file.path) != 0, errno != ENOENT else { return }
                AOMMain.async { [weak self] in
                    guard let self, self.epoch == generation else { return }
                    self.reportClearFailure()
                }
            }
        }
        becomeReady()
        changed.send(UUID())
    }

    // MARK: The file

    /// One line for each run; a line with the same id takes the place of the
    /// one before.
    private func load() {
        guard !isLoaded else { return }
        isLoaded = true
        guard let file else { becomeReady(); return }
        let epoch = epoch
        Self.queue.async {
            guard let data = try? Data(contentsOf: file) else {
                AOMMain.async { [weak self] in self?.becomeReady() }
                return
            }
            let (found, lines, unknown) = Self.decoded(data)
            if lines - unknown.count > found.values.reduce(0, { $0 + $1.count }) * 2 + 200 {
                var compact = Self.lines(found.values.flatMap { $0 })
                for line in unknown { compact.append(line); compact.append(10) }
                do { try compact.write(to: file, options: .atomic) }
                catch { GestureLog.shared.logFromAnyThread("Automation history could not be compacted.", level: .error) }
            }
            AOMMain.async { [weak self] in
                guard let self, epoch == self.epoch else { return }
                for (trigger, old) in found {
                    let new = runs[trigger] ?? []
                    runs[trigger] = Array((old.filter { run in !new.contains { $0.id == run.id } } + new).suffix(Self.kept))
                }
                becomeReady()
                changed.send(UUID())
            }
        }
    }

    nonisolated static func read(_ data: Data) -> (runs: [UUID: [AutomationRun]], lines: Int) {
        let result = decoded(data)
        return (result.runs, result.lines)
    }

    nonisolated private static func decoded(_ data: Data) -> (runs: [UUID: [AutomationRun]], lines: Int, unknown: [Data]) {
        let decoder = JSONDecoder(), lines = data.split(separator: 10)
        var unknown: [Data] = []
        var order: [UUID] = [], byID: [UUID: AutomationRun] = [:]
        for line in lines {
            // A line that was cut off (the Mac lost power) is left out.
            guard let run = try? decoder.decode(AutomationRun.self, from: line) else { unknown.append(line); continue }
            if byID.updateValue(run, forKey: run.id) == nil { order.append(run.id) }
        }
        let all = Dictionary(grouping: order.compactMap { byID[$0] }, by: \.trigger)
        return (all.mapValues { Array($0.suffix(kept)) }, lines.count, unknown)
    }

    nonisolated static func lines(_ runs: [AutomationRun]) -> Data {
        let encoder = JSONEncoder()
        return runs.reduce(into: Data()) { data, run in
            guard let line = try? encoder.encode(run) else { return }
            data.append(line)
            data.append(10)
        }
    }

    private func save(after seconds: TimeInterval) {
        guard file != nil, saving == nil else { return }
        let work = DispatchWorkItem { [weak self] in self?.flush() }
        saving = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    nonisolated private static func append(_ data: Data, to file: URL) throws {
        guard FileManager.default.fileExists(atPath: file.path) else {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            return try data.write(to: file, options: .atomic)
        }
        let handle = try FileHandle(forUpdating: file)
        defer { try? handle.close() }
        let end = try handle.seekToEnd()
        if end > 0 {
            try handle.seek(toOffset: end - 1)
            let last = try handle.read(upToCount: 1)
            try handle.seekToEnd()
            if last?.first != 10 { try handle.write(contentsOf: Data([10])) }
        }
        try handle.write(contentsOf: data)
    }

    nonisolated static func pending(in runs: [UUID: [AutomationRun]], ids: Set<UUID>, triggers: Set<UUID>) -> [AutomationRun] {
        // Each trigger's array is already in completion order. Interleave
        // triggers by estimated finish, keeping that order even when the
        // wall clock moved backwards. Swift's sort preserves equal keys.
        var result: [(finish: Date, run: AutomationRun)] = []
        for trigger in triggers {
            var finish = Date.distantPast
            for run in runs[trigger] ?? [] where ids.contains(run.id) {
                finish = max(finish, run.at.addingTimeInterval(run.seconds))
                result.append((finish, run))
            }
        }
        return result.sorted { $0.finish < $1.finish }.map(\.run)
    }

    /// `waits` at quit: the write is done when this returns.
    func flush(waits: Bool = false) {
        saving?.cancel()
        saving = nil
        guard let file else { return }
        guard !unsaved.isEmpty else {
            if waits { Self.queue.sync {} }
            return
        }
        let new = Self.pending(in: runs, ids: unsaved, triggers: dirtyTriggers)
        dirtyTriggers = []
        unsaved = []
        let epoch = epoch
        let write = {
            do { try Self.append(Self.lines(new), to: file) } catch {
                // 9.6.2: a full disk lost them; they go with the next ones.
                AOMMain.async { [weak self] in
                    guard let self, epoch == self.epoch else { return }
                    unsaved.formUnion(new.map(\.id))
                    dirtyTriggers.formUnion(new.map(\.trigger))
                }
            }
        }
        if waits { Self.queue.sync(execute: write) } else { Self.queue.async(execute: write) }
    }
}

extension TriggerSuppressionReason {
    /// Why nothing ran, as a sentence of the history begins.
    var inHistory: String {
        switch self {
        case .paused: "AOM was paused"
        case .pausedForApp: "AOM was paused in this app"
        case .holdingModifiers: "The keys that turn automations off were held"
        case .recentKeystroke: "It was too soon after a key"
        }
    }
}

// MARK: - A step that fails

extension ActionParameters {
    /// 9.4: what comes after a step that failed.
    enum OnFailure: String, CaseIterable, Identifiable {
        case stop, next, again
        var id: String { rawValue }

        var title: String {
            switch self {
            case .stop: "Stop"
            case .next: "Go On with the Next Step"
            case .again: "Try Once More After 2 Seconds"
            }
        }
    }

    static let retryDelayMs = 2_000

    var onFailure: OnFailure {
        get { retriesOnFailure == true ? .again : continueOnFailure == true ? .next : .stop }
        set {
            continueOnFailure = newValue == .next ? true : nil
            retriesOnFailure = newValue == .again ? true : nil
        }
    }
}

extension ActionType {
    /// Moves windows, sends keys or clicks: nothing of it works without Accessibility.
    var worksThroughAccessibility: Bool {
        needsFocusedWindow || [.windowManagement, .keyboardActions, .mouseActions].contains(category)
    }
}
