import AOMCore
import Foundation

/// 9.3 (U1): the work of a sync, away from the window that asked for it. Both
/// sides are read and compared, what that found is carried out, and what is the
/// same file on both sides then is remembered.
enum RemoteSync {
    typealias Operation = FileSyncPlanner.Operation
    typealias Entry = FileSyncPlanner.Entry

    /// The connection (its settings, not just its id), both folders, the
    /// direction and the conflict policy a comparison was made with.
    struct Context: Equatable, Sendable {
        var connection: RemoteConnection
        var remoteFolder: String
        var localFolder: URL
        var direction: FileSyncPlanner.Direction
        var policy: FileSyncPlanner.ConflictPolicy

        /// "Projects with NAS".
        var names: String { "\(localFolder.lastPathComponent) with \(connection.name)" }

        /// The same two folders, whichever way they are synced.
        func isBeside(_ other: Context) -> Bool {
            connection.id == other.connection.id && remoteFolder == other.remoteFolder && localFolder == other.localFolder
        }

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

        fileprivate func baseline(for root: RemoteSyncLocalRoot) -> RemoteSyncBaselines.Baseline {
            let store = RemoteSyncBaselines.shared
            store.takeOver(from: .standard)
            return store.load(baselineKey(for: root), connection: connection.id)
        }
    }

    /// Both sides as they were read, and what syncing them would do. 7.35
    /// (P0-02): it is carried out on these folders with these options, or not at
    /// all.
    struct Review: Sendable {
        let context: Context
        let plan: FileSyncPlanner.Plan
        /// How much was left out, and why.
        let skipped: [String]
        fileprivate let root: RemoteSyncLocalRoot
        fileprivate let sides: Sides
        fileprivate let versions: [String: RemoteSyncLocalRoot.FileVersion]

        fileprivate init(_ context: Context, _ root: RemoteSyncLocalRoot, _ local: LocalScan, _ remote: RemoteListing,
                         baseline: RemoteSyncBaselines.Baseline) {
            self.context = context
            self.root = root
            sides = Sides(local, remote)
            versions = local.versions
            plan = FileSyncPlanner.plan(local: sides.local, remote: sides.remote, baseline: baseline,
                                        direction: context.direction, policy: context.policy,
                                        localComplete: sides.localComplete, remoteComplete: sides.remoteComplete,
                                        skippedUnsafeCount: sides.unsafeCount, caseSensitiveLocalNames: root.caseSensitiveNames)
            skipped = sides.reasons + RemoteSync.reasons(plan)
        }

        /// What it moves.
        func bytes(of operation: Operation) -> Int64 {
            switch operation {
            case .upload(let path): sides.local[path]?.size ?? 0
            case .download(let path): sides.remote[path]?.size ?? 0
            case .deleteLocal, .deleteRemote: 0
            }
        }
    }

    /// What came of carrying it out.
    struct Run {
        var outcome = RemoteTransfer.Outcome<Operation>()
        /// The versions the downloads left here.
        var landed: [String: Entry] = [:]
        /// Folders that hold a file which couldn't be put back where it was.
        var recovery: [URL] = []

        fileprivate var done: Set<String> { Set(outcome.done.map(\.path)) }
    }

    // MARK: The work

    /// Reads both sides at once.
    static func compare(_ context: Context, client: any RemoteClient, line: AOMJobLine) async throws -> Review {
        let root = try RemoteSyncLocalRoot(context.localFolder)
        let found = Found("Reading", line)
        async let listing = client.listRecursively(context.remoteFolder, limit: listingLimit) { found.there($0) }
        let local = try scan(root, isStopped: { line.isStopped }) { found.here($0) }
        let review = Review(context, root, local, try await listing, baseline: context.baseline(for: root))
        try root.checkSelection()
        return review
    }

    @MainActor
    static func run(_ operations: [Operation], of review: Review, client: any RemoteClient, line: AOMJobLine) async -> Run {
        var landed: [String: Entry] = [:], recovery: [URL] = []
        let meter = RemoteMeter("Syncing", operations.map { review.bytes(of: $0) }, line)
        let there = There(client)
        let outcome = await RemoteTransfer.each(operations, line: line, endsAll: endsAll,
                                                next: { meter.next($0.path, review.bytes(of: $0)) }, { operation in
            do {
                if let entry = try await carryOut(operation, of: review, client: client, there: there, moved: { meter.moved($0) }) {
                    landed[operation.path] = entry
                }
            } catch RemoteSyncLocalRoot.Failure.recovery(let folder) {
                recovery.append(folder)
                throw RemoteSyncLocalRoot.Failure.recovery(folder)
            }
        })
        return Run(outcome: outcome, landed: landed, recovery: recovery)
    }

    /// After a sync that went through: the server says how it dated what it was
    /// sent, that is remembered, and both sides are compared again.
    static func settle(_ run: Run, of review: Review, client: any RemoteClient, line: AOMJobLine) async throws -> Review {
        let found = Found("Checking", line), context = review.context
        let there: RemoteListing
        do { there = try await client.listRecursively(context.remoteFolder, limit: listingLimit) { found.there($0) } } catch {
            remember(run, of: review, after: [:])
            throw error
        }
        let baseline = remember(run, of: review, after: Sides.entries(there))
        try review.root.checkSelection()
        let local = try scan(review.root, isStopped: { line.isStopped }) { found.here($0) }
        let next = Review(context, review.root, local, there, baseline: baseline)
        try review.root.checkSelection()
        return next
    }

    /// The first half of that, for one that was stopped.
    static func settle(_ run: Run, of review: Review, client: any RemoteClient) async {
        // Known without the server, should it not answer any more.
        remember(run, of: review, after: [:])
        let isUploaded = run.outcome.done.contains { if case .upload = $0 { true } else { false } }
        guard isUploaded, let there = try? await client.listRecursively(review.context.remoteFolder, limit: listingLimit) else { return }
        remember(run, of: review, after: Sides.entries(there))
    }

    /// `after`: the server's files once it was over.
    @discardableResult
    private static func remember(_ run: Run, of review: Review, after: [String: Entry]) -> RemoteSyncBaselines.Baseline {
        let context = review.context, sides = review.sides
        let next = FileSyncPlanner.nextBaseline(old: context.baseline(for: review.root), plan: review.plan,
                                                local: sides.local, remote: sides.remote,
                                                complete: sides.localComplete && sides.remoteComplete,
                                                done: run.done, landed: run.landed, after: after)
        RemoteSyncBaselines.shared.save(next, context.baselineKey(for: review.root), connection: context.connection.id)
        return next
    }

    /// Of what didn't work, as a later comparison sees it: what is still to do in
    /// the same way, and what needs a look because something else is now. The
    /// rest is the same on both sides by now.
    static func remaining(_ operations: [Operation], in plan: FileSyncPlanner.Plan) -> (again: [Operation], changed: [Operation]) {
        let planned = Set(plan.operations)
        let open = Set(plan.operations.map(\.path)).union(plan.conflicts).union(plan.held)
        return (operations.filter(planned.contains), operations.filter { !planned.contains($0) && open.contains($0.path) })
    }

    // MARK: One file

    enum RemoteChange: LocalizedError, Equatable {
        case changed
        var errorDescription: String? { "It changed on the server since the preview, so it was left as it is. Compare again." }
    }

    /// 9.6.2: the server's side, looked at again right before a file there is
    /// replaced, made or deleted. Only this Mac's side was; what somebody else
    /// had put there since the preview was written over. The list of a big
    /// folder serves the files of the next few seconds, so a thousand files
    /// aren't listed a thousand times; a smaller one is asked for each. A second try always asks again: the first may
    /// have got there without an answer, or somebody else may have the name by
    /// now, and a file of the same size is no proof of which.
    fileprivate actor There {
        private let client: any RemoteClient
        private var lists: [String: (listing: RemoteDirectoryListing?, at: ContinuousClock.Instant)] = [:]
        private var tried = Set<String>()
        private static let fresh: Duration = .seconds(5), big = 200

        init(_ client: any RemoteClient) { self.client = client }

        func check(_ path: String, is expected: Entry?) async throws {
            let folder = (path as NSString).deletingLastPathComponent
            let isAgain = !tried.insert(path).inserted
            let listing: RemoteDirectoryListing?
            if !isAgain, let known = lists[folder], (known.listing?.items.count ?? 0) > Self.big, known.at.duration(to: .now) < Self.fresh {
                listing = known.listing
            } else {
                // No folder: the upload makes it.
                do { listing = try await client.listDirectory(folder) } catch RemoteError.notFound { listing = nil }
                lists[folder] = (listing, .now)
            }
            // The name is compared as text: a server may keep Hangul in pieces.
            let item = listing?.items.first { $0.path == path }
            // A list that was cut short doesn't say that a name is free.
            if item == nil, let listing, !listing.complete { throw RemoteChange.changed }
            if item?.isFolder == true { throw RemoteChange.changed }
            guard RemoteSync.isAsCompared(item.map { Entry(size: $0.size, modified: $0.modified) }, expected) else { throw RemoteChange.changed }
        }
    }

    /// Pure: the server's file is the one of the comparison.
    static func isAsCompared(_ now: Entry?, _ then: Entry?) -> Bool {
        guard let now, let then else { return now == nil && then == nil }
        guard now.size == then.size else { return false }
        guard let new = now.modified, let old = then.modified else { return true }
        return abs(new.timeIntervalSince(old)) < 1
    }

    /// The local file is looked at again right before it is read, replaced or
    /// deleted: it must still be the one that was compared. Returns what a
    /// download left here.
    private static func carryOut(_ operation: Operation, of review: Review, client: any RemoteClient, there: There,
                                 moved: @escaping @Sendable (Int64) -> Void) async throws -> Entry? {
        let path = operation.path, root = review.root
        try root.checkSelection()
        guard let remote = RemotePath.validatedJoin(review.context.remoteFolder, relative: path) else {
            throw RemoteSyncLocalRoot.Failure.unsafePath
        }
        let expected = review.sides.local[path], version = review.versions[path]
        switch operation {
        case .upload:
            let snapshot = try root.snapshotForUpload(path, expected: version)
            defer { withExtendedLifetime(snapshot) {} }
            try await there.check(remote, is: review.sides.remote[path])
            try Task.checkCancellation()
            try await client.upload(snapshot.file, to: remote, moved: moved)
        case .download:
            try root.checkDownloadDestination(path, expected: expected, reviewedVersion: version)
            let stage = try root.makeDownloadStage()
            defer { try? FileManager.default.removeItem(at: stage) }
            let temporary = stage.appendingPathComponent("download")
            try await client.download(remote, to: temporary, moved: moved)
            try Task.checkCancellation()
            return try root.commitDownload(temporary, relativePath: path, expected: expected, reviewedVersion: version)
        case .deleteRemote:
            try await there.check(remote, is: review.sides.remote[path])
            try Task.checkCancellation()
            try root.checkSelection()
            _ = try root.matchingFile(path, expected: nil)
            try await client.delete(remote)
        case .deleteLocal:
            try root.trashReviewedFile(path, expected: version)
        }
        return nil
    }

    /// The server is gone, or the local folder is another one now.
    private static func endsAll(_ error: Error) -> Bool {
        if case .rootChanged? = error as? RemoteSyncLocalRoot.Failure { return true }
        return RemoteError.isOutOfReach(error)
    }

    // MARK: Both sides

    private static let listingLimit = 20_000

    /// "Reading 1,204 items…", of both sides together.
    private struct Found: Sendable {
        private let counts = AOMLocked((here: 0, there: 0))
        private let verb: String
        private let line: AOMJobLine

        init(_ verb: String, _ line: AOMJobLine) { (self.verb, self.line) = (verb, line) }

        func here(_ count: Int) { say { $0.here = count } }
        func there(_ count: Int) { say { $0.there = count } }

        private func say(_ change: (inout (here: Int, there: Int)) -> Void) {
            let sum = counts.withValue { counts -> Int in
                change(&counts)
                return counts.here + counts.there
            }
            line.report(AOMJobProgress(verb, done: Int64(sum), unit: .items))
        }
    }

    fileprivate struct LocalScan: Sendable {
        let entries: [String: Entry]
        let versions: [String: RemoteSyncLocalRoot.FileVersion]
        let complete: Bool
        let invalid: Int
        let symlinks: Int
        let notVerified: Int
        let unreadable: Int
    }

    fileprivate struct Sides: Sendable {
        let local: [String: Entry]
        let remote: [String: Entry]
        let localComplete: Bool
        let remoteComplete: Bool
        let unsafeCount: Int
        let reasons: [String]

        init(_ here: LocalScan, _ there: RemoteListing) {
            local = here.entries
            remote = Self.entries(there)
            localComplete = here.complete
            remoteComplete = there.complete
            unsafeCount = here.invalid + here.symlinks + here.notVerified + there.skippedUnsafeCount
            reasons = RemoteSync.reasons(here, there, hidden: there.items.count - remote.count)
        }

        /// Hidden files stay out of both sides.
        static func entries(_ listing: RemoteListing) -> [String: Entry] {
            listing.items.filter { RemoteSyncLocalRoot.includesInPreview($0.key) }.mapValues { Entry(size: $0.size, modified: $0.modified) }
        }
    }

    /// Paths of unsupported shape or ambiguous spelling are not silently
    /// converted into inferred deletions.
    private static func scan(_ root: RemoteSyncLocalRoot, isStopped: () -> Bool, found: (Int) -> Void) throws -> LocalScan {
        let scan = BackupEngine.scanReport(root.folder, rejectingSymlinks: true, isCancelled: isStopped, found: found)
        if scan.stopped { throw CancellationError() }
        let visible = scan.entries.filter { RemoteSyncLocalRoot.includesInPreview($0.key) }
        let candidates = visible.filter { RemotePath.syncRelativePath($0.key) != nil }
            .mapValues { Entry(size: $0.size, modified: $0.modified) }
        let versions = try root.previewVersions(candidates)
        let invalid = visible.count - candidates.count
        let unverified = candidates.count - versions.count
        return LocalScan(entries: candidates.filter { versions[$0.key] != nil }, versions: versions,
                         complete: scan.complete && invalid == 0 && unverified == 0 && scan.skippedSymlinks == 0,
                         invalid: invalid, symlinks: scan.skippedSymlinks, notVerified: unverified, unreadable: scan.unreadable.count)
    }

    private static func reasons(_ local: LocalScan, _ remote: RemoteListing, hidden: Int) -> [String] {
        var reasons: [String] = []
        if remote.skippedUnsafeCount > 0 {
            reasons.append("\(remote.skippedUnsafeCount) · unsafe or ambiguous server entries. Check server folder names and preview again.")
        }
        if local.invalid > 0 { reasons.append("\(local.invalid) · unsupported local paths. Check the local names and preview again.") }
        if local.symlinks > 0 { reasons.append("\(local.symlinks) · local symbolic links. Move the links outside the sync folder or choose a different folder.") }
        if local.notVerified > 0 { reasons.append("\(local.notVerified) · local files changed or could not be verified. Check access and preview again.") }
        if local.unreadable > 0 { reasons.append("\(local.unreadable) · unreadable local locations. Check folder access and preview again.") }
        if hidden > 0 { reasons.append("\(hidden) · hidden server entries outside the sync scope") }
        return reasons
    }

    private static func reasons(_ plan: FileSyncPlanner.Plan) -> [String] {
        var reasons: [String] = []
        if plan.nameAliasCount > 0 {
            reasons.append("\(plan.nameAliasCount) · names collide on this volume. Rename one copy and preview again.")
        }
        if plan.unverifiedVersionCount > 0 {
            reasons.append("\(plan.unverifiedVersionCount) · file versions couldn't be verified. Check modification dates on both sides before syncing.")
        }
        return reasons
    }
}
