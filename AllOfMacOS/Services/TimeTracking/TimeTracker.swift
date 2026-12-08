import AOMCore
import AppKit
import ApplicationServices
import Darwin

/// 7.25 (DeepSeek 2026-11-28 §5.3, Qbserve): automatic time tracking — which
/// app (and window) was in front, for how long, idle time left out, rated
/// productive / neutral / distracting, grouped into billable projects.
///
/// Off until the user turns it on. Everything stays in
/// ~/Library/Application Support/AllOfMacOS/TimeTracking (one JSON file a
/// day, 90 days kept); window titles only when "Record window titles" is on.
struct TimeSegment: Codable, Equatable, Identifiable {
    var id = UUID()
    var start: Date
    var end: Date
    var bundleID: String
    var app: String
    var title: String?
    var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }
}

enum TimeCategory: String, Codable, CaseIterable, Identifiable {
    case productive, neutral, distracting
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

/// A billable project: segments whose app or window title contains `match`.
struct TimeProject: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var match: String
    /// Per hour, in the user's currency; 0 = not billed.
    var rate: Double = 0

    func matches(_ segment: TimeSegment) -> Bool {
        let needle = match.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return false }
        return segment.bundleID.localizedCaseInsensitiveContains(needle) || segment.app.localizedCaseInsensitiveContains(needle)
            || (segment.title?.localizedCaseInsensitiveContains(needle) ?? false)
    }
}

/// Pure: samples → segments.
struct TimeLedger: Equatable {
    /// How often the tracker samples.
    static let sampleInterval: TimeInterval = 5
    /// Shorter segments are dropped when saved (a glance at another app).
    static let minimumSegment: TimeInterval = 10

    private(set) var segments: [TimeSegment] = []

    init(segments: [TimeSegment] = []) { self.segments = segments }

    /// One sample: the front app at `now`, or idle. A sample within two
    /// intervals of the last one, same app and title, extends it; anything
    /// else starts a new segment. Idle samples end the current segment.
    mutating func record(bundleID: String?, app: String, title: String?, at now: Date, idle: Bool) {
        guard !idle, let bundleID else { open = false; return }
        if open, var last = segments.last, last.bundleID == bundleID, last.title == title,
           now.timeIntervalSince(last.end) <= Self.sampleInterval * 2 {
            last.end = now
            segments[segments.count - 1] = last
        } else {
            // A new segment starts one interval back: the app has been in
            // front since about the previous sample.
            let start = open ? (segments.last?.end ?? now) : now
            segments.append(TimeSegment(start: start, end: now, bundleID: bundleID, app: app, title: title))
        }
        open = true
    }

    private var open = false

    /// The segments worth keeping.
    var kept: [TimeSegment] { segments.filter { $0.duration >= Self.minimumSegment } }
}

/// Pure: reports over segments.
enum TimeReport {
    struct Row: Identifiable, Equatable {
        var id: String
        var name: String
        var seconds: TimeInterval
    }

    static func byApp(_ segments: [TimeSegment]) -> [Row] {
        var rows: [String: Row] = [:]
        for segment in segments {
            rows[segment.bundleID, default: Row(id: segment.bundleID, name: segment.app, seconds: 0)].seconds += segment.duration
        }
        return rows.values.sorted { $0.seconds > $1.seconds }
    }

    static func byCategory(_ segments: [TimeSegment], categories: [String: TimeCategory]) -> [TimeCategory: TimeInterval] {
        var totals: [TimeCategory: TimeInterval] = [:]
        for segment in segments { totals[categories[segment.bundleID] ?? .neutral, default: 0] += segment.duration }
        return totals
    }

    /// The first project that matches each segment.
    static func project(for segment: TimeSegment, in projects: [TimeProject]) -> TimeProject? {
        projects.first { $0.matches(segment) }
    }

    static func byProject(_ segments: [TimeSegment], projects: [TimeProject]) -> [(project: TimeProject, seconds: TimeInterval, amount: Double)] {
        var seconds: [UUID: TimeInterval] = [:]
        for segment in segments { if let project = project(for: segment, in: projects) { seconds[project.id, default: 0] += segment.duration } }
        return projects.compactMap { project in
            guard let total = seconds[project.id] else { return nil }
            return (project, total, (total / 3600 * project.rate * 100).rounded() / 100)
        }
    }

    static func total(_ segments: [TimeSegment]) -> TimeInterval { segments.reduce(0) { $0 + $1.duration } }

    /// "3 h 12 min", "12 min", "40 s".
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        if minutes >= 60 { return "\(minutes / 60) h \(minutes % 60) min" }
        if minutes > 0 { return "\(minutes) min" }
        return "\(Int(seconds)) s"
    }

    /// CSV: start, end, app, title, project, minutes, amount.
    static func csv(_ segments: [TimeSegment], projects: [TimeProject]) -> String {
        let formatter = AOMFormatters.iso8601
        func field(_ value: String) -> String {
            value.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" }) ? "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : value
        }
        var lines = ["start,end,app,title,project,minutes,amount"]
        for segment in segments.sorted(by: { $0.start < $1.start }) {
            let project = project(for: segment, in: projects)
            let amount = project.map { (segment.duration / 3600 * $0.rate * 100).rounded() / 100 } ?? 0
            lines.append([formatter.string(from: segment.start), formatter.string(from: segment.end), field(segment.app),
                          field(segment.title ?? ""), field(project?.name ?? ""),
                          String(format: "%.1f", segment.duration / 60), String(format: "%.2f", amount)].joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// The live tracker.
@MainActor
final class TimeTracker: ObservableObject {
    static let shared = TimeTracker()

    enum Key {
        static let enabled = "AOMTimeTrackingEnabled"
        static let titles = "AOMTimeTrackingTitles"
        static let idleMinutes = "AOMTimeTrackingIdleMinutes"
        static let excluded = "AOMTimeTrackingExcluded"
        static let categories = "AOMTimeTrackingCategories"
        static let projects = "AOMTimeTrackingProjects"
    }

    @Published private(set) var today: [TimeSegment] = []
    @Published var isPaused = false
    @Published var projects: [TimeProject] = [] { didSet { saveProjects() } }
    @Published var categories: [String: TimeCategory] = [:] { didSet { saveCategories() } }

    var isEnabled: Bool { UserDefaults.standard.bool(forKey: Key.enabled) }
    var recordsTitles: Bool { UserDefaults.standard.object(forKey: Key.titles) as? Bool ?? true }
    var idleThreshold: TimeInterval { max(1, UserDefaults.standard.object(forKey: Key.idleMinutes) as? Double ?? 5) * 60 }
    var excluded: Set<String> { Set(UserDefaults.standard.stringArray(forKey: Key.excluded) ?? []) }

    private var ledger = TimeLedger()
    private var ledgerDay = ""
    private var timer: Timer?
    private var samplesSinceSave = 0

    private init() {
        if let data = UserDefaults.standard.data(forKey: Key.projects),
           let saved = try? JSONDecoder().decode([TimeProject].self, from: data) { projects = saved }
        if let raw = UserDefaults.standard.dictionary(forKey: Key.categories) as? [String: String] {
            categories = raw.compactMapValues(TimeCategory.init(rawValue:))
        }
    }

    /// Starts or stops sampling to match the setting.
    func refresh() {
        guard isEnabled else {
            timer?.invalidate(); timer = nil
            save()
            return
        }
        loadDay(Self.dayKey(Date()))
        guard timer == nil else { return }
        let timer = Timer(timeInterval: TimeLedger.sampleInterval, repeats: true) { _ in
            MainActor.assumeIsolated { TimeTracker.shared.sample() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: Key.enabled)
        refresh()
        objectWillChange.send()
    }

    private func sample() {
        let now = Date()
        let day = Self.dayKey(now)
        if day != ledgerDay { save(synchronously: false); loadDay(day) }
        let front = NSWorkspace.shared.frontmostApplication
        let idleSeconds = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        let bundleID = front?.bundleIdentifier
        let idle = isPaused || ScreenLock.isLocked || idleSeconds >= idleThreshold
            || bundleID.map(excluded.contains) == true
        let app = front?.localizedName ?? bundleID ?? ""
        // 7.27: the window title (an Accessibility round trip, up to 100 ms
        // a slow app) is read off the main thread, then recorded on main.
        guard !idle, recordsTitles, let pid = front?.processIdentifier else {
            record(bundleID: bundleID, app: app, title: nil, at: now, idle: idle)
            return
        }
        let generation = self.generation
        Self.ioQueue.async {
            let title = Self.windowTitle(pid: pid)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    TimeTracker.shared.record(bundleID: bundleID, app: app, title: title, at: now, idle: false, generation: generation)
                }
            }
        }
    }

    private func record(bundleID: String?, app: String, title: String?, at now: Date, idle: Bool, generation: Int? = nil) {
        guard Self.dayKey(now) == ledgerDay else { return } // the day turned while the title was read
        // 7.35 (P1-13): a title read before Erase belongs to the erased records.
        if let generation, generation != self.generation { return }
        ledger.record(bundleID: bundleID, app: app, title: title, at: now, idle: idle)
        today = ledger.kept
        samplesSinceSave += 1
        if samplesSinceSave >= 12 { save(synchronously: false) }
    }

    /// Writes and pruning, in order, off the main thread.
    nonisolated private static let ioQueue = DispatchQueue(label: "com.kyw.allofmacos.time-tracking", qos: .utility)
    private var lastPrune = Date.distantPast

    /// The front window's title, through Accessibility (no screen recording).
    nonisolated static func windowTitle(pid: pid_t) -> String? {
        guard AXIsProcessTrusted(), let window = AOMAX.focusedWindow(pid: pid),
              let text = AOMAX.string(window, kAXTitleAttribute), !text.isEmpty else { return nil }
        return String(text.prefix(200))
    }

    // MARK: Storage

    /// 7.40: in the app's own support folder. Earlier builds wrote to
    /// "Application Support/All of MacOS/TimeTracking", a second top-level
    /// folder beside every other store; its days move over once, unread days
    /// are never overwritten.
    nonisolated static let directory: URL = {
        let folder = AOMSupportDirectory.resolve("TimeTracking", preview: PresetManager.previewDirectory)
        if let legacyDirectory { migrateLegacyFolder(from: legacyDirectory, to: folder) }
        return folder
    }()

    /// The pre-7.40 folder, for the real app only (previews and tests never
    /// touch it). 7.40.1: Erase and the 90-day pruning reach it too, so a day
    /// left there (one that collided with a day already moved) can't come
    /// back on the next launch.
    nonisolated static let legacyDirectory: URL? = {
        guard PresetManager.previewDirectory == nil, !AOMSupportDirectory.isRunningTests else { return nil }
        return AOMSupportDirectory.root.deletingLastPathComponent()
            .appendingPathComponent("All of MacOS/TimeTracking", isDirectory: true)
    }()

    nonisolated static func migrateLegacyFolder(from legacy: URL, to folder: URL) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: legacy, includingPropertiesForKeys: nil) else { return }
        if !files.isEmpty {
            do { try fm.createDirectory(at: folder, withIntermediateDirectories: true) } catch { return }
            for file in files {
                let destination = folder.appendingPathComponent(file.lastPathComponent)
                // moveItem refuses to replace an existing day. Failed moves stay for the next launch.
                try? fm.moveItem(at: file, to: destination)
            }
        }
        // rmdir only removes empty directories, even if a writer adds a file during cleanup.
        if rmdir(legacy.path) == 0 { _ = rmdir(legacy.deletingLastPathComponent().path) }
    }

    nonisolated static func dayKey(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private func loadDay(_ day: String) {
        guard day != ledgerDay else { return }
        ledgerDay = day
        ledger = TimeLedger(segments: Self.load(day: day))
        today = ledger.kept
    }

    /// Saves the day. 7.27: on the I/O queue during the day; at quit (the
    /// default) it waits for the write, so nothing is lost. The folder is
    /// pruned at most once an hour instead of on every save.
    func save(synchronously: Bool = true) {
        guard !ledgerDay.isEmpty else { return }
        samplesSinceSave = 0
        let url = Self.directory.appendingPathComponent("\(ledgerDay).json")
        let segments = ledger.kept
        let prunes = Date().timeIntervalSince(lastPrune) > 3600
        if prunes { lastPrune = Date() }
        let work = {
            do {
                try AOMAtomicFileStore.write(JSONEncoder().encode(segments), to: url)
            } catch {
                GestureLog.shared.logFromAnyThread("Time tracking: could not save \(url.lastPathComponent): \(error.localizedDescription)", level: .error)
            }
            if prunes { Self.prune(keepingDays: 90) }
        }
        if synchronously { Self.ioQueue.sync(execute: work) } else { Self.ioQueue.async(execute: work) }
    }

    nonisolated static func load(day: String) -> [TimeSegment] {
        let url = directory.appendingPathComponent("\(day).json")
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([TimeSegment].self, from: data)) ?? []
    }

    /// The last `days` days, today included (today from memory).
    func segments(days: Int, now: Date = Date()) -> [TimeSegment] {
        var all: [TimeSegment] = []
        for offset in 0..<max(1, days) {
            guard let date = Calendar.current.date(byAdding: .day, value: -offset, to: now) else { continue }
            let key = Self.dayKey(date)
            all += key == ledgerDay ? ledger.kept : Self.load(day: key)
        }
        return all
    }

    /// Bumped by Erase; a window title read before it is dropped (P1-13).
    private var generation = 0

    /// Deletes everything recorded. 7.35 (P1-13): on the I/O queue, after
    /// every save already queued (it is serial), so none can bring an erased
    /// day back; a deletion that fails says so instead of looking done.
    @discardableResult
    func eraseAll() -> String? {
        generation &+= 1
        samplesSinceSave = 0
        ledger = TimeLedger()
        today = []
        var failure: String?
        let directory = Self.directory, legacy = Self.legacyDirectory
        Self.ioQueue.sync { failure = Self.erase(directory, legacy: legacy) }
        if let failure {
            GestureHUD.shared.show(title: "Time Records Not Fully Erased", detail: "Some records are still on this Mac: \(failure)")
        }
        return failure
    }

    /// 7.40.1: both folders' records. The legacy folder keeps whatever isn't
    /// a day record (and its parent is removed only when empty, as the
    /// migration does); a day left there would otherwise move back in on the
    /// next launch and undo the erase.
    nonisolated static func erase(_ directory: URL, legacy: URL?) -> String? {
        let fm = FileManager.default
        var failures: [String] = []
        if fm.fileExists(atPath: directory.path) {
            do { try fm.removeItem(at: directory) } catch { failures.append(error.localizedDescription) }
        }
        if let legacy, let files = try? fm.contentsOfDirectory(at: legacy, includingPropertiesForKeys: nil) {
            for file in files where isDayRecord(file.lastPathComponent) {
                do { try fm.removeItem(at: file) } catch { failures.append(error.localizedDescription) }
            }
            if rmdir(legacy.path) == 0 { _ = rmdir(legacy.deletingLastPathComponent().path) }
        }
        return failures.isEmpty ? nil : failures.joined(separator: "; ")
    }

    /// "2026-12-04.json" (and an atomic writer's leftover beside it).
    nonisolated static func isDayRecord(_ name: String) -> Bool {
        name.range(of: #"^\d{4}-\d{2}-\d{2}\.json"#, options: .regularExpression) != nil
    }

    nonisolated private static func prune(keepingDays days: Int) {
        guard let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date()) else { return }
        // 7.40.1: the legacy folder's old days too (they only waited there to move back).
        for folder in [directory] + (legacyDirectory.map { [$0] } ?? []) { prune(folder, before: dayKey(cutoff)) }
    }

    /// Removes the day records in `folder` older than the day `oldest`.
    nonisolated static func prune(_ folder: URL, before oldest: String) {
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return }
        for file in files where file.hasSuffix(".json") && isDayRecord(file) && String(file.prefix(10)) < oldest {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(file))
        }
    }

    private func saveProjects() {
        if let data = try? JSONEncoder().encode(projects) { UserDefaults.standard.set(data, forKey: Key.projects) }
    }

    private func saveCategories() {
        UserDefaults.standard.set(categories.mapValues(\.rawValue), forKey: Key.categories)
    }
}
