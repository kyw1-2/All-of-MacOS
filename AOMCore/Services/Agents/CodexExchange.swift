import Darwin
import Foundation

/// Whose sign-in a file of Codex's is: which person, in which workspace. That
/// is all AOM reads of it. The file is moved whole, and its text is never
/// shown, written down or sent.
public struct CodexLogin: Equatable, Sendable {
    public let user: String
    public let workspace: String
    public let email: String?

    /// The same person in the same workspace; an address alone names neither.
    public func isSame(as other: CodexLogin) -> Bool { user == other.user && workspace == other.workspace }

    public init(_ data: Data) throws {
        guard let all = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw CodexExchangeTrouble.unreadable }
        // Codex is learning to keep two accounts itself. Then it is its to change.
        if let others = all["other_sessions"] as? [Any], !others.isEmpty { throw CodexExchangeTrouble.codexKeepsTwo }
        let mode = all["auth_mode"] as? String
        guard mode == nil || mode == "chatgpt", let tokens = all["tokens"] as? [String: Any],
              ["access_token", "refresh_token"].allSatisfy({ (tokens[$0] as? String)?.isEmpty == false }),
              let claims = Self.claims(tokens["id_token"]) else { throw CodexExchangeTrouble.otherKind }
        let own = claims["https://api.openai.com/auth"] as? [String: Any] ?? [:]
        guard let user = (own["chatgpt_user_id"] ?? own["user_id"]) as? String, !user.isEmpty,
              let workspace = (tokens["account_id"] ?? own["chatgpt_account_id"]) as? String, !workspace.isEmpty else { throw CodexExchangeTrouble.otherKind }
        (self.user, self.workspace) = (user, workspace)
        email = AgentIdentity.address(claims["email"] ?? (claims["https://api.openai.com/profile"] as? [String: Any])?["email"])
    }

    /// The middle part of a token that says who it is for.
    private static func claims(_ token: Any?) -> [String: Any]? {
        let parts = (token as? String ?? "").split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var text = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        text += String(repeating: "=", count: (4 - text.count % 4) % 4)
        return Data(base64Encoded: text).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
    }
}

/// Why two sign-ins weren't exchanged. Codex has the one it had, except after `brokenOff`.
public enum CodexExchangeTrouble: Error, Equatable {
    /// The account that should come in has no sign-in in its folder.
    case signedOut
    /// Codex has that one already.
    case same
    case unreadable
    /// A key, or another way of signing in that isn't ChatGPT's.
    case otherKind
    case codexKeepsTwo
    /// In the keychain, or behind a link another tool made.
    case keptElsewhere
    /// Codex held its sign-in all the while.
    case locked
    case notWritten
    /// Neither done nor undone. Both are kept, and the next start puts it right.
    case brokenOff

    public var words: String {
        switch self {
        case .signedOut: "Nobody is signed in to this account any more. Press Sign In first."
        case .same: "Codex is signed in to this account already."
        case .unreadable: "AOM couldn’t read who Codex is signed in as, so it changed nothing."
        case .otherKind: "Codex isn’t signed in with ChatGPT here, so AOM leaves that sign-in alone."
        case .codexKeepsTwo: "Codex keeps two accounts itself now. Change between them in Codex."
        case .keptElsewhere: "Codex keeps its sign-in somewhere else on this Mac, so AOM can’t change it."
        case .locked: "Codex was using its sign-in. Nothing changed; try again in a moment."
        case .notWritten: "The sign-in couldn’t be saved, and the one before is back. Check that the disk has room."
        case .brokenOff: "The change was broken off halfway. Both sign-ins are kept, and AOM puts it right when it starts again."
        }
    }
}

/// Exchanges Codex's own sign-in (`~/.codex/auth.json`) with an added
/// account's. Codex renews a sign-in now and then, and the one before stops
/// working, so a sign-in is only ever in one place: whoever leaves goes into a
/// folder of AOM's with the newest renewal, and whoever comes leaves none
/// behind. Only while Codex is closed. Blocking: off the main thread.
public struct CodexExchange: Sendable {
    public let home: URL
    public let folders: AgentAccountFolders

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex", isDirectory: true),
                folders: AgentAccountFolders = AgentAccountFolders()) {
        (self.home, self.folders) = (home, folders)
    }

    static let fileName = "auth.json"
    var live: URL { home.appendingPathComponent(Self.fileName) }
    private func kept(_ id: String) -> URL? { folders.folder(of: id)?.appendingPathComponent(Self.fileName) }

    /// Compare identities without moving a sign-in or treating a shared email as a workspace ID.
    public func current(among accounts: [AgentAccount]) throws -> (CodexLogin?, Set<String>) {
        try checkWhereCodexKeepsIt()
        guard let data = try read(live) else { return (nil, []) }
        let owner = try CodexLogin(data)
        var matches = Set<String>()
        for account in accounts where account.agent == .codex && account.inCodexSince == nil {
            guard let file = kept(account.id), let bytes = try? read(file),
                  let saved = try? CodexLogin(bytes), saved.isSame(as: owner) else { continue }
            matches.insert(account.id)
        }
        return (owner, matches)
    }

    /// The added accounts holding the same sign-in as this one. Nil when that
    /// can't be read: then only the address is left to go by.
    public func twins(of account: AgentAccount, among others: [AgentAccount]) -> Set<String>? {
        func login(_ id: String) -> CodexLogin? { kept(id).flatMap { try? read($0) }.flatMap { try? CodexLogin($0) } }
        guard let own = login(account.id) else { return nil }
        return Set(others.filter { other in login(other.id).map { $0.isSame(as: own) } ?? true }.map(\.id))
    }

    // MARK: What is under way

    /// Written before the first change and taken away after the last, so an
    /// exchange that was broken off is finished or undone. No sign-in is in it.
    struct Note: Codable, Equatable {
        var arriving: String
        var leaving: String?
        /// `leaving` was made for this exchange.
        var isNew: Bool
    }

    private var noteFile: URL { folders.root.appendingPathComponent("exchange.json") }
    var note: Note? { (try? Data(contentsOf: noteFile)).flatMap { try? JSONDecoder().decode(Note.self, from: $0) } }
    public var isUnderWay: Bool { FileManager.default.fileExists(atPath: noteFile.path) }
    public func finish() { try? FileManager.default.removeItem(at: noteFile) }

    // MARK: Where the one that leaves goes

    public enum Place: Equatable, Sendable {
        /// Nobody is signed in to Codex: nothing leaves.
        case nobody
        /// One of AOM's accounts is this one, and its folder takes it back.
        case known(String)
        case new(email: String?)
    }

    public func place(for arriving: String, among accounts: [AgentAccount]) throws -> Place {
        try checkWhereCodexKeepsIt()
        guard let file = kept(arriving), let coming = try read(file) else { throw CodexExchangeTrouble.signedOut }
        let next = try CodexLogin(coming)
        guard let data = try read(live) else { return .nobody }
        let now = try CodexLogin(data)
        if now.isSame(as: next) { throw CodexExchangeTrouble.same }
        let own = accounts.filter { $0.agent == .codex && $0.id != arriving }.sorted { ($0.inCodexSince != nil ? 0 : 1) < ($1.inCodexSince != nil ? 0 : 1) }
        let known = own.first { account in
            guard account.email == nil ? account.inCodexSince != nil : account.email?.lowercased() == now.email?.lowercased() else { return false }
            guard let file = kept(account.id), let data = try? read(file) else { return true }
            return (try? CodexLogin(data))?.isSame(as: now) == true
        }
        return known.map { .known($0.id) } ?? .new(email: now.email)
    }

    /// Codex can be told to use the keychain; then the file says nothing.
    private func checkWhereCodexKeepsIt() throws {
        let config = home.appendingPathComponent("config.toml")
        guard FileManager.default.fileExists(atPath: config.path) else { return }
        guard let text = try? String(contentsOf: config, encoding: .utf8) else { throw CodexExchangeTrouble.keptElsewhere }
        for line in text.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.hasPrefix("[") { return }
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, parts[0].trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) == "cli_auth_credentials_store" else { continue }
            guard parts[1].hasPrefix("\"file\"") || parts[1].hasPrefix("'file'") else { throw CodexExchangeTrouble.keptElsewhere }
        }
    }

    // MARK: The exchange

    enum Step: CaseIterable { case noted, saved, placed, cleared }

    /// `leaving` is where Codex's present sign-in goes, nil when there is none.
    /// When it throws, Codex has the sign-in it had, whole. Call `finish()`
    /// once the list of accounts says the same as the files.
    public func run(arriving: String, leaving: String?, isNew: Bool) throws { try run(arriving: arriving, leaving: leaving, isNew: isNew) { _ in } }

    func run(arriving: String, leaving: String?, isNew: Bool, wait: TimeInterval = 5, after: (Step) throws -> Void) throws {
        guard let from = kept(arriving), arriving != leaving else { throw CodexExchangeTrouble.signedOut }
        try checkWhereCodexKeepsIt()
        try locked(wait: wait) {
            guard let coming = try read(from) else { throw CodexExchangeTrouble.signedOut }
            let next = try CodexLogin(coming), before = try read(live)
            // Read again under Codex's own lock: it may have renewed it since.
            if let before, try CodexLogin(before).isSame(as: next) { throw CodexExchangeTrouble.same }
            guard (before == nil) == (leaving == nil) else { throw CodexExchangeTrouble.locked }
            var to: URL?
            do {
                if let leaving {
                    _ = try folders.make(leaving)
                    to = kept(leaving)
                }
                try put(try JSONEncoder().encode(Note(arriving: arriving, leaving: leaving, isNew: isNew)), at: noteFile)
                try after(.noted)
                if let before, let to { try put(before, at: to) }
                try after(.saved)
                try put(coming, at: live)
                try after(.placed)
            } catch {
                // Back to how it was. What was saved goes only once Codex has its own again.
                let isBack = before.map { before in (try? read(live)) == before || (try? put(before, at: live)) != nil }
                    ?? ((try? read(live)) == .some(nil) || (try? FileManager.default.removeItem(at: live)) != nil)
                guard isBack else { throw CodexExchangeTrouble.brokenOff }
                if let to, before != nil { try? FileManager.default.removeItem(at: to) }
                finish()
                throw CodexExchangeTrouble.notWritten
            }
            // Codex has it. A copy that stays behind is taken away on the next start.
            if (try? FileManager.default.removeItem(at: from)) != nil { try? after(.cleared) }
        }
    }

    // MARK: After one that was broken off

    public enum Recovery: Equatable, Sendable {
        case nothing
        /// Codex has the one that was to come.
        case moved(arriving: String, leaving: String?)
        /// Codex has the one it had. `made` was only made for the exchange.
        case stayed(made: String?)
        /// Neither can be told: every file stays, and what was saved is an account.
        case unclear(leaving: String?)
        /// Codex is at its sign-in now; the next start looks again.
        case later
    }

    /// Never takes a sign-in away unless Codex itself has the same account.
    public func recover() -> Recovery {
        guard isUnderWay else { return .nothing }
        guard let note, let from = kept(note.arriving) else {
            finish()
            return .unclear(leaving: nil)
        }
        let to = note.leaving.flatMap { kept($0) }
        func login(_ file: URL?) -> CodexLogin? { file.flatMap { (try? read($0)) ?? nil }.flatMap { try? CodexLogin($0) } }
        func isThere(_ file: URL?) -> Bool { file.map { FileManager.default.fileExists(atPath: $0.path) } ?? false }
        do {
            return try locked(wait: 0) {
                let now = login(live)
                if let now, let coming = login(from), now.isSame(as: coming) {
                    try FileManager.default.removeItem(at: from)
                    return .moved(arriving: note.arriving, leaving: note.leaving)
                }
                if !isThere(from) { return .moved(arriving: note.arriving, leaving: note.leaving) }
                if !isThere(to) { return .stayed(made: note.isNew ? note.leaving : nil) }
                if let now, let saved = login(to), now.isSame(as: saved), let to {
                    try FileManager.default.removeItem(at: to)
                    return .stayed(made: note.isNew ? note.leaving : nil)
                }
                return .unclear(leaving: note.leaving)
            }
        } catch { return .later }
    }

    // MARK: Files

    /// nil: there is none. A link, or a file with a second name, is another tool's.
    private func read(_ file: URL) throws -> Data? {
        var info = stat()
        guard lstat(file.path, &info) == 0 else {
            if errno == ENOENT { return nil }
            throw CodexExchangeTrouble.unreadable
        }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else { throw CodexExchangeTrouble.keptElsewhere }
        guard info.st_size < 1 << 20, let data = try? Data(contentsOf: file) else { throw CodexExchangeTrouble.unreadable }
        return data
    }

    /// Whole or not at all, for this person's eyes only, and read back.
    private func put(_ data: Data, at file: URL) throws {
        let part = file.deletingLastPathComponent().appendingPathComponent(".auth-\(UUID().uuidString)")
        let descriptor = open(part.path, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw CodexExchangeTrouble.notWritten }
        defer { unlink(part.path) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        let isWritten = (try? handle.write(contentsOf: data)) != nil && fsync(descriptor) == 0
        guard close(descriptor) == 0, isWritten, rename(part.path, file.path) == 0,
              (try? Data(contentsOf: file)) == data else { throw CodexExchangeTrouble.notWritten }
    }

    /// Codex's own two locks, in the order it takes them itself.
    private func locked<Value>(wait: TimeInterval, _ work: () throws -> Value) throws -> Value {
        guard FileManager.default.fileExists(atPath: home.path) else { throw CodexExchangeTrouble.keptElsewhere }
        var held: [Int32] = []
        defer { for descriptor in held.reversed() { flock(descriptor, LOCK_UN); close(descriptor) } }
        let end = Date().addingTimeInterval(wait)
        for name in ["auth.lock", Self.fileName + ".lock"] {
            let descriptor = open(home.appendingPathComponent(name).path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard descriptor >= 0 else { throw CodexExchangeTrouble.locked }
            held.append(descriptor)
            while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
                guard Date() < end else { throw CodexExchangeTrouble.locked }
                usleep(20_000)
            }
        }
        return try work()
    }
}

/// Whether Codex is in the middle of something.
public enum CodexWork: Equatable, Sendable {
    case none
    /// So many chats have an answer under way, or wait for a yes.
    case chats(Int)
    /// A command of Codex's runs outside its app: in Terminal, in an editor.
    case elsewhere
    case unreadable

    public var words: String {
        switch self {
        case .none: "Codex has nothing under way"
        case .chats(1): "Waits until Codex is done with 1 chat"
        case .chats(let count): "Waits until Codex is done with \(count) chats"
        case .elsewhere: "Waits until Codex ends in Terminal or another app"
        case .unreadable: "AOM couldn’t tell whether Codex is at work, so it changed nothing."
        }
    }
}

public enum CodexRecords {
    private static let begins = ["task_started", "turn_started"], ends = ["task_complete", "turn_complete", "turn_aborted"]
    private static let marks = (begins.map { ($0, true) } + ends.map { ($0, false) }).map { (Data("\"type\":\"\($0.0)\"".utf8), $0.1) }

    /// The chats with a turn under way: those of the records written to since
    /// the oldest Codex that runs began whose last word of a turn is that it
    /// started. nil: the records can't be read.
    public static func open(in sessions: URL, since start: Date) -> Int? {
        guard FileManager.default.fileExists(atPath: sessions.path) else { return 0 }
        var failed = false
        guard (try? FileManager.default.contentsOfDirectory(atPath: sessions.path)) != nil,
              let all = FileManager.default.enumerator(at: sessions, includingPropertiesForKeys: [.contentModificationDateKey],
                                                       errorHandler: { _, _ in failed = true; return false }) else { return nil }
        var count = 0
        for case let file as URL in all where file.pathExtension == "jsonl" {
            guard let changed = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { return nil }
            guard changed >= start else { continue }
            guard let isOpen = isOpen(file) else { return nil }
            if isOpen { count += 1 }
        }
        return failed ? nil : count
    }

    /// From the end backwards: what Codex said of a turn last may be megabytes
    /// before the end. A mark inside a chat's own text has its quotes escaped.
    static func isOpen(_ file: URL, chunk: Int = 256 << 10) -> Bool? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard var end = try? handle.seekToEnd() else { return nil }
        var tail = Data()
        while end > 0 {
            let start = end > UInt64(chunk) ? end - UInt64(chunk) : 0
            guard (try? handle.seek(toOffset: start)) != nil, let read = try? handle.read(upToCount: Int(end - start)), !read.isEmpty else { return nil }
            let data = read + tail
            let last = marks.compactMap { mark, isStart in data.range(of: mark, options: .backwards).map { ($0.lowerBound, isStart) } }.max { $0.0 < $1.0 }
            if let last { return last.1 }
            tail = Data(data.prefix(64))
            end = start
        }
        return false
    }
}

public extension AgentLimits {
    /// The figures go with the account: those of the one that comes are Codex's
    /// own from now on, and Codex's own go with the one that leaves.
    static func exchanged(_ all: [AgentLimit], arriving: AgentAccount, leaving: AgentAccount?) -> [AgentLimit] {
        let moved = all.compactMap { limit -> AgentLimit? in
            guard limit.agent == .codex else { return limit }
            if limit.account == arriving.id {
                var limit = limit
                (limit.account, limit.accountTitle) = (nil, nil)
                return limit
            }
            return limit.account == nil ? leaving.map { limit.of($0) } : limit
        }
        return merged([], moved)
    }

    /// What is kept under a limit's name, under the name it has now.
    static func exchanged<Value>(_ kept: [String: Value], arriving: String, leaving: String?) -> [String: Value] {
        let own = CodingAgent.codex.rawValue + ".", coming = own + "#" + arriving + "."
        return Dictionary(kept.compactMap { key, value in
            if key.hasPrefix(coming) { return (own + key.dropFirst(coming.count), value) }
            guard key.hasPrefix(own), !key.hasPrefix(own + "#") else { return (key, value) }
            return leaving.map { (own + "#" + $0 + "." + key.dropFirst(own.count), value) }
        }, uniquingKeysWith: { one, _ in one })
    }
}
