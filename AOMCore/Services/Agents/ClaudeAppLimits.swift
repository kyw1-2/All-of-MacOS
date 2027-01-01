import Foundation

/// 9.5.1: the limits as Claude's desktop app knows them, for people who never
/// signed in in Terminal. Two ways, and neither opens a sign-in: the app keeps
/// a history of the percentages in a file of its own, and Claude Code runs a
/// small extension in the app as it does in Terminal (`ClaudeExtension`).
public extension AgentLimits {
    /// The app's `plan-usage-history.json`: the last reading in it. It has no
    /// word of when a limit begins anew, and is written only when the app
    /// looked, so it can be hours old. Whose account it was isn't read.
    static func claudeHistory(_ data: Data, now: Date) -> [AgentLimit] {
        guard let all = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let samples = all["samples"] as? [[String: Any]] else { return [] }
        let dated = samples.compactMap { sample in moment(sample["t"]).map { (at: $0, sample: sample) } }
        guard let last = dated.filter({ $0.at <= now.addingTimeInterval(60) }).max(by: { $0.at < $1.at }) else { return [] }
        let used = last.sample["u"] as? [String: Any] ?? last.sample
        return [("fh", 300), ("sd", 10_080)].compactMap { key, minutes in
            number(used[key]).map { AgentLimit(agent: .claude, minutes: minutes, used: $0, resets: nil, seen: last.at) }
        }
    }

    /// What the extension wrote.
    static func claudeExtension(_ data: Data, now: Date) -> [AgentLimit] {
        guard let all = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let seen = moment(all["seen"]), seen <= now.addingTimeInterval(60),
              let limits = all["limits"] as? [[String: Any]] else { return [] }
        return limits.compactMap { limit in
            let minutes = switch limit["kind"] as? String ?? "" { case "five_hour": 300; case "seven_day": 10_080; default: 0 }
            guard minutes > 0, let used = number(limit["percentUsed"]) else { return nil }
            return AgentLimit(agent: .claude, minutes: minutes, used: used, resets: (limit["resetsAt"] as? String).flatMap(time), seen: seen)
        }
    }

    /// Milliseconds, as JavaScript counts.
    private static func moment(_ value: Any?) -> Date? {
        number(value).flatMap { $0 > 1_000_000_000_000 && $0 < 10_000_000_000_000 ? Date(timeIntervalSince1970: $0 / 1000) : nil }
    }
}

/// A Claude Code extension of three small files. In `~/.claude/skills` it is
/// loaded by each new conversation, in the desktop app and in Terminal, and no
/// setting of Claude Code's is touched. After an answer Claude Code hands it
/// the percentages, and it writes them down for AOM.
public enum ClaudeExtension {
    public static let name = "aom-limits"

    /// The files by their place in the extension's folder. `target` is where it
    /// writes, and only while that file is there.
    public static func files(target: String) -> [String: String] {
        [".claude-plugin/plugin.json": """
         {
           "name": "\(name)",
           "version": "1.0.0",
           "description": "Tells All of MacOS how much of your plan's limits is used. All of MacOS puts it here and takes it away: Settings, AI, Agent Limits.",
           "author": { "name": "All of MacOS" }
         }

         """,
         "hooks/hooks.json": """
         { "modules": ["./register.ts"] }

         """,
         "hooks/register.ts": module(target: target)]
    }

    private static func module(target: String) -> String {
        let quoted = (try? JSONSerialization.data(withJSONObject: target, options: [.fragmentsAllowed, .withoutEscapingSlashes]))
            .map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
        return """
        import type { Register } from 'claude-code'

        // Put here by All of MacOS (Settings, AI, Agent Limits), which also takes it
        // away again. After an answer it writes the two percentages of your plan, and
        // when each begins anew, where All of MacOS looks. It reads nothing else, and
        // nothing leaves this Mac.
        const FILE = \(quoted)

        export const register: Register = on => {
          let last = ''
          let at = 0

          on('session.measure', async ($, e, next) => {
            // Whatever goes wrong here stays here.
            try {
              const limits = e.rateLimits
                .filter(limit => limit.kind === 'five_hour' || limit.kind === 'seven_day')
                .map(({ kind, percentUsed, resetsAt }) => ({ kind, percentUsed, resetsAt }))
              const text = JSON.stringify(limits)
              const now = await $.clock.now()

              // The file is there for as long as All of MacOS wants to know.
              if (limits.length > 0 && (text !== last || now - at >= 60_000) && (await $.fs.exists(FILE))) {
                await $.fs.write(FILE, JSON.stringify({ version: 1, seen: now, limits }))
                last = text
                at = now
              }
            } catch {}

            return next(e)
          })
        }

        """
    }
}

/// One small ring in the menu bar for each agent.
public struct AgentRing: Equatable, Sendable {
    public var agent: CodingAgent
    /// Of the limit with the least left. nil: nobody told it lately, which
    /// isn't 0 %.
    public var percent: Int?

    public init(agent: CodingAgent, percent: Int?) { (self.agent, self.percent) = (agent, percent) }
}

public extension AgentLimits {
    /// The agents that told something, and those `waiting` to, in their order.
    static func rings(_ all: [AgentLimit], at now: Date, waiting: Set<CodingAgent> = []) -> [AgentRing] {
        CodingAgent.allCases.compactMap { agent in
            // 9.16: the one the agent works with. The added accounts are in the list.
            let own = all.filter { $0.agent == agent && $0.account == nil }
            guard !own.isEmpty || waiting.contains(agent) else { return nil }
            return AgentRing(agent: agent, percent: tightest(own.filter { !$0.isStale(at: now) }, at: now)?.percent)
        }
    }

    /// "Claude Code 5h 15%, 7d 29% · Codex 5h 0%", for the pointer and VoiceOver.
    static func summary(_ all: [AgentLimit], at now: Date) -> String {
        var owners: [String] = []
        for limit in all where !owners.contains(limit.owner) { owners.append(limit.owner) }
        return owners.map { owner in
            let limits = all.filter { $0.owner == owner }.map { "\($0.short) " + ($0.isOver(at: now) ? "new" : "\($0.percent)%") }
            return "\(owner) \(limits.joined(separator: ", "))"
        }
        .joined(separator: " · ")
    }
}
