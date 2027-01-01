import AOMCore
import Darwin
import Foundation

/// How far several files are, told from any thread: those before, and how much
/// of the one that moves is over.
final class RemoteMeter: Sendable {
    private struct State: Sendable {
        var tally: AOMJobTally
        var number: Int64 = 0
        var name = ""
        var size: Int64 = 0
        /// nil while nobody told: SFTP is silent about what it sends.
        var moved: Int64?
    }

    private let verb: String
    private let count: Int
    private let line: AOMJobLine
    private let state: AOMLocked<State>
    // Only the progress weights are bounded. Keep the listed lengths for
    // validation and leave headroom for the per-file cost and rounding.
    private let weightLimit: Int64

    init(_ verb: String, _ sizes: [Int64], _ line: AOMJobLine) {
        self.verb = verb
        self.line = line
        count = sizes.count
        let limit = Int64.max / 2 / Int64(max(1, sizes.count))
        weightLimit = limit
        let total = sizes.reduce(Int64(0)) { $0 + min(limit, max(0, $1)) }
        state = AOMLocked(State(tally: AOMJobTally(bytes: total, items: sizes.count)))
    }

    /// The next file.
    func next(_ name: String, _ size: Int64) {
        say {
            $0.tally.next(min(weightLimit, max(0, size)))
            $0.number += 1
            ($0.name, $0.size, $0.moved) = (name, size, nil)
        }
    }

    /// So many of its bytes are over. Tried again they begin at none; the bar
    /// waits for them where it is.
    func moved(_ bytes: Int64) {
        say {
            $0.moved = bytes
            if $0.size > 0 { $0.tally.reach(Double(bytes) / Double($0.size)) }
        }
    }

    private func say(_ change: (inout State) -> Void) {
        let now = state.withValue { state -> State in
            change(&state)
            return state
        }
        guard count == 1 else {
            return line.report(AOMJobProgress(verb, done: now.number, total: Int64(count), part: now.tally.part, detail: now.name))
        }
        // One file counts its bytes: "Uploading 1.2 GB of 3 GB", or "Uploading
        // 3 GB…" where nobody can say how much of it is over.
        let moved = now.moved ?? 0
        guard now.moved != nil, now.size > 0 else {
            return line.report(AOMJobProgress(verb, done: max(now.size, moved), unit: .bytes, detail: now.name))
        }
        line.report(AOMJobProgress(verb, done: min(now.size, moved), total: now.size, unit: .bytes, detail: now.name))
    }
}

/// What the tasks with a server have in common.
enum RemoteTransfer {
    enum Outdated: LocalizedError, Equatable {
        case changed, short
        var errorDescription: String? {
            switch self {
            case .changed: "It changed on the server since it was listed, so it was left as it is. Check it and delete it again."
            case .short: "Less arrived than the server listed, so nothing was saved. Refresh the folder and download it again."
            }
        }
    }

    /// Three tries with 1 s and 2 s between them, where another may help.
    static func retrying(_ body: () async throws -> Void) async throws {
        try await retrying(untilStopped: { false }, body)
    }

    private static func retrying(untilStopped stopped: () -> Bool, _ body: () async throws -> Void) async throws {
        var attempt = 1
        while true {
            // A job can be stopped independently of the enclosing Swift task.
            guard !stopped(), !Task.isCancelled else { throw CancellationError() }
            do { return try await body() } catch {
                guard !stopped(), !Task.isCancelled else { throw CancellationError() }
                guard attempt < FileSyncPlanner.attempts, RemoteError.mayPass(error) else { throw error }
                try await Task.sleep(nanoseconds: UInt64(FileSyncPlanner.backoff(attempt: attempt) * 1_000_000_000))
                attempt += 1
            }
        }
    }

    /// What came of several things that were done one after the other.
    struct Outcome<Item> {
        var done: [Item] = []
        var failures: [(item: Item, reason: String)] = []
        var isStopped = false
    }

    /// One that fails doesn't stop the rest, unless they would all meet the
    /// same. `next`: once for each, however often it is tried.
    @MainActor
    static func each<Item>(_ items: [Item], line: AOMJobLine, endsAll: (Error) -> Bool = { RemoteError.isOutOfReach($0) },
                           next: @MainActor (Item) -> Void, _ work: @MainActor (Item) async throws -> Void) async -> Outcome<Item> {
        var outcome = Outcome<Item>()
        for (index, item) in items.enumerated() {
            guard !line.isStopped, !Task.isCancelled else { outcome.isStopped = true; break }
            next(item)
            do {
                try await retrying(untilStopped: { line.isStopped }) { try await work(item) }
                outcome.done.append(item)
            } catch {
                guard !line.isStopped, !(error is CancellationError) else { outcome.isStopped = true; break }
                let reason = ConnectFailureReason.describe(error)
                outcome.failures.append((item: item, reason: reason))
                guard endsAll(error) else { continue }
                outcome.failures += items[(index + 1)...].map { (item: $0, reason: reason) }
                break
            }
        }
        return outcome
    }

    static func size(_ file: URL) -> Int64 {
        Int64((try? URL(fileURLWithPath: file.path).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    // MARK: Down

    /// A file has its name when all of it is there. One that was stopped left a
    /// part of the new one, and nothing of the old. `replaces`: the person said
    /// so when they chose the name; otherwise a file that came there since stays,
    /// and this one is "Report 2.pdf". Returns where it is.
    static func download(_ path: String, to url: URL, replacing slot: AOMFileSlot?, expectedBytes: Int64, client: any RemoteClient,
                         moved: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        let files = FileManager.default
        let stage = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url.deletingLastPathComponent(), create: true)
        defer { try? files.removeItem(at: stage) }
        let temporary = stage.appendingPathComponent(url.lastPathComponent)
        try await client.download(path, to: temporary, moved: moved)
        try Task.checkCancellation()
        // More than was listed is a file that grew (a log), or one behind a link.
        if size(temporary) < expectedBytes { throw Outdated.short }
        guard let slot else {
            let target = AOMPathPolicy.uniqueURL(url)
            try files.moveItem(at: temporary, to: target)
            return target
        }
        // In one step, and never over a folder.
        do { try slot.publish(temporary) } catch let error as POSIXError where error.code == .EXDEV {
            let beside = slot.staged()
            try files.copyItem(at: temporary, to: beside)
            defer { try? files.removeItem(at: beside) }
            try Task.checkCancellation()
            try slot.publish(beside)
        }
        return url
    }

    // MARK: Up

    /// What becomes of a file that is sent to a folder.
    enum Target: Equatable {
        case path(String)
        case skipped
        case impossible(String)
    }

    /// What is in the folder now; nil where a server takes files and shows
    /// none. 9.6.2: that passed for an empty folder.
    static func items(in folder: String, client: any RemoteClient) async throws -> [RemoteItem]? {
        var items: [RemoteItem] = []
        var listing: RemoteDirectoryListing?
        do {
            try await retrying {
                if let s3 = client as? S3Client {
                    listing = try await s3.listDirectory(folder)
                } else {
                    items = try await client.list(folder)
                }
            }
        } catch {
            guard !(error is CancellationError), !RemoteError.isOutOfReach(error), !RemoteError.mayPass(error) else { throw error }
            // A folder that isn't there yet holds nothing.
            if case RemoteError.notFound = error { return [] }
            return nil
        }
        if let listing { return uploadListing(listing) }
        return items
    }

    /// S3 can return a truncated page without a continuation token. A missing
    /// key in that page is not permission to replace it without asking, so the
    /// upload asks as it does where a server shows nothing. A key with a name
    /// no file here can have stops nothing.
    static func uploadListing(_ listing: RemoteDirectoryListing) -> [RemoteItem]? {
        listing.isCut ? nil : listing.items
    }

    /// Pure: a server may take "Report.pdf" and "report.pdf" for one file, and
    /// two spellings of a letter are one name to whoever reads them.
    private static func key(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping.folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
    }

    /// The names of `files` that something in the folder has already.
    static func taken(_ files: [URL], among items: [RemoteItem]) -> [String] {
        let names = Set(items.map { key($0.name) })
        return files.map(\.lastPathComponent).filter { names.contains(key($0)) }
    }

    static func question(_ taken: [String], in place: String) -> AOMJobQuestion {
        FilesDualPanePlan.question(taken, in: place, detail: "Replace overwrites \(taken.count == 1 ? "it" : "them"). The server has no Trash.")
    }

    static func questionUnseen(in place: String) -> AOMJobQuestion {
        AOMJobQuestion("\(place) doesn't show what is in it.", detail: "A file there with the same name would be replaced.",
                       choices: [.init(FilesConflictChoice.replace.rawValue, "Upload"), .init(FilesConflictChoice.skip.rawValue, "Skip")])
    }

    /// 9.3: where each file goes. An upload replaced whatever had its name, and
    /// said nothing.
    static func targets(_ files: [URL], in folder: String, among items: [RemoteItem], choice: FilesConflictChoice?) -> [Target] {
        let there = Dictionary(grouping: items) { key($0.name) }
        var names = Set(there.keys), replaced = Set<String>()
        var nextSuffix: [String: Int] = [:]
        return files.map { file in
            let name = file.lastPathComponent
            if let matches = there[key(name)] {
                if choice == .skip { return .skipped }
                if choice == .replace {
                    // On a case-sensitive server Report and report may both
                    // exist. Prefer the requested case, retaining the server's
                    // original Unicode spelling. Never choose by listing order.
                    let candidates = matches.count == 1 ? matches : matches.filter { $0.name == name }
                    guard candidates.count == 1, let old = candidates.first else {
                        return .impossible("Several names on the server match this file.")
                    }
                    guard !old.isFolder else { return .impossible("A folder on the server has this name.") }
                    if replaced.insert(old.path).inserted { return .path(old.path) }
                }
            }
            // Two files of one name in this upload are both kept.
            // Names only accumulate during a batch. Resume after the last numbered candidate.
            var next = nextSuffix[name] ?? 2
            let free = AOMPathPolicy.uniqueURL(URL(fileURLWithPath: "/" + name, isDirectory: false), startingAt: next) { candidate in
                let leaf = candidate.lastPathComponent
                if leaf != name { next += 1 }
                return names.contains(key(leaf))
            }
            if next > 2 { nextSuffix[name] = next }
            names.insert(key(free.lastPathComponent))
            return .path(RemotePath.join(folder, free.lastPathComponent))
        }
    }
}
