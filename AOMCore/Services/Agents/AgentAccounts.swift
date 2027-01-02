import Foundation

/// 9.16: one more account of an agent, beside the one its command is signed in
/// to on this Mac. Each has a folder of its own that the agent's command keeps
/// the sign-in in, as both makers describe it (`CLAUDE_CONFIG_DIR`,
/// `CODEX_HOME`). AOM knows its name and its folder. 9.18: one of Codex's can
/// change places with the account Codex itself works with (`CodexExchange`).
public struct AgentAccount: Codable, Equatable, Identifiable, Sendable {
    /// Eight letters of the time it was added, which is the name of its folder
    /// and the order of the accounts.
    public let id: String
    public let agent: CodingAgent
    public var name: String
    /// Who is signed in, as the command itself says it.
    public var email: String?
    /// 9.18: since when Codex itself works with this one. Its folder is empty
    /// then: the sign-in is in `~/.codex`, and there is no second copy of it.
    public var inCodexSince: Date?

    public init(id: String, agent: CodingAgent, name: String, email: String? = nil, inCodexSince: Date? = nil) {
        (self.id, self.agent, self.name, self.email, self.inCodexSince) = (id, agent, name, email, inCodexSince)
    }

    /// "Codex 2" as it is, "Work" as "Codex · Work": beside no icon a name
    /// alone doesn't say whose limits they are.
    public var title: String { Self.title(name, of: agent) }

    static func title(_ name: String, of agent: CodingAgent) -> String {
        name.range(of: agent.shortName, options: .caseInsensitive) != nil ? name : agent.shortName + AOMMetaSeparator.value + name
    }

    /// The first that is free: the agent's own sign-in is the one without a number.
    public static func freeName(for agent: CodingAgent, among all: [AgentAccount]) -> String {
        let taken = Set(all.filter { $0.agent == agent }.map { $0.name.lowercased() })
        return (2...).lazy.map { "\(agent.shortName) \($0)" }.first { !taken.contains($0.lowercased()) } ?? agent.shortName
    }

    /// The account Codex came with, once another one takes its place.
    public static func firstName(among all: [AgentAccount]) -> String {
        all.contains { $0.agent == .codex && $0.name.lowercased() == "codex 1" } ? freeName(for: .codex, among: all) : "Codex 1"
    }

    /// What a person typed, or nil when there is nothing to call it.
    public static func cleanName(_ text: String) -> String? {
        let name = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return name.isEmpty ? nil : String(name.prefix(40))
    }
}

public extension CodingAgent {
    /// Where there is no room for "Claude Code".
    var shortName: String { self == .claude ? "Claude" : name }
    /// Its command keeps a sign-in in any folder it is given.
    var takesAccounts: Bool { self == .claude || self == .codex }

    /// Why there can't be a second one, said where somebody looks for it.
    var oneAccountReason: String? {
        switch self {
        case .claude, .codex: nil
        case .antigravity: "Google’s agy command keeps one sign-in for the whole Mac"
        case .harness: "DeepSeek Harness has a sign-in of its own"
        }
    }
}

/// The folders of the added accounts, in AOM's own support folder. Nothing
/// outside it is made, read or taken away here.
public struct AgentAccountFolders: Sendable {
    public let root: URL

    public init(root: URL = AOMSupportDirectory.folder("Agents/accounts")) { self.root = root.standardizedFileURL }

    public static func isID(_ text: String) -> Bool {
        text.utf8.count == 8 && text.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }
    }

    /// The next that is free, later than every one there is.
    public static func newID(at now: Date = Date(), among ids: [String]) -> String {
        let last = ids.compactMap { UInt32($0, radix: 16) }.max() ?? 0
        let time = UInt32(clamping: Int(now.timeIntervalSince1970))
        return String(format: "%08x", last < UInt32.max ? max(time, last + 1) : time)
    }

    public func folder(of id: String) -> URL? { Self.isID(id) ? root.appendingPathComponent(id, isDirectory: true) : nil }

    /// Codex wants its folder to be there. Only this person can open it.
    public func make(_ id: String) throws -> URL {
        guard let folder = folder(of: id) else { throw CocoaError(.fileWriteInvalidFileName) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return folder
    }

    /// Takes away the folder of one account and nothing else. A link in its
    /// place goes by itself; what it points to stays.
    public func remove(_ id: String) throws {
        guard let folder = folder(of: id) else { throw CocoaError(.fileWriteInvalidFileName) }
        guard folder.deletingLastPathComponent().standardizedFileURL.path == root.path else { throw CocoaError(.fileWriteNoPermission) }
        do { try FileManager.default.removeItem(at: folder) } catch CocoaError.fileNoSuchFile {}
    }

    private var list: URL { root.appendingPathComponent("accounts.json") }
    /// A list nobody could read, kept beside the new one.
    private var unread: URL { root.appendingPathComponent("accounts-unreadable.json") }

    /// Nil when there is a list that says nothing AOM knows.
    private func stored() -> [AgentAccount]? {
        guard FileManager.default.fileExists(atPath: list.path) else { return [] }
        return (try? Data(contentsOf: list)).flatMap { try? JSONDecoder().decode([AgentAccount].self, from: $0) }
    }

    public func read() -> [AgentAccount] {
        guard let all = stored() else { return [] }
        var seen = Set<String>()
        return all.filter { Self.isID($0.id) && $0.agent.takesAccounts && seen.insert($0.id).inserted }.sorted { $0.id < $1.id }
    }

    public func write(_ all: [AgentAccount]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if stored() == nil { try? FileManager.default.moveItem(at: list, to: unread) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(all).write(to: list, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: list.path)
    }

    /// Folders of sign-ins nobody finished before AOM quit. While there is a
    /// list that couldn't be read, a folder may be an account of it.
    public func unfinished(_ all: [AgentAccount]) -> [String] {
        guard stored() != nil, !FileManager.default.fileExists(atPath: unread.path) else { return [] }
        let known = Set(all.map(\.id))
        return ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).filter { Self.isID($0) && !known.contains($0) }
    }
}

public extension AgentSignIn {
    /// What an added account's command is started with: its own folder, and
    /// nothing that Terminal was told of a key or of another account.
    static func environment(_ all: [String: String], for account: AgentAccount, folder: URL) -> [String: String] {
        switch account.agent {
        case .codex:
            var all = all.filter { !$0.key.hasPrefix("CODEX_") && !$0.key.hasPrefix("OPENAI_") }
            all["CODEX_HOME"] = folder.path
            return all
        default: return environment(all, for: account.agent, claudeFolder: folder)
        }
    }

    static func endArguments(_ agent: CodingAgent) -> [String] { agent == .claude ? ["auth", "logout"] : ["logout"] }
}

/// Who is signed in, as an agent's command says it: the address and no more.
public enum AgentIdentity {
    public static let claudeArguments = ["auth", "status"]

    /// `claude auth status` prints JSON.
    public static func claude(_ output: Data) -> String? {
        ((try? JSONSerialization.jsonObject(with: output)) as? [String: Any]).flatMap { address($0["email"]) }
    }

    /// Long or odd, it is no address to show.
    static func address(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespaces), (3...120).contains(text.count), text.contains("@"),
              !text.contains(where: { $0.isNewline || $0.isWhitespace }) else { return nil }
        return text
    }
}

/// `account/read` over Codex's app server.
public struct CodexWho: AgentTalk {
    public private(set) var answer: AgentAnswer?
    /// An unavailable or incomplete answer is not evidence of sign-out.
    public enum Owner: Equatable, Sendable {
        case signedOut, named(String), other
        public var email: String? { if case .named(let email) = self { email } else { nil } }
    }
    public private(set) var owner: Owner?
    public var email: String? { owner?.email }

    public init() {}
    public var opening: [Data] { [AgentLine.request(0, "initialize", ["clientInfo": AgentLine.client])] }

    public mutating func hear(_ message: [String: Any]) -> [Data] {
        guard message["method"] == nil, let id = (message["id"] as? NSNumber)?.intValue else { return [] }
        if let trouble = AgentLine.trouble(message["error"]) { answer = .trouble(trouble); return [] }
        if id == 0 {
            return [AgentLine.data(["jsonrpc": "2.0", "method": "initialized"]), AgentLine.request(1, "account/read", ["refreshToken": false])]
        }
        guard id == 1 else { return [] }
        if let account = (message["result"] as? [String: Any])?["account"] {
            if account is NSNull { owner = .signedOut }
            else if let info = account as? [String: Any] {
                if let email = AgentIdentity.address(info["email"]) { owner = .named(email.lowercased()) }
                else if let kind = info["type"] as? String, kind != "chatgpt" { owner = .other }
            }
        }
        answer = .trouble(.none)
        return []
    }
}
