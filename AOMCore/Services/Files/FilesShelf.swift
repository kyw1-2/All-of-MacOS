import AppKit
import Foundation

/// One file on the Drop Shelf. The shelf keeps a path, never the file: the
/// file stays where it is until the person chooses Move To.
public struct FilesShelfItem: Codable, Identifiable, Equatable {
    public var id: UUID
    public var path: String
    public var added: Date
    /// AOM received this file from an app that promised it (an image dragged
    /// out of Safari); it lives in the module's Received folder.
    public var received: Bool
    /// Absent in existing shelves. A pin belongs to this row, not the source file.
    fileprivate var pinned: Bool?
    public var isPinned: Bool { pinned == true }

    public init(id: UUID = UUID(), path: String, added: Date, received: Bool = false) {
        self.id = id
        self.path = path
        self.added = added
        self.received = received
    }

    public var url: URL { URL(fileURLWithPath: path) }
    public var name: String { FileManager.default.displayName(atPath: path) }
    public var exists: Bool { FileManager.default.fileExists(atPath: path) }
}

/// 7.12 (Codex spec NEW-1, Dropover's named shelves): one named shelf —
/// "제출 자료", "발표 준비" — with its own files. Two shelves may name the
/// same file; each keeps its own item for it.
public struct FilesShelfList: Codable, Identifiable, Equatable {
    public var id: UUID
    public var name: String
    public var pinned: Bool
    public var created: Date
    public var lastUsed: Date
    public var items: [FilesShelfItem]

    public init(id: UUID = UUID(), name: String, pinned: Bool = false, created: Date, lastUsed: Date? = nil, items: [FilesShelfItem] = []) {
        self.id = id
        self.name = name
        self.pinned = pinned
        self.created = created
        self.lastUsed = lastUsed ?? created
        self.items = items
    }
}

/// What shelves.json holds (version 2; 7.11 and earlier kept one array in shelf.json).
public struct FilesShelfLibrary: Codable, Equatable {
    public var version = 2
    public var activeID: UUID
    public var shelves: [FilesShelfList]

    public static let defaultName = "Default Shelf"

    /// Pinned first, then the most recently used (the launcher's and the menu's order).
    public var ordered: [FilesShelfList] {
        shelves.sorted { a, b in
            if a.pinned != b.pinned { return a.pinned }
            return a.lastUsed > b.lastUsed
        }
    }
}

/// The Drop Shelf's shelves, saved to
/// Application Support/AllOfMacOS/Files/shelves.json after every change so they
/// survive a relaunch. `items` and the item operations act on the active
/// shelf unless a shelf is named — an operation started on shelf A (a drop
/// whose promised files arrive late, a ZIP, a copy) finishes on A even when
/// the person has switched to B meanwhile.
@MainActor
public final class FilesShelfStore: ObservableObject {
    public static let shared = FilesShelfStore(directory: FilesStorage.directory)

    @Published public private(set) var library: FilesShelfLibrary
    /// The active shelf's items, newest first.
    @Published public private(set) var items: [FilesShelfItem]
    /// 7.3: the shelf file couldn't be read — kept aside (the shelf starts
    /// empty) or, when it couldn't be moved, nothing is saved over it.
    @Published public private(set) var problem: FocusDataProblem?
    public let fileURL: URL
    private let now: () -> Date
    private var blocksSaving = false

    /// The shelves live in `directory`/shelves.json (7.58: the 7.11
    /// shelf.json is no longer read).
    public init(directory: URL, now: @escaping () -> Date = Date.init) {
        self.fileURL = directory.appendingPathComponent("shelves.json")
        self.now = now
        let loaded = Self.loadLibrary(fileURL: fileURL, now: now())
        self.library = loaded.library
        self.items = loaded.library.shelves.first { $0.id == loaded.library.activeID }?.items ?? []
        self.problem = loaded.problem
        self.blocksSaving = loaded.problem?.blocksSaving == true
    }

    public var activeShelf: FilesShelfList { library.shelves.first { $0.id == library.activeID } ?? library.shelves[0] }
    public var activeID: UUID { library.activeID }
    public var shelves: [FilesShelfList] { library.ordered }

    public func shelf(_ id: UUID) -> FilesShelfList? { library.shelves.first { $0.id == id } }

    // MARK: Shelves

    /// Makes `id` the active shelf (the hotkey and the shake open it next time).
    public func activate(_ id: UUID) {
        guard let index = library.shelves.firstIndex(where: { $0.id == id }) else { return }
        library.shelves[index].lastUsed = now()
        library.activeID = id
        commit()
    }

    /// A new, empty shelf that becomes the active one. A blank or taken name
    /// becomes "Shelf 2", "제출 자료 2".
    @discardableResult
    public func createShelf(named name: String) -> FilesShelfList {
        let shelf = FilesShelfList(name: uniqueName(name), created: now())
        library.shelves.append(shelf)
        library.activeID = shelf.id
        commit()
        return shelf
    }

    public func rename(_ id: UUID, to name: String) {
        guard let index = library.shelves.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != library.shelves[index].name else { return }
        library.shelves[index].name = uniqueName(trimmed, excluding: id)
        commit()
    }

    public func togglePinned(_ id: UUID) {
        guard let index = library.shelves.firstIndex(where: { $0.id == id }) else { return }
        library.shelves[index].pinned.toggle()
        commit()
    }

    /// Deletes a shelf; the last one can't be deleted (Clear Shelf empties it).
    /// Returns it and its position for Undo.
    @discardableResult
    public func deleteShelf(_ id: UUID) -> (index: Int, shelf: FilesShelfList, wasActive: Bool)? {
        guard library.shelves.count > 1, let index = library.shelves.firstIndex(where: { $0.id == id }) else { return nil }
        let removed = library.shelves.remove(at: index)
        let wasActive = library.activeID == id
        if wasActive { library.activeID = library.ordered[0].id }
        commit()
        return (index, removed, wasActive)
    }

    /// Undo of Delete Shelf.
    public func restoreShelf(_ entry: (index: Int, shelf: FilesShelfList, wasActive: Bool)) {
        guard shelf(entry.shelf.id) == nil else { return }
        // A shelf created or renamed while Undo was available owns its name.
        var restored = entry.shelf
        restored.name = uniqueName(restored.name)
        library.shelves.insert(restored, at: min(entry.index, library.shelves.count))
        if entry.wasActive { library.activeID = entry.shelf.id }
        commit()
    }

    /// Another shelf than `shelfID` names the file at `path`. (An item's path is
    /// its key: `add` and `relocate` store that.)
    public func isReferenced(_ path: String, outside shelfID: UUID) -> Bool {
        let key = FilesPath.key(path)
        return library.shelves.contains { $0.id != shelfID && $0.items.contains { $0.path == key } }
    }

    /// Pure: `name`, or "name 2", "name 3" when another shelf has it.
    public nonisolated static func uniqueName(_ name: String, among taken: [String]) -> String {
        let base = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Shelf" : name.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = Set(taken.map { $0.lowercased() })
        guard lowered.contains(base.lowercased()) else { return base }
        var number = 2
        while lowered.contains("\(base) \(number)".lowercased()) { number += 1 }
        return "\(base) \(number)"
    }

    private func uniqueName(_ name: String, excluding id: UUID? = nil) -> String {
        Self.uniqueName(name, among: library.shelves.filter { $0.id != id }.map(\.name))
    }

    // MARK: Items

    /// Adds files at the top of `shelfID` (the active shelf when nil) in the
    /// order given. A file already on that shelf stays where it is and
    /// counts once. Returns the items for the URLs (new or existing).
    @discardableResult
    public func add(_ urls: [URL], received: Bool = false, to shelfID: UUID? = nil) -> [FilesShelfItem] {
        guard let index = index(of: shelfID) else { return [] }
        var result: [FilesShelfItem] = []
        var fresh: [FilesShelfItem] = []
        let date = now()
        // 7.3: one map instead of a search of the shelf per added file.
        // 9.2 (re-review 10-28): by the paths as they are stored; each was looked
        // up on the disk again for every file that arrived.
        var known = Dictionary(library.shelves[index].items.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        for url in urls where url.isFileURL {
            let key = FilesPath.key(url.path)
            if let existing = known[key] {
                result.append(existing)
                continue
            }
            let item = FilesShelfItem(path: key, added: date, received: received)
            known[key] = item
            fresh.append(item)
            result.append(item)
        }
        guard !fresh.isEmpty else { return result }
        library.shelves[index].items.insert(contentsOf: fresh, at: 0)
        library.shelves[index].lastUsed = date
        commit()
        return result
    }

    /// "Also Add to …": the same files on another shelf (one item each there).
    @discardableResult
    public func copy(_ ids: Set<UUID>, from source: UUID? = nil, to target: UUID) -> [FilesShelfItem] {
        let originals = items(ids, in: source)
        guard !originals.isEmpty, shelf(target) != nil, target != (source ?? activeID) else { return [] }
        let receivedPaths = Set(originals.filter(\.received).map(\.path))
        let added = add(originals.map(\.url), to: target)
        // A received file stays "received" on every shelf that names it.
        if !receivedPaths.isEmpty, let index = index(of: target) {
            for position in library.shelves[index].items.indices where receivedPaths.contains(library.shelves[index].items[position].path) {
                library.shelves[index].items[position].received = true
            }
            commit()
        }
        return added
    }

    public func toggleItemPin(_ id: UUID) {
        guard let shelf = index(of: nil),
              let row = library.shelves[shelf].items.firstIndex(where: { $0.id == id }) else { return }
        let pinned = library.shelves[shelf].items[row].isPinned
        library.shelves[shelf].items[row].pinned = pinned ? nil : true
        commit()
    }

    /// Removes items; returns them with their positions so Undo can put them back.
    @discardableResult
    public func remove(_ ids: Set<UUID>, from shelfID: UUID? = nil) -> [(index: Int, item: FilesShelfItem)] {
        guard let shelfIndex = index(of: shelfID) else { return [] }
        let list = library.shelves[shelfIndex].items
        let removed = list.enumerated().filter { ids.contains($0.element.id) }.map { (index: $0.offset, item: $0.element) }
        guard !removed.isEmpty else { return [] }
        library.shelves[shelfIndex].items.removeAll { ids.contains($0.id) }
        commit()
        return removed
    }

    /// Puts removed items back where they were (Undo).
    public func restore(_ removed: [(index: Int, item: FilesShelfItem)], to shelfID: UUID? = nil) {
        guard let shelfIndex = index(of: shelfID) else { return }
        // A file added again while Undo was available has a new ID and may
        // already have a new position or pin. Keep that row, as add does.
        var paths = Set(library.shelves[shelfIndex].items.map(\.path))
        var ids = Set(library.shelves[shelfIndex].items.map(\.id))
        for entry in removed.sorted(by: { $0.index < $1.index }) {
            guard !ids.contains(entry.item.id), paths.insert(entry.item.path).inserted else { continue }
            ids.insert(entry.item.id)
            library.shelves[shelfIndex].items.insert(entry.item, at: min(entry.index, library.shelves[shelfIndex].items.count))
        }
        commit()
    }

    /// The item now lives at `url` (after Move To or its Undo).
    public func relocate(_ id: UUID, to url: URL) { relocate([(id, url)]) }

    /// Several items moved: one change and one save for all of them (7.3).
    /// 7.12 (NEW-1): every shelf that names the same file follows it.
    public func relocate(_ moves: [(UUID, URL)]) {
        guard !moves.isEmpty else { return }
        var oldToNew: [String: String] = [:]
        for (id, url) in moves {
            guard let item = library.shelves.lazy.flatMap(\.items).first(where: { $0.id == id }) else { continue }
            let key = FilesPath.key(url.path)
            if item.path != key { oldToNew[item.path] = key }
        }
        applyLocations(oldToNew)
    }

    public func follow(_ moves: [FilesTransfer.Move]) {
        var changes: [String: String] = [:]
        for item in library.shelves.lazy.flatMap(\.items) {
            let path = moves.reduce(item.path) { $1.destination(for: $0) ?? $0 }
            if path != item.path { changes[item.path] = FilesPath.key(path) }
        }
        applyLocations(changes)
    }

    private func applyLocations(_ oldToNew: [String: String]) {
        guard !oldToNew.isEmpty else { return }
        let receivedFolder = FilesStorage.receivedFolder
        var changed = false
        for shelfIndex in library.shelves.indices {
            for position in library.shelves[shelfIndex].items.indices {
                guard let new = oldToNew[library.shelves[shelfIndex].items[position].path] else { continue }
                library.shelves[shelfIndex].items[position].path = new
                // Moved out of the Received folder, it is the person's file now (7.3).
                if library.shelves[shelfIndex].items[position].received,
                   !FolderRulesSafety.isInside(URL(fileURLWithPath: new), receivedFolder) {
                    library.shelves[shelfIndex].items[position].received = false
                }
                changed = true
            }
        }
        guard changed else { return }
        commit()
    }

    public func items(_ ids: Set<UUID>, in shelfID: UUID? = nil) -> [FilesShelfItem] {
        guard let index = index(of: shelfID) else { return [] }
        return library.shelves[index].items.filter { ids.contains($0.id) }
    }

    private func index(of shelfID: UUID?) -> Int? {
        library.shelves.firstIndex { $0.id == (shelfID ?? library.activeID) }
    }

    // MARK: Files

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// shelves.json, or one empty Default Shelf (with the problem when the
    /// file was there but couldn't be read).
    static func loadLibrary(fileURL: URL, now: Date) -> (library: FilesShelfLibrary, problem: FocusDataProblem?) {
        let loaded = AOMCheckedFile.load(fileURL, owner: "the Drop Shelf") { data in
            let library = try decoder.decode(FilesShelfLibrary.self, from: data)
            guard !library.shelves.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
            return library
        }
        if var library = loaded.value {
            if !library.shelves.contains(where: { $0.id == library.activeID }) { library.activeID = library.shelves[0].id }
            return (library, nil)
        }
        let shelf = FilesShelfList(name: FilesShelfLibrary.defaultName, created: now)
        return (FilesShelfLibrary(activeID: shelf.id, shelves: [shelf]), loaded.problem("Your Drop Shelf"))
    }

    private func commit() {
        let active = activeShelf.items
        if active != items { items = active }
        guard !blocksSaving else { return }
        FilesAtomicWriter.write(to: fileURL) { [library] in
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = .sortedKeys
            return try encoder.encode(library)
        }
    }
}

/// What Move To and Copy To did.
public struct FilesTransfer: Equatable {
    public var done: [Move] = []
    public var failures: [Failure] = []
    /// It was stopped before the rest had their turn.
    public var isStopped = false

    public init(done: [Move] = [], failures: [Failure] = []) {
        self.done = done
        self.failures = failures
    }

    /// `identity` (device and inode) is the file's at `to` when the move
    /// finished. Undo checks it and leaves a different file that took the
    /// name since alone (7.2.3, audit B01). Nil: checked by path only.
    public struct Move: Equatable, Sendable {
        public private(set) var sourceIdentity: String?
        private var sourceKey: String?

        // A batch is a single step in the stream. Consumers replay the stream
        // with reduce, including clipboard reads which finish after delivery.
        private var batch: [Move]?
        public var individualMoves: [Move] { batch ?? [self] }

        public func matching(_ path: String) -> Move? {
            if let batch { return batch.first { $0.replacingRoot(of: path) != nil } }
            return replacingRoot(of: path) == nil ? nil : self
        }

        /// Match a folder boundary, never a similarly named sibling. Shelves
        /// store resolved paths even when the chosen parent was a symlink.
        public func destination(for path: String) -> String? {
            if batch != nil { return matching(path)?.replacingRoot(of: path) }
            return replacingRoot(of: path)
        }

        private func replacingRoot(of path: String) -> String? {
            func replacing(_ root: String) -> String? {
                if path == root { return to.path }
                guard path.hasPrefix(root + "/") else { return nil }
                return to.path + path.dropFirst(root.count)
            }
            return replacing(from.path) ?? sourceKey.flatMap(replacing)
        }

        public func destination(for url: URL) -> URL? {
            guard url.isFileURL, let path = destination(for: url.path) else { return nil }
            return URL(fileURLWithPath: path, isDirectory: url.hasDirectoryPath)
        }

        /// Called on the file worker only after the destination is complete
        /// and the source has gone. A copy, even a partial move, stays separate.
        public static func report(from: URL, to: URL, sourceIdentity: String?) {
            report([(from, to, sourceIdentity, FolderRulesSafety.identity(to))])
        }

        public static func report(_ completed: [(from: URL, to: URL, sourceIdentity: String?, identity: String?)]) {
            let moves = completed.map { item -> Move in
                let from = item.from
                var move = Move(from: from, to: item.to, identity: item.identity)
                move.sourceIdentity = item.sourceIdentity
                let parent = from.deletingLastPathComponent().resolvingSymlinksInPath()
                let key = parent.appendingPathComponent(from.lastPathComponent, isDirectory: false).path
                if key != from.path { move.sourceKey = key }
                return move
            }
            guard var step = moves.first else { return }
            if moves.count > 1 { step.batch = moves }
            FilesTransfer.publish(step)
        }

        public var from: URL
        public var to: URL
        public var identity: String? = nil

        public init(from: URL, to: URL, identity: String? = nil) {
            self.from = from
            self.to = to
            self.identity = identity
        }
    }
    /// Keep a burst of moves in disk order, with one save per store per turn.
    @MainActor public static var onMoves: (@MainActor ([Move]) -> Void)?
    private static let pending = AOMLocked<[Move]>([])

    private static func publish(_ move: Move) {
        let first = pending.withValue { list in
            list.append(move)
            return list.count == 1
        }
        if first { AOMMain.now { deliverMoves() } }
    }

    @MainActor public static func deliverMoves() {
        let moves = pending.withValue { list in
            defer { list = [] }
            return list
        }
        if !moves.isEmpty { onMoves?(moves) }
    }

    public struct Failure: Equatable {
        public var url: URL
        public var reason: String

        public init(url: URL, reason: String) {
            self.url = url
            self.reason = reason
        }
    }
}

/// The shelf's file actions. Files are only ever moved by Move To; every
/// other action leaves them where they are. Copies and archives never
/// overwrite: a taken name becomes "Name 2".
public enum FilesFileActions {
    /// Moves or copies on a background thread; one failure never stops the rest.
    /// 9.3.1: it can be stopped, inside a big file too, and an item has its name
    /// only once it is whole; FileManager went on to the end of a slow disk's copy
    /// whatever was wanted. A folder into itself is refused: it was copied into
    /// its own copy.
    public static func transfer(_ urls: [URL], to folder: URL, move: Bool,
                                isCancelled: @escaping @Sendable () -> Bool = { false }) async -> FilesTransfer {
        let completed = await Task.detached(priority: .userInitiated) {
            var result = FilesTransfer()
            for url in urls {
                if isCancelled() { result.isStopped = true }
                if result.isStopped { break }
                let source = url.standardizedFileURL
                guard FileManager.default.fileExists(atPath: source.path) else {
                    result.failures.append(.init(url: url, reason: "it no longer exists"))
                    continue
                }
                if move, source.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL {
                    result.done.append(.init(from: source, to: source))
                    continue
                }
                if FilesDualPanePlan.firstObstacle([source], into: folder) == .insideSelection {
                    result.failures.append(.init(url: url, reason: "“\(folder.lastPathComponent)” is inside it"))
                    continue
                }
                let came = FilesTransferQueue.transfer(FilesTransferJob(source: source, folder: folder, move: move, sourceFolders: []),
                                                       isCancelled: isCancelled)
                switch came.outcome {
                case .done:
                    guard let made = came.made else { continue }
                    result.done.append(.init(from: source, to: made, identity: FolderRulesSafety.identity(made)))
                case .failed(let reason): result.failures.append(.init(url: url, reason: reason))
                case .stopped: result.isStopped = true
                case .skipped: break
                }
            }
            return result
        }.value
        await FilesTransfer.deliverMoves()
        return completed
    }

    /// Moves files back to where they came from (Undo Move To, Put Back).
    /// Only the file that was moved, and only while its old place is free:
    /// a different file that took its name since stays where it is
    /// (7.2.3, audit B01; Folder Rules has checked the same since 6.4.0).
    public static func moveBack(_ moves: [FilesTransfer.Move]) async -> FilesTransfer {
        let completed = await Task.detached(priority: .userInitiated) {
            var result = FilesTransfer()
            // A child moved out before its parent must go back after it.
            // If the parent couldn't return, never put the child into a
            // replacement directory that happens to have the old name.
            var blocked = Set<String>()
            for move in moves.reversed() where move.from != move.to {
                let original = move.from.standardizedFileURL.path
                if !blocked.isEmpty {
                    var parent = (original as NSString).deletingLastPathComponent
                    while parent.count > 1 && !blocked.contains(parent) {
                        parent = (parent as NSString).deletingLastPathComponent
                    }
                    if blocked.contains(parent) {
                        result.failures.append(.init(url: move.to, reason: "its original folder couldn't be restored"))
                        continue
                    }
                }
                blocked.insert(original)
                let folder = FileManager.default.displayName(atPath: move.to.deletingLastPathComponent().path)
                guard FolderRulesSafety.exists(move.to.path) else {
                    result.failures.append(.init(url: move.to, reason: "it's no longer in \(folder)"))
                    continue
                }
                if let identity = move.identity, FolderRulesSafety.identity(move.to) != identity {
                    result.failures.append(.init(url: move.to, reason: "the “\(move.to.lastPathComponent)” in \(folder) is a different file now, so it was left alone"))
                    continue
                }
                guard !FolderRulesSafety.exists(move.from.path) else {
                    result.failures.append(.init(url: move.to, reason: "a file named “\(move.from.lastPathComponent)” is back in its old folder"))
                    continue
                }
                do {
                    let identity = FolderRulesSafety.identity(move.to)
                    try FileManager.default.moveItem(at: move.to, to: move.from)
                    FilesTransfer.Move.report(from: move.to, to: move.from, sourceIdentity: identity)
                    blocked.remove(original)
                    result.done.append(.init(from: move.to, to: move.from, identity: FolderRulesSafety.identity(move.from)))
                } catch {
                    result.failures.append(.init(url: move.to, reason: reason(error)))
                }
            }
            result.done.reverse()
            result.failures.reverse()
            return result
        }.value
        await FilesTransfer.deliverMoves()
        return completed
    }

    /// A ZIP of the items next to the first one, made by ditto like the
    /// Finder's Compress: "Report.pdf.zip" for one item, "Archive.zip" for
    /// several (copied into a temporary folder first, as clones on APFS).
    /// 7.12 (Codex FIX-1): ditto writes a hidden working file in the same
    /// folder; only a finished archive gets its name (never replacing a file
    /// that took it meanwhile). Stop, a timeout or a failure leaves no ZIP
    /// and no working file, and Stop is honoured between copied items too.
    public static func compress(_ urls: [URL], handle: FilesProcess.Handle) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            guard let first = urls.first else { throw FilesProcess.Failure.couldNotStart("ditto") }
            let folder = first.deletingLastPathComponent()
            let name = FilesNaming.archiveName(for: urls)
            let working = folder.appendingPathComponent(".\(name).aom-partial-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: working) }
            // Large folders take a while; ten minutes is the ceiling.
            let timeout: TimeInterval = 600
            if urls.count == 1 {
                _ = try FilesProcess.checked("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent",
                                                                first.path, working.path], timeout: timeout, handle: handle)
            } else {
                let staging = FileManager.default.temporaryDirectory
                    .appendingPathComponent("AOMFilesArchive-\(UUID().uuidString)", isDirectory: true)
                    .appendingPathComponent("Archive", isDirectory: true)
                try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: staging.deletingLastPathComponent()) }
                for url in urls {
                    if handle.isCancelled { throw CancellationError() }
                    let target = FilesNaming.uniqueDestination(for: url.lastPathComponent, in: staging)
                    // 9.3.1: Cancel is heard inside a big file from another disk too.
                    try AOMFileCopy.item(at: url, to: target, isCancelled: { handle.isCancelled })
                }
                if handle.isCancelled { throw CancellationError() }
                _ = try FilesProcess.checked("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", staging.path, working.path],
                                             timeout: timeout, handle: handle)
            }
            if handle.isCancelled { throw CancellationError() }
            return try ZipArchive.commitExclusive(working, in: folder, name: name)
        }.value
    }

    /// Moves files to the Trash (Finder's Put Back works); returns where each
    /// one went so Undo can bring it back.
    public static func trash(_ urls: [URL], canTrash: (@MainActor @Sendable (URL) -> Bool)? = nil) async -> (trashed: [FilesTransfer.Move], failures: [FilesTransfer.Failure]) {
        await Task.detached(priority: .userInitiated) {
            var trashed: [FilesTransfer.Move] = []
            var failures: [FilesTransfer.Failure] = []
            for url in urls {
                // A shelf item may have been replaced or added back while a
                // previous file was moving. Never transfer the old approval.
                if let canTrash, !(await canTrash(url)) {
                    failures.append(.init(url: url, reason: "the file or its shelf references changed"))
                    continue
                }
                var resulting: NSURL?
                do {
                    try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
                    if let resulting {
                        let place = resulting as URL
                        trashed.append(.init(from: url, to: place, identity: FolderRulesSafety.identity(place)))
                    }
                } catch {
                    failures.append(.init(url: url, reason: reason(error)))
                }
            }
            return (trashed, failures)
        }.value
    }

    public static func reason(_ error: Error) -> String {
        let nsError = error as NSError
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError, underlying.domain == NSPOSIXErrorDomain {
            return String(cString: strerror(Int32(underlying.code))).lowercased()
        }
        switch nsError.code {
        case NSFileWriteNoPermissionError, NSFileReadNoPermissionError: return "All of MacOS doesn't have permission"
        case NSFileWriteOutOfSpaceError: return "the disk is full"
        case NSFileWriteVolumeReadOnlyError: return "the disk is read-only"
        case NSFileNoSuchFileError, NSFileReadNoSuchFileError: return "it no longer exists"
        default: return nsError.localizedDescription
        }
    }

    // MARK: Main-thread actions

    @MainActor
    public static func copyPaths(_ urls: [URL]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(urls.map(\.path).joined(separator: "\n"), forType: .string)
    }

    /// Copies the files themselves, like ⌘C in the Finder.
    @MainActor
    @discardableResult
    public static func copyFiles(_ urls: [URL]) -> Bool {
        guard !urls.isEmpty else { return false }
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.writeObjects(urls as [NSURL])
    }

    @MainActor
    public static func reveal(_ urls: [URL]) {
        guard !urls.isEmpty, !AOMUIPreview.isActive else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    @MainActor
    @discardableResult
    public static func open(_ urls: [URL]) -> Bool {
        guard !AOMUIPreview.isActive else { return false }
        var opened = true
        for url in urls where !NSWorkspace.shared.open(url) { opened = false }
        return opened
    }

    /// The system AirDrop window for the files. False when AirDrop can't send them.
    @MainActor
    @discardableResult
    public static func airDrop(_ urls: [URL]) -> Bool {
        guard !AOMUIPreview.isActive, let service = NSSharingService(named: .sendViaAirDrop),
              service.canPerform(withItems: urls) else { return false }
        // AirDrop takes a moment to look around before its window comes.
        AOMOverlayActivation.activateForOverlay(patience: 6)
        service.perform(withItems: urls)
        return true
    }
}
