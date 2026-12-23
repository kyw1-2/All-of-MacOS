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
    /// The shortest time with an app that counts (less is a glance at it), and
    /// the shortest one with a window title that gets a row of its own.
    static let minimumSegment: TimeInterval = 10

    private(set) var segments: [TimeSegment] = []

    init(segments: [TimeSegment] = []) { self.segments = segments }

    /// One sample: the front app at `now`, or idle. A sample within two
    /// intervals of the last one, same app and title, extends it; anything
    /// else starts a new segment. Idle samples end the current segment.
    ///
    /// 9.2: a title that is gone within ten seconds doesn't take its time with
    /// it. An app with the time played, a percentage or a spinner in its title
    /// had a new segment with every sample, none of them long enough to keep:
    /// hours in a player were missing from the report, and the day's list of
    /// what would be dropped grew by one every five seconds.
    mutating func record(bundleID: String?, app: String, title: String?, at now: Date, idle: Bool) {
        guard !idle, let bundleID else { settle(); sampled = nil; return }
        // A new segment starts one interval back: the app has been in front
        // since about the previous sample, unless the Mac slept in between.
        let since = sampled.flatMap { now.timeIntervalSince($0) <= Self.sampleInterval * 2 ? $0 : nil }
        sampled = now
        if let since, let last = segments.last, last.bundleID == bundleID, last.end == since {
            if last.title == title { segments[segments.count - 1].end = now; return }
            if last.duration < Self.minimumSegment, !followsItsApp {
                // The first of the app: its time goes to the title that follows.
                segments[segments.count - 1].title = title
                segments[segments.count - 1].end = now
                return
            }
        }
        settle()
        segments.append(TimeSegment(start: since ?? now, end: now, bundleID: bundleID, app: app, title: title))
    }

    /// The last sample's time, while the app in front is followed.
    private var sampled: Date?

    /// Whether the last segment goes on from one of the same app.
    private var followsItsApp: Bool {
        guard segments.count > 1, let last = segments.last else { return false }
        let before = segments[segments.count - 2]
        return before.bundleID == last.bundleID && before.end == last.start
    }

    /// The last segment has ended: a short one goes with the segment of its
    /// app right before it, and a glance at another app is let go.
    private mutating func settle() {
        guard let last = segments.last, last.duration < Self.minimumSegment else { return }
        let joins = followsItsApp
        segments.removeLast()
        if joins { segments[segments.count - 1].end = last.end }
    }

    /// The segments worth keeping.
    var kept: [TimeSegment] {
        var copy = self
        copy.settle()
        return copy.segments
    }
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
            AOMMain.async {
                TimeTracker.shared.record(bundleID: bundleID, app: app, title: title, at: now, idle: false, generation: generation)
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

    /// 7.40: in the app's own support folder (7.58: the pre-7.40 folder's
    /// one-time move is gone).
    nonisolated static let directory = AOMSupportDirectory.resolve("TimeTracking", preview: PresetManager.previewDirectory)

    nonisolated static func dayKey(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private func loadDay(_ day: String) {
        guard day != ledgerDay else { return }
        // The day that just ended, before its last save has reached the disk.
        if !ledgerDay.isEmpty { pastDays[ledgerDay] = ledger.kept }
        ledgerDay = day
        ledger = TimeLedger(segments: Self.load(day: day, settingAsideUnreadable: true))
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

    nonisolated static func load(day: String, settingAsideUnreadable: Bool = false) -> [TimeSegment] {
        let url = directory.appendingPathComponent("\(day).json")
        if let data = try? Data(contentsOf: url),
           let segments = try? JSONDecoder().decode([TimeSegment].self, from: data) { return segments }
        // 7.60 (line audit W18): a record of today that exists but can't be
        // read is set aside, not replaced by today's next save. The name still
        // reads as that day's record, so pruning and Erase All reach it.
        if settingAsideUnreadable, FileManager.default.fileExists(atPath: url.path) {
            let aside = directory.appendingPathComponent("\(day).json.unreadable-\(Int(Date().timeIntervalSince1970)).json")
            do { try FileManager.default.moveItem(at: url, to: aside) } catch {
                GestureLog.shared.logFromAnyThread("Time tracking: could not set aside \(url.lastPathComponent): \(error.localizedDescription)", level: .error)
            }
        }
        return []
    }

    /// Finished days as they were read. A day that is over never changes, and
    /// the report asks for up to 90 of them every five seconds (survey 10-1);
    /// it used to read and decode their files each time, on the main thread.
    private var pastDays: [String: [TimeSegment]] = [:]

    /// The last `days` days, newest first.
    nonisolated static func dayKeys(_ days: Int, now: Date) -> [String] {
        (0..<max(1, days)).compactMap { offset in
            Calendar.current.date(byAdding: .day, value: -offset, to: now).map(dayKey)
        }
    }

    /// What is known of the last `days` days, today included (today from
    /// memory). `readPastDays` fills in the ones not read yet.
    func segments(days: Int, now: Date = Date()) -> [TimeSegment] {
        Self.dayKeys(days, now: now).flatMap { $0 == ledgerDay ? ledger.kept : pastDays[$0] ?? [] }
    }

    /// Reads the finished days the report needs, off the main thread and after
    /// every save already queued.
    func readPastDays(_ days: Int, now: Date = Date()) async {
        let missing = Self.dayKeys(days, now: now).filter { $0 != ledgerDay && pastDays[$0] == nil }
        guard !missing.isEmpty else { return }
        let asked = generation
        let read = await withCheckedContinuation { (continuation: CheckedContinuation<[(String, [TimeSegment])], Never>) in
            Self.ioQueue.async { continuation.resume(returning: missing.map { ($0, Self.load(day: $0)) }) }
        }
        // Erased, or the day turned, while the files were read.
        guard asked == generation else { return }
        objectWillChange.send()
        for (day, segments) in read where pastDays[day] == nil && day != ledgerDay { pastDays[day] = segments }
    }

    /// How many of the last `days` days are still to be read: a sum without
    /// them would be short.
    func unreadDays(_ days: Int, now: Date = Date()) -> Int {
        Self.dayKeys(days, now: now).filter { $0 != ledgerDay && pastDays[$0] == nil }.count
    }

    /// The report shows, or is out of sight. A covered window is back in a
    /// moment and wants its figures whole (9.2; it read up to 89 files again
    /// each time). One nobody has looked at for ten minutes lets its days go.
    func reportShows(_ visible: Bool, keeping seconds: TimeInterval = 600) {
        pastDaysRelease?.cancel()
        pastDaysRelease = nil
        guard !visible, !pastDays.isEmpty else { return }
        let release = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.pastDays = [:] } }
        pastDaysRelease = release
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: release)
    }

    private var pastDaysRelease: DispatchWorkItem?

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
        pastDays = [:]
        var failure: String?
        let directory = Self.directory
        Self.ioQueue.sync { failure = Self.erase(directory) }
        if let failure {
            GestureHUD.shared.show(title: "Time Records Not Fully Erased", detail: "Some records are still on this Mac: \(failure)")
        }
        return failure
    }

    /// Removes every record; nil when nothing is left, or why something is.
    nonisolated static func erase(_ directory: URL) -> String? {
        guard FileManager.default.fileExists(atPath: directory.path) else { return nil }
        do { try FileManager.default.removeItem(at: directory) } catch { return error.localizedDescription }
        return nil
    }

    /// "2026-12-04.json" (and an atomic writer's leftover beside it).
    nonisolated static func isDayRecord(_ name: String) -> Bool {
        name.range(of: #"^\d{4}-\d{2}-\d{2}\.json"#, options: .regularExpression) != nil
    }

    nonisolated private static func prune(keepingDays days: Int) {
        guard let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date()) else { return }
        prune(directory, before: dayKey(cutoff))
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
