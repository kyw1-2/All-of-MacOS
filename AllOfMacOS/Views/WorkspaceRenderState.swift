import AOMCore
import Combine
import Foundation

/// Only the values the dashboard displays invalidate its large view tree.
/// Gesture detections and audio playback edges are much more frequent than
/// changes to the dashboard's activity or settings summary.
@MainActor
final class WorkspaceValueProjection<Value: Equatable>: ObservableObject {
    @Published private(set) var value: Value
    private var subscription: AnyCancellable?

    init<P: Publisher>(initial: Value, publisher: P,
                       project: @escaping (P.Output) -> Value) where P.Failure == Never {
        value = initial
        subscription = publisher.map(project).removeDuplicates().sink { [weak self] next in
            guard let self, self.value != next else { return }
            self.value = next
        }
    }
}

struct WorkspaceAudioSummary: Equatable {
    var enabled: Bool
    var eqEnabled: Bool
    var eqPreset: String
    var customApps: Int

    @MainActor
    static func read(_ audio: AppAudioMixerService) -> Self {
        Self(enabled: audio.soundEnabled, eqEnabled: audio.eqEnabled,
             eqPreset: audio.eqPreset, customApps: audio.apps.filter(audio.hasCustomSettings).count)
    }
}

extension WorkspaceValueProjection where Value == [GestureEvent] {
    /// 7.37 (F4): the runs are read again only when they change — not on
    /// every detection, which used to filter the whole 2,048-event log.
    convenience init(statistics: GestureStatistics) {
        self.init(initial: statistics.events.filter(\.fired), publisher: statistics.firedEventsChanged) { _ in
            statistics.events.filter(\.fired)
        }
    }
}

extension WorkspaceValueProjection where Value == WorkspaceAudioSummary {
    convenience init(audio: AppAudioMixerService) {
        // objectWillChange precedes storage; read after its main-queue turn.
        self.init(initial: .read(audio), publisher: audio.objectWillChange.receive(on: DispatchQueue.main)) { _ in
            .read(audio)
        }
    }
}

/// Invalidated by the two inputs to the lookup, not every window resize,
/// meter update or command disclosure. The view already observes both
/// publishers; no extra redraw, scan to compare arrays, or global cache.
@MainActor
final class WorkspaceRunCache {
    private weak var source: AppState?
    private weak var history: WorkspaceValueProjection<[GestureEvent]>?
    private var invalidation: AnyCancellable?
    private var plan: WorkspaceRunIndex.Plan?

    func index(state: AppState, activity: WorkspaceValueProjection<[GestureEvent]>) -> WorkspaceRunIndex {
        if source !== state || history !== activity {
            source = state
            history = activity
            plan = nil
            invalidation = state.$currentPreset.dropFirst().map { _ in () }
                .merge(with: activity.$value.dropFirst().map { _ in () })
                .sink { [weak self] _ in self?.plan = nil }
        }
        let triggers = state.currentPreset.triggers
        let index = WorkspaceRunIndex(triggers: triggers, events: activity.value, plan: plan)
        if plan == nil { plan = index.plan }
        return index
    }
}

/// Today and the optional tool sparklines share local calendar boundaries
/// and source-specific columns. A new copy need not re-bin 2,048 runs.
/// First copied (the Clipboard tile) and last copied (Today) are distinct.
@MainActor
final class WorkspaceWeekCache {
    enum Series { case actions, captures, copies, created }
    private struct Column {
        let dates: [Date]
        let counts: [Int]
    }
    private var window: (calendar: Calendar, axis: AOMCalendarAxis)?
    private var columns: [Series: Column] = [:]
    private var cached: [WorkspaceDay]?

    private func axis(now: Date, calendar: Calendar) -> AOMCalendarAxis? {
        if let window, window.calendar == calendar, let today = window.axis.starts.last,
           now >= today, now < window.axis.end { return window.axis }
        guard let day = calendar.dateInterval(of: .day, for: now) else { return nil }
        var start = day.start
        var starts = [start]
        for _ in 1..<7 {
            // The previous local day may not be 24 hours or start at 00:00.
            start = calendar.startOfDay(for: start.addingTimeInterval(-1))
            starts.append(start)
        }
        let axis = AOMCalendarAxis(starts: Array(starts.reversed()), end: day.end)
        window = (calendar, axis)
        columns.removeAll(keepingCapacity: true)
        cached = nil
        return axis
    }

    private func column(_ series: Series, dates: [Date], axis: AOMCalendarAxis) -> [Int] {
        if let old = columns[series], old.dates == dates { return old.counts }
        let counts = axis.counts(dates)
        columns[series] = Column(dates: dates, counts: counts)
        if series != .created { cached = nil }
        return counts
    }

    func counts(_ series: Series, dates: [Date], now: Date = Date(), calendar: Calendar = .current) -> [Int] {
        guard let axis = axis(now: now, calendar: calendar) else { return [] }
        return column(series, dates: dates, axis: axis)
    }

    func days(actions: [Date], captures: [Date], copies: [Date],
              now: Date = Date(), calendar: Calendar = .current) -> [WorkspaceDay] {
        guard let axis = axis(now: now, calendar: calendar) else { return [] }
        let a = column(.actions, dates: actions, axis: axis)
        let c = column(.captures, dates: captures, axis: axis)
        let p = column(.copies, dates: copies, axis: axis)
        if let cached { return cached }
        let rows = axis.starts.indices.map { WorkspaceDay(date: axis.starts[$0], actions: a[$0],
                                                          captures: c[$0], copies: p[$0]) }
        cached = rows
        return rows
    }
}

// MARK: - 7.53: the stores Workspace shows, read once per change

/// What Workspace shows from the clipboard history. Through 7.52 the page
/// observed the whole store and, on every redraw, counted the pinned items and
/// bucketed every item's dates for the sparkline and the Today card: with a
/// long history that was several passes over every item, and the store
/// publishes every second while history is paused. Now the items are read once
/// when they change, and only the last eight days of dates are kept (the
/// sparkline and the Today card show seven).
struct WorkspaceClipboardSummary: Equatable {
    static let window: TimeInterval = 8 * 86_400

    var count = 0
    var pinned = 0
    /// When the recent items were first copied, and last copied.
    var created: [Date] = []
    var copied: [Date] = []
    /// Hold only the masked label and the identity needed to recheck an
    /// explicit action, never the copied payload or its decrypted data.
    struct Item: Equatable {
        let intent: ClipboardLibraryIntent
        let title: String
        let sourceName: String?
        let lastCopiedAt: Date
        var id: UUID { intent.id }

        @MainActor init(_ entry: ClipboardEntry) {
            intent = ClipboardLibraryIntent(entry)
            title = String(ClipboardSecretDisplay.title(entry).prefix(48))
            sourceName = entry.sourceName
            lastCopiedAt = entry.lastCopiedAt
        }

        func candidate(in entries: [ClipboardEntry], limit: Int) -> ClipboardEntry? {
            entries.prefix(limit).first { $0.id == id && $0.lastCopiedAt == lastCopiedAt }
        }
    }

    var head: [Item] = []

    init() {}

    @MainActor init(_ entries: [ClipboardEntry], now: Date = Date(), headCount: Int = 5) {
        count = entries.count
        let since = now.addingTimeInterval(-Self.window)
        for entry in entries {
            if !entry.pinboardIDs.isEmpty { pinned += 1 }
            if entry.createdAt >= since { created.append(entry.createdAt) }
            if entry.lastCopiedAt >= since { copied.append(entry.lastCopiedAt) }
        }
        head = entries.prefix(headCount).compactMap { $0.hasExpired(at: now) ? nil : Item($0) }
    }
}

/// What Workspace shows from the capture history, read once per change.
struct WorkspaceCaptureSummary: Equatable {
    var count = 0
    /// When the recent captures were taken (the last eight days).
    var recent: [Date] = []
    /// Do not retain full screenshots, or let an old row edit a different
    /// object's pixels even if a restore reused the same UUID.
    struct Item: Equatable {
        let id: UUID
        let capturedAt: Date
        let displayName: String
        let kind: CaptureKind
        private weak var target: CaptureHistoryEntry?
        private let revision: Int

        init(_ entry: CaptureHistoryEntry) {
            id = entry.id
            capturedAt = entry.capturedAt
            displayName = entry.displayName
            kind = entry.kind
            target = entry
            revision = entry.imageRevision
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            // The title, kind and capture date are immutable on this object.
            lhs.id == rhs.id && lhs.target === rhs.target && lhs.revision == rhs.revision
        }

        func resolve(in entries: [CaptureHistoryEntry], limit: Int) -> CaptureHistoryEntry? {
            guard let target, target.imageRevision == revision else { return nil }
            return entries.prefix(limit).first { $0 === target }
        }
    }

    var head: [Item] = []

    init() {}

    init(_ entries: [CaptureHistoryEntry], now: Date = Date(), headCount: Int = 5) {
        count = entries.count
        let since = now.addingTimeInterval(-WorkspaceClipboardSummary.window)
        recent = entries.compactMap { $0.capturedAt >= since ? $0.capturedAt : nil }
        head = entries.prefix(headCount).map(Item.init)
    }
}

/// A newer explicit copy wins even when the older image takes longer to
/// prepare. A page visit is also a boundary, including a quick leave/back.
@MainActor
final class WorkspaceCopyGate {
    private var revision: UInt64 = 0

    func begin(on page: AOMPageActivity) -> (@MainActor () -> Bool)? {
        guard page.isActive else { return nil }
        invalidate()
        let current = revision
        let visit = page.generation
        return { [weak self, weak page] in
            self?.revision == current && page?.isActive == true && page?.generation == visit
        }
    }

    func invalidate() { revision &+= 1 }
}

/// Publish only history availability. Neither the sidebar nor the status
/// strip subscribes to clipboard entries, thumbnails, or every countdown tick.
struct WorkspaceHistoryState: Equatable {
    var enabled = true
    var paused = false
    var loading = false
    var storage: ClipboardStore.StorageStatus = .ok

    private func saving(engineOn: Bool, resumesSoon: Bool = false) -> ClipboardLibrarySaving {
        ClipboardLibrarySaving(engineOn: engineOn, enabled: enabled, paused: paused, resumesSoon: resumesSoon,
                               loading: loading, storage: storage)
    }

    func status(engineOn: Bool, resumesSoon: Bool = false) -> ClipboardSavingStatus {
        saving(engineOn: engineOn, resumesSoon: resumesSoon).status
    }

    /// Sidebar, Workspace, menu and Clipboard use the same permission rules.
    func allowsCollection(_ collect: Bool, engineOn: Bool) -> Bool {
        let policy = saving(engineOn: engineOn)
        return collect ? policy.canResume : policy.canPause
    }

    @MainActor
    static func current(_ store: ClipboardStore) -> Self {
        Self(enabled: store.settings.enabled, paused: store.paused, loading: store.isLoading, storage: store.storageStatus)
    }

    /// A menu or a row can outlive both the settings and the master switch.
    @MainActor
    static func setCollection(_ collect: Bool, in store: ClipboardStore, engineOn: Bool) {
        guard current(store).allowsCollection(collect, engineOn: engineOn) else { return }
        collect ? store.resume() : store.pause()
    }

    @MainActor
    static func changes(_ clipboard: ClipboardStore) -> AnyPublisher<Self, Never> {
        clipboard.$settings.map(\.enabled).removeDuplicates()
            .combineLatest(clipboard.$paused, clipboard.$isLoading, clipboard.$storageStatus)
            .map { Self(enabled: $0.0, paused: $0.1, loading: $0.2, storage: $0.3) }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }
}

struct WorkspaceStoreStatus: Equatable {
    var history = WorkspaceHistoryState()
    var clipboardPauseMinutes = 0
    var recording = false
    var recordingPaused = false

    static func minutes(_ seconds: Int) -> Int { Int((Double(seconds) / 60).rounded(.up)) }
}

extension WorkspaceValueProjection where Value == WorkspaceClipboardSummary {
    /// `$entries` sends the new items before they are stored: summarise those.
    convenience init(clipboard: ClipboardStore) {
        // The notification follows didSet, so the shared masking policy
        // sees the new value. A theme or density change needs no new scan.
        let masks = NotificationCenter.default.publisher(for: ClipboardPreferences.changed)
            .map { _ in ClipboardPreferences.shared.concealSecrets }
            .prepend(ClipboardPreferences.shared.concealSecrets)
            .removeDuplicates().dropFirst().map { _ in clipboard.visibleEntries() }
        // 8.9 (R-242): items in a locked pinboard stay off the overview.
        let locks = clipboard.$boards.dropFirst().map { boards in
            ClipboardStore.withoutLocked(clipboard.entries,
                                         locked: Set(boards.filter { $0.isLocked == true }.map(\.id)))
        }
        let changes = clipboard.$entries.dropFirst()
            .map { ClipboardStore.withoutLocked($0, locked: clipboard.lockedBoardIDs) }
            .merge(with: masks, locks)
        self.init(initial: WorkspaceClipboardSummary(clipboard.visibleEntries()), publisher: changes) {
            WorkspaceClipboardSummary($0)
        }
    }
}

extension WorkspaceValueProjection where Value == WorkspaceCaptureSummary {
    convenience init(captures: CaptureHistory) {
        // Quick Access edits an existing entry in place. The history signals
        // the edit, but it does not publish a new array of entries.
        self.init(initial: WorkspaceCaptureSummary(captures.entries),
                  publisher: captures.objectWillChange.receive(on: DispatchQueue.main)) { _ in
            WorkspaceCaptureSummary(captures.entries)
        }
    }
}

extension WorkspaceValueProjection where Value == WorkspaceStoreStatus {
    convenience init(clipboard: ClipboardStore, recorder: ScreenRecordingService) {
        // @Published values arrive before storage. Build the initial and
        // updated states from those values rather than queueing broad reads.
        let minutes = clipboard.$pauseRemainingSeconds.map(WorkspaceStoreStatus.minutes).removeDuplicates()
        let changes = WorkspaceHistoryState.changes(clipboard)
            .combineLatest(minutes, recorder.$isRecording, recorder.$isPaused)
        self.init(initial: WorkspaceStoreStatus(), publisher: changes) {
            WorkspaceStoreStatus(history: $0.0, clipboardPauseMinutes: $0.1, recording: $0.2, recordingPaused: $0.3)
        }
    }
}
