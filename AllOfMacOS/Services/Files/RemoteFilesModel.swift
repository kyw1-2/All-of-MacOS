import AOMCore
import AppKit
import Combine

/// 7.25: Files › Tools › Remote & Sync — saved connections, a browser for
/// the remote side, uploads/downloads, and a previewed sync with a local
/// folder (ForkLift). Failed transfers are tried 3 times (1 s, 2 s, 4 s).
@MainActor
final class RemoteFilesModel: ObservableObject {
    static let shared = RemoteFilesModel()
    static let connectionsKey = "AOMRemoteConnections"

    @Published private(set) var connections: [RemoteConnection] = [] {
        // 7.40.1: rows listed with settings that were edited or removed since go.
        didSet { if listedLocation != nil, listedLocation != location { items = []; listedLocation = nil }; dropStalePlan() }
    }
    @Published var selected: RemoteConnection.ID? {
        didSet { if selected != oldValue { items = []; listedLocation = nil }; dropStalePlan() }
    }
    @Published var path = "/" {
        didSet { if path != oldValue { items = []; listedLocation = nil }; dropStalePlan() }
    }
    @Published private(set) var items: [RemoteItem] = [] { didSet { listedItems = Set(items) } }
    /// `items`, to find one in. 9.2 (re-review 11-25): each row on screen went
    /// through the whole list for its menu, with each step of a transfer.
    private var listedItems: Set<RemoteItem> = []
    /// 7.40.1: the server (its settings) and folder `items` were listed from.
    /// The list is emptied the moment either changes, so a row on screen
    /// never belongs to another server or folder.
    @Published private(set) var listedLocation: Location?
    @Published private(set) var busy: String?
    @Published var error: String?
    // Sync
    @Published var localFolder: URL? { didSet { dropStalePlan() } }
    @Published var direction: FileSyncPlanner.Direction = .twoWay { didSet { dropStalePlan() } }
    @Published var policy: FileSyncPlanner.ConflictPolicy = .newer { didSet { dropStalePlan() } }
    @Published private(set) var plan: FileSyncPlanner.Plan?
    /// 7.35 (P0-02): what the shown plan was made for; it runs only there.
    @Published private(set) var planContext: SyncContext?
    private var planRoot: RemoteSyncLocalRoot?
    private var syncRevision: UInt64 = 0
    private var syncInFlight = false

    /// The connection (its settings, not just its id), both folders, the
    /// direction and the conflict policy a preview was made with.
    struct SyncContext: Equatable {
        var connection: RemoteConnection
        var remoteFolder: String
        var localFolder: URL
        var direction: FileSyncPlanner.Direction
        var policy: FileSyncPlanner.ConflictPolicy
        /// The two-way baseline's key. 7.60 (line audit W17): it names the
        /// server too, so a connection edited to point at another server,
        /// account or bucket starts without a baseline (its first sync copies
        /// what one side lacks and deletes nothing) instead of reading files
        /// the new server never had as deletions to repeat locally.
        func baselineKey(for root: RemoteSyncLocalRoot) -> String {
            let c = connection
            // Use length-delimited fields; servers and file names can contain separators.
            let fields = [c.id.uuidString, c.kind.rawValue, c.address, c.user, c.bucket, c.region,
                          String(c.port), c.rootPath, localFolder.path, remoteFolder, root.baselineIdentity]
            let identity = fields.map { "\($0.utf8.count):\($0)" }.joined()
            return "sync-v2:" + Data(identity.utf8).sha256Hex
        }

        func baseline(for root: RemoteSyncLocalRoot) -> RemoteSyncBaselines.Baseline {
            let store = RemoteSyncBaselines.shared
            store.takeOver(from: .standard)
            return store.load(baselineKey(for: root), connection: connection.id)
        }
    }

    /// 7.40.1: a server, with the settings it had, and a folder on it.
    struct Location: Equatable {
        var connection: RemoteConnection
        var folder: String
    }

    var location: Location? { connection.map { Location(connection: $0, folder: path) } }

    /// Pure (7.40.1): an action on a listed row runs only where the row was
    /// listed — the place pinned when it was asked for is still the place on
    /// screen, and the row is still in that listing.
    nonisolated static func acts(on item: RemoteItem, pinned: Location, current: Location?, listed: Location?,
                                 items: [RemoteItem]) -> Bool {
        pinned == current && pinned == listed && items.contains(item)
    }

    /// The row and the place it was listed in, kept from the moment a
    /// destructive action is asked for until it runs.
    struct PinnedItem: Identifiable, Equatable {
        var item: RemoteItem
        var location: Location
        var id: String { location.connection.id.uuidString + "|" + item.path }
    }

    /// The row pinned to where it is listed now; nil when the list on screen
    /// is not the current folder's yet.
    func pin(_ item: RemoteItem) -> PinnedItem? {
        guard let location, location == listedLocation, listedItems.contains(item) else { return nil }
        return PinnedItem(item: item, location: location)
    }

    static let movedMessage = "The server or folder changed, so nothing was done. Check the list and try again."

    var currentContext: SyncContext? {
        guard let connection, let localFolder else { return nil }
        return SyncContext(connection: connection, remoteFolder: path, localFolder: localFolder, direction: direction, policy: policy)
    }

    /// A plan whose folders or options changed is gone, not re-aimed.
    private func dropStalePlan() {
        syncRevision &+= 1
        guard plan != nil, planContext != currentContext else { return }
        plan = nil
        planContext = nil
        planRoot = nil
        previewSkipped = []
        lastSyncSkipped = []
    }
    @Published private(set) var failures: [String] = []
    @Published private(set) var previewSkipped: [String] = []
    @Published private(set) var lastSyncSkipped: [String] = []
    @Published private(set) var localRecoveryFolders: [URL] = []
    @Published private(set) var progress: (done: Int, total: Int) = (0, 0)

    /// Both sides as they were read for the shown plan.
    private var reviewed: ComparableEntries?
    private var localVersions: [String: RemoteSyncLocalRoot.FileVersion] = [:]

    private init() {
        connections = UserDefaults.standard.decoded([RemoteConnection].self, forKey: Self.connectionsKey) ?? []
    }

    var connection: RemoteConnection? { connections.first { $0.id == selected } }

    /// Nothing is published or opened until both stores accepted this edit.
    func commit(original: RemoteConnection?, draft: RemoteConnection?, secret: String = "") throws -> Bool {
        let defaults = UserDefaults.standard
        let store = RemoteProfileStore(
            read: { defaults.data(forKey: Self.connectionsKey) },
            write: { defaults.set($0, forKey: Self.connectionsKey) },
            upload: { defaults.string(forKey: ShareUpload.captureDestinationKey) ?? "" },
            selectUpload: { defaults.set($0, forKey: ShareUpload.captureDestinationKey) },
            setSecret: { connection, value in
                RemoteKeychain.setSecret(value, for: connection.id, label: "\(connection.name) (\(connection.kind.title))")
            })
        let receipt = try store.commit(connections, original: original, draft: draft, secret: secret)
        connections = receipt.profiles
        if draft == nil, let original { Task.detached(priority: .utility) { RemoteSyncBaselines.shared.forget(connection: original.id) } }
        if let saved = receipt.saved { open(saved.id) }
        else if selected == original?.id { open(nil) }
        return receipt.uploadDisabled
    }

    func open(_ id: RemoteConnection.ID?) {
        selected = id
        plan = nil
        planContext = nil
        planRoot = nil
        previewSkipped = []
        lastSyncSkipped = []
        // 7.40.1: the old server's rows go at once (they stayed until the new
        // listing arrived, and a Delete… on one ran against the new server).
        items = []
        listedLocation = nil
        error = nil
        path = connection?.rootPath.isEmpty == false ? connection!.rootPath : "/"
        refresh()
    }

    private func work(_ label: String, isSync: Bool = false, _ body: @escaping () async throws -> Void) {
        guard !syncInFlight else { return }
        syncInFlight = isSync
        busy = label
        error = nil
        Task {
            do { try await body() } catch {
                self.error = ConnectFailureReason.describe(error, host: self.connection.flatMap { URL(string: $0.address)?.host })
            }
            self.busy = nil
            if isSync {
                self.syncInFlight = false
                // A navigation request during Sync invalidated the old plan
                // but its refresh was deferred until no transfer was running.
                if self.location != self.listedLocation || self.error == nil { self.refresh(preservingError: true) }
            }
        }
    }

    func compressAndShare(_ files: [URL]) {
        guard let location, busy == nil, !files.isEmpty else { return }
        work("Compressing and uploading…") {
            _ = await ShareUpload.compressFiles(files, to: location.connection, folder: location.folder)
            guard self.location == location else { return }
            self.refresh()
        }
    }

    func refresh(preservingError: Bool = false) {
        let previousError = preservingError ? error : nil
        guard let location else { items = []; listedLocation = nil; return }
        work("Listing…") {
            let found = try await RemoteClients.make(location.connection).list(location.folder)
            let listed = try await Self.aside { Self.sorted(found) }
            // 7.35 (P0-02): a listing that comes back after the folder or the
            // connection changed belongs to neither; it is dropped. 7.40.1:
            // that includes a connection whose settings were edited meanwhile.
            guard self.location == location else { return }
            self.items = listed
            self.listedLocation = location
            if let previousError { self.error = previousError }
        }
    }

    /// Folders first, then by name as in Finder (IMG_2 before IMG_10).
    nonisolated static func sorted(_ items: [RemoteItem]) -> [RemoteItem] {
        items.sorted { $0.isFolder != $1.isFolder ? $0.isFolder : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func enter(_ item: RemoteItem) {
        // 7.40.1: only a folder listed here (a row left from another server
        // would open the same path there).
        guard item.isFolder, pin(item) != nil else { return }
        path = item.path
        refresh()
    }

    func up() {
        path = RemotePath.parent(path)
        refresh()
    }

    func upload() {
        // 7.40.1: the server and folder are the ones on screen when Upload…
        // was clicked, not whichever is selected when the panel closes.
        guard let location else { return }
        let panel = AOMFilePicker.open(multiple: true)
        guard AOMOverlayActivation.runModal(panel) == .OK else { return }
        guard self.location == location else { error = Self.movedMessage; return }
        let urls = panel.urls.filter { !$0.hasDirectoryPath }
        work("Uploading \(urls.count)…") {
            let client = try RemoteClients.make(location.connection)
            for url in urls {
                try await Self.retrying { try await client.upload(url, to: RemotePath.join(location.folder, url.lastPathComponent)) }
            }
            if self.location == location { self.refresh() }
        }
    }

    /// 7.40.1: from the server the row was listed on (it used whichever
    /// server was selected when the save panel closed).
    func download(_ item: RemoteItem) {
        guard let pinned = pin(item) else { error = Self.movedMessage; return }
        let panel = AOMFilePicker.save(name: item.name)
        guard AOMOverlayActivation.runModal(panel) == .OK, let url = panel.url else { return }
        work("Downloading…") {
            let client = try RemoteClients.make(pinned.location.connection)
            try await Self.retrying { try await client.download(pinned.item.path, to: url) }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    /// 7.40.1: the confirmed row on the server and folder it was confirmed
    /// for, and only while they are still the ones on screen; otherwise
    /// nothing is deleted. It used the server selected when Delete was
    /// pressed, and the previous server's rows stayed listed for a moment
    /// after switching.
    @discardableResult
    func delete(_ pinned: PinnedItem) -> Bool {
        guard Self.acts(on: pinned.item, pinned: pinned.location, current: location, listed: listedLocation, items: items) else {
            error = Self.movedMessage
            return false
        }
        work("Deleting…") {
            try await RemoteClients.make(pinned.location.connection).delete(pinned.item.path)
            if self.location == pinned.location { self.refresh() }
        }
        return true
    }

    func newFolder(_ name: String, at location: Location) {
        guard self.location == location else { error = Self.movedMessage; return }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        guard !name.contains("/") else { error = "A folder name can't contain “/”."; return }
        let target = RemotePath.join(location.folder, name)
        work("Creating…") {
            try await RemoteClients.make(location.connection).makeFolder(target)
            if self.location == location { self.refresh() }
        }
    }

    // MARK: Sync

    /// 9.2: the files of a sync are looked at, moved and compared off the main
    /// thread. With thousands of them, or on a slow disk, AOM stuttered.
    private nonisolated static func aside<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async throws -> Value {
        try await Task.detached(priority: .userInitiated, operation: work).value
    }

    func preview() {
        guard let context = currentContext, busy == nil else { return }
        plan = nil
        planContext = nil
        planRoot = nil
        previewSkipped = []
        lastSyncSkipped = []
        let revision = syncRevision
        work("Comparing…") {
            let root = try RemoteSyncLocalRoot(context.localFolder)
            let local = try await Self.aside { try Self.scanLocal(root) }
            let listing = try await RemoteClients.make(context.connection).listRecursively(context.remoteFolder)
            let compared = try await Self.aside {
                Comparison(Self.comparable(local, listing), baseline: context.baseline(for: root), context: context, root: root)
            }
            // 7.35 (P0-02): an answer for folders or options left since is dropped.
            guard self.syncRevision == revision, self.currentContext == context else { return }
            try root.checkSelection()
            self.reviewed = compared.entries
            self.localVersions = local.versions
            self.failures = []
            self.previewSkipped = compared.skipped
            self.plan = compared.plan
            self.planContext = context
            self.planRoot = root
        }
    }

    func runSync() {
        guard busy == nil, let plan, let context = planContext, let root = planRoot, let reviewed else { return }
        // 7.35 (P0-02): a plan runs only on the connection, folders and
        // options it was previewed with.
        guard context == currentContext else {
            self.plan = nil
            planContext = nil
            planRoot = nil
            error = "The folders or options changed after the preview. Compare again before syncing."
            return
        }
        let reviewedVersions = localVersions
        let reviewedSkipped = previewSkipped
        lastSyncSkipped = []
        let revision = syncRevision
        // Never rerun a preview whose operations partially ran or whose root changed.
        self.plan = nil
        planContext = nil
        planRoot = nil
        progress = (0, plan.operations.count)
        work("Syncing…", isSync: true) {
            try root.checkSelection()
            let client = try RemoteClients.make(context.connection)
            var failures: [String] = []
            var done = Set<String>()
            var landed: [String: FileSyncPlanner.Entry] = [:]
            var pathRejections: [String: Int] = [:]
            // What is the same file on both sides now. 9.2: also when a sync
            // ends early, for what it had done until then.
            func remember(_ after: [String: FileSyncPlanner.Entry]) async throws -> RemoteSyncBaselines.Baseline {
                try await Self.aside { [done, landed] in
                    let next = FileSyncPlanner.nextBaseline(old: context.baseline(for: root), plan: plan,
                                                            local: reviewed.local, remote: reviewed.remote,
                                                            complete: reviewed.localComplete && reviewed.remoteComplete,
                                                            done: done, landed: landed, after: after)
                    RemoteSyncBaselines.shared.save(next, context.baselineKey(for: root), connection: context.connection.id)
                    return next
                }
            }
            for (index, operation) in plan.operations.enumerated() {
                do {
                    guard self.syncRevision == revision, self.currentContext == context else { throw RemoteSyncLocalRoot.Failure.contextChanged }
                    guard let remote = RemotePath.validatedJoin(context.remoteFolder, relative: operation.path) else {
                        throw RemoteSyncLocalRoot.Failure.unsafePath
                    }
                    try await Self.retrying {
                        guard self.syncRevision == revision, self.currentContext == context else { throw RemoteSyncLocalRoot.Failure.contextChanged }
                        let path = operation.path
                        let expected = reviewed.local[path]
                        let version = reviewedVersions[path]
                        switch operation {
                        case .upload:
                            let snapshot = try await Task.detached {
                                try root.snapshotForUpload(path, expected: version)
                            }.value
                            defer { withExtendedLifetime(snapshot) {} }
                            guard self.syncRevision == revision, self.currentContext == context else { throw RemoteSyncLocalRoot.Failure.contextChanged }
                            try root.checkSelection()
                            try await client.upload(snapshot.file, to: remote)
                        case .download:
                            let stage = try await Self.aside {
                                try root.checkDownloadDestination(path, expected: expected, reviewedVersion: version)
                                return try root.makeDownloadStage()
                            }
                            defer { try? FileManager.default.removeItem(at: stage) }
                            let temporary = stage.appendingPathComponent("download")
                            try await client.download(remote, to: temporary)
                            guard self.syncRevision == revision, self.currentContext == context else { throw RemoteSyncLocalRoot.Failure.contextChanged }
                            landed[path] = try await Self.aside {
                                try root.commitDownload(temporary, relativePath: path, expected: expected, reviewedVersion: version)
                            }
                        case .deleteRemote:
                            try await Self.aside { _ = try root.matchingFile(path, expected: nil) }
                            guard self.syncRevision == revision, self.currentContext == context else { throw RemoteSyncLocalRoot.Failure.contextChanged }
                            try await client.delete(remote)
                        case .deleteLocal:
                            try await Self.aside { try root.trashReviewedFile(path, expected: version) }
                        }
                    }
                    done.insert(operation.path)
                } catch let reason as RemoteSyncLocalRoot.Failure {
                    switch reason {
                    case .rootChanged, .contextChanged:
                        _ = try? await remember([:])
                        throw reason
                    case let .recovery(folder) where !self.localRecoveryFolders.contains(folder):
                        self.localRecoveryFolders.append(folder)
                    default: break
                    }
                    pathRejections[reason.localizedDescription, default: 0] += 1
                } catch is CancellationError {
                    _ = try? await remember([:])
                    throw CancellationError()
                } catch {
                    failures.append("\(operation.path): \(ConnectFailureReason.describe(error))")
                }
                self.progress = (index + 1, plan.operations.count)
            }
            self.failures = failures
            self.lastSyncSkipped = reviewedSkipped + pathRejections.sorted(by: { $0.key < $1.key }).map {
                "\($0.value) · \($0.key)"
            }
            let listing: RemoteListing
            do { listing = try await client.listRecursively(context.remoteFolder) } catch {
                _ = try? await remember([:])
                throw error
            }
            let baseline = try await remember(listing.items.mapValues { .init(size: $0.size, modified: $0.modified) })
            guard self.syncRevision == revision, self.currentContext == context else { return }
            try root.checkSelection()
            let local = try await Self.aside { try Self.scanLocal(root) }
            let compared = try await Self.aside {
                Comparison(Self.comparable(local, listing), baseline: baseline, context: context, root: root)
            }
            guard self.syncRevision == revision, self.currentContext == context else { return }
            try root.checkSelection()
            self.reviewed = compared.entries
            self.localVersions = local.versions
            self.previewSkipped = compared.skipped
            self.plan = compared.plan
            self.planContext = context
            self.planRoot = root
        }
    }

    private struct LocalScan: Sendable {
        let entries: [String: FileSyncPlanner.Entry]
        let versions: [String: RemoteSyncLocalRoot.FileVersion]
        let complete: Bool
        let invalid: Int
        let symlinks: Int
        let notVerified: Int
        let unreadable: Int
    }

    private struct ComparableEntries: Sendable {
        let local: [String: FileSyncPlanner.Entry]
        let remote: [String: FileSyncPlanner.Entry]
        let localComplete: Bool
        let remoteComplete: Bool
        let unsafeCount: Int
        let reasons: [String]
    }

    /// Both sides, what syncing them would do and what is left out and why.
    private struct Comparison: Sendable {
        let entries: ComparableEntries
        let plan: FileSyncPlanner.Plan
        let skipped: [String]

        init(_ entries: ComparableEntries, baseline: [String: FileSyncPlanner.Baseline], context: SyncContext, root: RemoteSyncLocalRoot) {
            self.entries = entries
            plan = FileSyncPlanner.plan(local: entries.local, remote: entries.remote, baseline: baseline,
                                        direction: context.direction, policy: context.policy,
                                        localComplete: entries.localComplete, remoteComplete: entries.remoteComplete,
                                        skippedUnsafeCount: entries.unsafeCount, caseSensitiveLocalNames: root.caseSensitiveNames)
            skipped = RemoteFilesModel.skipReasons(entries, plan: plan)
        }
    }

    /// Hidden files stay out of both sides. Paths of unsupported shape or
    /// ambiguous spelling are not silently converted into inferred deletions.
    private nonisolated static func scanLocal(_ root: RemoteSyncLocalRoot) throws -> LocalScan {
        let scan = BackupEngine.scanReport(root.folder, rejectingSymlinks: true)
        let visible = scan.entries.filter { RemoteSyncLocalRoot.includesInPreview($0.key) }
        let candidates = visible.filter { RemotePath.syncRelativePath($0.key) != nil }
            .mapValues { FileSyncPlanner.Entry(size: $0.size, modified: $0.modified) }
        let versions = try root.previewVersions(candidates)
        let entries = candidates.filter { versions[$0.key] != nil }
        let invalid = visible.count - candidates.count
        let unverified = candidates.count - versions.count
        return LocalScan(entries: entries, versions: versions,
                         complete: scan.complete && invalid == 0 && unverified == 0 && scan.skippedSymlinks == 0,
                         invalid: invalid, symlinks: scan.skippedSymlinks, notVerified: unverified, unreadable: scan.unreadable.count)
    }

    private nonisolated static func comparable(_ local: LocalScan, _ remote: RemoteListing) -> ComparableEntries {
        let visible = remote.items.filter { RemoteSyncLocalRoot.includesInPreview($0.key) }
        let hidden = remote.items.count - visible.count
        var reasons: [String] = []
        if remote.skippedUnsafeCount > 0 {
            reasons.append("\(remote.skippedUnsafeCount) · unsafe or ambiguous server entries. Check server folder names and preview again.")
        }
        if local.invalid > 0 { reasons.append("\(local.invalid) · unsupported local paths. Check the local names and preview again.") }
        if local.symlinks > 0 { reasons.append("\(local.symlinks) · local symbolic links. Move the links outside the sync folder or choose a different folder.") }
        if local.notVerified > 0 { reasons.append("\(local.notVerified) · local files changed or could not be verified. Check access and preview again.") }
        if local.unreadable > 0 { reasons.append("\(local.unreadable) · unreadable local locations. Check folder access and preview again.") }
        if hidden > 0 { reasons.append("\(hidden) · hidden server entries outside the sync scope") }
        return ComparableEntries(
            local: local.entries,
            remote: visible.mapValues { .init(size: $0.size, modified: $0.modified) },
            localComplete: local.complete, remoteComplete: remote.complete,
            unsafeCount: local.invalid + local.symlinks + local.notVerified + remote.skippedUnsafeCount, reasons: reasons)
    }

    private nonisolated static func skipReasons(_ comparable: ComparableEntries, plan: FileSyncPlanner.Plan) -> [String] {
        var reasons = comparable.reasons
        if plan.nameAliasCount > 0 {
            reasons.append("\(plan.nameAliasCount) · names collide on this volume. Rename one copy and preview again.")
        }
        if plan.unverifiedVersionCount > 0 {
            reasons.append("\(plan.unverifiedVersionCount) · file versions couldn't be verified. Check modification dates on both sides before syncing.")
        }
        return reasons
    }

    /// Three tries with 1 s and 2 s between them.
    static func retrying(_ body: () async throws -> Void) async throws {
        var attempt = 1
        while true {
            do { try await body(); return } catch {
                if error is RemoteSyncLocalRoot.Failure || error is CancellationError { throw error }
                guard attempt < FileSyncPlanner.attempts else { throw error }
                try await Task.sleep(nanoseconds: UInt64(FileSyncPlanner.backoff(attempt: attempt) * 1_000_000_000))
                attempt += 1
            }
        }
    }
}
