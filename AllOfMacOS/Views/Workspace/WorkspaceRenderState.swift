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

extension WorkspaceValueProjection {
    /// One value made from the automations and window layouts in use, for a
    /// view that shows no more of AOM's state (9.2, re-review 15-27).
    convenience init(_ appState: AppState, _ read: @escaping (Preset, _ displays: [String]) -> Value) {
        self.init(initial: read(appState.currentPreset, appState.displayIDs),
                  publisher: appState.$currentPreset.combineLatest(appState.$displayIDs),
                  project: { read($0.0, $0.1) })
    }
}

// MARK: - 7.53: the stores Workspace shows, read once per change

/// What Today shows from the clipboard history: its first items. The page
/// never observes the store, which publishes every second while history is
/// paused (7.53); 9.0 stopped reading the rest of the history for charts the
/// page no longer has.
struct WorkspaceClipboardSummary: Equatable {
    /// Hold only the label and the identity needed to recheck an
    /// explicit action, never the copied payload or its decrypted data.
    struct Item: Equatable {
        let intent: ClipboardLibraryIntent
        let title: String
        /// What stands in for the title while contents are hidden (9.16.0).
        let words: String
        let sourceName: String?
        let lastCopiedAt: Date
        var id: UUID { intent.id }

        @MainActor init(_ entry: ClipboardEntry) {
            intent = ClipboardLibraryIntent(entry)
            title = Self.label(entry.title)
            words = ClipboardVeil.words(entry)
            sourceName = entry.sourceName
            lastCopiedAt = entry.lastCopiedAt
        }

        /// Longer than any row, so the row itself ends it with "…"; cut at 48
        /// letters it looked whole. A bare address goes without "https://".
        static func label(_ title: String) -> String {
            guard title.hasPrefix("http"), !title.contains(where: \.isWhitespace), let site = AOMClipWords.site(title) else {
                return String(title.prefix(160))
            }
            return String((AOMClipWords.way(title).map { "\(site)/\($0)" } ?? site).prefix(160))
        }

        func candidate(in entries: [ClipboardEntry], limit: Int) -> ClipboardEntry? {
            entries.prefix(limit).first { $0.id == id && $0.lastCopiedAt == lastCopiedAt }
        }
    }

    var head: [Item] = []

    init() {}

    @MainActor init(_ entries: [ClipboardEntry], now: Date = Date(), headCount: Int = 5) {
        head = entries.prefix(headCount).compactMap { $0.hasExpired(at: now) ? nil : Item($0) }
    }
}

/// What Today shows from the capture history, read once per change.
struct WorkspaceCaptureSummary: Equatable {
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

    init(_ entries: [CaptureHistoryEntry], headCount: Int = 5) {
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

extension ClipboardStore {
    /// What an overview may show, after each change to the items and to which
    /// pinboards are locked. `$entries` sends the new items
    /// before they are stored: read those.
    var overviewChanges: AnyPublisher<[ClipboardEntry], Never> {
        // 8.9 (R-242): items in a locked pinboard stay off the overview.
        let locks = $boards.dropFirst().map { [unowned self] boards in
            ClipboardStore.withoutLocked(entries, locked: Set(boards.filter { $0.isLocked == true }.map(\.id)))
        }
        return $entries.dropFirst()
            .map { [unowned self] in ClipboardStore.withoutLocked($0, locked: lockedBoardIDs) }
            .merge(with: locks)
            .eraseToAnyPublisher()
    }
}

extension WorkspaceValueProjection where Value == WorkspaceClipboardSummary {
    convenience init(clipboard: ClipboardStore) {
        self.init(initial: WorkspaceClipboardSummary(clipboard.visibleEntries()), publisher: clipboard.overviewChanges) {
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
