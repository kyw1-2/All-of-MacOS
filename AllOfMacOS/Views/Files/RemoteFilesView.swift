import AOMCore
import AppKit
import SwiftUI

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

/// An editor can outlive its row. Keep the original immutable and distinguish
/// a new connection from an edit even if that row has since disappeared.
private struct RemoteConnectionEdit: Identifiable {
    let original: RemoteConnection?
    let id = UUID()
}

/// Match wire bytes, not Swift's canonically equivalent Unicode strings.
/// A display name, start folder and link preferences aren't credentials.
struct RemoteCredentialScope: Equatable {
    private let fields: [Data]
    let needsSecret: Bool

    init(_ value: RemoteConnection) {
        var identity = [value.kind.rawValue, value.address]
        switch value.kind {
        case .webdav:
            identity.append(value.user)
            needsSecret = !value.user.isEmpty
        case .s3:
            identity += [value.user, value.bucket, value.region]
            needsSecret = true
        case .sftp:
            identity.append(String(value.port))
            needsSecret = false
        }
        fields = identity.map { Data($0.utf8) }
    }
}

/// No secret in the receipt or preferences. A new server gets a fresh ID:
/// in-flight operations and automatic uploads must never inherit its key.
struct RemoteProfileStore {
    var read: () -> Data?
    var write: (Data?) -> Void
    var upload: () -> String
    var selectUpload: (String) -> Void
    var setSecret: (RemoteConnection, String?) -> Bool

    struct Receipt {
        let profiles: [RemoteConnection]
        let saved: RemoteConnection?
        let uploadDisabled: Bool
    }

    enum Failure: String, LocalizedError {
        case stale = "Connections changed. Close this editor and review the list again."
        case missing = "Enter the password or secret key for this connection."
        case credentials = "Keychain couldn’t save the change. Check access and try again."
        case storage = "Couldn’t save the connection settings. Check access and try again."
        case rollback = "Couldn’t restore all settings. Check Connections and Keychain before retrying."
        var errorDescription: String? { rawValue }
    }

    /// Keychain and preferences cannot commit together. Verify preference
    /// readback and retire the original credential only as the last step.
    func commit(_ profiles: [RemoteConnection], original: RemoteConnection?,
                draft: RemoteConnection?, secret: String = "") throws -> Receipt {
        let previous = read()
        let stored = previous.flatMap { try? JSONDecoder().decode([RemoteConnection].self, from: $0) }
        guard (previous == nil && profiles.isEmpty) || (stored == profiles &&
              stored?.map(RemoteCredentialScope.init) == profiles.map(RemoteCredentialScope.init)),
              Set(profiles.map(\.id)).count == profiles.count else { throw Failure.stale }

        var next = profiles
        var saved = draft
        var retired: RemoteConnection?
        if let original {
            guard let index = profiles.firstIndex(of: original),
                  RemoteCredentialScope(profiles[index]) == RemoteCredentialScope(original),
                  draft == nil || draft?.id == original.id else { throw Failure.stale }
            if var replacement = draft {
                if RemoteCredentialScope(original) != RemoteCredentialScope(replacement) {
                    replacement.id = UUID()
                    retired = original
                }
                saved = replacement
                next[index] = replacement
            } else {
                next.remove(at: index)
                retired = original
            }
        } else if let draft, !profiles.contains(where: { $0.id == draft.id }) {
            next.append(draft)
        } else { throw Failure.stale }

        if let saved {
            try RemoteClients.validate(saved)
            if RemoteCredentialScope(saved).needsSecret, original?.id != saved.id, secret.isEmpty {
                throw Failure.missing
            }
        }
        let encoded = try JSONEncoder().encode(next)
        let replacement = saved.flatMap { RemoteCredentialScope($0).needsSecret && !secret.isEmpty ? $0 : nil }
        var staged: RemoteConnection?
        var disabled: String?
        do {
            if let replacement, replacement.id != original?.id {
                guard setSecret(replacement, secret) else { throw Failure.credentials }
                staged = replacement
            }
            guard read() == previous else { throw Failure.stale }
            // A folder/link edit keeps its credential ID. Turn off its old
            // automatic destination before publishing that ID with a new scope.
            if let original, saved.map(RemoteUploadScope.init) != RemoteUploadScope(original),
               upload() == original.id.uuidString {
                disabled = original.id.uuidString
                selectUpload("")
                guard upload().isEmpty else { throw Failure.storage }
            }
            guard read() == previous else { throw Failure.stale }
            write(encoded)
            guard read() == encoded else { throw Failure.storage }
            if let retired {
                guard setSecret(retired, nil) else { throw Failure.credentials }
            } else if let replacement, staged == nil {
                guard setSecret(replacement, secret) else { throw Failure.credentials }
            }
        } catch {
            // Never undo another editor's write or a different upload selection.
            if read() == encoded { write(previous) }
            if let disabled, upload().isEmpty, read() == previous { selectUpload(disabled) }
            let cleaned = staged.map { setSecret($0, nil) } ?? true
            guard cleaned, read() == previous, disabled == nil || upload() == disabled else {
                throw Failure.rollback
            }
            throw error
        }
        return Receipt(profiles: next, saved: saved, uploadDisabled: disabled != nil)
    }
}

struct RemoteFilesView: View {
    @ObservedObject var model: RemoteFilesModel
    @State private var editing: RemoteConnectionEdit?
    @State private var removing: RemoteConnection?
    @State private var connectionNotice: String?
    @AppStorage(ShareUpload.captureDestinationKey) private var uploadChoice = ""

    private func save(original: RemoteConnection?, draft: RemoteConnection?, secret: String = "") throws {
        let disabled = try model.commit(original: original, draft: draft, secret: secret)
        connectionNotice = disabled ? "Screenshot uploads are off. Choose a destination again in Capture settings." : nil
    }

    @State private var newFolderName = ""
    @State private var newFolderLocation: RemoteFilesModel.Location?
    /// 7.40: a server has no Trash, so a delete asks first. 7.40.1: the
    /// question holds the server and folder it was asked on.
    @State private var pendingDelete: RemoteFilesModel.PinnedItem?

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 0) {
                List(selection: Binding(get: { model.selected }, set: { model.open($0) })) {
                    Section("Connections") {
                        ForEach(model.connections) { connection in
                            Label(connection.name, systemImage: connection.kind == .s3 ? "cloud" : "server.rack")
                                .tag(connection.id)
                                .contextMenu {
                                    Button("Edit…") { editing = RemoteConnectionEdit(original: connection) }
                                    Button("Remove…", role: .destructive) { removing = connection }
                                }
                        }
                    }
                }
                Divider()
                if let connectionNotice {
                    Text(connectionNotice).font(AOMFont.callout).foregroundStyle(AOMColor.warningText)
                        .fixedSize(horizontal: false, vertical: true).padding(AOMSpace.x2)
                }
                Button { editing = RemoteConnectionEdit(original: nil) } label: {
                    Label("Add Connection", systemImage: "plus")
                }
                .buttonStyle(.borderless).padding(AOMSpace.x2)
            }
            .frame(minWidth: 180, idealWidth: 200, maxWidth: 260)

            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                if model.connection == nil {
                    AOMEmptyState("Choose a connection", systemImage: "externaldrive.connected.to.line.below",
                                  message: "WebDAV, S3 (and S3-compatible storage) and SFTP. SFTP uses your SSH keys.")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    browser
                    Divider()
                    syncPanel
                }
            }
            .padding(AOMSpace.x3)
            .frame(minWidth: 520)
        }
        .aomSheet(item: $editing) { edit in
            RemoteConnectionEditor(connection: edit.original ?? RemoteConnection(name: "New Connection", kind: .webdav, address: "https://"),
                                   original: edit.original) { draft, secret in
                try save(original: edit.original, draft: draft, secret: secret)
                editing = nil
            } cancel: { editing = nil }
        }
        .alert(item: $removing) { original in
            Alert(title: Text("Remove “\(original.name)”?"),
                  message: Text("This removes the saved connection and its Keychain entry. Server files stay in place."),
                  primaryButton: .destructive(Text("Remove")) {
                      do { try save(original: original, draft: nil) }
                      catch { connectionNotice = error.localizedDescription }
                  }, secondaryButton: .cancel())
        }
        .alert("New Folder", isPresented: Binding(get: { newFolderLocation != nil },
                                                  set: { if !$0 { newFolderLocation = nil } }),
               presenting: newFolderLocation) { location in
            TextField("Name", text: $newFolderName)
            Button("Create") { model.newFolder(newFolderName, at: location) }
            Button("Cancel", role: .cancel) {}
        } message: { location in
            Text("\(location.connection.name) · \(location.folder)")
        }
        .confirmationDialog(pendingDelete.map { "Delete “\($0.item.name)” from \($0.location.connection.name)?" } ?? "",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible, presenting: pendingDelete) { pinned in
            Button("Delete", role: .destructive) { model.delete(pinned); pendingDelete = nil }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: { pinned in
            Text("\(pinned.item.path) is removed from the server, which has no Trash to restore it from.")
        }
        // 7.40.1: a question about a row that is no longer listed here (another
        // server or folder, a refresh without it) is withdrawn, not answered.
        .onChange(of: model.location) { _, _ in pendingDelete = nil }
        .onChange(of: uploadChoice) { _, choice in
            if !choice.isEmpty { connectionNotice = nil }
        }
        .onChange(of: model.items) { _, items in
            if let pending = pendingDelete, !items.contains(pending.item) { pendingDelete = nil }
        }
    }

    private var browser: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack {
                Button { model.up() } label: { Image(systemName: "chevron.up") }.disabled(model.path == "/")
                    .accessibilityLabel("Enclosing folder")
                Text(model.path).font(AOMFont.callout.monospaced()).lineLimit(1).truncationMode(.head)
                Spacer()
                if let busy = model.busy { ProgressView().controlSize(.small); Text(busy).font(AOMFont.caption) }
                Button("Upload…") { model.upload() }
                Menu("Share") {
                    Button("Compress and Copy Link…") {
                        let panel = AOMFilePicker.open(multiple: true, types: CompressionEngine.packageTypes)
                        guard AOMOverlayActivation.runModal(panel) == .OK else { return }
                        model.compressAndShare(panel.urls)
                    }
                }
                .disabled(model.busy != nil)
                Button {
                    newFolderName = ""
                    newFolderLocation = model.location
                } label: { Image(systemName: "folder.badge.plus") }
                .accessibilityLabel("New folder")
                Button { model.refresh() } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("Refresh")
            }
            Text("Drop images, PDFs or short videos to compress and copy links")
                .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                .padding(8)
                .frame(maxWidth: .infinity)
                .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
                .dropDestination(for: URL.self) { files, _ in
                    let local = files.filter(\.isFileURL)
                    guard model.busy == nil, !local.isEmpty else { return false }
                    model.compressAndShare(local)
                    return true
                }
            if let error = model.error {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(AOMFont.callout).foregroundStyle(AOMColor.dangerText)
            }
            List(model.items) { item in
                HStack {
                    Image(systemName: item.isFolder ? "folder.fill" : "doc").foregroundStyle(item.isFolder ? AOMColor.accent : AOMColor.textSecondary)
                    Text(item.name).lineLimit(1)
                    Spacer()
                    if !item.isFolder {
                        Text(ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file)).font(AOMFont.caption).monospacedDigit()
                    }
                    if let modified = item.modified {
                        Text(modified.formatted(date: .abbreviated, time: .shortened)).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { item.isFolder ? model.enter(item) : model.download(item) }
                .accessibilityAction(named: item.isFolder ? "Open" : "Download") { item.isFolder ? model.enter(item) : model.download(item) }
                .contextMenu {
                    if item.isFolder { Button("Open") { model.enter(item) } } else { Button("Download…") { model.download(item) } }
                    Button("Delete…", role: .destructive) { pendingDelete = model.pin(item) }
                        .disabled(model.pin(item) == nil)
                }
            }
            .frame(minHeight: 200)
        }
    }

    private var syncPanel: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack {
                Text("Sync this folder with").font(AOMFont.headline)
                Text(model.localFolder.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? "a local folder")
                    .foregroundStyle(AOMColor.textGuide).lineLimit(1).truncationMode(.middle)
                Button("Choose…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true; panel.canChooseFiles = false
                    if AOMOverlayActivation.runModal(panel) == .OK { model.localFolder = panel.url }
                }
            }
            HStack {
                AOMPopUp("Direction", selection: $model.direction) { ForEach(FileSyncPlanner.Direction.allCases) { Text($0.title).tag($0) } }
                AOMPopUp("Conflicts", selection: $model.policy) { ForEach(FileSyncPlanner.ConflictPolicy.allCases) { Text($0.title).tag($0) } }
                    .disabled(model.direction != .twoWay)
            }
            HStack {
                Button("Preview") { model.preview() }.disabled(model.localFolder == nil || model.busy != nil)
                if let plan = model.plan {
                    Text(plan.summary).font(AOMFont.callout).monospacedDigit()
                    Spacer()
                    Button("Sync \(plan.operations.count)") { model.runSync() }
                        .aomPrimaryButton().disabled(plan.operations.isEmpty || model.busy != nil)
                }
            }
            if model.busy == "Syncing…" {
                ProgressView(value: Double(model.progress.done), total: Double(max(model.progress.total, 1)))
            }
            if !model.previewSkipped.isEmpty, model.lastSyncSkipped != model.previewSkipped {
                Text("Skipped in preview: " + model.previewSkipped.joined(separator: "; "))
                    .font(AOMFont.caption).foregroundStyle(AOMColor.warningText)
            }
            if !model.lastSyncSkipped.isEmpty {
                Text("Skipped in last sync: " + model.lastSyncSkipped.joined(separator: "; "))
                    .font(AOMFont.caption).foregroundStyle(AOMColor.warningText)
            }
            if let plan = model.plan, !plan.conflicts.isEmpty {
                Text("Conflicts left alone: " + plan.conflicts.prefix(5).joined(separator: ", ") + (plan.conflicts.count > 5 ? " …" : ""))
                    .font(AOMFont.caption).foregroundStyle(AOMColor.warningText)
            }
            if !model.failures.isEmpty {
                Text("Not synced: " + model.failures.prefix(4).joined(separator: "; "))
                    .font(AOMFont.caption).foregroundStyle(AOMColor.dangerText).lineLimit(4)
            }
            if let first = model.localRecoveryFolders.first {
                if model.localRecoveryFolders.count == 1 {
                    Button("Open Recovery Folder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: first.path) }
                } else {
                    Menu("Open Recovery Folders") {
                        ForEach(model.localRecoveryFolders.indices, id: \.self) { index in
                            Button("Recovery Folder \(index + 1)") {
                                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: model.localRecoveryFolders[index].path)
                            }
                        }
                    }
                }
            }
            AOMFootnote("Two-way repeats deletions; local ones go to the Trash", detail: "Two-way remembers the last sync, so a file deleted on one side is deleted on the other. To undo a local sync deletion, drag the file from the Trash to its original sync folder.")
                .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
        }
    }
}

private struct RemoteConnectionEditor: View {
    @State var connection: RemoteConnection
    let original: RemoteConnection?
    let save: (RemoteConnection, String) throws -> Void
    let cancel: () -> Void
    @State private var secret = ""
    @State private var enteredFor: RemoteCredentialScope?
    @State private var problem: String?

    private var scope: RemoteCredentialScope { RemoteCredentialScope(connection) }
    @AppStorage(ShareUpload.captureDestinationKey) private var uploadChoice = ""
    private var resetsUpload: Bool {
        guard let original, uploadChoice == original.id.uuidString else { return false }
        return RemoteUploadScope(original) != RemoteUploadScope(connection)
    }
    private var changed: Bool { original.map { RemoteCredentialScope($0) != scope } ?? false }
    private var input: Binding<String> {
        let target = scope
        return Binding(get: { enteredFor == target ? secret : "" }, set: { value in
            enteredFor = target
            secret = value
            problem = nil
        })
    }

    private func clearInput() {
        secret = ""
        enteredFor = nil
    }

    private func submit() {
        do {
            try save(connection, input.wrappedValue)
            clearInput()
        } catch {
            clearInput()
            problem = error.localizedDescription
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            Text("Connection").font(AOMFont.headline)
            Form {
                TextField("Name", text: $connection.name)
                Picker("Kind", selection: $connection.kind) { ForEach(RemoteConnection.Kind.allCases) { Text($0.title).tag($0) } }
                switch connection.kind {
                case .webdav:
                    TextField("URL", text: $connection.address, prompt: Text("https://dav.example.com/remote.php/dav/files/me"))
                    TextField("User", text: $connection.user)
                    SecureField("Password (saved in the Keychain)", text: input)
                        .disabled(connection.user.isEmpty)
                case .s3:
                    TextField("Endpoint", text: $connection.address, prompt: Text("empty = AWS, or https://… for S3-compatible"))
                    TextField("Region", text: $connection.region, prompt: Text("us-east-1"))
                    TextField("Bucket", text: $connection.bucket)
                    TextField("Access key ID", text: $connection.user)
                    SecureField("Secret access key (saved in the Keychain)", text: input)
                case .sftp:
                    TextField("Host", text: $connection.address, prompt: Text("user@host or a ~/.ssh/config name"))
                    TextField("Port", value: $connection.port, format: .number, prompt: Text("22"))
                    AOMFootnote("SFTP uses your SSH keys or ssh-agent", detail: "SFTP signs in with your SSH keys or ssh-agent; it can't use a password.")
                        .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                }
                TextField("Start in", text: $connection.rootPath)
                TextField("Public HTTPS base for this folder", text: Binding(
                    get: { connection.publicBaseURL ?? "" }, set: { connection.publicBaseURL = $0.isEmpty ? nil : $0 }))
                if connection.kind == .s3 {
                    Picker("Signed link lifetime", selection: Binding(
                        get: { connection.signedLinkDays ?? 0 }, set: { connection.signedLinkDays = $0 == 0 ? nil : $0 })) {
                        Text("Public link").tag(0)
                        ForEach([1, 3, 7], id: \.self) { Text("\($0) day\($0 == 1 ? "" : "s")").tag($0) }
                    }
                }
            }
            if let problem {
                AOMNotice(.error, "Connection not saved", detail: problem)
            } else if changed || resetsUpload {
                AOMNotice(.warning, "New connection target",
                          detail: (changed && scope.needsSecret ? "Enter the new credential. " : "")
                          + (resetsUpload ? "Screenshot uploads will turn off until you choose a destination again."
                             : "The previous credential won’t be used."))
            } else if original != nil, scope.needsSecret {
                Text("Leave the secure field empty to keep the saved credential.")
                    .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            }
            HStack {
                Spacer()
                Button("Cancel") { clearInput(); cancel() }.keyboardShortcut(.cancelAction)
                Button("Save", action: submit).aomPrimaryButton().keyboardShortcut(.defaultAction)
                    .disabled(connection.name.isEmpty || (changed && scope.needsSecret && input.wrappedValue.isEmpty))
            }
        }
        .padding(AOMSpace.x5)
        .frame(width: 480)
        .onChange(of: scope) { _, _ in clearInput(); problem = nil }
        .onDisappear { clearInput() }
    }
}
