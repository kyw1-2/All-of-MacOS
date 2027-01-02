import AppKit
import Combine

// 9.3 (U1): the one list of what takes a while. A tool starts a job, reports how
// far it is through the job's line from whatever thread the work is on, and says
// how it ended; the row, the toolbar's list and the menu bar panel's all read it.

/// What the work itself holds: whether it was asked to stop, and where it says
/// how far it is. Any thread; at most ten reports a second reach the row, and
/// always the last one.
public final class AOMJobLine: @unchecked Sendable {
    static let gap: TimeInterval = 0.1

    private let lock = NSLock()
    private var stopped = false
    private var latest: AOMJobProgress?
    private var isSending = false
    private var sentAt = -TimeInterval.infinity
    private var take: (@MainActor (AOMJobProgress) -> Void)?

    init() {}

    /// Stop was pressed, or the job was let go.
    public var isStopped: Bool {
        lock.lock(); defer { lock.unlock() }
        return stopped
    }

    func stop() {
        lock.lock(); stopped = true; lock.unlock()
    }

    func connect(_ take: @escaping @MainActor (AOMJobProgress) -> Void) {
        lock.lock(); self.take = take; lock.unlock()
    }

    /// Nothing more reaches the row.
    func hangUp() {
        lock.lock(); take = nil; latest = nil; lock.unlock()
    }

    public func report(_ progress: AOMJobProgress) {
        lock.lock()
        latest = progress
        guard !isSending, take != nil else { lock.unlock(); return }
        isSending = true
        let wait = max(0, sentAt + Self.gap - ProcessInfo.processInfo.systemUptime)
        lock.unlock()
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { MainActor.assumeIsolated { self.send() } }
    }

    @MainActor private func send() {
        lock.lock()
        isSending = false
        sentAt = ProcessInfo.processInfo.systemUptime
        let (progress, take) = (latest, take)
        latest = nil
        lock.unlock()
        if let progress { take?(progress) }
    }
}

/// One piece of work that takes a while. Each has its own state, so a report
/// draws its row and nothing else.
@MainActor
public final class AOMJob: ObservableObject, Identifiable {
    /// The tool it belongs to; the app gives each its symbol and colour.
    public enum Kind: String, CaseIterable, Sendable {
        case backup, server, compare, archive, convert, transfer, capture
    }

    public nonisolated let id = UUID()
    public let kind: Kind
    /// "Back Up Documents", "Copy 12 Items to Desktop".
    public let title: String
    @Published public internal(set) var state: AOMJobState
    public nonisolated let line = AOMJobLine()

    /// Beyond the line's flag: cancels the task the work is in.
    public var onStop: (() -> Void)?
    /// Force Stop: the tool goes on without it. What the work still says or
    /// does afterwards is its own.
    public var onLetGo: (() -> Void)?
    /// Does what failed again, as a job of its own.
    public var onRetry: (() -> Void)?
    /// Shows what came of it, with the button's title: "Show in Finder".
    public var onShow: (title: String, action: () -> Void)?
    /// Brings up its tool's window, from the list.
    public var onOpen: (() -> Void)?

    private weak var list: AOMJobs?
    /// Whether a window of its tool shows it.
    public var isWatched: Bool { watchers > 0 }
    private var pace = AOMJobPace()
    /// Told what was chosen, or nil when it was stopped instead.
    private var answered: ((String?) -> Void)?
    /// How many of its tool's rows are on screen: a success seen there needs
    /// no place in the list.
    fileprivate var activityID: UUID?
    fileprivate var watchers = 0
    fileprivate var wasWatched = false

    init(_ kind: Kind, _ title: String, state: AOMJobState, list: AOMJobs) {
        self.kind = kind
        self.title = title
        self.state = state
        self.list = list
        line.connect { [weak self] in self?.received($0) }
    }

    /// Others of its tool are before it, until `begin`.
    public func wait() {
        guard state.phase == .running else { return }
        change { $0.phase = .waiting }
    }

    /// Its turn has come.
    public func begin() {
        guard state.phase == .waiting else { return }
        change { $0.phase = .running }
    }

    /// From the main thread; `line.report` is for the others.
    public func report(_ progress: AOMJobProgress) { received(progress) }

    private func received(_ progress: AOMJobProgress) {
        guard !state.isEnded, let list else { return }
        if let fraction = progress.fraction { pace.note(fraction, at: list.now()) }
        var next = state
        next.progress = progress
        next.timeLeft = pace.words
        guard next != state else { return }
        state = next
        list.reported()
    }

    /// Asks in its row. The answer is the id of a choice; none comes when the
    /// job is stopped instead.
    public func ask(_ question: AOMJobQuestion, then answer: @escaping (String) -> Void) {
        put(question) { choice in choice.map(answer) }
    }

    /// The id of the choice, or nil when the job was stopped instead.
    public func answer(to question: AOMJobQuestion) async -> String? {
        await withCheckedContinuation { answer in put(question) { answer.resume(returning: $0) } }
    }

    private func put(_ question: AOMJobQuestion, _ answer: @escaping (String?) -> Void) {
        guard !state.isEnded, state.phase != .stopping else { return answer(nil) }
        withdraw()
        answered = answer
        change { $0.phase = .asking(question) }
    }

    public func answer(_ choice: String, for displayed: AOMJobQuestion? = nil) {
        guard let current = state.question, displayed == nil || displayed == current,
              current.choices.contains(where: { $0.id == choice }), let answered else { return }
        self.answered = nil
        change { $0.phase = .running }
        answered(choice)
    }

    /// Nobody will answer.
    private func withdraw() {
        let asked = answered
        answered = nil
        asked?(nil)
    }

    /// Said at once; the work stops when it next looks.
    public func stop() {
        guard !state.isEnded, state.phase != .stopping else { return }
        line.stop()
        change { [list] in
            $0.phase = .stopping
            $0.stoppedAt = list?.now()
        }
        withdraw()
        onStop?()
    }

    /// Ten seconds after a Stop nothing came of.
    public func forceStop() {
        guard state.phase == .stopping else { return }
        let letGo = onLetGo
        // 9.6.2: nobody has heard that it stopped, so it doesn't say so.
        end(AOMJobEnd(.stopped, letGo == nil ? "Stopped" : "No longer waited for; it may still finish"))
        letGo?()
    }

    /// It runs long enough for the list to have it, whoever looks.
    public var isLong: Bool { (list?.now() ?? 0) - state.startedAt >= AOMJobState.listedAfter }

    /// Nobody waits for it any more: it stops, and goes without a word.
    public func drop() {
        let stop = onStop
        guard end(AOMJobEnd(.stopped, "Stopped")) else { return }
        stop?()
        list?.remove(self)
    }

    /// `saidInWindow`: its tool shows what came of it in its own way, so where
    /// its window is open it needs no row.
    public func end(_ end: AOMJobEnd, saidInWindow: Bool) {
        let isSeen = saidInWindow && isWatched
        if self.end(end), isSeen { list?.remove(self) }
    }

    /// The first end counts: what a job that was let go says later is ignored.
    @discardableResult
    public func end(_ end: AOMJobEnd) -> Bool {
        guard !state.isEnded else { return false }
        line.stop()
        line.hangUp()
        onStop = nil
        onLetGo = nil
        change {
            $0.phase = .ended(end)
            $0.timeLeft = nil
        }
        withdraw()
        list?.onEnd?(self)
        return true
    }

    /// Tries what failed again; this row makes room for the new one, which is
    /// where this one was.
    public func retry() {
        guard let onRetry, state.end?.hasTrouble == true || state.end?.kind == .stopped else { return }
        // A row still on screen keeps its callbacks even after removal from
        // the list. A repeated press on that old row must not run it twice.
        self.onRetry = nil
        let list = list, previous = list?.isRetrying ?? false
        list?.remove(self)
        list?.isRetrying = !isWatched
        defer { list?.isRetrying = previous }
        onRetry()
    }

    /// Its tool's window shows it.
    public func watch() {
        watchers += 1
        wasWatched = true
    }

    /// Its tool's window closed: the work goes on, in the list. An end that was
    /// seen in the window goes with it.
    public func unwatch() {
        watchers = max(0, watchers - 1)
        guard watchers == 0 else { return }
        if state.isEnded, !state.isListed { list?.remove(self) } else { change { $0.isOnItsOwn = true } }
        if list?.all.contains(where: { $0 === self }) != true { forget() }
    }

    /// The items of `folder` that are or hold what was made, for Finder, which
    /// opens a window for each folder it is given files of. A hundred at most.
    public nonisolated static func items(of folder: URL, with made: [URL]) -> [URL] {
        let top = folder.standardizedFileURL.pathComponents
        var seen = Set<String>(), items: [URL] = []
        for url in made.prefix(1_000) where items.count < 100 {
            let parts = url.standardizedFileURL.pathComponents
            let item = parts.count > top.count && parts.starts(with: top) ? folder.appendingPathComponent(parts[top.count]) : url
            if seen.insert(item.path).inserted { items.append(item) }
        }
        return items
    }

    public fileprivate(set) var finderItems: [URL] = []

    /// What it made in `folder`, one click away and in one Finder window.
    public func showInFinder(_ made: [URL], in folder: URL) {
        finderItems = Self.items(of: folder, with: made)
        list?.finderJobs.add(self)
        onShow = finderItems.isEmpty ? nil : ("Show in Finder", { [weak self] in
            guard let self else { return }
            let items = self.finderItems
            Task {
                let existing = await Task.detached(priority: .userInitiated) {
                    items.filter { FolderRulesSafety.exists($0.path) }
                }.value
                guard self.finderItems == items else { return }
                if existing.count != items.count {
                    AOMAppHooks.showHUD("File Unavailable", "One or more files have been moved or deleted.")
                }
                FilesFileActions.reveal(existing)
            }
        })
    }

    /// Neither a window nor the list has it: what its buttons kept (a tool with
    /// its files, to open its window again) can go.
    fileprivate func forget() {
        guard watchers == 0 else { return }
        finderItems = []
        (onShow, onOpen, onRetry) = (nil, nil, nil)
    }

    public func dismiss() { list?.remove(self) }

    /// `body` changes the state; the list then looks at the time and draws once.
    private func change(_ body: (inout AOMJobState) -> Void) {
        var next = state
        body(&next)
        _ = list.map { next.look(at: $0.now()) }
        if next != state { state = next }
        list?.look()
    }
}

/// The jobs of this session.
@MainActor
public final class AOMJobs: ObservableObject {
    public static let shared = AOMJobs()

    /// What the list shows, the newest first.
    @Published public private(set) var listed: [AOMJob] = []
    @Published public private(set) var glance = AOMJobsGlance()
    /// Every job that hasn't left, in the order they began.
    public private(set) var all: [AOMJob] = []

    // A short job can still have a row in its tool after leaving the list.
    fileprivate let finderJobs = NSHashTable<AOMJob>.weakObjects()

    public func follow(_ moves: [FilesTransfer.Move]) {
        for job in finderJobs.allObjects where !job.finderItems.isEmpty {
            job.finderItems = job.finderItems.map { url in
                moves.reduce(url) { $1.destination(for: $0) ?? $0 }
            }
        }
    }

    /// A job ended, for the app to say so where nothing shows it.
    public var onEnd: ((AOMJob) -> Void)?

    /// What starts now is asked for in the list, with no window to show it.
    fileprivate var isRetrying = false

    let now: () -> TimeInterval
    private let wakes: Bool
    private var wake: (time: TimeInterval, timer: Timer)?
    private var activity: NSObjectProtocol?

    /// `wakes: false`: a test moves its own clock and calls `look`.
    init(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, wakes: Bool = true) {
        self.now = now
        self.wakes = wakes
    }

    /// `waits`: until `begin`. `isOnItsOwn`: no window of its own shows it.
    public func start(_ kind: AOMJob.Kind, _ title: String, _ progress: AOMJobProgress = AOMJobProgress(),
                      waits: Bool = false, isOnItsOwn: Bool = false) -> AOMJob {
        var state = AOMJobState(startedAt: now(), progress: progress, waits: waits)
        state.isOnItsOwn = isOnItsOwn || isRetrying
        let job = AOMJob(kind, title, state: state, list: self)
        all.append(job)
        look()
        return job
    }

    /// An existing tool already reported the result. Keep its action in the
    /// list without starting a second worker, wake timer or completion HUD.
    public func recordActivity(_ id: UUID, kind: AOMJob.Kind, title: String, end: AOMJobEnd,
                               undo: (() -> Void)? = nil) {
        guard !all.contains(where: { $0.activityID == id }) else { return }
        var state = AOMJobState(startedAt: now())
        state.phase = .ended(end)
        state.isListed = true
        let job = AOMJob(kind, title, state: state, list: self)
        job.line.stop()
        job.line.hangUp()
        job.activityID = id
        if let undo { job.onShow = ("Undo", undo) }
        all.append(job)
        let receipts = all.filter { $0.activityID != nil }
        if receipts.count > FilesActivityLog.limit, let oldest = receipts.first {
            all.removeAll { $0 === oldest }
            oldest.forget()
        }
        look()
    }

    func removeActivities(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let count = all.count
        all.removeAll { job in
            guard let id = job.activityID, ids.contains(id) else { return false }
            job.forget()
            return true
        }
        if count != all.count { look() }
    }

    /// Brings every job up to the time, and sees to the one timer: it is for the
    /// next second something changes by itself, and there is none otherwise.
    func look() {
        let now = now()
        var next: TimeInterval?
        for job in all {
            var state = job.state
            if let time = state.look(at: now) { next = min(next ?? time, time) }
            if state != job.state { job.state = state }
        }
        // A success somebody saw, or that was over before the list had it.
        var gone: [AOMJob] = []
        all.removeAll { job in
            guard let end = job.state.end, !end.hasTrouble,
                  !job.state.isListed || job.watchers > 0 else { return false }
            gone.append(job)
            return true
        }
        let shown = Array(all.filter(\.state.isListed).reversed())
        if !shown.elementsEqual(listed, by: { $0 === $1 }) { listed = shown }
        reported()
        schedule(next, now: now)
        stayAwake(all.contains { !$0.state.isEnded })
        // One no window had yet may be over before it is drawn there.
        for job in gone where job.wasWatched { job.forget() }
    }

    /// A job said how far it is.
    fileprivate func reported() {
        let next = AOMJobsGlance(reading: listed.lazy.map { $0.state })
        if next != glance { glance = next }
    }

    private func schedule(_ time: TimeInterval?, now: TimeInterval) {
        guard wakes else { return }
        if let time, let wake, wake.time == time { return }
        wake?.timer.invalidate()
        wake = nil
        guard let time else { return }
        let timer = Timer(timeInterval: max(0.01, time - now), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.wake = nil
                self?.look()
            }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        wake = (time, timer)
    }

    /// macOS slows down an app that has no window open. Not while a job runs;
    /// the Mac may still sleep.
    private func stayAwake(_ isNeeded: Bool) {
        guard wakes, isNeeded != (activity != nil) else { return }
        if let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        } else {
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Tasks are running")
        }
    }

    /// The list was open: what ended well is seen.
    public func seen() { clear { !$0.hasTrouble } }

    /// Clear: whatever ended.
    public func clearEnded() { clear { _ in true } }

    /// 9.5.9: what failed goes on its own; "Clear" took its Try Again too.
    public func dismissFailed() { clear(\.hasTrouble) }

    public var hasEnded: Bool { listed.contains(where: \.state.isEnded) }

    private func clear(_ goes: (AOMJobEnd) -> Bool) {
        var gone: [AOMJob] = []
        all.removeAll { job in
            guard job.state.isListed, job.state.end.map(goes) == true else { return false }
            gone.append(job)
            return true
        }
        guard !gone.isEmpty else { return }
        look()
        gone.forEach { $0.forget() }
    }

    fileprivate func remove(_ job: AOMJob) {
        all.removeAll { $0 === job }
        look()
        job.forget()
    }
}

/// The rows of a window with several jobs.
extension [AOMJob] {
    /// A new one, in the place of the one it tries again; what ended well makes room.
    @MainActor public mutating func add(_ job: AOMJob, inPlaceOf old: AOMJob? = nil) {
        removeAll { $0.state.end?.hasTrouble == false && $0 !== old }
        if let index = firstIndex(where: { $0 === old }) { self[index] = job } else { append(job) }
    }

    /// Without those that were taken off the list while the window was closed.
    @MainActor public mutating func tidy() {
        removeAll { job in job.state.isEnded && !AOMJobs.shared.all.contains { $0 === job } }
    }
}

/// Lets a few jobs work at a time; the others wait, in the order they came.
@MainActor
public final class AOMJobTurns {
    private let places: Int
    private var working = Set<UUID>()
    private var waiting: [(id: UUID, go: CheckedContinuation<Void, Never>)] = []

    public init(_ places: Int) { self.places = places }

    /// Returns at its turn, and throws when it is stopped before. `leave` gives
    /// the place to the next, however this one ends.
    public func come(_ job: AOMJob) async throws {
        try Task.checkCancellation()
        if working.count < places {
            working.insert(job.id)
        } else {
            job.wait()
            let id = job.id
            await withTaskCancellationHandler {
                await withCheckedContinuation { waiting.append((id, $0)) }
            } onCancel: {
                AOMMain.async { self.giveUp(id) }
            }
            // Cancellation can arrive after leave() reserved our place but
            // before this continuation resumed. Only a successful come()
            // transfers responsibility for releasing it to the caller.
            if Task.isCancelled {
                leave(job)
                throw CancellationError()
            }
            job.begin()
        }
    }

    private func giveUp(_ id: UUID) {
        guard let index = waiting.firstIndex(where: { $0.id == id }) else { return }
        waiting.remove(at: index).go.resume()
    }

    public func leave(_ job: AOMJob) {
        guard working.remove(job.id) != nil, !waiting.isEmpty else { return }
        let next = waiting.removeFirst()
        working.insert(next.id)
        next.go.resume()
    }
}

#if DEBUG || AOM_INTERNAL_PREVIEWS
extension AOMJobs {
    /// One of each state, for the pictures.
    public static func sample() -> AOMJobs {
        var time: TimeInterval = 1_000
        let list = AOMJobs(now: { time }, wakes: false)
        let done = list.start(.convert, "Convert 6 Files", isOnItsOwn: true)
        let failed = list.start(.server, "Upload 19 Files to photos.example.com", isOnItsOwn: true)
        let stopping = list.start(.compare, "Copy 240 Items to Archive", AOMJobProgress("Copying", done: 96, total: 240, unit: .items), isOnItsOwn: true)
        let asking = list.start(.transfer, "Move 3 Items to Desktop", isOnItsOwn: true)
        let reading = list.start(.backup, "Back Up Projects", isOnItsOwn: true)
        let copying = list.start(.backup, "Back Up Documents", isOnItsOwn: true)
        for second in 0...20 {
            time = 1_000 + Double(second)
            copying.report(AOMJobProgress("Copying", done: Int64(300 + second * 28), total: 1_240, part: Double(second) * 0.012,
                                          detail: "Photos/IMG_2041.heic"))
        }
        reading.report(AOMJobProgress("Reading", done: 1_204, unit: .items))
        asking.ask(AOMJobQuestion("“Report.pdf” is already in Desktop.", detail: "Replace moves the old one to the Trash.",
                                  choices: [.init("replace", "Replace"), .init("keepBoth", "Keep Both"), .init("skip", "Skip")])) { _ in }
        stopping.onLetGo = {}
        stopping.stop()
        done.onShow = ("Show in Finder", {})
        done.end(AOMJobEnd(.done, "6 files converted, 1.2 GB saved"))
        failed.onRetry = {}
        for job in [done, failed, stopping, asking, reading, copying] { job.onOpen = {} }
        failed.end(AOMJobEnd(.done, "17 of 19 files uploaded", failures: [
            AOMJobFailure("IMG_2041.heic", "The server has no room left"), AOMJobFailure("Clip 7.mov", "The connection was lost")]))
        time += 12
        list.look()
        return list
    }
}
#endif
