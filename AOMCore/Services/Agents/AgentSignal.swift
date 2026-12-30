import Foundation

/// 8.18 (spec U01; NotchNook Pro's agent approvals): a coding agent tells
/// AOM it waits for an approval, works or is done, and AOM says so under the
/// notch and in the menu bar. The agent's hook runs
/// `open -g "aom://agent?state=waiting&agent=claude&pid=$PPID"`; AOM reads
/// the rest (the terminal, its tab, the folder) from the process itself, so
/// no command text or code ever travels in the link.
public struct AgentSignal: Equatable {
    public enum State: String, CaseIterable {
        case waiting, working, done, clear

        public var words: String {
            switch self {
            case .waiting: "Needs approval"
            case .working: "Working"
            case .done: "Done"
            case .clear: "Cleared"
            }
        }

        /// The same state where only one short word has room.
        public var shortWords: String { self == .waiting ? "Approval" : words }
    }

    public var state: State
    /// "claude", "codex" or another short name the hook chose.
    public var agent: String
    /// The agent's process; the line goes when it ends.
    public var pid: Int32?
    /// An optional short label ("api", "tests"); the folder's name otherwise.
    public var label: String?

    public init(state: State, agent: String, pid: Int32?, label: String? = nil) {
        self.state = state
        self.agent = agent
        self.pid = pid
        self.label = label
    }

    /// Known agents keep their names; anything else is shown as written.
    public var agentName: String {
        switch agent.lowercased() {
        case "claude", "claude-code", "claudecode": "Claude"
        case "codex": "Codex"
        case "gemini": "Gemini"
        case "cursor": "Cursor"
        case "aider": "Aider"
        default: agent.prefix(1).uppercased() + agent.dropFirst()
        }
    }

    /// Parses `aom://agent?...`. Anything unexpected (an unknown key, a
    /// duplicate, a long or odd value) is refused, as for every AOM link.
    public static func parse(_ url: URL) -> AgentSignal? {
        guard url.scheme?.lowercased() == "aom", url.host?.lowercased() == "agent",
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/" else { return nil }
        let items = parts.queryItems ?? []
        guard Set(items.map(\.name)).count == items.count,
              Set(items.map(\.name)).isSubset(of: ["state", "agent", "pid", "label"]) else { return nil }
        let values = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        guard let state = values["state"].flatMap({ State(rawValue: $0.lowercased()) }) else { return nil }
        let agent = values["agent"] ?? "agent"
        guard isShortName(agent) else { return nil }
        var pid: Int32?
        if let raw = values["pid"] {
            guard let value = Int32(raw), value > 1 else { return nil }
            pid = value
        }
        var label: String?
        if let raw = values["label"]?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            guard raw.count <= 40, !raw.contains(where: { $0.isNewline || $0.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) } })
            else { return nil }
            label = raw
        }
        return AgentSignal(state: state, agent: agent, pid: pid, label: label)
    }

    static func isShortName(_ text: String) -> Bool {
        !text.isEmpty && text.count <= 24
            && text.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" || $0 == "." }
    }
}

/// The agents AOM has heard from, one line each (keyed by process, or by
/// name for a hook that sends none). Pure, so the tests drive the clock.
public struct AgentBoard: Equatable {
    public struct Line: Identifiable, Equatable {
        public var id: String
        public var signal: AgentSignal
        /// Where the agent runs: "Terminal", "iTerm2", "Ghostty".
        public var host: String?
        /// The terminal's tab, "ttys003".
        public var tty: String?
        /// The folder the agent works in, by its name.
        public var folder: String?
        public var since: Date
        public var updated: Date

        /// "my-repo · Terminal"; the label wins over the folder.
        public var place: String {
            [signal.label ?? folder, host].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: AOMMetaSeparator.value)
        }
    }

    /// Lines kept at most; the oldest finished ones go first.
    public static let limit = 8
    /// A finished line stays this long unless it is opened sooner.
    public static let doneLifetime: TimeInterval = 15 * 60
    /// A line not heard from for this long goes (a hook that never said done).
    public static let staleLifetime: TimeInterval = 6 * 60 * 60

    public private(set) var lines: [Line] = []

    public init(lines: [Line] = []) { self.lines = lines }

    public static func key(for signal: AgentSignal) -> String {
        signal.pid.map { "pid:\($0)" } ?? "name:\(signal.agent.lowercased()):\(signal.label ?? "")"
    }

    /// Applies one signal; `clear` removes its line.
    public mutating func apply(_ signal: AgentSignal, host: String?, tty: String?, folder: String?, now: Date) {
        let key = Self.key(for: signal)
        if signal.state == .clear {
            lines.removeAll { $0.id == key }
            return
        }
        if let index = lines.firstIndex(where: { $0.id == key }) {
            let stateChanged = lines[index].signal.state != signal.state
            lines[index].signal = signal
            lines[index].host = host ?? lines[index].host
            lines[index].tty = tty ?? lines[index].tty
            lines[index].folder = folder ?? lines[index].folder
            lines[index].updated = now
            if stateChanged { lines[index].since = now }
        } else {
            lines.append(Line(id: key, signal: signal, host: host, tty: tty, folder: folder, since: now, updated: now))
        }
        trim()
    }

    /// Drops lines whose process ended, finished lines past their time and
    /// lines not heard from in hours. Returns whether anything went.
    @discardableResult
    public mutating func prune(now: Date, isAlive: (Int32) -> Bool) -> Bool {
        let before = lines.count
        lines.removeAll { line in
            if let pid = line.signal.pid, !isAlive(pid) { return true }
            if line.signal.state == .done, now.timeIntervalSince(line.updated) > Self.doneLifetime { return true }
            return now.timeIntervalSince(line.updated) > Self.staleLifetime
        }
        return lines.count != before
    }

    public mutating func remove(_ id: String) { lines.removeAll { $0.id == id } }

    public var waitingCount: Int { lines.filter { $0.signal.state == .waiting }.count }

    private mutating func trim() {
        while lines.count > Self.limit {
            let victim = lines.firstIndex { $0.signal.state == .done } ?? lines.firstIndex { $0.signal.state == .working } ?? 0
            lines.remove(at: victim)
        }
    }
}

/// The metadata separator, here so AOMCore models can build a place line
/// without the view layer (`AOMMeta.separator` is the same string).
public enum AOMMetaSeparator {
    public static let value = " · "
}
