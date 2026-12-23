import AppKit
import Combine

// 7.23 (DeepSeek design reference 2026-11-25 §2.6, Transmit's dual pane and
// transfer queue, the reduced scope the report proposes): two folders side
// by side, drag between them to copy (⌘ while dropping moves), a name that
// is taken asks Replace / Keep Both / Skip, and every transfer is a row in a
// queue that says why it failed and can be tried again. A replaced file goes
// to the Trash first, never overwritten in place.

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

    /// The names in `sources` taken in `folder`, and what has each of them now.
    public static func lookUp(_ sources: [URL], in folder: URL,
                              _ answer: @escaping @MainActor (_ taken: [String], _ reviewed: [String: String]) -> Void) {
        disk.async {
            let taken = conflicts(sources, in: folder) { FileManager.default.fileExists(atPath: $0.path) }
            var reviewed: [String: String] = [:]
            for name in Set(taken) { reviewed[name] = FileTools.anyIdentity(folder.appendingPathComponent(name)) }
            AOMMain.async { [reviewed] in answer(taken, reviewed) }
        }
    }
}

/// One row of the transfer queue.
public struct FilesTransferJob: Identifiable, Equatable {
    public enum State: Equatable { case waiting, running, done, failed(String), skipped }

    public let id = UUID()
    public let source: URL
    public let folder: URL
    public let move: Bool
    /// Shared by the batch, including on a retry of one row. Replacing one
    /// folder must never take another selected source to the Trash with it.
    let sourceFolders: Set<URL>
    public var choice: FilesConflictChoice?
    var reviewedDestination: String?
    public var state: State = .waiting
    /// 7.53.7 (A20): the source as it was chosen (device, inode, kind,
    /// modification). A different file under the same name is not moved or
    /// copied over anything; nil (older callers) is not checked.
    var sourceIdentity: String? = nil
    /// 7.53.7 (A21): where an item was left when a replace could not be
    /// undone cleanly, shown in Finder from the failed row.
    public var leftover: URL? = nil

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

    /// Retry the same row, but never inherit permission to remove an item.
    public mutating func retry(choice: FilesConflictChoice?, reviewedDestination: String?, sourceIdentity: String? = nil) -> Bool {
        guard case .failed = state else { return false }
        self.choice = choice
        self.reviewedDestination = choice == .replace ? reviewedDestination : nil
        // Try Again is a new choice: the source is taken as it is now.
        if let sourceIdentity { self.sourceIdentity = sourceIdentity }
        leftover = nil
        state = .waiting
        return true
    }

    public var verb: String { move ? "Move" : "Copy" }
    public var canClear: Bool { state == .done || state == .skipped }
}

@MainActor
public final class FilesTransferQueue: ObservableObject {
    public static let shared = FilesTransferQueue()

    @Published public private(set) var jobs: [FilesTransferJob] = []
    private var working = false

    public var active: Int { jobs.filter { $0.state == .waiting || $0.state == .running }.count }
    public var failed: Int { jobs.filter { if case .failed = $0.state { return true } else { return false } }.count }

    /// Plan the entire batch before publishing it. A history limit must never
    /// discard work the user just asked for, including earlier queued batches.
    public nonisolated static func batch(_ sources: [URL], to folder: URL, move: Bool, choice: FilesConflictChoice?,
                                         reviewed: [String: String] = [:]) -> [FilesTransferJob] {
        let sourceFolders = Set(sources.map { $0.deletingLastPathComponent() })
        var route = FilesDualPanePlan.Route(into: folder)
        return sources.compactMap { source in
            guard route.obstacle(source) == nil else { return nil }
            return FilesTransferJob(source: source, folder: folder, move: move, sourceFolders: sourceFolders, choice: choice,
                                    reviewedDestination: choice == .replace ? reviewed[source.lastPathComponent] : nil,
                                    sourceIdentity: FileTools.anyIdentity(source))
        }
    }

    public func enqueue(_ sources: [URL], to folder: URL, move: Bool, choice: FilesConflictChoice?,
                        reviewed: [String: String] = [:]) {
        FilesDualPanePlan.disk.async {
            let planned = Self.batch(sources, to: folder, move: move, choice: choice, reviewed: reviewed)
            guard !planned.isEmpty else { return }
            AOMMain.async {
                self.jobs.append(contentsOf: planned)
                self.runNext()
            }
        }
    }

    /// Only the same rows Clear Finished can remove count toward the history
    /// limit. Preserve the order and IDs of pending transfers and retry rows.
    public nonisolated static func record(_ state: FilesTransferJob.State, for id: UUID, in jobs: inout [FilesTransferJob]) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        jobs[index].state = state
        let historyLimit = 200
        guard jobs[index].canClear, jobs.count > historyLimit else { return }
        var excess = jobs.lazy.filter(\.canClear).count - historyLimit
        guard excess > 0 else { return }
        jobs.removeAll { job in
            guard excess > 0, job.canClear else { return false }
            excess -= 1
            return true
        }
    }

    public func retry(_ id: UUID, choice: FilesConflictChoice?, reviewed: [String: String] = [:]) {
        guard let source = jobs.first(where: { $0.id == id })?.source else { return }
        FilesDualPanePlan.disk.async {
            let identity = FileTools.anyIdentity(source)
            AOMMain.async {
                guard let index = self.jobs.firstIndex(where: { $0.id == id }),
                      self.jobs[index].retry(choice: choice, reviewedDestination: reviewed[source.lastPathComponent],
                                             sourceIdentity: identity) else { return }
                self.runNext()
            }
        }
    }

    public func clearFinished() {
        jobs.removeAll(where: \.canClear)
    }

    /// 7.53.6 (Astra 7.53.5 review): a failed row the person gives up on
    /// can be closed; Clear Finished never takes failures with it.
    public func dismissFailed(_ id: UUID) {
        jobs.removeAll { job in
            guard job.id == id, case .failed = job.state else { return false }
            return true
        }
    }

    private func runNext() {
        guard !working, let index = jobs.firstIndex(where: { $0.state == .waiting }) else { return }
        working = true
        jobs[index].state = .running
        let job = jobs[index]
        Task.detached(priority: .userInitiated) {
            let (state, leftover) = Self.performReporting(job)
            await MainActor.run {
                if let leftover, let row = self.jobs.firstIndex(where: { $0.id == job.id }) { self.jobs[row].leftover = leftover }
                Self.record(state, for: job.id, in: &self.jobs)
                self.working = false
                self.changed(job.move ? [job.folder, job.source.deletingLastPathComponent()] : [job.folder])
                self.runNext()
            }
        }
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

    public nonisolated static func perform(_ job: FilesTransferJob, trash: (URL) throws -> Void = {
        try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
    }) -> FilesTransferJob.State {
        performReporting(job, trash: trash).state
    }

    /// The transfer, and where an item was left if a replace couldn't be
    /// put back cleanly (A21).
    nonisolated static func performReporting(_ job: FilesTransferJob, trash: (URL) throws -> Void = {
        try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
    }) -> (state: FilesTransferJob.State, leftover: URL?) {
        let fileManager = FileManager.default
        let exists: (URL) -> Bool = { fileManager.fileExists(atPath: $0.path) }
        guard exists(job.source) else { return (.failed("it no longer exists"), nil) }
        // 7.53.7 (A20): the file waiting under this name must still be the
        // one that was chosen.
        if let chosen = job.sourceIdentity, FileTools.anyIdentity(job.source) != chosen {
            return (.failed("The source changed after you chose it. Try Again to use it as it is now."), nil)
        }
        guard let destination = FilesDualPanePlan.destination(for: job.source, in: job.folder, choice: job.choice, exists: exists) else {
            return (.skipped, nil)
        }
        do {
            if exists(destination) {
                if job.choice == .replace, !job.replacementPreservesSources(at: destination) {
                    return (.failed("A source folder may be affected. Retry with Keep Both."), nil)
                }
                // Recheck the exact reviewed identity after the ancestry walk.
                guard job.mayReplace(current: FileTools.anyIdentity(destination),
                                     sourceIdentity: FileTools.anyIdentity(job.source)) else {
                    return (.failed("Destination changed or could not be verified. Try again to review it."), nil)
                }
                // 7.53.6 (Astra 7.53.5 review): the new item is put next to
                // the old one first. A copy that fails (a full disk, a file
                // that can't be read) leaves the original where it was —
                // before, the original was already in the Trash by then.
                let staging = stagingURL(for: destination)
                do {
                    if job.move { try fileManager.moveItem(at: job.source, to: staging) }
                    else { try fileManager.copyItem(at: job.source, to: staging) }
                } catch {
                    // A half-made copy is not left behind; the original stays.
                    let left = unstage(staging, move: job.move, source: job.source)
                    return (.failed(FilesFileActions.reason(error) + " Nothing was replaced." + Self.leftoverNote(left)), left)
                }
                // 7.53.7 (A19): preparing a large item takes time. The item
                // that goes to the Trash must still be the one reviewed.
                guard FileTools.anyIdentity(destination) == job.reviewedDestination else {
                    let left = unstage(staging, move: job.move, source: job.source)
                    return (.failed("The file in the destination changed while the copy was prepared. Nothing was replaced; try again to review it."
                                    + Self.leftoverNote(left)), left)
                }
                // Replace: the reviewed item goes to the Trash, so Put Back works.
                do {
                    try trash(destination)
                } catch {
                    let left = unstage(staging, move: job.move, source: job.source)
                    return (.failed(FilesFileActions.reason(error) + " Nothing was replaced." + Self.leftoverNote(left)), left)
                }
                do {
                    try fileManager.moveItem(at: staging, to: destination)
                } catch {
                    return (.failed(FilesFileActions.reason(error)
                        + " The original is in the Trash (Put Back restores it); the new copy is “\(staging.lastPathComponent)” in the same folder."),
                            staging)
                }
                return (.done, nil)
            }
            if job.move { try fileManager.moveItem(at: job.source, to: destination) }
            else { try fileManager.copyItem(at: job.source, to: destination) }
            return (.done, nil)
        } catch {
            return (.failed(FilesFileActions.reason(error)), nil)
        }
    }
}

extension FilesTransferQueue {
    /// 7.53.6: a hidden sibling the new item is prepared at before the
    /// reviewed one goes to the Trash.
    nonisolated static func stagingURL(for destination: URL) -> URL {
        destination.deletingLastPathComponent()
            .appendingPathComponent(".aom-replacing-\(UUID().uuidString.prefix(8))-\(destination.lastPathComponent)")
    }

    /// Takes a prepared item back: a copy is removed, a move goes back to
    /// where it came from (only into an empty place). Returns where the item
    /// is still waiting when that couldn't be done (7.53.7, A21) — never
    /// overwriting whatever took the source's place meanwhile.
    @discardableResult
    nonisolated static func unstage(_ staging: URL, move: Bool, source: URL) -> URL? {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: staging.path) else { return nil }
        if move {
            guard !fileManager.fileExists(atPath: source.path) else { return staging }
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
