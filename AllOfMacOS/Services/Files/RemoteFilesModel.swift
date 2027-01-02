import AOMCore
import AppKit
import Combine

/// 7.25: Files › Tools › Remote & Sync — saved connections, a browser for the
/// remote side, uploads and downloads, and a previewed sync with a local folder
/// (ForkLift). 9.3 (U1): what moves or removes files is a task. It has its row at
/// the foot of the window, can be stopped, keeps the server and folder it was
/// asked for whatever the window shows by then, and goes on without the window.
@MainActor
final class RemoteFilesModel: ObservableObject {
    typealias SyncContext = RemoteSync.Context

    static let connectionsKey = "AOMRemoteConnections"
    static let shared = RemoteFilesModel(UserDefaults.standard.decoded([RemoteConnection].self, forKey: connectionsKey) ?? [])

    @Published private(set) var connections: [RemoteConnection] {
        // 7.40.1: rows listed with settings that were edited or removed since go.
        didSet { placeChanged(); stopStrays() }
    }
    @Published var selected: RemoteConnection.ID? { didSet { if selected != oldValue { placeChanged() } } }
    @Published var path = "/" { didSet { if path != oldValue { placeChanged() } } }
    @Published private(set) var items: [RemoteItem] = [] { didSet { listedItems = Set(items); arrange() } }
    /// `items` as the list shows them.
    private(set) var shownItems: [RemoteItem] = []
    @Published var sort = AOMColumnSort<AOMFileColumn>() { didSet { if sort != oldValue { arrange() } } }
    private func arrange() {
        shownItems = AOMFileColumn.sorted(items, by: sort) {
            AOMFileColumn.Facts(name: $0.name, isFolder: $0.isFolder, size: $0.size, modified: $0.modified)
        }
    }
    /// `items`, to find one in. 9.2 (re-review 11-25): each row on screen went
    /// through the whole list for its menu, with each step of a transfer.
    private var listedItems: Set<RemoteItem> = []
    /// 7.40.1: the server (its settings) and folder `items` were listed from.
    /// The list is emptied the moment either changes, so a row on screen
    /// never belongs to another server or folder.
    @Published private(set) var listedLocation: Location?
    @Published private(set) var listingIncomplete = false
    /// What the list waits for, once that takes a second.
    @Published private(set) var busy: String?
    @Published var error: String?

    // Sync
    @Published var localFolder: URL? { didSet { contextChanged() } }
    @Published var direction: FileSyncPlanner.Direction = .twoWay { didSet { contextChanged() } }
    @Published var policy: FileSyncPlanner.ConflictPolicy = .newer { didSet { contextChanged() } }
    /// 7.35 (P0-02): both sides as they were compared; what it plans runs only there.
    @Published private(set) var review: RemoteSync.Review?
    /// The comparison of the folders in the window: under way, or one that didn't work.
    private var comparison: (job: AOMJob, context: SyncContext)?
    @Published private(set) var isComparing = false
    /// What is synced now, one at a time.
    @Published private(set) var syncing: SyncContext?
    private var syncer: AOMJob.ID?
    @Published private(set) var recoveryFolders: [URL] = []

    /// The rows at the foot of the window.
    @Published private(set) var tasks: [AOMJob] = []
    /// The connection each of them uses.
    private var uses: [AOMJob.ID: RemoteConnection.ID] = [:]
    private let turns = AOMJobTurns(3)
    private let syncs = AOMJobTurns(1)
    /// What a stopped sync still finds out about the files it had sent.
    private var settling: [(context: SyncContext, work: Task<Void, Never>)] = []

    private let make: (RemoteConnection) throws -> any RemoteClient
    /// Where the links of shared files go.
    private let board: NSPasteboard

    /// `make`, `board`: the tests talk to a server of their own, and copy
    /// links to a clipboard of their own (9.3.1).
    init(_ connections: [RemoteConnection], board: NSPasteboard = .general,
         make: @escaping (RemoteConnection) throws -> any RemoteClient = RemoteClients.make) {
        self.connections = connections
        self.board = board
        self.make = make
    }

    // MARK: Where it is

    /// 7.40.1: a server, with the settings it had, and a folder on it.
    struct Location: Equatable {
        var connection: RemoteConnection
        var folder: String

        /// "Photos", or the server's name for its top folder.
        var name: String { folder.split(separator: "/").last.map(String.init) ?? connection.name }
    }

    var connection: RemoteConnection? { connections.first { $0.id == selected } }
    var location: Location? { connection.map { Location(connection: $0, folder: path) } }

    var currentContext: SyncContext? {
        guard let connection, let localFolder else { return nil }
        return SyncContext(connection: connection, remoteFolder: path, localFolder: localFolder, direction: direction, policy: policy)
    }

    private func placeChanged() {
        if listedLocation != nil, listedLocation != location {
            items = []
            listedLocation = nil
            listingIncomplete = false
        }
        contextChanged()
    }

    /// A plan whose folders or options changed is gone, not re-aimed; so is a
    /// comparison nobody waits for any more.
    private func contextChanged() {
        let context = currentContext
        if let review, review.context != context { self.review = nil }
        if let comparison, comparison.context != context { dropComparison() }
    }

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

    // MARK: Connections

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
        adopt(receipt.profiles)
        if draft == nil, let original { Task.detached(priority: .utility) { RemoteSyncBaselines.shared.forget(connection: original.id) } }
        if let saved = receipt.saved { open(saved.id) }
        else if selected == original?.id { open(nil) }
        return receipt.uploadDisabled
    }

    func adopt(_ connections: [RemoteConnection]) { self.connections = connections }

    /// What still runs with a connection that was removed, or is another server
    /// now, ends.
    private func stopStrays() {
        for job in tasks where uses[job.id].map({ id in !connections.contains { $0.id == id } }) == true { job.stop() }
    }

    func open(_ id: RemoteConnection.ID?) {
        selected = id
        review = nil
        // 7.40.1: the old server's rows go at once (they stayed until the new
        // listing arrived, and a Delete… on one ran against the new server).
        items = []
        listedLocation = nil
        listingIncomplete = false
        path = RemotePath.start(connection?.rootPath ?? "/")
        refresh()
    }

    // MARK: The list

    private var listing: Task<Void, Never>?
    private var turn = UUID()

    /// What is over in a moment, and needs no row: it says so after a second. A
    /// newer one takes its words' place.
    @discardableResult
    private func work(_ label: String, _ body: @escaping @MainActor () async throws -> Void) -> Task<Void, Never> {
        let turn = UUID()
        self.turn = turn
        busy = nil
        let words = Task {
            guard (try? await Task.sleep(nanoseconds: UInt64(AOMJobState.showsAfter * 1_000_000_000))) != nil, self.turn == turn else { return }
            busy = label
        }
        let host = connection.flatMap { URL(string: $0.address)?.host }
        return Task {
            do { try await body() } catch {
                if !Task.isCancelled, !(error is CancellationError) { self.error = ConnectFailureReason.describe(error, host: host) }
            }
            words.cancel()
            if self.turn == turn { busy = nil }
        }
    }

    /// `quietly`: a task changed something here; what the window says stays.
    func refresh(quietly: Bool = false) {
        listing?.cancel()
        if !quietly { error = nil }
        guard let location else { items = []; listedLocation = nil; listingIncomplete = false; busy = nil; return }
        listing = work("Reading…") { [self] in
            let found = try await make(location.connection).browseDirectory(location.folder)
            let listed = try await Self.aside { Self.sorted(found.items) }
            // 7.35 (P0-02): a listing that comes back after the folder or the
            // connection changed belongs to neither; it is dropped. 7.40.1:
            // that includes a connection whose settings were edited meanwhile.
            guard self.location == location, !Task.isCancelled else { return }
            items = listed
            listingIncomplete = !found.complete
            listedLocation = location
        }
    }

    /// Something in `folder` changed.
    private func changed(_ connection: RemoteConnection, _ folder: String) {
        guard let location, location.connection == connection,
              RemotePath.folder(location.folder).hasPrefix(RemotePath.folder(folder)) else { return }
        refresh(quietly: true)
    }

    /// Folders first, then by name as in Finder (IMG_2 before IMG_10).
    nonisolated static func sorted(_ items: [RemoteItem]) -> [RemoteItem] {
        items.sorted { $0.isFolder != $1.isFolder ? $0.isFolder : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private nonisolated static func aside<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async throws -> Value {
        try await Task.detached(priority: .userInitiated, operation: work).value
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

    func newFolder(_ name: String, at location: Location) {
        guard self.location == location else { error = Self.movedMessage; return }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        guard !name.contains("/") else { error = "A folder name can't contain “/”."; return }
        error = nil
        work("Creating “\(name)”…") { [self] in
            try await make(location.connection).makeFolder(RemotePath.join(location.folder, name))
            changed(location.connection, location.folder)
        }
    }

    // MARK: Tasks

    private struct NoConnection: LocalizedError {
        var errorDescription: String? { "This connection was removed or changed. Choose it again and start over." }
    }

    /// A task with the server. `stopped`: what its row says when it was stopped
    /// before it had anything to count; `again`: tries all of it once more, in
    /// the place of the row it is given.
    @discardableResult
    private func task(_ title: String, _ progress: AOMJobProgress, with connection: RemoteConnection, inPlaceOf old: AOMJob? = nil,
                      stopped: String, again: ((AOMJob?) -> Void)? = nil,
                      _ work: @escaping @MainActor (AOMJob, any RemoteClient) async throws -> AOMJobEnd) -> AOMJob {
        let job = AOMJobs.shared.start(.server, title, progress)
        job.onOpen = { AOMFileToolsLauncher.remoteFiles() }
        job.onLetGo = { [weak self, weak job] in if let self, let job { left(job) } }
        uses[job.id] = connection.id
        tasks.add(job, inPlaceOf: old)
        let running = Task {
            let end: AOMJobEnd
            do {
                // It may have been asked for again long after.
                guard connections.contains(where: { $0.id == connection.id }) else { throw NoConnection() }
                end = try await work(job, try make(connection))
            } catch {
                if job.line.isStopped || error is CancellationError {
                    end = AOMJobEnd(.stopped, stopped)
                } else {
                    end = AOMJobEnd(.failed, ConnectFailureReason.describe(error, host: URL(string: connection.address)?.host))
                    if let again { job.onRetry = { [weak job] in again(job) } }
                }
            }
            left(job)
            job.end(end)
        }
        job.onStop = { running.cancel() }
        return job
    }

    /// The next one can go.
    private func left(_ job: AOMJob) {
        uses[job.id] = nil
        turns.leave(job)
        syncs.leave(job)
        if comparison?.job === job { isComparing = false }
        if syncer == job.id { (syncer, syncing) = (nil, nil) }
    }

    /// Takes a row away. What its task has done stays.
    func close(_ job: AOMJob) {
        tasks.removeAll { $0 === job }
        job.dismiss()
    }

    /// The window came back.
    func tidy() { tasks.tidy() }

    /// A comparison nobody waited long for goes with its window; the rest goes
    /// on, in the list.
    func windowClosed() {
        guard let job = comparison?.job, !job.state.isEnded, !job.isLong else { return }
        dropComparison()
    }

    private static func named(_ files: [URL]) -> String {
        files.count == 1 ? files[0].lastPathComponent : AOMJobUnit.files.titled(files.count)
    }

    private func log(_ title: String, _ files: [URL], _ failures: [(item: URL, reason: String)] = []) {
        guard !files.isEmpty || !failures.isEmpty else { return }
        FilesActivityLog.shared.record(title, tool: "Remote & Sync", files: files,
                                       failures: failures.map { .init(url: $0.item, reason: $0.reason) })
    }

    // MARK: Upload

    func upload() {
        // 7.40.1: the server and folder are the ones on screen when Upload…
        // was clicked, not whichever is selected when the panel closes.
        guard let location else { return }
        let panel = AOMFilePicker.open(multiple: true)
        guard AOMOverlayActivation.runModal(panel) == .OK else { return }
        guard self.location == location else { error = Self.movedMessage; return }
        upload(panel.urls.filter { !$0.hasDirectoryPath }, to: location)
        // 9.3.1: an app or a document that is one was left out without a word.
        if let package = panel.urls.first(where: \.hasDirectoryPath) {
            error = "“\(package.lastPathComponent)” is a folder of files. Compress it first to upload it."
        }
    }

    /// Names that are taken are asked about in the row first; nothing else waits
    /// for the answer.
    func upload(_ files: [URL], to location: Location, inPlaceOf old: AOMJob? = nil) {
        guard !files.isEmpty else { return }
        task("Upload \(Self.named(files)) to \(location.connection.name)", AOMJobProgress("Uploading", total: Int64(files.count)),
             with: location.connection, inPlaceOf: old, stopped: "Stopped before anything was uploaded",
             again: { [weak self] in self?.upload(files, to: location, inPlaceOf: $0) }) { [self] job, client in
            let seen = try await RemoteTransfer.items(in: location.folder, client: client), items = seen ?? []
            let taken = RemoteTransfer.taken(files, among: items)
            var choice: FilesConflictChoice?
            if seen == nil || !taken.isEmpty {
                let question = seen == nil ? RemoteTransfer.questionUnseen(in: location.name) : RemoteTransfer.question(taken, in: location.name)
                guard let answer = await job.answer(to: question) else { throw CancellationError() }
                choice = FilesConflictChoice(rawValue: answer)
                if seen == nil, choice == .skip { return AOMJobEnd(.stopped, "Nothing was uploaded") }
            }
            var sent: [(file: URL, path: String)] = [], failures: [(item: URL, reason: String)] = []
            for (file, target) in zip(files, RemoteTransfer.targets(files, in: location.folder, among: items, choice: choice)) {
                switch target {
                case .path(let path): sent.append((file: file, path: path))
                case .impossible(let reason): failures.append((item: file, reason: reason))
                case .skipped: break
                }
            }
            let skipped = files.count - sent.count - failures.count
            try await turns.come(job)
            let meter = RemoteMeter("Uploading", sent.map { RemoteTransfer.size($0.file) }, job.line)
            let outcome = await RemoteTransfer.each(sent, line: job.line, next: {
                meter.next($0.file.lastPathComponent, RemoteTransfer.size($0.file))
            }) { item in
                try await client.upload(item.file, to: item.path) { meter.moved($0) }
            }
            failures += outcome.failures.map { (item: $0.item.file, reason: $0.reason) }
            log("Uploaded \(AOMJobUnit.files.count(Int64(outcome.done.count))) to \(location.connection.name)", outcome.done.map(\.file), failures)
            if !outcome.done.isEmpty || outcome.isStopped { changed(location.connection, location.folder) }
            if !failures.isEmpty {
                // Names are looked up again, and a Replace is asked for again.
                let failed = failures.map(\.item)
                job.onRetry = { [weak self, weak job] in self?.upload(failed, to: location, inPlaceOf: job) }
            }
            return .counted(outcome.done.count, of: files.count, "uploaded", skipped: skipped, isStopped: outcome.isStopped,
                            failures: failures.map { AOMJobFailure($0.item.lastPathComponent, $0.reason) })
        }
    }

    // MARK: Download

    /// 7.40.1: from the server the row was listed on (it used whichever
    /// server was selected when the save panel closed).
    func download(_ item: RemoteItem) {
        guard let pinned = pin(item) else { error = Self.movedMessage; return }
        let panel = AOMFilePicker.save(name: item.name)
        guard AOMOverlayActivation.runModal(panel) == .OK, let url = panel.url else { return }
        // The panel asked about a file that was there.
        download(pinned, to: url, replaces: FileManager.default.fileExists(atPath: url.path))
    }

    func download(_ pinned: PinnedItem, to url: URL, replaces: Bool, inPlaceOf old: AOMJob? = nil) {
        download(pinned, to: url, replacing: replaces ? AOMFileSlot(url) : nil, inPlaceOf: old)
    }

    private func download(_ pinned: PinnedItem, to url: URL, replacing slot: AOMFileSlot?, inPlaceOf old: AOMJob?) {
        let item = pinned.item
        task("Download \(item.name)", AOMJobProgress("Downloading", done: item.size, unit: .bytes, detail: item.name),
             with: pinned.location.connection, inPlaceOf: old, stopped: "Stopped before it was downloaded",
             again: { [weak self] in self?.download(pinned, to: url, replacing: slot, inPlaceOf: $0) }) { [self] job, client in
            try await turns.come(job)
            let meter = RemoteMeter("Downloading", [item.size], job.line)
            meter.next(item.name, item.size)
            var made = url
            try await RemoteTransfer.retrying {
                made = try await RemoteTransfer.download(item.path, to: url, replacing: slot, expectedBytes: item.size, client: client) { meter.moved($0) }
            }
            log("Downloaded \(made.lastPathComponent) from \(pinned.location.connection.name)", [made])
            job.showInFinder([made], in: made.deletingLastPathComponent())
            return AOMJobEnd(.done, "\(AOMJobUnit.bytes.count(RemoteTransfer.size(made))) downloaded")
        }
    }

    // MARK: Delete

    /// A folder's date changes with what is done in it, this app's own work included.
    nonisolated static func isStill(_ item: RemoteItem, _ now: RemoteItem) -> Bool {
        guard item.path.utf8.elementsEqual(now.path.utf8) else { return false }
        // A server that gives no dates gives none both times.
        return item.isFolder ? now.isFolder : now == item
    }

    /// What was agreed to is what goes. A list the server cut short, or another
    /// entry with a name that can't be used, doesn't stop it; two entries under
    /// this very name do.
    nonisolated static func reviewedForDeletion(_ item: RemoteItem, in listing: RemoteDirectoryListing) -> Bool {
        let found = listing.items.filter { $0.path.utf8.elementsEqual(item.path.utf8) }
        guard let first = found.first else { return listing.isCut || (listing.skippedUnsafeCount > 0 && !listing.mayHideAddressableItems) }
        return found.count == 1 && Self.isStill(item, first)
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
        let (item, location) = (pinned.item, pinned.location)
        // It isn't offered again: that was agreed to for what was there then.
        task("Delete \(item.name) from \(location.connection.name)", AOMJobProgress("Deleting"), with: location.connection,
             stopped: item.isFolder ? "Stopped. Some of the folder may be gone already" : "Stopped. The file may be gone already") { [self] job, client in
            defer { changed(location.connection, location.folder) }
            // Looked up as it was shown: links are in this list as well.
            let listing = try await client.browseDirectory(location.folder)
            guard Self.reviewedForDeletion(item, in: listing) else { throw RemoteTransfer.Outdated.changed }
            try Task.checkCancellation()
            if item.isFolder { try await client.deleteFolder(item.path) } else { try await client.delete(item.path) }
            return AOMJobEnd(.done, "Deleted from the server")
        }
        return true
    }

    // MARK: Compress and Copy Link

    func compressAndShare(_ files: [URL]) {
        guard let location, !files.isEmpty else { return }
        share(files.map { (file: $0, ready: nil) }, to: location)
    }

    /// `ready`: the compressed copy, where a try before made it.
    private func share(_ files: [(file: URL, ready: URL?)], to location: Location, inPlaceOf old: AOMJob? = nil) {
        let count = files.count, board = board, before = board.changeCount
        task("Compress and Share \(Self.named(files.map(\.file)))", AOMJobProgress("Compressing"), with: location.connection, inPlaceOf: old,
             stopped: "Stopped before anything was shared", again: { [weak self] in self?.share(files, to: location, inPlaceOf: $0) }) { [self] job, client in
            // A server that gives no links says so before the first file is compressed.
            _ = try ShareUpload.target("file", connection: location.connection, folder: location.folder, client: client)
            try await turns.come(job)
            var ready = Dictionary(files.compactMap { file in file.ready.map { (file.file, $0) } }, uniquingKeysWith: { first, _ in first })
            var links: [String] = [], number: Int64 = 0
            let outcome = await RemoteTransfer.each(files.map(\.file), line: job.line, next: { _ in number += 1 }) { file in
                func say(_ verb: String) {
                    job.line.report(AOMJobProgress(verb, done: count > 1 ? number : 0, total: count > 1 ? Int64(count) : nil, detail: file.lastPathComponent))
                }
                if ready[file] == nil {
                    say("Compressing")
                    ready[file] = try await ShareUpload.compressed(file)
                }
                let output = ready[file] ?? file, size = RemoteTransfer.size(output)
                say("Uploading")
                // One file counts its bytes.
                let meter = count == 1 ? RemoteMeter("Uploading", [size], job.line) : nil
                meter?.next(output.lastPathComponent, size)
                let target = try ShareUpload.target(output.lastPathComponent, connection: location.connection, folder: location.folder, client: client)
                try await client.upload(output, to: target.path) { meter?.moved($0) }
                links.append(target.link.absoluteString)
            }
            log("Shared \(AOMJobUnit.files.count(Int64(links.count))) on \(location.connection.name)", outcome.done, outcome.failures)
            if !outcome.done.isEmpty { changed(location.connection, location.folder) }
            if !outcome.failures.isEmpty {
                let failed = outcome.failures.map { (file: $0.item, ready: ready[$0.item]) }
                job.onRetry = { [weak self, weak job] in self?.share(failed, to: location, inPlaceOf: job) }
            }
            var end = AOMJobEnd.counted(links.count, of: count, "shared", isStopped: outcome.isStopped,
                                        failures: outcome.failures.map { AOMJobFailure($0.item.lastPathComponent, $0.reason) })
            if !links.isEmpty {
                let text = links.joined(separator: "\n"), word = links.count == 1 ? "link" : "links"
                job.onShow = (links.count == 1 ? "Copy Link" : "Copy Links", { TextActionPasteboard.copy(text, to: board) })
                // What was copied since the start stays; the row has the links.
                let isFree = board.changeCount == before
                if isFree { TextActionPasteboard.copy(text, to: board) }
                end.summary += isFree ? ", \(word) copied" : ", \(word) ready to copy"
            }
            return end
        }
    }

    // MARK: Sync

    /// Not while the same two folders are read or synced already.
    var canPreview: Bool {
        guard let context = currentContext, !isComparing else { return false }
        return syncing.map { !$0.isBeside(context) } ?? true
    }

    /// Its row goes too: it is about folders or options left since.
    private func dropComparison() {
        guard let job = comparison?.job else { return }
        tasks.removeAll { $0 === job }
        left(job)
        comparison = nil
        job.drop()
        job.dismiss()
    }

    func preview() {
        guard let context = currentContext, canPreview else { return }
        let old = comparison?.job
        review = nil
        isComparing = true
        comparison = (compare(context, inPlaceOf: old), context)
        old?.dismiss()
    }

    private func compare(_ context: SyncContext, inPlaceOf old: AOMJob?) -> AOMJob {
        task("Compare \(context.names)", AOMJobProgress("Reading", unit: .items), with: context.connection, inPlaceOf: old,
             stopped: "Stopped before the comparison finished", again: { [weak self] _ in self?.preview() }) { [self] job, client in
            try await settled(context)
            let review = try await RemoteSync.compare(context, client: client, line: job.line)
            let end = AOMJobEnd(.done, review.plan.summary)
            // 7.35 (P0-02): an answer for folders or options left since is dropped.
            guard comparison?.job === job else { return end }
            left(job)
            comparison = nil
            self.review = review
            // The window shows what came of it.
            tasks.removeAll { $0 === job }
            job.end(end, saidInWindow: true)
            return end
        }
    }

    func runSync() {
        guard let review, syncing == nil else { return }
        // Never rerun a preview whose operations partially ran.
        self.review = nil
        // 7.35 (P0-02): a plan runs only on the connection, folders and
        // options it was previewed with.
        guard review.context == currentContext else {
            error = "The folders or options changed after the preview. Compare again before syncing."
            return
        }
        sync(review.context, review.plan.operations, of: review)
    }

    /// `review`: nil compares afresh first, and does again what is still to do
    /// in the same way.
    private func sync(_ context: SyncContext, _ wanted: [RemoteSync.Operation], of review: RemoteSync.Review?, inPlaceOf old: AOMJob? = nil) {
        guard !wanted.isEmpty else { return }
        let job = task("Sync \(context.names)", AOMJobProgress("Syncing", total: Int64(wanted.count)), with: context.connection, inPlaceOf: old,
             stopped: "Stopped before anything was synced",
             again: { [weak self] in self?.sync(context, wanted, of: nil, inPlaceOf: $0) }) { [self] job, client in
            try await syncs.come(job)
            (syncer, syncing) = (job.id, context)
            try await turns.come(job)
            var (review, operations, changed) = (review, wanted, [RemoteSync.Operation]())
            if review == nil {
                try await settled(context)
                let fresh = try await RemoteSync.compare(context, client: client, line: job.line)
                (operations, changed) = RemoteSync.remaining(wanted, in: fresh.plan)
                review = fresh
                if operations.isEmpty, changed.isEmpty {
                    show(fresh)
                    return AOMJobEnd(.done, "Both sides are the same by now")
                }
            }
            guard let review else { throw CancellationError() }
            let run = await RemoteSync.run(operations, of: review, client: client, line: job.line)
            for folder in run.recovery where !recoveryFolders.contains(folder) { recoveryFolders.append(folder) }
            let landed = run.landed.keys.sorted().map { context.localFolder.appendingPathComponent($0) }
            let count = operations.count + changed.count
            let failures = run.outcome.failures + changed.map { (item: $0, reason: "It changed since the preview. Compare again.") }
            log("Synced \(AOMJobUnit.files.count(Int64(run.outcome.done.count))) of \(context.names)", landed,
                failures.map { (item: context.localFolder.appendingPathComponent($0.item.path), reason: $0.reason) })
            if !failures.isEmpty {
                let failed = failures.map(\.item)
                job.onRetry = { [weak self, weak job] in self?.sync(context, failed, of: nil, inPlaceOf: job) }
            }
            if !landed.isEmpty { job.showInFinder(landed, in: context.localFolder) }
            // What was moved is known on both sides before the row says so.
            if !run.outcome.isStopped, let next = try? await RemoteSync.settle(run, of: review, client: client, line: job.line) {
                show(next)
            } else {
                settle(run, of: review, client: client)
            }
            self.changed(context.connection, context.remoteFolder)
            return .counted(run.outcome.done.count, of: count, "synced", isStopped: run.outcome.isStopped,
                            failures: failures.map { AOMJobFailure(id: "\($0.item)", $0.item.path, $0.reason) })
        }
        if syncing == nil { (syncer, syncing) = (job.id, context) }
    }

    private func show(_ next: RemoteSync.Review) {
        if currentContext == next.context, comparison == nil { review = next }
    }

    /// It was stopped, or the server didn't answer at the end: what it had sent
    /// is asked about once more, and a comparison of the two folders waits for it.
    private func settle(_ run: RemoteSync.Run, of review: RemoteSync.Review, client: any RemoteClient) {
        let work = Task { await RemoteSync.settle(run, of: review, client: client) }
        settling.append((review.context, work))
        Task {
            await work.value
            settling.removeAll { $0.work == work }
        }
    }

    private func settled(_ context: SyncContext) async throws {
        for item in settling where item.context.isBeside(context) { await item.work.value }
        try Task.checkCancellation()
    }
}
