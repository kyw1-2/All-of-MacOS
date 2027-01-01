import AOMCore
import Combine
import Foundation

struct GestureEvent: Codable, Equatable {
    let gesture: String
    let timestamp: Date
    let fired: Bool
    /// 7.37 (D1): the automation a run belongs to. Older records, and
    /// detections not yet matched to a trigger, have none (omitted when
    /// encoded, so the stored format is unchanged).
    var triggerID: UUID? = nil
    /// 7.40.2: the automation's name when it ran, so the activity line can
    /// still say what ran after the automation is deleted (omitted when nil).
    var triggerName: String? = nil
}

struct GestureStatEntry: Identifiable, Codable {
    var id: String { gesture }
    let gesture: String
    var totalCount: Int
    var firedCount: Int
    var lastDetected: Date?
    /// 9.3.1: when it last ran something, which `lastDetected` isn't: a tap
    /// made in another app was "Ran just now" in the list.
    var lastFired: Date?
}

@MainActor
class GestureStatistics: ObservableObject {
    static let shared = GestureStatistics(defaults: PresetManager.isRunningTests ? nil : .standard)
    static let recentEventLimit = 2_048

    // 7.37 (F4): observers hear one change per main-queue turn, however many
    // inputs it records (a burst of 10,000 sent them 20,000), and the recent
    // log is a ring: a full log replaces its oldest event instead of moving
    // 2,047 to make room.
    private(set) var totalGestures: Int = 0 { willSet { willChange() } }
    private(set) var totalFired: Int = 0 { willSet { willChange() } }
    private(set) var sessionStart: Date = Date() { willSet { willChange() } }

    /// The latest `recentEventLimit` inputs, oldest first.
    var events: [GestureEvent] {
        if let ordered { return ordered }
        let value = head == 0 ? ring : Array(ring[head...]) + ring[..<head]
        ordered = value
        return value
    }

    /// Sends when the runs among `events` change — one recorded, one pushed
    /// out of the log, a reset — never for a detection alone. Workspace's
    /// activity projection listens here instead of filtering the whole log
    /// on every input.
    let firedEventsChanged = PassthroughSubject<Void, Never>()

    /// Whether any automation has run: now, then whenever that changes
    /// (Workspace's first-run state). 7.37 (F4): the counters are no longer
    /// `@Published`; a fire and a reset change `totalFired` before
    /// `firedEventsChanged` sends.
    var hasFiredPublisher: AnyPublisher<Bool, Never> {
        firedEventsChanged
            .map { [weak self] in self?.hasFired ?? false }
            .prepend(hasFired)
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    /// Clearing the numbers is not a new start: Today offered a first
    /// automation to people whose automations had run for years (9.2,
    /// re-review 15-36).
    var hasFired: Bool { totalFired > 0 || ranBeforeReset }
    private var ranBeforeReset = false
    private static let ranBeforeKey = "AOMAutomationsRanBeforeReset"

    /// 7.37 (D1): each automation's latest run that named it.
    private var lastRunByTrigger: [UUID: Date] = [:]
    private var ring: [GestureEvent] = []
    /// Index of the oldest event once the ring is full.
    private var head = 0
    private var ordered: [GestureEvent]?
    /// A full ring keeps its count when a detection replaces a run. Consumers
    /// must not key a derived value by array length, last timestamp or totals.
    private(set) var eventRevision: UInt64 = 0

    private func invalidateEvents() {
        ordered = nil
        eventRevision &+= 1
    }
    private var changePending = false

    private var summary: [String: GestureStatEntry] = [:]
    private let defaults: UserDefaults?
    private var scheduledSave: DispatchWorkItem?
    private let ioQueue = DispatchQueue(label: "com.kyw.allofmacos.statistics", qos: .utility)
    /// The newest snapshot handed out; a queued write that is no longer newest
    /// is skipped, so a later synchronous flush can never be overwritten.
    private let writeGeneration = GestureStatisticsWriteGeneration()
    private let snapshotKey = "AOMGestureStatistics.v2"

    private struct Snapshot: Codable {
        let total: Int
        let fired: Int
        let start: Date
        let recentEvents: [GestureEvent]
        let summary: [String: GestureStatEntry]
        var detectionOnlyCounts: Bool? = nil
    }

    /// 7.27: the shared statistics live in their own file (2,048 events
    /// rewrote the whole defaults plist through cfprefsd on every save).
    /// Other defaults suites (tests) keep using defaults.
    private let fileURL: URL?
    private var blocksSaving = false
    private(set) var saveFailed = false

    init(defaults: UserDefaults?, fileURL: URL? = nil) {
        self.defaults = defaults
        self.fileURL = fileURL ?? (defaults === UserDefaults.standard
            ? AOMSupportDirectory.file("gesture-stats-v2.json") : nil)
        ranBeforeReset = defaults?.bool(forKey: Self.ranBeforeKey) ?? false
        load()
    }

    /// In-memory fixture: recording and resetting never write real preferences.
    init(testEvents: [GestureEvent], totalGestures: Int = 0, totalFired: Int = 0) {
        defaults = nil
        fileURL = nil
        self.totalGestures = totalGestures
        self.totalFired = totalFired
        for event in testEvents { aggregate(event) }
        replaceEvents(testEvents)
    }

    /// One `objectWillChange` per main-queue turn.
    private func willChange() {
        guard !changePending else { return }
        changePending = true
        objectWillChange.send()
        DispatchQueue.main.async { [weak self] in self?.changePending = false }
    }

    private func replaceEvents(_ list: [GestureEvent]) {
        willChange()
        ring = Array(list.suffix(Self.recentEventLimit))
        head = 0
        invalidateEvents()
        lastRunByTrigger = [:]
        for event in list where event.fired {
            if let id = event.triggerID { lastRunByTrigger[id] = max(lastRunByTrigger[id] ?? .distantPast, event.timestamp) }
        }
    }

    private func aggregate(_ event: GestureEvent) {
        var entry = summary[event.gesture] ?? GestureStatEntry(gesture: event.gesture, totalCount: 0, firedCount: 0)
        if event.fired {
            if entry.firedCount < Int.max { entry.firedCount += 1 }
            entry.lastFired = max(entry.lastFired ?? .distantPast, event.timestamp)
        } else if entry.totalCount < Int.max { entry.totalCount += 1 }
        entry.lastDetected = max(entry.lastDetected ?? .distantPast, event.timestamp)
        summary[event.gesture] = entry
    }

    private func record(_ gesture: String, fired: Bool, triggerID: UUID?, isWorthAWrite: Bool = true) {
        let name = triggerID.flatMap { id in AppState.current?.currentPreset.triggers.first { $0.id == id }?.displayName }
        let event = GestureEvent(gesture: gesture, timestamp: Date(), fired: fired, triggerID: triggerID, triggerName: name)
        aggregate(event)
        willChange()
        var runsChanged = fired
        if ring.count < Self.recentEventLimit {
            ring.append(event)
        } else {
            if ring[head].fired { runsChanged = true }
            ring[head] = event
            head = (head + 1) % Self.recentEventLimit
        }
        invalidateEvents()
        if fired, let triggerID { lastRunByTrigger[triggerID] = event.timestamp }
        if runsChanged { firedEventsChanged.send() }
        if isWorthAWrite { scheduleSave() }
    }

    /// `isBound`: whether an automation listens to it. A gesture none does is
    /// written with the next one that is, or at quit: every two-finger tap to
    /// open a menu wrote the file (9.2, re-review 07-7).
    func recordDetection(_ gesture: String, triggerID: UUID? = nil, isBound: Bool = true) {
        if totalGestures < Int.max { totalGestures += 1 }
        record(gesture, fired: false, triggerID: triggerID, isWorthAWrite: isBound)
    }

    func recordFire(_ gesture: String, triggerID: UUID? = nil) {
        if totalFired < Int.max { totalFired += 1 }
        record(gesture, fired: true, triggerID: triggerID)
    }

    nonisolated func recordDetectionFromAnyThread(_ gesture: String, triggerID: UUID? = nil, isBound: Bool = true) {
        Task { @MainActor in self.recordDetection(gesture, triggerID: triggerID, isBound: isBound) }
    }

    nonisolated func recordFireFromAnyThread(_ gesture: String, triggerID: UUID? = nil) {
        Task { @MainActor in self.recordFire(gesture, triggerID: triggerID) }
    }

    /// 7.37 (F4): a run's detection and fire in one hop to the main thread.
    nonisolated func recordRunFromAnyThread(_ gesture: String, triggerID: UUID?) {
        Task { @MainActor in
            self.recordDetection(gesture, triggerID: triggerID)
            self.recordFire(gesture, triggerID: triggerID)
        }
    }

    func reset() {
        if totalFired > 0 {
            ranBeforeReset = true
            defaults?.set(true, forKey: Self.ranBeforeKey)
        }
        totalGestures = 0
        totalFired = 0
        replaceEvents([])
        summary = [:]
        sessionStart = Date()
        firedEventsChanged.send()
        flushPendingWrites()
        // What each automation did goes with the numbers.
        if self === Self.shared { AutomationRuns.shared.clear() }
    }

    /// All-time breakdown survives trimming the bounded recent-event buffer.
    var sortedEntries: [GestureStatEntry] {
        summary.values.sorted {
            $0.totalCount == $1.totalCount ? $0.gesture < $1.gesture : $0.totalCount > $1.totalCount
        }
    }

    var uniqueGesturesCount: Int { summary.count }

    /// When an input last ran an automation (6.1: Automation rows show it).
    func lastFired(_ gesture: String) -> Date? {
        guard let entry = summary[gesture], entry.firedCount > 0 else { return nil }
        return entry.lastFired ?? entry.lastDetected
    }

    /// 7.37 (D1): when this automation last ran — its own runs first; the
    /// input's runs recorded before 7.37 count only when no other
    /// automation shares the input.
    func lastRun(of triggerID: UUID, input: String, sharedInput: Bool) -> Date? {
        [lastRunByTrigger[triggerID], sharedInput ? nil : lastFired(input)].compactMap { $0 }.max()
    }

    /// 9.2 (re-review 07-7): the whole log, up to 400 KB, was written again
    /// each second there was input. Quitting writes what is left.
    static let saveInterval: TimeInterval = 30

    var hasSaveScheduled: Bool { scheduledSave != nil }

    private func scheduleSave() {
        guard !blocksSaving, defaults != nil, scheduledSave == nil else { return }
        // Throttle, rather than restarting a debounce on every gesture: sustained
        // input still reaches storage.
        let work = DispatchWorkItem { [weak self] in
            self?.scheduledSave = nil
            self?.persistSnapshot()
        }
        scheduledSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.saveInterval, execute: work)
    }

    private var currentSnapshot: Snapshot {
        Snapshot(total: totalGestures, fired: totalFired, start: sessionStart, recentEvents: events, summary: summary, detectionOnlyCounts: true)
    }

    private func persistSnapshot() {
        guard let defaults else { return }
        let snapshot = currentSnapshot
        let key = snapshotKey
        let file = fileURL
        let generation = writeGeneration.next()
        let latest = writeGeneration
        ioQueue.async { [weak self] in
            guard latest.isCurrent(generation), let data = try? JSONEncoder().encode(snapshot) else { return }
            if let file {
                let failed = (try? AOMAtomicFileStore.write(data, to: file)) == nil
                AOMMain.async { [weak self] in
                    guard let self, latest.isCurrent(generation), saveFailed != failed else { return }
                    saveFailed = failed
                    if failed && self === Self.shared {
                        GestureHUD.shared.show(title: "Statistics Not Saved", detail: "Check available space and permissions.", kind: .failure)
                    }
                }
            } else { defaults.set(data, forKey: key) }
        }
    }

    /// Used at orderly termination and by persistence tests. Writes on the
    /// calling (main) thread and never waits for `ioQueue`: `defaults.set`
    /// there posts `UserDefaults.didChangeNotification`, and observers added
    /// with `queue: .main` make that post wait for the main thread. 3.4.42
    /// hung in `applicationWillTerminate` on exactly that (`ioQueue.sync {}`),
    /// so Quit and NSRunningApplication.terminate() never finished.
    func flushPendingWrites() {
        scheduledSave?.cancel()
        scheduledSave = nil
        guard !blocksSaving, let defaults else { return }
        _ = writeGeneration.next()
        guard let data = try? JSONEncoder().encode(currentSnapshot) else { return }
        if let fileURL {
            // 7.27: a file write posts no notification, so waiting for the
            // queue cannot deadlock here; it also means an older write still
            // queued can never land after this one.
            saveFailed = ioQueue.sync { (try? AOMAtomicFileStore.write(data, to: fileURL)) == nil }
        } else {
            defaults.set(data, forKey: snapshotKey)
        }
    }

    private func load() {
        guard let defaults else { return }
        // The app keeps its snapshot in a file; tests without one use defaults.
        // 7.58: the pre-file and pre-v2 statistics are no longer read.
        let saved: Snapshot
        if let fileURL {
            let result = AOMCheckedFile.load(fileURL, owner: "Gesture Statistics") { data in
                let snapshot = try JSONDecoder().decode(Snapshot.self, from: data)
                guard snapshot.total >= 0, snapshot.fired >= 0,
                      snapshot.summary.values.allSatisfy({ $0.totalCount >= 0 && $0.firedCount >= 0 })
                else { throw CocoaError(.fileReadCorruptFile) }
                return snapshot
            }
            blocksSaving = result.problem("Gesture Statistics")?.blocksSaving == true
            saveFailed = blocksSaving
            guard let value = result.value else { return }
            saved = value
        } else {
            guard let data = defaults.data(forKey: snapshotKey),
                  let value = try? JSONDecoder().decode(Snapshot.self, from: data) else { return }
            saved = value
        }
        totalGestures = saved.total
        totalFired = saved.fired
        sessionStart = saved.start
        replaceEvents(saved.recentEvents)
        summary = Self.datingRuns(saved.summary, by: saved.recentEvents)
        guard defaults === UserDefaults.standard else { return }
        // Not from here: who hears of the change may ask for `shared`, which is being made.
        DispatchQueue.main.async { [weak self] in self?.moveOldLogOut(of: defaults) }
    }

    /// Entries from before `lastFired`: the latest run in the log, or else the
    /// time they were seen, which was taken for it until now.
    static func datingRuns(_ summary: [String: GestureStatEntry], by events: [GestureEvent]) -> [String: GestureStatEntry] {
        let runs = Dictionary(events.lazy.filter(\.fired).map { ($0.gesture, $0.timestamp) }, uniquingKeysWith: max)
        return summary.mapValues { entry in
            guard entry.firedCount > 0, entry.lastFired == nil else { return entry }
            var dated = entry
            dated.lastFired = runs[entry.gesture] ?? entry.lastDetected
            return dated
        }
    }

    /// 9.3.1: the logs from before 7.27 (187 KB on one Mac), which nothing has
    /// read since, stayed in the preferences and were written again with every
    /// change of them. They are kept, in files.
    private func moveOldLogOut(of defaults: UserDefaults) {
        for (key, name) in [("AOMGestureEvents", "gesture-events-before-7.27.json"), (snapshotKey, "gesture-stats-before-7.27.json")] {
            let file = AOMSupportDirectory.file(name)
            guard let old = defaults.data(forKey: key), !FileManager.default.fileExists(atPath: file.path),
                  (try? AOMAtomicFileStore.write(old, to: file)) != nil else { continue }
            defaults.removeObject(forKey: key)
        }
    }
}

/// Monotonic write ticket shared with the statistics I/O queue.
final class GestureStatisticsWriteGeneration: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func next() -> Int {
        lock.lock(); defer { lock.unlock() }
        value += 1
        return value
    }

    func isCurrent(_ generation: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return value == generation
    }
}
