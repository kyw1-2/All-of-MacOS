import AppKit
import Combine
import Darwin

// 7.23 (DeepSeek design reference 2026-11-25 §2.6, Transmit's dual pane and
// transfer queue, the reduced scope the report proposes): two folders side
// by side, drag between them to copy (⌘ while dropping moves), a name that
// is taken asks Replace / Keep Both / Skip. 9.3 (U1): each drop is a task that
// asks in its own row, can be stopped inside a big file, says why an item failed
// and tries just those again. A replaced file goes to the Trash first, never
// overwritten in place.

public enum FilesConflictChoice: String, CaseIterable, Identifiable {
    case replace, keepBoth, skip
    public var title: String {
        switch self {
        case .replace: "Replace"
        case .keepBoth: "Keep Both"
        case .skip: "Skip"
        }
    }
}

public enum FilesDualPanePlan {
    /// Pure: the names in `sources` already taken in the destination.
    public static func conflicts(_ sources: [URL], in folder: URL, exists: (URL) -> Bool) -> [String] {
        sources.map(\.lastPathComponent).filter { exists(folder.appendingPathComponent($0)) }
    }

    /// Pure: where one item goes, or nil when it is skipped.
    public static func destination(for source: URL, in folder: URL, choice: FilesConflictChoice?, exists: (URL) -> Bool) -> URL? {
        let plain = folder.appendingPathComponent(source.lastPathComponent)
        guard exists(plain) else { return plain }
        switch choice ?? .keepBoth {
        case .replace: return plain
        case .keepBoth: return FilesNaming.uniqueDestination(for: source.lastPathComponent, in: folder, exists: exists)
        case .skip: return nil
        }
    }

    public enum Obstacle: Equatable {
        case sameFolder, insideSelection
    }

    /// A destination, read once for a whole selection. 9.2 (re-review 10-14): its
    /// path, each file's and each file's folder's were worked out for every file.
    struct Route {
        private let to: String
        private let names: Set<String>
        private var leadsBack: [URL: Bool] = [:]

        init(into folder: URL) {
            let path = folder.standardizedFileURL.path
            to = path
            names = Set(path.split(separator: "/").map(String.init))
        }

        mutating func obstacle(_ source: URL) -> Obstacle? {
            let parent = source.deletingLastPathComponent()
            let same = leadsBack[parent] ?? (parent.standardizedFileURL.path == to)
            leadsBack[parent] = same
            if same { return .sameFolder }
            // A folder the destination is in is one of the names in its path.
            let name = source.lastPathComponent
            guard names.contains(name) || ["/", ".", "..", ""].contains(name) else { return nil }
            let from = source.standardizedFileURL.path
            return to == from || to.hasPrefix(from.hasSuffix("/") ? from : from + "/") ? .insideSelection : nil
        }
    }

    /// What a drop asks in its row before it starts, when names are taken.
    static func question(_ taken: [String], in folder: URL) -> AOMJobQuestion {
        question(taken, in: folder.lastPathComponent, detail: "Replace moves the old \(taken.count == 1 ? "one" : "ones") to the Trash.")
    }

    /// The same for any place files go to. `detail`: what becomes of the old ones.
    public static func question(_ taken: [String], in place: String, detail: String) -> AOMJobQuestion {
        let first = taken.first ?? ""
        return AOMJobQuestion(taken.count == 1 ? "“\(first)” is already in \(place)." : "“\(first)” and \(taken.count - 1) more are already in \(place).",
                              detail: detail, choices: FilesConflictChoice.allCases.map { .init($0.rawValue, $0.title) })
    }

    /// Validate a whole selection before offering a transfer. Silently dropping
    /// just one folder from a multi-item Move leaves the user guessing.
    public static func firstObstacle(_ sources: [URL], into folder: URL) -> Obstacle? {
        var route = Route(into: folder)
        for source in sources {
            if let issue = route.obstacle(source) { return issue }
        }
        return nil
    }

    static func isNoOp(_ source: URL, into folder: URL) -> Bool {
        firstObstacle([source], into: folder) != nil
    }

    /// Questions to the disk before a transfer, in turn and away from the main
    /// thread. 9.2 (re-review 10-19): on a server each file is one, and AOM
    /// stood still until all were answered. They block, so they don't take one
    /// of Swift's few threads.
    static let disk = DispatchQueue(label: "AOM.FilesPane.plan", qos: .userInitiated)

    struct Review: Sendable {
        var taken: [String]
        var reviewed: [String: String]
        var sources: [Data: AOMFileSlot.Stamp]
        var destinations: [String: AOMFileSlot.Stamp]
        var folderIdentity: String?
    }

    /// Directory identity (not mtime, which changes as the batch progresses).
    static func directoryIdentity(_ folder: URL) -> String? {
        var info = stat()
        guard stat(folder.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return nil }
        return "\(info.st_dev):\(info.st_ino)"
    }

    /// Pin what is on the disk when the first conflict question is prepared,
    /// not when its answer eventually arrives.
    static func review(_ sources: [URL], in folder: URL) -> Review {
        let directory = directoryIdentity(folder)
        let taken = conflicts(sources, in: folder) { FolderRulesSafety.exists($0.path) }
        var reviewed: [String: String] = [:], destinations: [String: AOMFileSlot.Stamp] = [:]
        for name in Set(taken) {
            let url = folder.appendingPathComponent(name)
            reviewed[name] = FileTools.anyIdentity(url)
            destinations[name] = AOMFileSlot.stamp(url.path)
        }
        var sourceVersions: [Data: AOMFileSlot.Stamp] = [:]
        for source in sources { sourceVersions[Data(source.path.utf8)] = AOMFileSlot.stamp(source.path) }
        return Review(taken: taken, reviewed: reviewed, sources: sourceVersions, destinations: destinations,
                      folderIdentity: directory == directoryIdentity(folder) ? directory : nil)
    }

    static func lookUpReviewed(_ sources: [URL], in folder: URL, _ answer: @escaping @MainActor (Review) -> Void) {
        disk.async {
            let reviewed = review(sources, in: folder)
            AOMMain.async { answer(reviewed) }
        }
    }

    /// The names in `sources` taken in `folder`, and what has each of them now.
    public static func lookUp(_ sources: [URL], in folder: URL,
                              _ answer: @escaping @MainActor (_ taken: [String], _ reviewed: [String: String]) -> Void) {
        lookUpReviewed(sources, in: folder) { answer($0.taken, $0.reviewed) }
    }
}

/// One item of a drop.
public struct FilesTransferJob: Equatable {
    public enum Outcome: Equatable { case done, skipped, stopped, failed(String) }

    public let source: URL
    public let folder: URL
    public let move: Bool
    /// Shared by the drop. Replacing one folder must never take another
    /// selected source to the Trash with it.
    let sourceFolders: Set<URL>
    public var choice: FilesConflictChoice?
    var reviewedDestination: String?
    /// 7.53.7 (A20): the source as it was chosen (device, inode, kind,
    /// modification). A different file under the same name is not moved or
    /// copied over anything; nil (older callers) is not checked.
    var sourceIdentity: String? = nil
    var sourceVersion: AOMFileSlot.Stamp? = nil
    var destinationVersion: AOMFileSlot.Stamp? = nil
    var folderIdentity: String? = nil
    var isPinnedReview = false

    /// A move on one disk gives it another name, and copies nothing.
    var isRenamed: Bool {
        var from = stat(), to = stat()
        return move && lstat(source.path, &from) == 0 && stat(folder.path, &to) == 0 && from.st_dev == to.st_dev
    }

    /// A collision is not itself permission to trash anything. In particular,
    /// Keep Both can race a new copy, and Replace may cover only part of a batch.
    func mayReplace(current: String?, sourceIdentity: String?) -> Bool {
        guard choice == .replace, let current, let sourceIdentity else { return false }
        return current == reviewedDestination && current != sourceIdentity
    }

    /// The destination can be a *parent* of the source: e.g. copying
    /// Photos/Photos to the folder containing Photos. Check the route as
    /// selected and its real parents (aliases and case-insensitive volumes).
    /// Only the transfer worker does these lookups, never the UI thread.
    func replacementPreservesSources(at destination: URL) -> Bool {
        var target = stat()
        guard !sourceFolders.isEmpty, lstat(destination.path, &target) == 0 else { return false }
        let kind = target.st_mode & S_IFMT
        guard kind == S_IFDIR || kind == S_IFLNK else { return true }
        let targetPath = destination.standardizedFileURL.path
        var checked = Set<String>()
        for folder in sourceFolders {
            for start in [folder.standardizedFileURL, folder.resolvingSymlinksInPath().standardizedFileURL] {
                var parent = start
                while checked.insert(parent.path).inserted {
                    var info = stat()
                    guard parent.path != targetPath, lstat(parent.path, &info) == 0,
                          info.st_dev != target.st_dev || info.st_ino != target.st_ino else { return false }
                    if parent.path == "/" { break }
                    parent.deleteLastPathComponent()
                }
            }
        }
        return true
    }
}

@MainActor
public final class FilesTransferQueue: ObservableObject {
    public static let shared = FilesTransferQueue()

    /// What was dropped once.
    struct Drop {
        var sources: [URL]
        let folder: URL
        let move: Bool
        /// Of all that was dropped, for a retry of some of it too.
        let sourceFolders: Set<URL>
        /// The sources as they are when it is queued, with the answer for the
        /// names that are taken.
        var items: [FilesTransferJob] = []
        var done: String { move ? "moved" : "copied" }
    }

    /// The window's rows, one for each drop: those under way, and those that
    /// ended until the next drop.
    @Published public private(set) var tasks: [AOMJob] = []
    /// Brings up the window, from a row of the list.
    public var open: (() -> Void)?
    private var waiting: [(task: AOMJob, drop: Drop)] = []
    private var working: AOMJob?
    private let trash: @Sendable (URL) throws -> Void

    public nonisolated static let toTrash: @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }

    init(trash: @escaping @Sendable (URL) throws -> Void = FilesTransferQueue.toTrash) { self.trash = trash }

    /// Copies or moves what was dropped, after those before it.
    public func add(_ sources: [URL], to folder: URL, move: Bool) {
        start(Drop(sources: sources, folder: folder, move: move, sourceFolders: Set(sources.map { $0.deletingLastPathComponent() })))
    }

    /// Names that are taken are asked about first; that keeps nothing else
    /// waiting. `old`: the row whose place it takes.
    private func start(_ drop: Drop, inPlaceOf old: AOMJob? = nil) {
        let task = AOMJobs.shared.start(.transfer, "\(drop.move ? "Move" : "Copy") \(AOMJobUnit.items.titled(drop.sources.count)) to \(drop.folder.lastPathComponent)",
                                        AOMJobProgress("Checking the destination"))
        task.onOpen = open
        task.onStop = { [weak self, weak task] in
            // The one at work hears of it by itself.
            guard let self, let task, self.working !== task else { return }
            self.waiting.removeAll { $0.task === task }
            task.end(.counted(0, of: drop.sources.count, drop.done, isStopped: true))
        }
        task.onLetGo = { [weak self, weak task] in
            guard let self, self.working === task else { return }
            self.working = nil
            self.runNext()
        }
        tasks.add(task, inPlaceOf: old)
        FilesDualPanePlan.lookUpReviewed(drop.sources, in: drop.folder) { review in
            guard !task.state.isEnded else { return }
            guard !review.taken.isEmpty else { return self.enqueue(task, drop, choice: nil, review: review) }
            var question = FilesDualPanePlan.question(review.taken, in: drop.folder)
            let conflictReview = FileConflictReview(sources: drop.sources, folder: drop.folder, review: review)
            question.choices = [FilesConflictChoice.keepBoth, .skip, .replace].map { .init($0.rawValue, $0.title) }
            task.ask(question, conflictReview: conflictReview) { answer in
                self.enqueue(task, drop, choice: FilesConflictChoice(rawValue: answer), review: review)
            }
        }
    }

    /// Takes a row away. What its task has done stays.
    public func close(_ task: AOMJob) {
        tasks.removeAll { $0 === task }
        task.dismiss()
    }

    /// The window came back.
    public func tidy() { tasks.tidy() }

    /// Keep the first disk review while the conflict question is on screen.
    private func enqueue(_ task: AOMJob, _ drop: Drop, choice: FilesConflictChoice?, review: FilesDualPanePlan.Review) {
        FilesDualPanePlan.disk.async {
            var drop = drop
            drop.items = Self.reviewedBatch(drop.sources, to: drop.folder, move: drop.move, choice: choice, review: review,
                                            reviewed: review.reviewed, sourceFolders: drop.sourceFolders)
            AOMMain.async { [drop] in
                guard !task.state.isEnded else { return }
                if self.working != nil { task.wait() }
                self.waiting.append((task, drop))
                self.runNext()
            }
        }
    }

    /// `sourceFolders`: of what was dropped with them.
    public nonisolated static func batch(_ sources: [URL], to folder: URL, move: Bool, choice: FilesConflictChoice?,
                                         reviewed: [String: String] = [:], sourceFolders: Set<URL> = []) -> [FilesTransferJob] {
        let review = FilesDualPanePlan.review(sources, in: folder)
        var route = FilesDualPanePlan.Route(into: folder)
        let permitted = sources.filter { route.obstacle($0) == nil }
        return reviewedBatch(permitted, to: folder, move: move, choice: choice, review: review, reviewed: reviewed,
                             sourceFolders: sourceFolders.union(sources.map { $0.deletingLastPathComponent() }))
    }

    nonisolated static func reviewedBatch(_ sources: [URL], to folder: URL, move: Bool, choice: FilesConflictChoice?,
                                          review: FilesDualPanePlan.Review, reviewed: [String: String],
                                          sourceFolders: Set<URL> = []) -> [FilesTransferJob] {
        let sourceFolders = sourceFolders.union(sources.map { $0.deletingLastPathComponent() })
        return sources.map { source in
            let version = review.sources[Data(source.path.utf8)]
            let identity = version.map { "\($0.device):\($0.file):\($0.kind):\($0.seconds).\($0.nanoseconds)" }
            return FilesTransferJob(source: source, folder: folder, move: move, sourceFolders: sourceFolders, choice: choice,
                                    reviewedDestination: choice == .replace ? reviewed[source.lastPathComponent] : nil,
                                    sourceIdentity: identity, sourceVersion: version,
                                    destinationVersion: choice == .replace ? review.destinations[source.lastPathComponent] : nil,
                                    folderIdentity: review.folderIdentity, isPinnedReview: true)
        }
    }

    private func runNext() {
        guard working == nil, !waiting.isEmpty else { return }
        let (task, drop) = waiting.removeFirst()
        working = task
        task.activeFileLocations = drop.items.map(\.source) + [drop.folder]
        task.begin()
        let line = task.line, trash = trash
        Task.detached(priority: .userInitiated) {
            let result = Self.run(drop.items, isCancelled: { line.isStopped }, report: { line.report($0) }, trash: trash) { item in
                AOMMain.async { self.changed(item.move ? [item.folder, item.source.deletingLastPathComponent()] : [item.folder]) }
            }
            await MainActor.run { self.finish(task, drop, result) }
        }
    }

    private func finish(_ task: AOMJob, _ drop: Drop, _ result: Result) {
        if !result.made.isEmpty || !result.failures.isEmpty {
            FilesActivityLog.shared.record("\(drop.move ? "Moved" : "Copied") \(AOMJobUnit.items.count(Int64(result.made.count))) to \(drop.folder.lastPathComponent)",
                                           tool: "Two-Pane Browser", files: result.made,
                                           failures: result.failures.map { .init(url: $0.source, reason: $0.reason) })
        }
        // It was let go; the next one is under way.
        guard working === task else { return }
        working = nil
        if !result.failures.isEmpty {
            // Names are looked up again, and a Replace is asked for again.
            var again = drop
            again.sources = result.failures.map(\.source)
            task.onRetry = { [weak self, weak task, again] in self?.start(again, inPlaceOf: task) }
        }
        task.showInFinder(result.leftovers.isEmpty ? result.made : result.leftovers, in: drop.folder)
        task.end(result.end(of: drop.items.count, drop.done))
        runNext()
    }

    /// What came of a drop.
    struct Result {
        var made: [URL] = []
        var skipped = 0
        var failures: [(source: URL, reason: String)] = []
        /// 7.53.7 (A21): where an item was left when a replace could not be
        /// undone cleanly.
        var leftovers: [URL] = []
        var isStopped = false

        func end(of count: Int, _ done: String) -> AOMJobEnd {
            .counted(made.count, of: count, done, unit: .items, skipped: skipped, isStopped: isStopped,
                     failures: failures.map { AOMJobFailure($0.source.lastPathComponent, $0.reason) })
        }
    }

    /// One drop's items in turn; one that fails doesn't stop the rest. Blocking.
    nonisolated static func run(_ items: [FilesTransferJob], isCancelled: () -> Bool = { false }, report: (AOMJobProgress) -> Void = { _ in },
                                trash: (URL) throws -> Void = FilesTransferQueue.toTrash, did: (FilesTransferJob) -> Void = { _ in }) -> Result {
        var result = Result()
        let verb = items.first?.move == true ? "Moving" : "Copying"
        report(AOMJobProgress("Reading"))
        let sizes = items.map { item in item.isRenamed ? 0 : (try? AOMFileCopy.size(of: item.source, isCancelled: isCancelled)) ?? 0 }
        var tally = AOMJobTally(bytes: sizes.reduce(0, +), items: items.count)
        for (number, item) in items.enumerated() {
            if isCancelled() { result.isStopped = true; break }
            func say() {
                report(AOMJobProgress(verb, done: Int64(number + 1), total: Int64(items.count), unit: .items, part: tally.part,
                                      detail: item.source.lastPathComponent))
            }
            tally.next(sizes[number])
            say()
            let came = transfer(item, isCancelled: isCancelled, copied: { tally.add($0); say() }, verifying: {
                report(AOMJobProgress("Checking the copy", done: Int64(number + 1), total: Int64(items.count),
                                      unit: .items, part: tally.part, detail: item.source.lastPathComponent))
            }, trash: trash)
            if let made = came.made { result.made.append(made) }
            if let left = came.leftover { result.leftovers.append(left) }
            switch came.outcome {
            case .done: break
            case .skipped: result.skipped += 1
            case .stopped: result.isStopped = true
            case .failed(let reason): result.failures.append((item.source, reason))
            }
            did(item)
            if result.isStopped { break }
        }
        return result
    }

    /// A folder's contents changed; its URL is the object.
    public static let didFinish = Notification.Name("AOMFilesTransferDidFinish")

    private var unannounced = Set<URL>()
    private var announcedAt = -TimeInterval.infinity
    private var announces = false
    static let announcementGap: TimeInterval = 0.5

    /// 9.2: said at once, and then twice a second at most while more finish. A
    /// pane reads its whole folder again each time, and copying a thousand
    /// files said so a thousand times.
    func changed(_ folders: [URL]) {
        unannounced.formUnion(folders.map(\.standardizedFileURL))
        guard !announces else { return }
        let wait = announcedAt + Self.announcementGap - ProcessInfo.processInfo.systemUptime
        guard wait > 0 else { announce(); return }
        announces = true
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            MainActor.assumeIsolated {
                self.announces = false
                self.announce()
            }
        }
    }

    private func announce() {
        announcedAt = ProcessInfo.processInfo.systemUptime
        let folders = unannounced
        unannounced = []
        for folder in folders { NotificationCenter.default.post(name: Self.didFinish, object: folder) }
    }

    public nonisolated static func perform(_ job: FilesTransferJob, trash: (URL) throws -> Void = FilesTransferQueue.toTrash) -> FilesTransferJob.Outcome {
        transfer(job, trash: trash).outcome
    }

    /// One item's transfer: what came of it, the new item, and where one was
    /// left if a replace couldn't be put back cleanly (A21). What is copied gets
    /// its name when it is whole, so stopping it leaves nothing half-way.
    /// `rename`: false for another disk, as `AOMFileCopy.rename`.
    nonisolated static func transfer(_ job: FilesTransferJob, isCancelled: () -> Bool = { false }, copied: (Int64) -> Void = { _ in },
                                     verifying: () -> Void = {}, rename: (URL, URL) throws -> Bool = AOMFileCopy.rename,
                                     trash: (URL) throws -> Void = FilesTransferQueue.toTrash)
        -> (outcome: FilesTransferJob.Outcome, made: URL?, leftover: URL?) {
        let exists: (URL) -> Bool = { FolderRulesSafety.exists($0.path) }
        guard !isCancelled() else { return (.stopped, nil, nil) }
        guard exists(job.source) else { return (.failed("it no longer exists"), nil, nil) }
        // 7.53.7 (A20): the file waiting under this name must still be the
        // one that was chosen.
        let identity = FileTools.anyIdentity(job.source)
        let sourceParent = job.source.deletingLastPathComponent()
        let sourceParentIdentity = FilesDualPanePlan.directoryIdentity(sourceParent)
        let expectedFolder = job.isPinnedReview ? job.folderIdentity : FilesDualPanePlan.directoryIdentity(job.folder)
        guard let expectedFolder, FilesDualPanePlan.directoryIdentity(job.folder) == expectedFolder else {
            return (.failed("The destination folder changed or could not be verified. Choose it again."), nil, nil)
        }
        let heldFolder = Darwin.open(job.folder.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard heldFolder >= 0 else { return (.failed("The destination folder could not be opened."), nil, nil) }
        defer { Darwin.close(heldFolder) }
        var heldInfo = stat()
        guard fstat(heldFolder, &heldInfo) == 0, "\(heldInfo.st_dev):\(heldInfo.st_ino)" == expectedFolder else {
            return (.failed("The destination folder changed. Choose it again."), nil, nil)
        }
        func stillFolder() -> Bool { FilesDualPanePlan.directoryIdentity(job.folder) == expectedFolder }
        if job.isPinnedReview, job.sourceVersion == nil || AOMFileSlot.stamp(job.source.path) != job.sourceVersion {
            return (.failed("The source changed after you chose it. Retry takes it as it is now."), nil, nil)
        }
        if let chosen = job.sourceIdentity, identity != chosen {
            return (.failed("The source changed after you chose it. Retry takes it as it is now."), nil, nil)
        }
        // Resolve the actual directory route before touching either side. An
        // alias into a selected folder must not be recursively copied into itself.
        if AOMFileSlot.stamp(job.source.path)?.kind == S_IFDIR {
            let from = job.source.resolvingSymlinksInPath().standardizedFileURL.path
            let target = job.folder.resolvingSymlinksInPath().standardizedFileURL.path
            guard target != from, !target.hasPrefix(from.hasSuffix("/") ? from : from + "/") else {
                return (.failed("The destination is inside the source."), nil, nil)
            }
        }
        guard let destination = FilesDualPanePlan.destination(for: job.source, in: job.folder, choice: job.choice, exists: exists) else {
            return (.skipped, nil, nil)
        }
        let replaces = exists(destination)
        if replaces {
            if job.choice == .replace, !job.replacementPreservesSources(at: destination) {
                return (.failed("A source folder may be affected. Retry with Keep Both."), nil, nil)
            }
            // Recheck the exact reviewed identity after the ancestry walk.
            guard job.mayReplace(current: FileTools.anyIdentity(destination), sourceIdentity: identity),
                  !job.isPinnedReview || (job.destinationVersion != nil && AOMFileSlot.stamp(destination.path) == job.destinationVersion) else {
                return (.failed("Destination changed or could not be verified. Try again to review it."), nil, nil)
            }
        }
        // 7.53.6 (Astra 7.53.5 review): the new item is put next to the old one
        // first. A copy that fails (a full disk, a file that can't be read)
        // leaves the original where it was — before, the original was already in
        // the Trash by then.
        let staging = stagingURL(for: destination)
        guard !exists(staging) else { return (.failed("The prepared item's name was already taken."), nil, nil) }
        var isMoved = false
        var stagedVersion: AOMFileSlot.Stamp?
        /// If the chosen directory was renamed while we worked, its held
        /// descriptor tells where the prepared item really is. Never clean up
        /// a similarly named item in the replacement directory.
        func recoveryStage() -> URL? {
            if stillFolder() { return staging }
            var bytes = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            let found = bytes.withUnsafeMutableBytes { Darwin.fcntl(heldFolder, F_GETPATH, $0.baseAddress!) }
            guard found == 0 else { return nil }
            let parent = bytes.withUnsafeBufferPointer {
                URL(fileURLWithFileSystemRepresentation: $0.baseAddress!, isDirectory: true, relativeTo: nil)
            }
            guard FilesDualPanePlan.directoryIdentity(parent) == expectedFolder else { return nil }
            return parent.appendingPathComponent(staging.lastPathComponent)
        }
        func observedStage() -> AOMFileSlot.Stamp? { recoveryStage().flatMap { AOMFileSlot.stamp($0.path) } }
        func unstagePrepared() -> URL? {
            guard let actual = recoveryStage(), exists(actual) else { return nil }
            if let stagedVersion, AOMFileSlot.stamp(actual.path) != stagedVersion { return actual }
            if isMoved, stagedVersion == nil || sourceParentIdentity == nil ||
                FilesDualPanePlan.directoryIdentity(sourceParent) != sourceParentIdentity { return actual }
            return unstage(actual, move: isMoved, source: job.source)
        }
        /// What a move to another disk copies: a folder with all that is in it.
        var original: FolderCompare.TreeSignature?
        var originalVersion: AOMFileSlot.Stamp?
        func failed(_ reason: String) -> (FilesTransferJob.Outcome, URL?, URL?) {
            let left = unstagePrepared()
            return (.failed(sentence(reason) + (replaces ? " Nothing was replaced." : "") + leftoverNote(left)
                + (isMoved && left == nil && !exists(job.source) ? " Check the original destination folder for “\(staging.lastPathComponent)”." : "")), nil, left)
        }
        do {
            guard stillFolder(), let sourceBefore = AOMFileSlot.stamp(job.source.path),
                  !job.isPinnedReview || sourceBefore == job.sourceVersion else {
                return (.failed("The source or destination changed. Choose it again."), nil, nil)
            }
            if job.move, !replaces, try rename(job.source, destination) {
                guard stillFolder(), AOMFileSlot(destination).stamp?.isCopy(sourceBefore) == true else {
                    return (.failed("The move's destination could not be verified. Check the chosen folders."), nil, nil)
                }
                return (.done, destination, nil)
            }
            if job.move, replaces {
                isMoved = try rename(job.source, staging)
                if isMoved {
                    guard let moved = observedStage(), moved.isCopy(sourceBefore) else {
                        return (.failed("The moved item could not be verified. Check the prepared item in the original destination folder."), nil, recoveryStage())
                    }
                    stagedVersion = moved
                }
            }
            if !isMoved {
                if job.move {
                    originalVersion = AOMFileSlot.stamp(job.source.path)
                    original = FolderCompare.treeSignature(job.source, check: .original, isCancelled: isCancelled)
                    if isCancelled() { throw CancellationError() }
                    guard let originalVersion, original != nil, AOMFileSlot.stamp(job.source.path) == originalVersion,
                          !job.isPinnedReview || originalVersion == job.sourceVersion else {
                        return (.failed("The source could not be fully checked."), nil, nil)
                    }
                }
                try AOMFileCopy.item(at: job.source, to: staging, isCancelled: isCancelled, copied: copied)
                stagedVersion = observedStage()
            }
        } catch is CancellationError {
            return (.stopped, nil, unstagePrepared())
        } catch {
            // An exclusive-name collision may be another process's item. It
            // was not ours to remove, even though the stage name was just free.
            if (error as? CocoaError)?.code == .fileWriteFileExists || (error as? POSIXError)?.code == .EEXIST {
                return (.failed("The prepared item's name was taken; it was left alone."), nil, nil)
            }
            return failed(FilesFileActions.reason(error))
        }
        if isCancelled() { return (.stopped, nil, unstagePrepared()) }
        guard stillFolder(), let stagedVersion, observedStage() == stagedVersion else {
            return failed("The destination folder or prepared item changed while the copy was prepared.")
        }
        let prepared = job.move && !isMoved ? AOMFileSlot(staging).stamp : nil
        let preparedTree = prepared == nil ? nil : FolderCompare.treeSignature(staging, check: .copy, isCancelled: isCancelled)
        if isCancelled() { return (.stopped, nil, unstagePrepared()) }
        if job.move && !isMoved && preparedTree == nil { return failed("The copy could not be fully checked.") }
        if replaces {
            // 7.53.7 (A19): preparing a large item takes time. The item
            // that goes to the Trash must still be the one reviewed.
            guard stillFolder(), observedStage() == stagedVersion, FileTools.anyIdentity(destination) == job.reviewedDestination,
                  !job.isPinnedReview || AOMFileSlot.stamp(destination.path) == job.destinationVersion else {
                return failed("The file in the destination changed while the copy was prepared.")
            }
            // Replace: the reviewed item goes to the Trash, so Put Back works.
            do { try trash(destination) } catch { return failed(FilesFileActions.reason(error)) }
        }
        do {
            guard stillFolder(), observedStage() == stagedVersion else { throw CocoaError(.fileWriteNoPermission) }
            guard try rename(staging, destination) else { throw CocoaError(.fileWriteUnknown) }
        } catch {
            guard replaces else { return failed(FilesFileActions.reason(error)) }
            let actual = recoveryStage()
            return (.failed(sentence(FilesFileActions.reason(error))
                + " The original is in the Trash (Put Back restores it)." + leftoverNote(actual)
                + (actual == nil ? " Check the original destination folder for “\(staging.lastPathComponent)”." : "")),
                    nil, actual)
        }
        // Moved to another disk: it was copied, and the original goes now, if it
        // is still what was copied.
        if job.move, !isMoved {
            let current = FolderCompare.treeSignature(job.source, check: .original, isCancelled: isCancelled)
            let published = FolderCompare.treeSignature(destination, check: .copy, isCancelled: isCancelled)
            if isCancelled() { return (.stopped, destination, nil) }
            guard stillFolder(), let prepared, AOMFileSlot(destination).stamp?.isCopy(prepared) == true, let preparedTree, published == preparedTree else {
                return (.failed("The copy changed or disappeared. The original was kept."), nil, nil)
            }
            if isCancelled() { return (.stopped, destination, nil) }
            guard let original, let originalVersion, current == original, AOMFileSlot.stamp(job.source.path) == originalVersion else {
                return (.failed("It changed while it was moved. The copy is there, and the original was kept."), destination, nil)
            }
            // Check actual contents before deleting the only original. The
            // metadata-only prepared vs published signature cannot detect
            // a same-size write or a damaged copy with dates restored.
            verifying()
            guard let publishedVersion = AOMFileSlot.stamp(destination.path),
                  let publishedIdentity = FolderCompare.treeSignature(destination, check: .original, isCancelled: isCancelled) else {
                return isCancelled() ? (.stopped, destination, nil) :
                    (.failed("The copy could not be verified. The original was kept."), destination, nil)
            }
            do {
                guard try AOMFileCopy.verifyContents(of: job.source, and: destination, isCancelled: isCancelled) else {
                    return (.failed("The published copy is not identical. The original was kept."), destination, nil)
                }
            } catch is CancellationError {
                return (.stopped, destination, nil)
            } catch {
                return (.failed("The copy could not be verified. The original was kept."), destination, nil)
            }
            // A child checked earlier in a large tree may have been edited
            // while a later child was read. Recheck both complete trees and
            // the root versions after verifying, as close to deletion as possible.
            let finalSource = FolderCompare.treeSignature(job.source, check: .original, isCancelled: isCancelled)
            let finalCopy = FolderCompare.treeSignature(destination, check: .original, isCancelled: isCancelled)
            if isCancelled() { return (.stopped, destination, nil) }
            guard stillFolder(), finalSource == original, finalCopy == publishedIdentity,
                  AOMFileSlot.stamp(job.source.path) == originalVersion,
                  AOMFileSlot.stamp(destination.path) == publishedVersion else {
                return (.failed("A file changed during verification. The original was kept."), destination, nil)
            }
            do { try FileManager.default.removeItem(at: job.source) } catch {
                return (.failed("The copy is there, but the original couldn't be removed: " + FilesFileActions.reason(error)), destination, nil)
            }
        }
        return (.done, destination, nil)
    }

    /// Other sentences follow it.
    private nonisolated static func sentence(_ reason: String) -> String {
        reason.last.map { ".!?".contains($0) } == true ? reason : reason + "."
    }
}

extension FilesTransferQueue {
    /// 7.53.6: a hidden sibling the new item is prepared at before the
    /// reviewed one goes to the Trash.
    nonisolated static func stagingURL(for destination: URL) -> URL {
        // A name has 255 bytes, and a Korean one of 80 letters has 240 of them.
        let name = destination.lastPathComponent
        return destination.deletingLastPathComponent()
            .appendingPathComponent(".aom-replacing-\(UUID().uuidString)" + (name.utf8.count > 200 ? "" : "-\(name)"))
    }

    /// Takes a prepared item back: a copy is removed, a move goes back to
    /// where it came from (only into an empty place). Returns where the item
    /// is still waiting when that couldn't be done (7.53.7, A21) — never
    /// overwriting whatever took the source's place meanwhile.
    @discardableResult
    nonisolated static func unstage(_ staging: URL, move: Bool, source: URL) -> URL? {
        let fileManager = FileManager.default
        guard FolderRulesSafety.exists(staging.path) else { return nil }
        if move {
            guard !FolderRulesSafety.exists(source.path) else { return staging }
            do { try fileManager.moveItem(at: staging, to: source); return nil } catch { return staging }
        }
        do { try fileManager.removeItem(at: staging); return nil } catch { return staging }
    }

    /// The sentence that says where an item was left, or nothing.
    nonisolated static func leftoverNote(_ left: URL?) -> String {
        guard let left else { return "" }
        return " The prepared item is kept as “\(left.lastPathComponent)” in \(left.deletingLastPathComponent().lastPathComponent); Show in Finder finds it."
    }
}

/// One side's folder, kept between launches.
public enum FilesDualPaneStore {
    public static func folder(_ side: String) -> URL {
        let key = "AOMFilesDualPane_\(side)"
        if let path = UserDefaults.standard.string(forKey: key), FileManager.default.fileExists(atPath: path) {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent(side == "left" ? "Downloads" : "Desktop", isDirectory: true)
    }

    public static func save(_ url: URL, side: String) {
        UserDefaults.standard.set(url.path, forKey: "AOMFilesDualPane_\(side)")
    }
}
