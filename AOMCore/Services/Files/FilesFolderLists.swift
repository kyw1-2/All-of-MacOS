import Foundation

/// One folder the dialog helper offers.
public struct FilesFolderEntry: Identifiable, Equatable {
    public enum Source: String, Equatable {
        case finder, favorite, recent, newestFile, clipboard
    }

    /// As `FilesPath.key` gives it.
    public let path: String
    public let source: Source
    /// As the Finder shows it; asked of the disk once.
    public let name: String
    /// When it became recent (a jump, or the newest file's date added).
    public var date: Date?
    /// One line under the name: "Has report.pdf", "Front Finder window".
    public var detail: String?

    public var id: String { "\(source.rawValue):\(path)" }

    /// `name`: known without asking the disk.
    public init(path: String, source: Source, date: Date? = nil, detail: String? = nil, name: String? = nil) {
        self.path = path
        self.source = source
        self.date = date
        self.detail = detail
        self.name = name ?? FilesPath.displayName(path)
    }
}

/// A folder the dialog helper jumped to.
public struct FilesRecentJump: Codable, Equatable {
    public var path: String
    public var date: Date
}

/// A recently added item in Downloads or on the Desktop, for the dialog
/// helper's recent folders.
public struct FilesNewestFile: Equatable {
    public var url: URL
    public var added: Date
    /// A folder (not a package) is its own destination; a file goes to the
    /// folder it is in.
    public var isFolder = false
}

/// Ordering and de-duplication for the dialog helper's lists. Pure: every
/// input is a value, so the rules are unit-tested.
public enum FilesFolderLists {
    static let recentJumpLimit = 12
    public static let recentLimit = 8

    /// Finder windows front to back, one entry per folder.
    static func finderFolders(_ paths: [String], home: String = NSHomeDirectory()) -> [String] {
        unique(paths.map { FilesPath.key($0, home: home) }.filter { !$0.isEmpty })
    }

    /// Records a jump: the folder moves to the front, the list keeps at most
    /// `limit` folders.
    static func noting(_ path: String, at date: Date, in list: [FilesRecentJump],
                       limit: Int = recentJumpLimit, home: String = NSHomeDirectory()) -> [FilesRecentJump] {
        let key = FilesPath.key(path, home: home)
        var result = list.filter { FilesPath.key($0.path, home: home) != key }
        result.insert(FilesRecentJump(path: key, date: date), at: 0)
        return Array(result.prefix(max(1, limit)))
    }

    /// Recent folders: jumps and the folders of the newest files, newest
    /// first, each folder once (its newest date wins), leaving out folders the
    /// panel already lists (favourites, Finder windows) and at most `limit`.
    public static func recents(jumps: [FilesRecentJump], newestFiles: [FilesNewestFile], excluding: Set<String>,
                               limit: Int = recentLimit, home: String = NSHomeDirectory()) -> [FilesFolderEntry] {
        struct Candidate { var path: String; var date: Date; var detail: String?; var source: FilesFolderEntry.Source }
        var best: [String: Candidate] = [:]
        func offer(_ candidate: Candidate) {
            if let existing = best[candidate.path], existing.date >= candidate.date { return }
            best[candidate.path] = candidate
        }
        for jump in jumps {
            offer(Candidate(path: FilesPath.key(jump.path, home: home), date: jump.date, detail: nil, source: .recent))
        }
        for file in newestFiles {
            if file.isFolder {
                let folder = FilesPath.key(file.url.path, home: home)
                let parent = FilesPath.displayName(file.url.deletingLastPathComponent().path)
                offer(Candidate(path: folder, date: file.added, detail: "Added to \(parent)", source: .newestFile))
            } else {
                let folder = FilesPath.key(file.url.deletingLastPathComponent().path, home: home)
                offer(Candidate(path: folder, date: file.added, detail: "Has \(file.url.lastPathComponent)", source: .newestFile))
            }
        }
        let excludedKeys = Set(excluding.map { FilesPath.key($0, home: home) })
        return best.values
            .filter { !excludedKeys.contains($0.path) }
            .sorted { $0.date != $1.date ? $0.date > $1.date : $0.path < $1.path }
            .prefix(max(0, limit))
            .map { FilesFolderEntry(path: $0.path, source: $0.source, date: $0.date, detail: $0.detail) }
    }

    /// Order kept, later duplicates dropped.
    public static func unique(_ paths: [String]) -> [String] {
        var seen = Set<String>()
        return paths.filter { seen.insert($0).inserted }
    }
}

/// The folders the dialog helper jumped to, persisted in
/// Application Support/AllOfMacOS/Files/recent-folders.json.
@MainActor
public final class FilesRecentFolderStore: ObservableObject {
    public static let shared = FilesRecentFolderStore(fileURL: FilesStorage.recentFoldersFile)

    @Published private(set) var jumps: [FilesRecentJump]
    public let fileURL: URL
    private let now: () -> Date
    private let savesBlocked: Bool

    public init(fileURL: URL, now: @escaping () -> Date = Date.init) {
        self.fileURL = fileURL
        self.now = now
        let loaded = AOMCheckedFile.load(fileURL, owner: "Recent Folders", decode: Self.decode)
        self.jumps = loaded.value ?? []
        savesBlocked = loaded.problem("Recent Folders")?.blocksSaving == true
        if savesBlocked { GestureLog.shared.logFromAnyThread("Files: can't read or replace recent folders", level: .error) }
    }

    public func note(_ folder: URL) {
        jumps = FilesFolderLists.noting(folder.path, at: now(), in: jumps)
        save()
    }

    public static func load(from url: URL) -> [FilesRecentJump] {
        (try? decode(Data(contentsOf: url))) ?? []
    }

    private static func decode(_ data: Data) throws -> [FilesRecentJump] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([FilesRecentJump].self, from: data)
    }

    private func save() {
        guard !savesBlocked else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(jumps) else { return }
        FilesAtomicWriter.write(data, to: fileURL)
    }
}

/// Small JSON files written off the main thread, one at a time, atomically.
public enum FilesAtomicWriter {
    private static let queue = DispatchQueue(label: "com.kyw.allofmacos.files.writer", qos: .utility)

    /// 9.3.1: a save that still waits when AOM quits is made first. What was put
    /// on the shelf a moment before could be gone at the next start.
    private static let savesAtQuit = NotificationCenter.default.addObserver(
        forName: Notification.Name("NSApplicationWillTerminateNotification"), object: nil, queue: nil) { _ in flush() }

    /// The most recent failed attempt per file, never read off the writer queue.
    private struct Pending { let id: UUID; let data: Data }
    private static var failed: [URL: Pending] = [:]

    public static func write(_ data: Data, to url: URL, retry: Bool = true) {
        _ = savesAtQuit
        queue.async { attempt(data, to: url, retry: retry) }
    }

    /// 9.6.2: for a save whose editor waits for it: written when this returns.
    public static func writeNow(_ data: Data, to url: URL) throws {
        try queue.sync {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            // An older one that failed isn't tried again over it.
            failed.removeValue(forKey: url)
        }
    }

    private static let newest = AOMLocked([URL: Int]())

    /// 9.2 (re-review 10-34): `encode` runs on the writer's queue too, and only
    /// the newest of several saves that wait for one file is made.
    public static func write(to url: URL, _ encode: @escaping () throws -> Data) {
        _ = savesAtQuit
        let mine = newest.withValue { counts -> Int in
            counts[url, default: 0] += 1
            return counts[url] ?? 0
        }
        queue.async {
            guard newest.value[url] == mine else { return }
            do { attempt(try encode(), to: url, retry: true) }
            catch { GestureLog.shared.logFromAnyThread("Files: couldn't save \(url.lastPathComponent): \(error.localizedDescription)", level: .error) }
        }
    }

    /// Every save asked for so far was made.
    static func flush() { queue.sync {} }

    private static func attempt(_ data: Data, to url: URL, retry: Bool) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            failed.removeValue(forKey: url)
        } catch {
            GestureLog.shared.logFromAnyThread("Files: couldn't save \(url.lastPathComponent): \(error.localizedDescription)", level: .error)
            guard retry else { failed.removeValue(forKey: url); return }
            let id = UUID()
            failed[url] = Pending(id: id, data: data)
            queue.asyncAfter(deadline: .now() + 5) {
                guard let pending = failed[url], pending.id == id else { return }
                // Stay in this queue turn: enqueueing again can overwrite a newer save.
                attempt(pending.data, to: url, retry: false)
            }
        }
    }
}
