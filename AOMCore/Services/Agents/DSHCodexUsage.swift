import Foundation

/// The Codex sign-in DeepSeek Harness stores for its `llm-pi-ai/openai-codex`
/// route. AOM only reads it to ask ChatGPT's read-only usage endpoint; the
/// access token never goes beyond that request's Authorization header.
struct DSHCodexCredential: Equatable {
    let access: String
    let accountId: String?
    let expires: Date?
}

/// 9.10: Codex usage for the account connected to DeepSeek Harness.
///
/// The Codex app and its command keep their own sign-in under `~/.codex`; that
/// can be a different account from the one DeepSeek Harness was connected to.
/// When Harness has a Codex grant, AOM asks for that account's quota instead
/// of the command's. Without a grant it returns nil and the command is asked
/// as before, so Codex-only setups keep working.
public enum DSHCodexUsage {
    /// Codex's account usage endpoint behind ChatGPT sign-in. GET only; it
    /// starts no conversation and consumes no model quota.
    static let usageURL = URL(string: "https://chatgpt.com/backend-api/wham/usage")!
    static let credentialPath = ".credentials.yaml"
    static let defaultHomeName = ".dsh"
    static let homeEnvironmentKey = "DSH_HOME"
    static let credentialKey = "llm-pi-ai/openai-codex"

    private struct Reply {
        let data: Data?
        let response: URLResponse?
        let error: Error?
    }

    /// DeepSeek Harness's home: an explicit `DSH_HOME`, then `~/.dsh`.
    /// A configured `dshHome` in a profile is not visible here; callers with a
    /// custom profile path can pass the resolved home to `hasCredential(home:)`.
    public static func defaultHome(environment: [String: String] = ProcessInfo.processInfo.environment,
                                   fileManager: FileManager = .default) -> URL {
        if let configured = environment[homeEnvironmentKey]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !configured.isEmpty {
            let expanded = (configured as NSString).expandingTildeInPath
            if expanded.hasPrefix("/") { return URL(fileURLWithPath: expanded, isDirectory: true) }
        }
        return fileManager.homeDirectoryForCurrentUser.appendingPathComponent(defaultHomeName, isDirectory: true)
    }

    /// Whether DeepSeek Harness holds a readable Codex OAuth grant, under the
    /// given home folder. Does not contact the network.
    public static func hasCredential(home: URL = defaultHome()) -> Bool {
        guard let data = try? Data(contentsOf: home.appendingPathComponent(credentialPath)),
              let credential = credential(in: data) else { return false }
        return !credential.access.isEmpty
    }

    /// The quota answer for the account DeepSeek Harness is connected to, or
    /// nil when Harness has no Codex OAuth grant and the Codex command should
    /// be asked instead. A grant that is present is authoritative: a network
    /// or sign-in failure is reported as trouble rather than silently showing
    /// a different account's figures.
    public static func answer(home: URL = defaultHome(),
                              now: Date = Date(), timeout: TimeInterval = 20) -> AgentAnswer? {
        guard let data = try? Data(contentsOf: home.appendingPathComponent(credentialPath)),
              let credential = credential(in: data) else { return nil }
        if let expires = credential.expires, expires <= now { return .trouble(.signedOut) }
        var request = URLRequest(url: usageURL)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(credential.access)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("codex_cli_rs/0.180.0-alpha.5.1", forHTTPHeaderField: "User-Agent")
        if let accountId = credential.accountId {
            request.setValue(accountId, forHTTPHeaderField: "ChatGPT-Account-Id")
        }

        let done = DispatchSemaphore(value: 0)
        let reply = AOMLocked<Reply?>(nil)
        let task = URLSession.shared.dataTask(with: request) { data, response, error in
            reply.value = Reply(data: data, response: response, error: error)
            done.signal()
        }
        task.resume()
        if done.wait(timeout: .now() + timeout + 2) == .timedOut {
            task.cancel()
            return .trouble(.silent)
        }
        guard let reply = reply.value, reply.error == nil, let response = reply.response as? HTTPURLResponse else {
            return .trouble(.silent)
        }
        guard response.statusCode == 200, let data = reply.data else {
            return .trouble(response.statusCode == 401 || response.statusCode == 403 ? .signedOut : .silent)
        }
        return .of(limits(from: data, at: Date()))
    }

    // MARK: The credential Harness wrote

    /// Read the one grant from DeepSeek Harness's YAML credential store. Only
    /// the block under `records.llm-pi-ai/openai-codex.payload` is looked at;
    /// the rest of the store is never parsed or retained.
    static func credential(in data: Data) -> DSHCodexCredential? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        return credential(in: text)
    }

    static func credential(in text: String) -> DSHCodexCredential? {
        let rows = text.components(separatedBy: "\n").map { $0.replacingOccurrences(of: "\r", with: "") }
        var index = 0
        while index < rows.count {
            let row = rows[index], indent = indentation(row)
            if indent == 2, key(of: row) == credentialKey {
                return grant(in: rows, after: index)
            }
            index += 1
        }
        return nil
    }

    private static func grant(in rows: [String], after start: Int) -> DSHCodexCredential? {
        var payloadIndent: Int?
        var fields: [String: String] = [:]
        var index = start + 1
        while index < rows.count {
            let row = rows[index]
            let trimmed = row.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { index += 1; continue }
            let indent = indentation(row)
            if indent <= 2 { break }
            if let payloadIndent {
                if indent <= payloadIndent { break }
                if let (name, value) = pair(row) { fields[name] = value }
            } else if key(of: row) == "payload" {
                payloadIndent = indent
            }
            index += 1
        }
        guard fields["type"] == "oauth", let access = fields["access"], !access.isEmpty else { return nil }
        let expires = fields["expires"].flatMap { Double($0) }.flatMap { raw -> Date? in
            let seconds = raw > 1_000_000_000_000 ? raw / 1000 : raw
            return seconds > 0 ? Date(timeIntervalSince1970: seconds) : nil
        }
        return DSHCodexCredential(access: access, accountId: fields["accountId"], expires: expires)
    }

    private static func indentation(_ row: String) -> Int { row.prefix { $0 == " " }.count }

    private static func pair(_ row: String) -> (String, String)? {
        let trimmed = row.trimmingCharacters(in: .whitespaces)
        guard let colon = trimmed.firstIndex(of: ":") else { return nil }
        let name = trimmed[..<colon].trimmingCharacters(in: .whitespaces)
        var value = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        if value.count >= 2, let first = value.first, let last = value.last,
           (first == "\"" && last == "\"") || (first == "'" && last == "'") {
            value = String(value.dropFirst().dropLast())
        }
        return (name, value)
    }

    private static func key(of row: String) -> String? { pair(row)?.0 }

    // MARK: The read-only usage answer

    /// `rate_limit.primary_window` and `secondary_window`, in the same units
    /// AOM already stores for Codex: `used_percent`, `limit_window_seconds`
    /// and `reset_at` (Unix seconds). A missing window is unknown, not zero.
    static func limits(from data: Data, at now: Date) -> [AgentLimit] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let rate = root["rate_limit"] as? [String: Any] else { return [] }
        return ["primary_window", "secondary_window"].compactMap { name in
            guard let window = rate[name] as? [String: Any],
                  let used = AgentLimits.number(window["used_percent"]),
                  let seconds = AgentLimits.number(window["limit_window_seconds"]),
                  seconds >= 60, seconds <= 6_000_000 else { return nil }
            let minutes = Int((seconds / 60).rounded())
            let resets = AgentLimits.date(window["reset_at"])
                ?? AgentLimits.number(window["reset_after_seconds"]).map { now.addingTimeInterval($0) }
            return AgentLimit(agent: .codex, minutes: minutes, used: used, resets: resets, seen: now)
        }
    }
}
