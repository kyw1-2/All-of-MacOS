import Foundation

/// 9.5: asks the coding agents themselves what is left of their limits, each
/// the way its maker lets other programs ask: Codex over its app server, Claude
/// Code with a control request, Antigravity over ACP. The agent signs in as it
/// always does. AOM reads no token, and no model answers, so asking uses
/// nothing up and begins no round of a limit.
public enum AgentTrouble: String, Equatable, Sendable {
    /// Its command isn't on this Mac.
    case missing
    /// Its command is too old to be asked.
    case old
    case signedOut
    /// It answered, and has no limits to tell of.
    case none
    /// No answer in time, or one that can't be read.
    case silent
}

public enum AgentAnswer: Equatable, Sendable {
    case limits([AgentLimit])
    case trouble(AgentTrouble)

    static func of(_ limits: [AgentLimit]) -> AgentAnswer { limits.isEmpty ? .trouble(.none) : .limits(limits) }
}

/// One conversation in lines of JSON. Pure: what is said first, and what to
/// each line that comes back.
public protocol AgentTalk {
    var opening: [Data] { get }
    var answer: AgentAnswer? { get }
    mutating func hear(_ message: [String: Any]) -> [Data]
}

enum AgentLine {
    static func data(_ object: [String: Any]) -> Data {
        var line = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        line.append(0x0A)
        return line
    }

    static func request(_ id: Int, _ method: String, _ params: [String: Any]? = nil) -> Data {
        var line: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method]
        if let params { line["params"] = params }
        return data(line)
    }

    /// The error of an answer, as a trouble. Each agent words "sign in" its own way.
    static func trouble(_ error: Any?) -> AgentTrouble? {
        guard let error = error as? [String: Any] else { return nil }
        if (error["code"] as? NSNumber)?.intValue == -32_000 { return .signedOut }
        let text = (error["message"] as? String ?? "").lowercased()
        if (error["code"] as? NSNumber)?.intValue == -32_601 { return .old }
        return text.contains("auth") || text.contains("sign in") || text.contains("log in") ? .signedOut : .silent
    }

    static let client: [String: Any] = ["name": "all-of-macos", "title": "All of MacOS", "version": "9.5"]
}

// MARK: Codex

/// `codex app-server`: `account/rateLimits/read` says what the limits are now,
/// whether Codex was used in this round or not. Its session records, which
/// were all AOM had, say nothing before the first answer of a round.
public struct CodexTalk: AgentTalk {
    public private(set) var answer: AgentAnswer?
    private let now: Date

    public init(now: Date = Date()) { self.now = now }

    public static let arguments = ["app-server"]
    public var opening: [Data] { [AgentLine.request(0, "initialize", ["clientInfo": AgentLine.client])] }

    public mutating func hear(_ message: [String: Any]) -> [Data] {
        guard message["method"] == nil, let id = (message["id"] as? NSNumber)?.intValue else { return [] }
        if let trouble = AgentLine.trouble(message["error"]) { answer = .trouble(trouble); return [] }
        if id == 0 { return [AgentLine.data(["jsonrpc": "2.0", "method": "initialized"]), AgentLine.request(1, "account/rateLimits/read")] }
        answer = .of(Self.limits(message["result"] as? [String: Any] ?? [:], at: now))
        return []
    }

    static func limits(_ result: [String: Any], at now: Date) -> [AgentLimit] {
        let own = (result["rateLimitsByLimitId"] as? [String: Any])?["codex"] ?? result["rateLimits"]
        guard let limits = own as? [String: Any] else { return [] }
        return ["primary", "secondary"].compactMap { key in
            guard let limit = limits[key] as? [String: Any], let used = AgentLimits.number(limit["usedPercent"]),
                  let minutes = AgentLimits.number(limit["windowDurationMins"]).map({ Int($0) }), (1...100_000).contains(minutes) else { return nil }
            return AgentLimit(agent: .codex, minutes: minutes, used: used, resets: AgentLimits.date(limit["resetsAt"]), seen: now)
        }
    }
}

// MARK: Claude Code

/// `get_usage`, the data of Claude Code's own `/usage`.
public struct ClaudeTalk: AgentTalk {
    public private(set) var answer: AgentAnswer?
    private let now: Date

    public init(now: Date = Date()) { self.now = now }

    /// Without the person's settings, so no hook, plugin or server of theirs
    /// starts for a question, and nothing is kept of it.
    public static let arguments = ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
                                   "--strict-mcp-config", "--setting-sources", "", "--no-session-persistence"]
    static let id = "aom-usage"
    public var opening: [Data] {
        [AgentLine.data(["type": "control_request", "request_id": Self.id, "request": ["subtype": "get_usage", "skip_behaviors": true] as [String: Any]])]
    }

    public mutating func hear(_ message: [String: Any]) -> [Data] {
        guard message["type"] as? String == "control_response", let response = message["response"] as? [String: Any],
              response["request_id"] as? String == Self.id else { return [] }
        guard response["subtype"] as? String == "success", let usage = response["response"] as? [String: Any] else { answer = .trouble(.old); return [] }
        let limits = Self.limits(usage["rate_limits"] as? [String: Any] ?? [:], at: now)
        answer = limits.isEmpty && usage["subscription_type"] as? String == nil ? .trouble(.signedOut) : .of(limits)
        return []
    }

    static func limits(_ limits: [String: Any], at now: Date) -> [AgentLimit] {
        func limit(_ minutes: Int, _ used: Any?, _ resets: Any?, group: String? = nil) -> AgentLimit? {
            AgentLimits.number(used).map { AgentLimit(agent: .claude, minutes: minutes, used: $0, resets: (resets as? String).flatMap(AgentLimits.time), seen: now, group: group) }
        }
        if let rows = limits["limits"] as? [[String: Any]], !rows.isEmpty {
            return rows.compactMap { row in
                let kind = row["kind"] as? String ?? ""
                let model = ((row["scope"] as? [String: Any])?["model"] as? [String: Any])?["display_name"] as? String
                guard let minutes = kind == "session" ? 300 : kind.hasPrefix("weekly") ? 10_080 : nil, kind != "weekly_scoped" || model != nil else { return nil }
                return limit(minutes, row["percent_precise"] ?? row["percent"], row["resets_at"], group: model)
            }
        }
        return [("five_hour", 300), ("seven_day", 10_080)].compactMap { key, minutes in
            (limits[key] as? [String: Any]).flatMap { limit(minutes, $0["utilization_precise"] ?? $0["utilization"], $0["resets_at"]) }
        }
    }
}

// MARK: Antigravity

/// `agy acp`, the Agent Client Protocol server of Antigravity's command. From
/// 1.5.31 it offers `/usage`, which it answers without a model. A version that
/// doesn't offer it would hand the word to a model and use the limit up, so it
/// is sent only once it was offered.
public struct AntigravityTalk: AgentTalk {
    public private(set) var answer: AgentAnswer?
    private let now: Date
    /// An empty folder of AOM's: the agent looks at no work of anybody's.
    private let folder: String
    private var session: String?
    private var offers: Bool?
    private var hasAsked = false
    private var text = ""

    public init(folder: String, now: Date = Date()) { (self.folder, self.now) = (folder, now) }

    public static let arguments = ["acp", "--log-file", "/dev/null"]
    static let first = [1, 5, 31]
    public var opening: [Data] {
        [AgentLine.request(0, "initialize", ["protocolVersion": 1, "clientCapabilities": [String: Any](), "clientInfo": AgentLine.client])]
    }

    public mutating func hear(_ message: [String: Any]) -> [Data] {
        if let method = message["method"] as? String {
            guard method == "session/update", let params = message["params"] as? [String: Any], let update = params["update"] as? [String: Any] else { return [] }
            return hear(update: update)
        }
        guard let id = (message["id"] as? NSNumber)?.intValue else { return [] }
        if let trouble = AgentLine.trouble(message["error"]) { answer = .trouble(trouble); return [] }
        let result = message["result"] as? [String: Any] ?? [:]
        switch id {
        case 0:
            if let version = (result["agentInfo"] as? [String: Any])?["version"] as? String, Self.isOld(version) { answer = .trouble(.old); return [] }
            return [AgentLine.request(1, "session/new", ["cwd": folder, "mcpServers": [Any]()])]
        case 1:
            session = result["sessionId"] as? String
            if session == nil { answer = .trouble(.silent) }
            return ask()
        case 2:
            answer = .of(Self.limits(text, at: now))
            return []
        default: return []
        }
    }

    private mutating func hear(update: [String: Any]) -> [Data] {
        switch update["sessionUpdate"] as? String {
        case "available_commands_update":
            offers = (update["availableCommands"] as? [[String: Any]] ?? []).contains { $0["name"] as? String == "usage" }
            return ask()
        case "agent_message_chunk" where hasAsked:
            text += (update["content"] as? [String: Any])?["text"] as? String ?? ""
        default: break
        }
        return []
    }

    /// The commands may be told before the session has its name, or after.
    private mutating func ask() -> [Data] {
        guard let session, let offers, !hasAsked, answer == nil else { return [] }
        guard offers else { answer = .trouble(.old); return [] }
        hasAsked = true
        return [AgentLine.request(2, "session/prompt", ["sessionId": session, "prompt": [["type": "text", "text": "/usage"]]])]
    }

    static func isOld(_ version: String) -> Bool {
        let parts = version.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        guard parts.count >= 2 else { return false }
        return parts.lexicographicallyPrecedes(first)
    }

    /// What `/usage` says: under "Quota", each group of models with its limits,
    /// "Weekly Limit Remaining: 75% (resets 2027-02-01 12:00 UTC)". A limit
    /// that is off, or told as a count, has no percent and is left out.
    static func limits(_ text: String, at now: Date) -> [AgentLimit] {
        var found: [AgentLimit] = [], group: String?, isQuota = false
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") { isQuota = line.lowercased().contains("quota"); continue }
            guard isQuota else { continue }
            let words = line.drop { "-*\u{2022} ".contains($0) }.replacingOccurrences(of: "*", with: "")
            guard let colon = words.range(of: ": ") else {
                group = words.isEmpty ? group : words.replacingOccurrences(of: " models", with: "", options: [.caseInsensitive, .backwards, .anchored])
                continue
            }
            let rest = words[colon.upperBound...]
            guard let minutes = minutes(String(words[..<colon.lowerBound])), let sign = rest.firstIndex(of: "%"),
                  let left = Double(rest[..<sign].trimmingCharacters(in: .whitespaces)), (0...100).contains(left) else { continue }
            found.append(AgentLimit(agent: .antigravity, minutes: minutes, used: 100 - left, resets: resets(String(rest)), seen: now, group: group))
        }
        return found
    }

    private static func minutes(_ name: String) -> Int? {
        let name = name.lowercased()
        if name.contains("five hour") || name.contains("5-hour") || name.contains("5 hour") { return 300 }
        return name.contains("daily") ? 1440 : name.contains("weekly") ? 10_080 : name.contains("monthly") ? 43_200 : nil
    }

    private static func resets(_ text: String) -> Date? {
        guard let word = text.range(of: "resets ") else { return nil }
        let told = text[word.upperBound...].prefix { $0 != ")" }.trimmingCharacters(in: .whitespaces)
        let form = DateFormatter()
        form.locale = Locale(identifier: "en_US_POSIX")
        form.timeZone = TimeZone(identifier: "UTC")
        form.dateFormat = "yyyy-MM-dd HH:mm 'UTC'"
        return form.date(from: told) ?? AgentLimits.time(told)
    }
}

// MARK: Holding one

public enum AgentAsk {
    /// Holds one conversation and ends the agent. Blocking: off the main thread.
    public static func hold<Talk: AgentTalk>(_ talk: Talk, with executable: String, _ arguments: [String], environment: [String: String],
                                             folder: URL, timeout: TimeInterval = 30) -> AgentAnswer {
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = folder
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        AgentPipeReader.disableSIGPIPE(input.fileHandleForWriting)
        let state = AOMLocked(talk), lines = AgentPipeReader(), done = DispatchSemaphore(value: 0)
        let say = { (all: [Data]) in for line in all { try? input.fileHandleForWriting.write(contentsOf: line) } }
        output.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { handle.readabilityHandler = nil; done.signal(); return }
            for line in lines.appendOutput(chunk) {
                guard state.value.answer == nil, let message = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { continue }
                say(state.withValue { $0.hear(message) })
                if state.value.answer != nil { done.signal() }
            }
        }
        do { try process.run() } catch {
            output.fileHandleForReading.readabilityHandler = nil
            return .trouble(.missing)
        }
        say(talk.opening)
        _ = done.wait(timeout: .now() + timeout)
        output.fileHandleForReading.readabilityHandler = nil
        // Each ends by itself once nobody talks to it any more.
        try? input.fileHandleForWriting.close()
        let end = Date().addingTimeInterval(3)
        while process.isRunning, Date() < end { usleep(50_000) }
        AOMProcessRunner.stop(process)
        return state.value.answer ?? .trouble(.silent)
    }
}
