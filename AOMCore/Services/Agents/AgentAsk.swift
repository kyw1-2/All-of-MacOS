import Foundation

/// 9.5: asks the coding agents themselves what is left of their limits, each
/// the way its maker lets other programs ask: Codex over its app server, Claude
/// Code with a control request, Antigravity with `agy usage`. The agent signs in as it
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
                  let minutes = AgentLimits.minutes(limit["windowDurationMins"]) else { return nil }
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

/// `agy usage --json`, what Antigravity's command says of its limits. It opens
/// no conversation and asks no model. 9.5.2: until then it was asked over ACP,
/// which made a conversation for each question and told the times in words.
public enum AntigravityUsage {
    public static let arguments = ["usage", "--json"]
    /// Ends with 0 when somebody is signed in, and with 1 when nobody is.
    public static let signedInArguments = ["login", "--status"]

    /// What it printed, or why it told nothing. nil: ask whether it is signed in.
    public static func answer(_ output: Data, error: String, at now: Date) -> AgentAnswer? {
        if let all = (try? JSONSerialization.jsonObject(with: output)) as? [String: Any],
           let data = (all["command"] as? [String: Any])?["data"] as? [String: Any], let groups = data["groups"] as? [[String: Any]] {
            return .of(groups.flatMap { limits($0, at: now) })
        }
        let words = (error + " " + String(decoding: output.prefix(2_000), as: UTF8.self)).lowercased()
        if words.contains("no quota") { return .trouble(.none) }
        if words.contains("unknown flag") || words.contains("not defined") || words.contains("unknown command") { return .trouble(.old) }
        return words.contains("sign in") || words.contains("signed in") || words.contains("log in") || words.contains("authenticat") ? .trouble(.signedOut) : nil
    }

    /// Each group of models has limits of its own. One that is off, or counted
    /// in something else, has no share and is left out.
    static func limits(_ group: [String: Any], at now: Date) -> [AgentLimit] {
        let name = (group["name"] as? String ?? "").replacingOccurrences(of: " models", with: "", options: [.caseInsensitive, .backwards, .anchored])
        return (group["buckets"] as? [[String: Any]] ?? []).compactMap { bucket in
            guard bucket["disabled"] as? Bool != true, let left = AgentLimits.number(bucket["remaining_fraction"]), (0...1).contains(left),
                  let minutes = ["window", "id", "name"].lazy.compactMap({ minutes(bucket[$0] as? String ?? "") }).first else { return nil }
            return AgentLimit(agent: .antigravity, minutes: minutes, used: 100 - left * 100, resets: (bucket["reset_time"] as? String).flatMap(AgentLimits.time),
                              seen: now, group: name.isEmpty ? nil : name)
        }
    }

    private static func minutes(_ name: String) -> Int? {
        let name = name.lowercased()
        if ["5h", "5-h", "5 h", "five", "session"].contains(where: name.contains) { return 300 }
        return name.contains("daily") ? 1440 : name.contains("week") ? 10_080 : name.contains("month") ? 43_200 : nil
    }
}

// MARK: Holding one

public enum AgentAsk {
    /// Holds one conversation and ends the agent. Blocking: off the main thread.
    public static func hold<Talk: AgentTalk>(_ talk: Talk, with executable: String, _ arguments: [String], environment: [String: String],
                                             folder: URL, timeout: TimeInterval = 30) -> AgentAnswer {
        guard let end = converse(talk, with: executable, arguments, environment: environment, folder: folder, timeout: timeout) else { return .trouble(.missing) }
        return end.answer ?? .trouble(.silent)
    }

    /// The same, for what else was said in it. nil: the command didn't start.
    public static func converse<Talk: AgentTalk>(_ talk: Talk, with executable: String, _ arguments: [String], environment: [String: String],
                                                 folder: URL, timeout: TimeInterval = 30) -> Talk? {
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = folder
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let writer = AOMProcessRunner.InputWriter(input.fileHandleForWriting)
        let state = AOMLocked(talk), lines = AgentPipeReader(), done = DispatchSemaphore(value: 0)
        let closed = AOMLocked(false), exited = DispatchSemaphore(value: 0)
        let say: @Sendable ([Data]) -> Void = { all in for line in all { writer.send(line) } }
        let receive: @Sendable ([String]) -> Void = { batch in
            for line in batch {
                guard state.value.answer == nil else { break }
                guard let message = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { continue }
                say(state.withValue { $0.hear(message) })
                if state.value.answer != nil { done.signal() }
            }
        }
        // An inherited stdout can outlive the agent. Process exit, EOF and
        // a complete answer are independent reasons to finish the read.
        process.terminationHandler = { _ in exited.signal(); done.signal() }
        let reader = output.fileHandleForReading
        reader.readabilityHandler = { handle in
            closed.withValue { finished in
                guard !finished else { return }
                let chunk = handle.availableData
                if chunk.isEmpty {
                    finished = true
                    handle.readabilityHandler = nil
                    receive(lines.finishOutput(Data()))
                    done.signal()
                } else {
                    receive(lines.appendOutput(chunk))
                }
            }
        }
        do { try process.run() } catch {
            reader.readabilityHandler = nil
            writer.cancel()
            return nil
        }
        say(talk.opening)
        let signalled = done.wait(timeout: .now() + timeout) == .success
        closed.withValue { finished in
            guard !finished else { return }
            finished = true
            reader.readabilityHandler = nil
            // Serialize the final nonblocking drain with availableData.
            if signalled, state.value.answer == nil {
                receive(lines.finishOutput(reader.drainWithoutWaiting(limit: 1 << 20)))
            }
        }
        writer.cancel()
        if process.isRunning, exited.wait(timeout: .now() + 3) == .timedOut {
            AOMProcessRunner.stop(process)
        }
        return state.value
    }
}
