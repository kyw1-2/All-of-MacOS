import AOMCore
import AppKit
import ApplicationServices
import Combine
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
    /// Two samples further apart than this say nothing about the time between
    /// them: the Mac slept.
    static let longestGap: TimeInterval = 75
    /// The shortest time with an app that counts (less is a glance at it), and
    /// the shortest one with a window title that gets a row of its own.
    static let minimumSegment: TimeInterval = 10

    private(set) var segments: [TimeSegment] = []

    init(segments: [TimeSegment] = []) {
        self.segments = segments
        // Stored segments already passed the two-sample title check before saving.
        if !segments.isEmpty { sightings = 2 }
    }

    /// One sample: the front app at `now`, or idle. A sample soon after the
    /// last one, same app and title, extends it; anything else starts a new
    /// segment. Idle samples end the current segment.
    ///
    /// 9.2: a title that is gone within ten seconds, or that only one sample
    /// has seen, doesn't take its time with it. An app with the time played, a
    /// percentage or a spinner in its title had a new segment with every
    /// sample, none of them long enough to keep: hours in a player were missing
    /// from the report, and the day's list of what would be dropped grew by one
    /// every five seconds.
    mutating func record(bundleID: String?, app: String, title: String?, at now: Date, idle: Bool) {
        guard !idle, let bundleID else { settle(); sampled = nil; return }
        // A new segment starts one interval back: the app has been in front
        // since about the previous sample, unless the Mac slept in between.
        let since = lastSample(before: now)
        sampled = now
        if let since, let last = segments.last, last.bundleID == bundleID, last.end == since {
            if last.title == title {
                segments[segments.count - 1].end = now
                sightings += 1
                return
            }
            if last.duration < Self.minimumSegment || sightings < 2, !followsItsApp {
                // The first of the app: its time goes to the title that follows.
                segments[segments.count - 1].title = title
                segments[segments.count - 1].end = now
                sightings = 1
                return
            }
        }
        settle()
        if let since, let last = segments.last, last.bundleID == bundleID, last.title == title, last.end == since {
            // Back to the title there was before one that didn't stay.
            segments[segments.count - 1].end = now
            sightings = 2
            return
        }
        segments.append(TimeSegment(start: since ?? now, end: now, bundleID: bundleID, app: app, title: title))
        sightings = 1
    }

    /// macOS says that an app came to the front at `now`: the one before was
    /// there until then. Its title is told with the next sample. `idle`: its
    /// time isn't recorded.
    mutating func switched(to bundleID: String?, app: String, at now: Date, idle: Bool) {
        if let since = lastSample(before: now), segments.last?.end == since { segments[segments.count - 1].end = now }
        guard !idle, let bundleID else { settle(); sampled = nil; return }
        sampled = now
        if let last = segments.last, last.bundleID == bundleID, last.end == now { return }
        settle()
        segments.append(TimeSegment(start: now, end: now, bundleID: bundleID, app: app, title: nil))
        sightings = 0
    }

    /// The last sample's time, while the app in front is followed.
    private var sampled: Date?
    /// How many samples have seen the last segment's title.
    private var sightings = 0

    private func lastSample(before now: Date) -> Date? {
        sampled.flatMap { (0...Self.longestGap).contains(now.timeIntervalSince($0)) ? $0 : nil }
    }

    /// Whether the last segment goes on from one of the same app.
    private var followsItsApp: Bool {
        guard segments.count > 1, let last = segments.last else { return false }
        let before = segments[segments.count - 2]
        return before.bundleID == last.bundleID && before.end == last.start
    }

    /// The last segment has ended: a short one goes with the segment of its
    /// app right before it, and a glance at another app is let go.
    private mutating func settle() {
        guard let last = segments.last else { return }
        let joins = followsItsApp
        guard last.duration < Self.minimumSegment || joins && sightings < 2 else { return }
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

    /// What a stretch of segments adds up to: the seconds of each app and of
    /// each project. Two stretches add up to a longer one.
    struct Sums: Equatable {
        private(set) var apps: [String: Row] = [:]
        private(set) var projects: [UUID: TimeInterval] = [:]
        var total: TimeInterval { apps.values.reduce(0) { $0 + $1.seconds } }

        init<Segments: Sequence>(_ segments: Segments, projects: [TimeProject]) where Segments.Element == TimeSegment {
            for segment in segments {
                apps[segment.bundleID, default: Row(id: segment.bundleID, name: segment.app, seconds: 0)].seconds += segment.duration
                if let project = TimeReport.project(for: segment, in: projects) { self.projects[project.id, default: 0] += segment.duration }
            }
        }

        /// An app keeps the name it has in the later stretch.
        func adding(_ earlier: Sums) -> Sums {
            var sums = self
            for (id, row) in earlier.apps { sums.apps[id, default: Row(id: id, name: row.name, seconds: 0)].seconds += row.seconds }
            sums.projects.merge(earlier.projects, uniquingKeysWith: +)
            return sums
        }
    }

    static func byApp(_ sums: Sums) -> [Row] {
        sums.apps.values.sorted { $0.seconds == $1.seconds ? $0.name < $1.name : $0.seconds > $1.seconds }
    }

    static func byCategory(_ sums: Sums, categories: [String: TimeCategory]) -> [TimeCategory: TimeInterval] {
        var totals: [TimeCategory: TimeInterval] = [:]
        for row in sums.apps.values { totals[categories[row.id] ?? .neutral, default: 0] += row.seconds }
        return totals
    }

    /// The first project that matches each segment.
    static func project(for segment: TimeSegment, in projects: [TimeProject]) -> TimeProject? {
        projects.first { $0.matches(segment) }
    }

    static func byProject(_ sums: Sums, projects: [TimeProject]) -> [(project: TimeProject, seconds: TimeInterval, amount: Double)] {
        projects.compactMap { project in
            guard let total = sums.projects[project.id] else { return nil }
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

    /// What a file may hold. 9.5.9: window titles only where they were asked
    /// for; they name documents, people and pages.
    enum Export: CaseIterable {
        case summary, sessions, sessionsWithTitles

        var title: String {
            switch self {
            case .summary: "Summary by App…"
            case .sessions: "Sessions…"
            case .sessionsWithTitles: "Sessions with Window Titles…"
            }
        }

        /// Said in the save panel, before anything is written.
        func contents(_ span: String) -> String {
            switch self {
            case .summary: "\(span): each app with its minutes. No window titles."
            case .sessions: "\(span): each session with its app, times, project and amount. No window titles."
            case .sessionsWithTitles: "\(span): each session with its app, times, project, amount and window title. Titles recorded earlier are in it too."
            }
        }
    }

    private static func field(_ value: String) -> String {
        value.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) ? "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : value
    }

    /// CSV: app, minutes.
    static func csv(_ sums: Sums) -> String {
        (["app,minutes"] + byApp(sums).map { field($0.name) + "," + String(format: "%.1f", $0.seconds / 60) }).joined(separator: "\n") + "\n"
    }

    /// CSV: start, end, app, title (if asked for), project, minutes, amount.
    static func csv(_ segments: [TimeSegment], projects: [TimeProject], titles: Bool) -> String {
        let formatter = AOMFormatters.iso8601
        var lines = [titles ? "start,end,app,title,project,minutes,amount" : "start,end,app,project,minutes,amount"]
        for segment in segments.sorted(by: { $0.start < $1.start }) {
            let project = project(for: segment, in: projects)
            let amount = project.map { (segment.duration / 3600 * $0.rate * 100).rounded() / 100 } ?? 0
            lines.append(([formatter.string(from: segment.start), formatter.string(from: segment.end), field(segment.app)]
                          + (titles ? [field(segment.title ?? "")] : [])
                          + [field(project?.name ?? ""), String(format: "%.1f", segment.duration / 60), String(format: "%.2f", amount)]).joined(separator: ","))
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

    /// Today's segments as last taken from the ledger.
    private var today: [TimeSegment] = []
    /// How often everything was erased: a report begins anew then.
    @Published private(set) var erasures = 0
    @Published var isPaused = false { didSet { if isPaused != oldValue, isEnabled { look() } } }
    @Published var projects: [TimeProject] = [] { didSet { saveProjects() } }
    @Published var categories: [String: TimeCategory] = [:] { didSet { saveCategories() } }

    var isEnabled: Bool { UserDefaults.standard.bool(forKey: Key.enabled) }
    var recordsTitles: Bool { UserDefaults.standard.object(forKey: Key.titles) as? Bool ?? true }
    var idleThreshold: TimeInterval { max(1, UserDefaults.standard.object(forKey: Key.idleMinutes) as? Double ?? 5) * 60 }
    var excluded: Set<String> { Set(UserDefaults.standard.stringArray(forKey: Key.excluded) ?? []) }

    /// Leaves an app's time out, or records it again. 9.3.1: it could be left
    /// out, which nothing showed, and nothing took that back.
    func setExcluded(_ bundleID: String, _ isExcluded: Bool) {
        var list = UserDefaults.standard.stringArray(forKey: Key.excluded) ?? []
        guard list.contains(bundleID) != isExcluded else { return }
        if isExcluded { list.append(bundleID) } else { list.removeAll { $0 == bundleID } }
        objectWillChange.send()
        UserDefaults.standard.set(list, forKey: Key.excluded)
    }

    private var ledger = TimeLedger()
    private var ledgerDay = ""
    private var dayFile: URL?
    private var timer: Timer?
    private var activations: NSObjectProtocol?
    private var screenUse: AnyCancellable?
    private var screenInUse = true
    /// The day on disk isn't the one in memory, and when it last was.
    private var isUnsaved = false
    private var lastSave = Date.distantPast

    typealias OpenedDay = (segments: [TimeSegment], destination: URL)
    typealias Sample = @Sendable (inout TimeLedger) -> Void
    private let dayReader: @Sendable (String) -> OpenedDay
    private var opening: AOMLocked<OpenedDay?>?
    private var samples: [Sample] = []
    private var flushWhenReady = false

    init(dayReader: @escaping @Sendable (String) -> OpenedDay = { day in
        TimeTracker.openDay(TimeTracker.directory.appendingPathComponent(day + ".json"))
    }) {
        self.dayReader = dayReader
        if let saved = StoredPreference.read([TimeProject].self, key: Key.projects, in: UserDefaults.standard) { projects = saved }
        if let raw = UserDefaults.standard.dictionary(forKey: Key.categories) as? [String: String] {
            categories = raw.compactMapValues(TimeCategory.init(rawValue:))
        }
    }

    /// How long until the next look. macOS says when another app comes to the
    /// front; in between it is for the window's title, and for when the person
    /// has gone, or is back.
    nonisolated static func nextLook(idle: Bool, titles: Bool) -> TimeInterval { idle || !titles ? 30 : 10 }

    /// Starts or stops following the app in front, to match the setting.
    /// 9.2: it looked every five seconds, all day and all night, and wrote the
    /// whole day to disk every minute, also when nobody was there.
    func refresh() {
        guard isEnabled else {
            timer?.invalidate(); timer = nil
            if let activations { NSWorkspace.shared.notificationCenter.removeObserver(activations) }
            activations = nil
            screenUse = nil
            generation &+= 1
            save(synchronously: false)
            return
        }
        guard activations == nil else { return }
        loadDay(Self.dayKey(Date()))
        activations = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { TimeTracker.shared.look(at: app) }
        }
        // Tells the current value at once, so this is the first look too.
        screenUse = AOMScreenUse.shared.$isInUse.removeDuplicates().sink { [weak self] inUse in
            guard let self else { return }
            screenInUse = inUse
            look()
            if !inUse { save(synchronously: false) }
        }
    }

    func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: Key.enabled)
        refresh()
        objectWillChange.send()
    }

    /// One look at what is in front. `newcomer`: the app that just came there.
    private func look(at newcomer: NSRunningApplication? = nil) {
        timer?.invalidate(); timer = nil
        let now = Date()
        let day = Self.dayKey(now)
        if day != ledgerDay { loadDay(day) }
        let front = newcomer ?? NSWorkspace.shared.frontmostApplication
        let bundleID = front?.bundleIdentifier
        let away = isPaused || !screenInUse
        let idle = away || ScreenLock.isLockedForPolling || bundleID.map(excluded.contains) == true
            || CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) >= idleThreshold
        let app = front?.localizedName ?? bundleID ?? ""
        let titles = recordsTitles
        if newcomer != nil {
            generation &+= 1 // a title still being read is the last app's
            sample { $0.switched(to: bundleID, app: app, at: now, idle: idle) }
        } else if idle || !titles {
            sample { $0.record(bundleID: bundleID, app: app, title: nil, at: now, idle: idle) }
        }
        if !idle, titles, let bundleID, let pid = front?.processIdentifier {
            // 7.27: the window title (an Accessibility round trip, up to 100 ms
            // a slow app) is read off the main thread, then recorded on main.
            let generation = self.generation
            Self.ioQueue.async {
                let title = Self.windowTitle(pid: pid)
                AOMMain.async { TimeTracker.shared.record(bundleID: bundleID, app: app, title: title, generation: generation) }
            }
        }
        // Nobody there, or paused: whatever ends that looks again.
        guard !away else { return }
        let next = Timer(timeInterval: Self.nextLook(idle: idle, titles: titles), repeats: false) { _ in
            MainActor.assumeIsolated { TimeTracker.shared.look() }
        }
        next.tolerance = next.timeInterval / 5
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    private func record(bundleID: String, app: String, title: String?, generation: Int) {
        // 7.35 (P1-13): a title read before Erase belongs to the erased
        // records; 9.2: and one read before another app came, to the last app.
        guard generation == self.generation else { return }
        // 9.6.2: and one that came after the tracking, the titles or this app
        // were turned off, or while the screen is locked, is nobody's.
        guard isEnabled, recordsTitles, !isPaused, screenInUse, !ScreenLock.isLockedForPolling, !excluded.contains(bundleID) else { return }
        let now = Date()
        guard Self.dayKey(now) == ledgerDay else { return } // the day turned while the title was read
        sample { $0.record(bundleID: bundleID, app: app, title: title, at: now, idle: false) }
    }

    func sample(_ apply: @escaping Sample) {
        if opening != nil {
            samples.append(apply)
        } else {
            apply(&ledger)
            publish()
        }
    }

    /// Keeps what changed, and saves it now and then. The report asks for it
    /// in its own time (9.2, re-review 13-5: each look drew it all again).
    private func publish() {
        let kept = ledger.kept
        guard kept != today else { return }
        today = kept
        isUnsaved = true
        if Date().timeIntervalSince(lastSave) >= Self.saveInterval { save(synchronously: false) }
    }

    /// The day is written this often while it changes, and when the screen is
    /// left, the day turns or AOM quits.
    private static let saveInterval: TimeInterval = 300

    /// Writes and pruning, in order, off the main thread.
    nonisolated private static let ioQueue = DispatchQueue(label: "com.kyw.allofmacos.time-tracking", qos: .utility)
    private var lastPrune = Date.distantPast

    /// The front window's title, through Accessibility (no screen recording).
    nonisolated static func windowTitle(pid: pid_t) -> String? {
        guard AXIsProcessTrusted(), let text = AOMAX.focusedWindowTitle(pid: pid), !text.isEmpty else { return nil }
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

    func loadDay(_ day: String) {
        guard day != ledgerDay else { return }
        save(synchronously: false, leavingDay: true)
        if !ledgerDay.isEmpty, !pastDays.isEmpty {
            // An unfinished day will be read after its queued save.
            pastDays[ledgerDay] = opening == nil ? ledger.kept : nil
        }
        generation &+= 1
        ledgerDay = day
        ledger = TimeLedger()
        today = []
        dayFile = nil
        samples = []
        flushWhenReady = false
        let request = AOMLocked<OpenedDay?>(nil)
        opening = request
        let read = dayReader
        Self.ioQueue.async { [weak self] in
            request.value = read(day)
            AOMMain.async { self?.finishOpening(request) }
        }
    }

    private func finishOpening(_ request: AOMLocked<OpenedDay?>) {
        guard opening === request, let opened = request.value else { return }
        opening = nil
        dayFile = opened.destination
        ledger = TimeLedger(segments: opened.segments)
        today = ledger.kept
        for apply in samples { apply(&ledger) }
        samples = []
        publish()
        if flushWhenReady { save(synchronously: false) }
        flushWhenReady = false
        objectWillChange.send()
        if opened.destination.lastPathComponent != ledgerDay + ".json" {
            GestureHUD.shared.show(title: "Time Record Unreadable", detail: "The original was left alone. New time goes to \(opened.destination.lastPathComponent).", kind: .failure)
        }
    }

    /// Saves the day, if it changed. 7.27: on the I/O queue during the day; at
    /// quit (the default) it waits for the write, so nothing is lost. The
    /// folder is pruned at most once an hour instead of on every save.
    func save(synchronously: Bool = true, leavingDay: Bool = false) {
        // A rollover or quit may arrive before the main queue receives the
        // read. Replay the snapshot behind that read, never over an empty day.
        let snapshot: @Sendable () -> OpenedDay?
        if let opening, !samples.isEmpty {
            guard synchronously || leavingDay else {
                flushWhenReady = true
                return
            }
            let pending = samples
            snapshot = {
                guard let opened = opening.value else { return nil }
                var record = TimeLedger(segments: opened.segments)
                let before = record.kept
                for apply in pending { apply(&record) }
                let after = record.kept
                return after == before ? nil : (after, opened.destination)
            }
        } else if let url = dayFile, isUnsaved {
            let segments = ledger.kept
            snapshot = { (segments, url) }
        } else {
            if synchronously { Self.ioQueue.sync {} }
            return
        }
        isUnsaved = false
        lastSave = Date()
        let day = ledgerDay, epoch = erasures
        let prunes = Date().timeIntervalSince(lastPrune) > 3600
        if prunes { lastPrune = Date() }
        let work: @Sendable () -> Void = { [weak self] in
            guard let (segments, url) = snapshot() else { return }
            do {
                try AOMAtomicFileStore.write(JSONEncoder().encode(segments), to: url)
            } catch {
                GestureLog.shared.logFromAnyThread("Time tracking: could not save \(url.lastPathComponent): \(error.localizedDescription)", level: .error)
                AOMMain.async {
                    guard let self, self.ledgerDay == day, self.erasures == epoch else { return }
                    self.isUnsaved = true
                }
            }
            if prunes { Self.prune(url.deletingLastPathComponent(), keepingDays: 90) }
        }
        if synchronously { Self.ioQueue.sync(execute: work) } else { Self.ioQueue.async(execute: work) }
    }

    nonisolated static func load(day: String) -> [TimeSegment] {
        let url = directory.appendingPathComponent("\(day).json")
        return (try? JSONDecoder().decode([TimeSegment].self, from: Data(contentsOf: url))) ?? []
    }

    nonisolated static func openDay(_ url: URL, move: (URL, URL) throws -> Void = { try FileManager.default.moveItem(at: $0, to: $1) })
        -> (segments: [TimeSegment], destination: URL) {
        do {
            return (try JSONDecoder().decode([TimeSegment].self, from: Data(contentsOf: url)), url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return ([], url)
        } catch {
            let folder = url.deletingLastPathComponent()
            let aside = folder.appendingPathComponent("\(url.lastPathComponent).unreadable-\(UUID().uuidString).json")
            do {
                guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { throw error }
                try move(url, aside)
                return ([], url)
            } catch {
                GestureLog.shared.logFromAnyThread("Time tracking: could not set aside \(url.lastPathComponent): \(error.localizedDescription)", level: .error)
                let recovery = folder.appendingPathComponent("\(url.lastPathComponent).recovered-\(UUID().uuidString).json")
                return ([], recovery)
            }
        }
    }

    /// Finished days as they were read. A day that is over never changes, and
    /// the report asks for up to 90 of them with every sample (survey 10-1);
    /// it used to read and decode their files each time, on the main thread.
    private var pastDays: [String: [TimeSegment]] = [:]

    /// The last `days` days, newest first.
    nonisolated static func dayKeys(_ days: Int, now: Date) -> [String] {
        (0..<max(1, days)).compactMap { offset in
            Calendar.current.date(byAdding: .day, value: -offset, to: now).map(dayKey)
        }
    }

    /// What is known of each of `days` (today from memory). `readPastDays`
    /// fills in the ones not read yet.
    func segments(on days: [String]) -> [[TimeSegment]] {
        days.map { $0 == ledgerDay ? ledger.kept : pastDays[$0] ?? [] }
    }

    /// Reads the finished days the report needs, off the main thread and after
    /// every save already queued.
    func readPastDays(_ days: Int, now: Date = Date()) async {
        while let request = opening {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                Self.ioQueue.async { continuation.resume() }
            }
            finishOpening(request)
        }
        let missing = Self.dayKeys(days, now: now).filter { $0 != ledgerDay && pastDays[$0] == nil }
        guard !missing.isEmpty else { return }
        let asked = erasures
        let read = await withCheckedContinuation { (continuation: CheckedContinuation<[(String, [TimeSegment])], Never>) in
            Self.ioQueue.async { continuation.resume(returning: missing.map { ($0, Self.load(day: $0)) }) }
        }
        // Erased while the files were read. (9.2: another app that came to the
        // front in the meantime dropped them too, and the report stayed empty.)
        guard asked == erasures else { return }
        for (day, segments) in read where pastDays[day] == nil && day != ledgerDay { pastDays[day] = segments }
        // An export or slow read can finish after the hidden report released its days.
        if let delay = hiddenRetention, pastDaysRelease == nil { reportShows(false, keeping: delay) }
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
        hiddenRetention = visible ? nil : seconds
        pastDaysRelease?.cancel()
        pastDaysRelease = nil
        // 9.3.1: also when there is none yet: days still being read as the page
        // is left were never let go.
        guard !visible else { return }
        let release = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.pastDaysRelease = nil
                self?.pastDays = [:]
            }
        }
        pastDaysRelease = release
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: release)
    }

    private var hiddenRetention: TimeInterval?
    private var pastDaysRelease: DispatchWorkItem?

    /// Bumped by Erase (P1-13) and when another app comes to the front: a
    /// window title read before is dropped.
    private var generation = 0

    /// Deletes everything recorded. 7.35 (P1-13): on the I/O queue, after
    /// every save already queued (it is serial), so none can bring an erased
    /// day back; a deletion that fails says so instead of looking done.
    @discardableResult
    func eraseAll() -> String? {
        generation &+= 1
        isUnsaved = false
        ledger = TimeLedger()
        today = []
        pastDays = [:]
        let pending = opening
        opening = nil
        samples = []
        flushWhenReady = false
        erasures += 1
        var failure: String?
        let directory = Self.directory
        Self.ioQueue.sync { failure = Self.erase(directory) }
        if let pending { dayFile = pending.value?.destination }
        if failure == nil, !ledgerDay.isEmpty { dayFile = directory.appendingPathComponent(ledgerDay + ".json") }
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

    nonisolated private static func prune(_ folder: URL, keepingDays days: Int) {
        guard let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date()) else { return }
        prune(folder, before: dayKey(cutoff))
    }

    /// Removes the day records in `folder` older than the day `oldest`.
    nonisolated static func prune(_ folder: URL, before oldest: String) {
        let fd = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return }
        defer { close(fd) }
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return }
        for file in files where file.hasSuffix(".json") && isDayRecord(file) && String(file.prefix(10)) < oldest {
            if file.count != 15 {
                let extra = file.dropFirst(15).dropLast(5)
                guard let prefix = [".unreadable-", ".recovered-"].first(where: { extra.hasPrefix($0) }),
                      UUID(uuidString: String(extra.dropFirst(prefix.count))) != nil else { continue }
            }
            var info = stat()
            guard fstatat(fd, file, &info, AT_SYMLINK_NOFOLLOW) == 0, (info.st_mode & S_IFMT) == S_IFREG else { continue }
            if unlinkat(fd, file, 0) != 0 && errno != ENOENT {
                GestureLog.shared.logFromAnyThread("Time tracking: could not prune an expired record.", level: .error)
            }
        }
    }

    private func saveProjects() {
        if let data = try? JSONEncoder().encode(projects) { UserDefaults.standard.set(data, forKey: Key.projects) }
    }

    private func saveCategories() {
        UserDefaults.standard.set(categories.mapValues(\.rawValue), forKey: Key.categories)
    }
}
