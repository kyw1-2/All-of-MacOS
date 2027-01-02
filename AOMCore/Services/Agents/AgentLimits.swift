import Darwin
import Foundation

/// 9.4 (new feature 1): what is left of a coding agent's usage limits. Claude
/// Code tells its status line, Codex writes it into its session's record, and
/// both write down when a limit was reached. 9.5: what they write while they
/// work is no word for a round nobody worked in, so they are asked as well
/// (`AgentAsk`), and Antigravity with them. No token and no cookie is read.
public enum CodingAgent: String, Codable, CaseIterable, Sendable {
    case claude, codex, antigravity
    /// 9.13: the Codex account DeepSeek Harness is signed in to, apart from
    /// Codex's own sign-in.
    case harness

    public var name: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .antigravity: "Antigravity"
        case .harness: "Codex in DSH"
        }
    }
}

/// One limit as its agent last told it.
public struct AgentLimit: Codable, Equatable, Sendable, Identifiable {
    public var agent: CodingAgent
    /// How long the limit runs: 300 for five hours, 10,080 for a week. The
    /// agents have changed the places of the two; the length names a limit.
    public var minutes: Int
    /// In percent; more than 100 has been seen.
    public var used: Double
    public var resets: Date?
    public var seen: Date
    /// The models it is for, where an agent counts them apart: "Gemini",
    /// "Claude and GPT".
    public var group: String?
    /// 9.16: of which added account; nil is the one its command is signed in to
    /// on this Mac, as it always was.
    public var account: String?
    /// "Codex 2", "Codex · Work".
    public var accountTitle: String?

    public init(agent: CodingAgent, minutes: Int, used: Double, resets: Date?, seen: Date, group: String? = nil) {
        (self.agent, self.minutes, self.used, self.resets, self.seen, self.group) = (agent, minutes, used, resets, seen, group)
    }

    /// The same limit as one of an added account's.
    public func of(_ account: AgentAccount) -> AgentLimit {
        var limit = self
        (limit.account, limit.accountTitle) = (account.id, account.title)
        return limit
    }

    public var id: String { [agent.rawValue, account.map { "#" + $0 }, group, String(minutes)].compactMap { $0 }.joined(separator: ".") }
    /// Where there is little room: "Gemini", "Codex".
    public var brief: String { group ?? accountTitle ?? agent.name }
    /// "Antigravity Gemini", or the agent's name alone.
    public var owner: String { [accountTitle ?? agent.name, group].compactMap { $0 }.joined(separator: " ") }

    /// "5h", "7d".
    public var short: String { minutes % 1440 == 0 ? "\(minutes / 1440)d" : minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes)m" }
    /// "5-hour limit", "weekly limit".
    public var name: String {
        switch minutes {
        case 10_080: "weekly limit"
        case 1440: "daily limit"
        case 40_320...44_640: "monthly limit"
        case _ where minutes % 1440 == 0: "\(minutes / 1440)-day limit"
        case _ where minutes % 60 == 0: "\(minutes / 60)-hour limit"
        default: "\(minutes)-minute limit"
        }
    }

    public var percent: Int { Int(min(100, max(0, used)).rounded(.down)) }
    public var isReached: Bool { used >= 100 }
    /// When it begins anew, as far as is known.
    public var validUntil: Date { resets ?? seen.addingTimeInterval(Double(minutes) * 60) }
    /// It has begun anew since, and how much of it is used nobody has said.
    public func isOver(at now: Date) -> Bool { validUntil <= now }
    /// Ten minutes on, it is said how old a value is.
    public func isOld(at now: Date) -> Bool { now.timeIntervalSince(seen) > 600 }
    /// From then on it says nothing of now, and no figure is shown for it: a
    /// whole round later. What Claude's app noted, which has no time of a
    /// reset, is out of date sooner: the app looks a few times a day.
    public var staleAt: Date { seen.addingTimeInterval(agent == .claude && resets == nil ? 3600 : 5 * 3600) }
    public func isStale(at now: Date) -> Bool { staleAt <= now }

    /// "1:40", "2d": until it begins anew.
    public func timeLeft(at now: Date) -> String? {
        guard let resets, resets > now else { return nil }
        let left = Int((resets.timeIntervalSince(now) / 60).rounded(.up))
        return left >= 1440 ? "\(Int((Double(left) / 1440).rounded()))d" : String(format: "%d:%02d", left / 60, left % 60)
    }

    /// "5h 62% · 1:40".
    public func line(at now: Date) -> String {
        ["\(short) \(percent)%", timeLeft(at: now)].compactMap { $0 }.joined(separator: " · ")
    }
}

public enum AgentLimits {
    /// Of all that is known, the newest of each limit, in order.
    public static func merged(_ known: [AgentLimit], _ new: [AgentLimit]) -> [AgentLimit] {
        var byID = Dictionary(known.map { ($0.id, $0) }, uniquingKeysWith: { $0.seen >= $1.seen ? $0 : $1 })
        for var limit in new where byID[limit.id].map({ $0.seen <= limit.seen }) ?? true {
            // Claude's app writes no time of a reset down; one that was told
            // before and is still to come holds.
            if limit.resets == nil, let resets = byID[limit.id]?.resets, resets > limit.seen { limit.resets = resets }
            byID[limit.id] = limit
        }
        return byID.values.sorted(by: inOrder)
    }

    /// The agents in the order they are shown, and of each the shorter limit first.
    private static func inOrder(_ one: AgentLimit, _ other: AgentLimit) -> Bool {
        func place(_ limit: AgentLimit) -> (Int, String, Int, Int, String) {
            let agent = CodingAgent.allCases.firstIndex(of: limit.agent) ?? 0
            // Antigravity's own models before the others it offers.
            let group = limit.group == nil ? 0 : limit.group == "Gemini" ? 1 : 2
            return (agent, limit.account ?? "", group, limit.minutes, limit.group ?? "")
        }
        return place(one) < place(other)
    }

    /// An agent that was asked named all its limits. One it didn't name is
    /// gone: a plan that ended, whose five hours stood there as begun anew.
    public static func answered(_ known: [AgentLimit], by agent: CodingAgent, account: String? = nil, _ new: [AgentLimit]) -> [AgentLimit] {
        let named = Set(new.map(\.id))
        return merged(known.filter { $0.agent != agent || $0.account != account || named.contains($0.id) }, new)
    }

    /// The one that ends first: of those that run, the most used.
    public static func tightest(_ all: [AgentLimit], at now: Date) -> AgentLimit? {
        all.filter { !$0.isOver(at: now) }.max { ($0.used, -$0.minutes) < ($1.used, -$1.minutes) }
    }

    // MARK: What the agents write

    static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite else { return nil }
        return number.doubleValue
    }

    /// A window's length. 9.6.2: looked at before it is made a whole number,
    /// which ends the app for one that is too large.
    static func minutes(_ value: Any?) -> Int? {
        number(value).flatMap { (1...100_000).contains($0) ? Int($0) : nil }
    }

    static func date(_ value: Any?) -> Date? {
        number(value).flatMap { $0 > 1_000_000_000 && $0 < 10_000_000_000 ? Date(timeIntervalSince1970: $0) : nil }
    }

    /// The JSON Claude Code hands its status line. A limit it doesn't name (an
    /// account without a plan, before the first answer) is unknown, not 0 %.
    public static func claudeStatus(_ data: Data, at now: Date) -> [AgentLimit] {
        guard let all = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let limits = all["rate_limits"] as? [String: Any] else { return [] }
        return [("five_hour", 300), ("seven_day", 10_080)].compactMap { key, minutes in
            guard let limit = limits[key] as? [String: Any], let used = number(limit["used_percentage"]) else { return nil }
            return AgentLimit(agent: .claude, minutes: minutes, used: used, resets: date(limit["resets_at"]), seen: now)
        }
    }

    /// One line of a Claude Code session's record, where it was refused an
    /// answer. The words "limit" and "resets" in a conversation are none.
    public static func claudeRecord(_ line: Data) -> AgentLimit? {
        guard let entry = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              entry["isApiErrorMessage"] as? Bool == true, let limit = entry["quotaLimits"] as? [String: Any],
              limit["status"] as? String == "rejected", let kind = limit["rateLimitType"] as? String,
              let seen = (entry["timestamp"] as? String).flatMap(time) else { return nil }
        let minutes = kind.hasPrefix("five_hour") ? 300 : kind.hasPrefix("seven_day") ? 10_080 : 0
        guard minutes > 0, let resets = date(limit["resetsAt"]) else { return nil }
        return AgentLimit(agent: .claude, minutes: minutes, used: 100, resets: resets, seen: seen)
    }

    /// A write may end in a null snapshot or a model-specific row. Keep the
    /// last account measurement in the batch, even then.
    public static func latestCodex(_ lines: [Data]) -> [AgentLimit] {
        for line in lines.reversed() {
            let values = codexRecord(line)
            if !values.isEmpty { return values }
        }
        return []
    }

    /// One line of a Codex session's record: `token_count` has the limits.
    public static func codexRecord(_ line: Data) -> [AgentLimit] {
        guard let entry = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              let payload = entry["payload"] as? [String: Any], payload["type"] as? String == "token_count",
              let limits = payload["rate_limits"] as? [String: Any],
              // Others are for single models.
              (limits["limit_id"] as? String).map({ $0 == "codex" }) ?? true,
              let seen = (entry["timestamp"] as? String).flatMap(time) else { return [] }
        return ["primary", "secondary"].compactMap { key in
            guard let limit = limits[key] as? [String: Any], let used = number(limit["used_percent"]),
                  let minutes = minutes(limit["window_minutes"]) else { return nil }
            let resets = date(limit["resets_at"]) ?? number(limit["resets_in_seconds"]).map { seen.addingTimeInterval($0) }
            return AgentLimit(agent: .codex, minutes: minutes, used: used, resets: resets, seen: seen)
        }
    }

    /// What the usage add-on in DeepSeek Harness wrote down: the percentages and
    /// their times. A week on, nobody uses it any more.
    public static func harness(_ data: Data, now: Date) -> [AgentLimit] {
        guard let all = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let seen = (all["seen"] as? String).flatMap(time), seen <= now.addingTimeInterval(60), now.timeIntervalSince(seen) < 7 * 86_400,
              let limits = all["limits"] as? [[String: Any]] else { return [] }
        return limits.compactMap { limit in
            guard let used = number(limit["used"]), let minutes = minutes(limit["minutes"]) else { return nil }
            return AgentLimit(agent: .harness, minutes: minutes, used: used, resets: (limit["resets"] as? String).flatMap(time), seen: seen)
        }
    }

    static func time(_ text: String) -> Date? {
        (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(text, strategy: .iso8601))
    }

    // MARK: When it will be used up

    public struct Sample: Equatable, Sendable {
        public var at: Date, used: Double
        public init(at: Date, used: Double) { (self.at, self.used) = (at, used) }
    }

    /// At the pace of the last half hour, the moment a limit is used up; nil
    /// from fewer than three values, at no pace, or when it begins anew before.
    public static func runsOut(_ samples: [Sample], resets: Date?, now: Date) -> Date? {
        let recent = samples.filter { now.timeIntervalSince($0.at) <= 1800 && $0.at <= now }
        guard recent.count >= 3, let last = recent.last, last.used < 100 else { return nil }
        let count = Double(recent.count)
        let times = recent.map { $0.at.timeIntervalSince(now) }
        let middle = times.reduce(0, +) / count, mean = recent.map(\.used).reduce(0, +) / count
        let spread = times.reduce(0) { $0 + ($1 - middle) * ($1 - middle) }
        guard spread > 0 else { return nil }
        let pace = zip(times, recent).reduce(0) { $0 + ($1.0 - middle) * ($1.1.used - mean) } / spread
        guard pace > 0 else { return nil }
        let end = last.at.addingTimeInterval((100 - last.used) / pace)
        guard end > now, resets.map({ end < $0 }) ?? true else { return nil }
        return end
    }

    // MARK: What is said, and once

    /// What has been told of a limit in its present round.
    public struct Told: Codable, Equatable, Sendable {
        public var resets: Date?
        public var step: Int
    }

    /// Alert suppression belongs to an account, not to the primary Codex row.
    /// Copy from the original dictionary so stale alias values cannot win
    /// against the latest primary observation. DSH and other agents are untouched.
    public static func ownerChanged<Value>(_ kept: [String: Value], leaving: String?, arriving: String?) -> [String: Value] {
        let own = CodingAgent.codex.rawValue + ".", alias = own + "#"
        let incoming = arriving.map { alias + $0 + "." }, outgoing = leaving.map { alias + $0 + "." }
        var next = kept
        for (key, _) in kept where key.hasPrefix(own) &&
            (!key.hasPrefix(alias) || incoming.map(key.hasPrefix) == true || outgoing.map(key.hasPrefix) == true) {
            next.removeValue(forKey: key)
        }
        for (key, value) in kept where key.hasPrefix(own) {
            if let incoming, key.hasPrefix(incoming) {
                next[own + key.dropFirst(incoming.count)] = value
            } else if let outgoing, !key.hasPrefix(alias) {
                next[outgoing + key.dropFirst(own.count)] = value
            }
        }
        return next
    }

    public static let steps = [70, 90, 100]

    /// The step to tell of, once for each round of a limit. An agent's
    /// word for the moment of a reset varies by seconds, which is the same round.
    public static func step(for limit: AgentLimit, told: inout [String: Told], now: Date) -> Int? {
        guard !limit.isOver(at: now) else { return nil }
        let before = told[limit.id].flatMap { told in
            switch (told.resets, limit.resets) {
            case (let old?, let new?): abs(old.timeIntervalSince(new)) < 900 ? told.step : nil
            default: told.resets == limit.resets ? told.step : nil
            }
        } ?? 0
        let step = steps.last { limit.used >= Double($0) } ?? 0
        guard step > before else { return nil }
        told[limit.id] = Told(resets: limit.resets, step: step)
        return step
    }
}

/// The new lines of the records agents write, which grow to hundreds of
/// megabytes: each time only what has been added, and of a record seen for the
/// first time only its end.
public struct AgentRecordTail: Sendable {
    public static let first = 256 << 10, most = 4 << 20
    private struct Cursor: Sendable {
        let device: dev_t
        let inode: ino_t
        let offset: UInt64
    }
    private var read: [String: Cursor] = [:]

    public init() {}

    /// The whole lines with `word` in them.
    public mutating func lines(of path: String, with word: String) -> [Data] {
        guard let file = try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)) else { read[path] = nil; return [] }
        defer { try? file.close() }
        // Identify the open descriptor, not the path: a rotated file can
        // already be as large as its predecessor when the event arrives.
        var info = stat()
        guard fstat(file.fileDescriptor, &info) == 0, info.st_size >= 0 else { return [] }
        let size = UInt64(info.st_size)
        func back(_ bytes: Int) -> UInt64 { size > UInt64(bytes) ? size - UInt64(bytes) : 0 }
        let previous = read[path].flatMap { cursor in
            cursor.device == info.st_dev && cursor.inode == info.st_ino ? cursor.offset : nil
        }
        var start = previous ?? back(Self.first)
        if start > size { start = 0 }
        start = max(start, back(Self.most))
        // The byte before a bounded tail distinguishes a complete first
        // record from the end of an older line. Keep partial final lines.
        let checkBoundary = start > 0 && start != previous
        let offset = checkBoundary ? start - 1 : start
        guard size > start, (try? file.seek(toOffset: offset)) != nil,
              let data = try? file.read(upToCount: Int(size - offset)),
              let end = data.lastIndex(of: 0x0A), end - data.startIndex >= (checkBoundary ? 1 : 0) else { return [] }
        read[path] = Cursor(device: info.st_dev, inode: info.st_ino, offset: offset + UInt64(end - data.startIndex) + 1)
        let needle = Data(word.utf8)
        var found: [Data] = [], from = data.startIndex
        if checkBoundary, let newline = data.firstIndex(of: 0x0A) { from = newline + 1 }
        guard from < end, !needle.isEmpty else { return [] }
        while let hit = data.range(of: needle, in: from..<end) {
            let begin = data[data.startIndex..<hit.lowerBound].lastIndex(of: 0x0A).map { $0 + 1 } ?? data.startIndex
            let stop = data[hit.upperBound...].firstIndex(of: 0x0A) ?? end
            found.append(data[begin..<stop])
            guard stop < end else { break }
            from = stop + 1
        }
        return found
    }
}
