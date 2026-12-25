import AOMCore
import AppKit

/// 9.4 (new feature 1): keeps what the coding agents say of their limits.
/// It wakes when one of them writes, and once when a limit begins anew. 9.5:
/// it asks them too, as AOM starts, as a view of the limits opens and as a
/// limit begins anew; never by the clock.
@MainActor
final class AgentLimitsMonitor: ObservableObject, AOMExtraService {
    static let shared = AgentLimitsMonitor()
    static let didChange = Notification.Name("AOMAgentLimitsDidChange")
    static let alertsKey = "AOMAgentLimits.alerts"
    static let toldKey = "AOMAgentLimits.told"

    @Published private(set) var limits: [AgentLimit] = []
    @Published private(set) var paces: [String: [AgentLimits.Sample]] = [:]
    /// Why an agent that was asked told nothing.
    @Published private(set) var troubles: [CodingAgent: AgentTrouble] = [:]
    /// The agents this Mac has, in whatever form.
    @Published private(set) var present: Set<CodingAgent> = []
    private var asked: [CodingAgent: Date] = [:]
    private var asking: Set<CodingAgent> = []
    /// One after the other: an agent takes some hundred megabytes while it answers.
    private let askQueue = DispatchQueue(label: "com.kyw.allofmacos.agent-ask", qos: .utility)
    /// Reached limits whose line on the island was put away, until they begin anew.
    private var dismissed: [String: Date] = [:]
    private var watcher: RepositoryWatcher?
    private var renewal: Timer?
    private var isOn = false

    private var alerts: Bool { UserDefaults.standard.object(forKey: Self.alertsKey) as? Bool ?? true }

    /// Read off the main thread, one after the other.
    private final class Reader: @unchecked Sendable {
        let queue = DispatchQueue(label: "com.kyw.allofmacos.agent-limits", qos: .utility)
        private var tail = AgentRecordTail()
        let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath()

        var folders: [String] {
            [AgentLimitsCommand.file.deletingLastPathComponent().path, home.path + "/.codex/sessions", home.path + "/.claude/projects",
             home.path + Self.antigravity]
        }

        /// The app's own conversations. Only that they change is looked at.
        static let antigravity = "/.gemini/antigravity/conversations"

        private var historyDate: Date?

        /// On `queue`: what Claude's app wrote down itself, when that is new.
        /// Its folder changes all the time, so it isn't watched.
        func history() -> [AgentLimit] {
            let path = home.path + ClaudeAppLink.history
            guard let date = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date, date != historyDate,
                  let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return [] }
            historyDate = date
            return AgentLimits.claudeHistory(data, now: Date())
        }

        /// On `queue`.
        func read(_ path: String) -> [AgentLimit] {
            if path.hasSuffix("/" + ClaudeAppLink.file.lastPathComponent) {
                return (try? Data(contentsOf: ClaudeAppLink.file)).map { AgentLimits.claudeExtension($0, now: Date()) } ?? []
            }
            if path.hasSuffix("/" + AgentLimitsCommand.file.lastPathComponent) { return AgentLimitsCommand.stored(in: AgentLimitsCommand.file) ?? [] }
            guard path.hasSuffix(".jsonl") else { return [] }
            if path.contains("/.codex/sessions/") {
                return tail.lines(of: path, with: "\"rate_limits\"").last.map(AgentLimits.codexRecord) ?? []
            }
            return tail.lines(of: path, with: "\"quotaLimits\"").suffix(3).compactMap(AgentLimits.claudeRecord)
        }

        /// On `queue`: what there is as AOM starts. A record of Claude Code's older
        /// than its limits says nothing any more.
        func first() -> [AgentLimit] {
            historyDate = nil
            var found = read(AgentLimitsCommand.file.path) + read(ClaudeAppLink.file.path) + history()
            for file in AOMAILocalTools.files(of: .codex_sessions, home: home).prefix(3) {
                let limits = read(file.path)
                found += limits
                if !limits.isEmpty { break }
            }
            for file in AOMAILocalTools.files(of: .claude_sessions, home: home).prefix(12) {
                let changed = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                guard Date().timeIntervalSince(changed) < 24 * 3600 else { break }
                found += read(file.path)
            }
            return found
        }
    }
    private let reader = Reader()

    func start() {
        guard !isOn, !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        isOn = true
        let reader = reader
        try? FileManager.default.createDirectory(at: AgentLimitsCommand.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        ClaudeAppLink.begin()
        let watcher = RepositoryWatcher(latency: 5) { paths in
            if paths.contains(where: { $0.contains(Reader.antigravity) }) {
                DispatchQueue.main.async { MainActor.assumeIsolated { AgentLimitsMonitor.shared.worked(.antigravity) } }
            }
            reader.queue.async {
                let found = Set(paths).flatMap(reader.read) + reader.history()
                guard !found.isEmpty else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated { AgentLimitsMonitor.shared.found(found) } }
            }
        }
        self.watcher = watcher
        watcher.watch(reader.folders.filter { FileManager.default.fileExists(atPath: $0) })
        reader.queue.async {
            let found = reader.first()
            DispatchQueue.main.async { MainActor.assumeIsolated { AgentLimitsMonitor.shared.found(found); AgentLimitsMonitor.shared.ask() } }
        }
    }

    func stop() {
        guard isOn else { return }
        isOn = false
        // Switched off, not only ended with AOM: what was told last is of use as it starts again.
        if !AOMExtras.isOn(.agentLimits) { ClaudeAppLink.end() }
        watcher?.stop()
        watcher = nil
        renewal?.invalidate()
        renewal = nil
        (limits, paces, dismissed) = ([], [:], [:])
        (troubles, present, asked) = ([:], [], [:])
        changed()
    }

    // MARK: Asking

    /// Asks the agents on this Mac what is left, but not one that was asked
    /// less than `age` ago.
    func ask(ifOlderThan age: TimeInterval = 120, _ agents: [CodingAgent] = CodingAgent.allCases) {
        guard isOn else { return }
        let reader = reader
        reader.queue.async {
            let found = reader.history()
            guard !found.isEmpty else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { AgentLimitsMonitor.shared.found(found) } }
        }
        let now = Date(), environment = PaletteAgentSession.environment.merging(["AGY_CLI_DISABLE_AUTO_UPDATE": "true"]) { $1 }
        for agent in agents where !asking.contains(agent) {
            // One that can't tell is no quicker to learn it.
            let wait = troubles[agent].map { $0 == .silent ? age : max(age, 600) } ?? age
            guard now.timeIntervalSince(asked[agent] ?? .distantPast) >= wait else { continue }
            let commands = Self.commands(of: agent).filter(FileManager.default.isExecutableFile)
            guard !commands.isEmpty else {
                if Self.isHere(agent) { present.insert(agent) } else { present.remove(agent) }
                troubles[agent] = .missing
                continue
            }
            present.insert(agent)
            asking.insert(agent)
            askQueue.async {
                let answer = Self.question(agent, to: commands, environment: environment)
                DispatchQueue.main.async { MainActor.assumeIsolated { AgentLimitsMonitor.shared.heard(answer, from: agent) } }
            }
        }
    }

    /// An agent that writes no figures down was at work.
    private func worked(_ agent: CodingAgent) {
        if troubles[agent] == nil { ask(ifOlderThan: 900, [agent]) }
    }

    private func heard(_ answer: AgentAnswer, from agent: CodingAgent) {
        asking.remove(agent)
        guard isOn else { return }
        asked[agent] = Date()
        switch answer {
        case .limits(let new):
            troubles[agent] = nil
            found(new, next: AgentLimits.answered(limits, by: agent, new))
        case .trouble(let trouble): troubles[agent] = trouble
        }
    }

    /// The person's own launcher first, as in the launcher's AI.
    nonisolated static func commands(of agent: CodingAgent, home: String = FileManager.default.homeDirectoryForCurrentUser.path) -> [String] {
        switch agent {
        case .claude: PaletteAIProvider.claude.candidates
        case .codex: PaletteAIProvider.codex.candidates
        case .antigravity: ["\(home)/.local/bin/agy", "/opt/homebrew/bin/agy", "/usr/local/bin/agy", "\(home)/.gemini/bin/agy"]
        }
    }

    /// Without its command an agent may still be here, as an app.
    private static func isHere(_ agent: CodingAgent) -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        switch agent {
        case .claude: return FileManager.default.fileExists(atPath: home + "/.claude/projects")
        case .codex: return FileManager.default.fileExists(atPath: home + "/.codex/sessions")
        case .antigravity: return NSWorkspace.shared.urlForApplication(withBundleIdentifier: agent.appID) != nil
        }
    }

    /// Off the main thread. Of two copies of a command only one may be signed in.
    nonisolated private static func question(_ agent: CodingAgent, to commands: [String], environment: [String: String]) -> AgentAnswer {
        let folder = AOMSupportDirectory.file("Agents/empty")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var answer = AgentAnswer.trouble(.missing)
        for command in commands.prefix(3) {
            switch agent {
            case .claude: answer = AgentAsk.hold(ClaudeTalk(), with: command, ClaudeTalk.arguments, environment: environment, folder: folder)
            case .codex: answer = AgentAsk.hold(CodexTalk(), with: command, CodexTalk.arguments, environment: environment, folder: folder)
            case .antigravity: answer = AgentAsk.hold(AntigravityTalk(folder: folder.path), with: command, AntigravityTalk.arguments, environment: environment, folder: folder)
            }
            if case .limits = answer { break }
        }
        return answer
    }

    // MARK: What was told

    private func found(_ new: [AgentLimit]) { found(new, next: AgentLimits.merged(limits, new)) }

    private func found(_ new: [AgentLimit], next: [AgentLimit]) {
        guard isOn else { return }
        let now = Date()
        for limit in new.sorted(by: { $0.seen < $1.seen }) { sample(limit, now: now) }
        guard next != limits else { return }
        limits = next
        var told = UserDefaults.standard.decoded([String: AgentLimits.Told].self, forKey: Self.toldKey) ?? [:]
        let before = told
        for limit in next {
            guard let step = AgentLimits.step(for: limit, told: &told, now: now) else { continue }
            if alerts { say(step, of: limit) }
        }
        if told != before { UserDefaults.standard.setEncoded(told, forKey: Self.toldKey) }
        waitForRenewal()
        changed()
    }

    private func sample(_ limit: AgentLimit, now: Date) {
        var samples = (paces[limit.id] ?? []).filter { now.timeIntervalSince($0.at) <= 1800 }
        if let last = samples.last, limit.used < last.used { samples = [] }
        if samples.last.map({ limit.seen > $0.at }) ?? true { samples.append(.init(at: limit.seen, used: limit.used)) }
        paces[limit.id] = samples
    }

    private func say(_ step: Int, of limit: AgentLimit) {
        let back = limit.resets.map { "back at \(Self.clock($0))" }
        let detail = [limit.name, back].compactMap { $0 }.joined(separator: ", ")
        AOMExtraNotice.say(step >= 100 ? "\(limit.owner) is at its limit" : "\(limit.owner) used \(limit.percent)%",
                           step >= 100 ? detail : limit.name, symbol: AOMExtra.agentLimits.symbol, key: "agentLimit", for: step >= 100 ? 5 : 3)
    }

    /// "4:10 PM", or with its day when that isn't today.
    nonisolated static func clock(_ date: Date, now: Date = Date()) -> String {
        Calendar.current.isDate(date, inSameDayAs: now) ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }

    /// By the clock on the wall, so a Mac that slept through it tells on waking.
    private func waitForRenewal() {
        renewal?.invalidate()
        let now = Date()
        guard let next = limits.compactMap(\.resets).filter({ $0 > now }).min() else { renewal = nil; return }
        let timer = Timer(fire: next.addingTimeInterval(1), interval: 0, repeats: false) { _ in
            MainActor.assumeIsolated { AgentLimitsMonitor.shared.renewed() }
        }
        RunLoop.main.add(timer, forMode: .common)
        renewal = timer
    }

    private func renewed() {
        let now = Date()
        var told = UserDefaults.standard.decoded([String: AgentLimits.Told].self, forKey: Self.toldKey) ?? [:]
        // Only one that had nearly run out is news.
        let ready = limits.filter { $0.isOver(at: now) && (told[$0.id]?.step ?? 0) >= 90 }
        for limit in limits where limit.isOver(at: now) { told[limit.id] = nil; paces[limit.id] = nil; dismissed[limit.id] = nil }
        UserDefaults.standard.setEncoded(told, forKey: Self.toldKey)
        // The weekly limit may be the one that holds it back.
        if alerts, let limit = ready.first(where: { ready in !limits.contains { $0.agent == ready.agent && $0.group == ready.group && $0.isReached && !$0.isOver(at: now) } }) {
            AOMExtraNotice.say("\(limit.owner) is ready again", "A new \(limit.name) began", symbol: AOMExtra.agentLimits.symbol, key: "agentLimit", for: 5)
        }
        waitForRenewal()
        changed()
        // What is used of the new round, before anybody works in it.
        ask(ifOlderThan: 0, Array(Set(limits.filter { $0.isOver(at: now) }.map(\.agent))))
    }

    private func changed() {
        NotificationCenter.default.post(name: Self.didChange, object: nil)
        AOMMenuBarStatus.changed()
    }

    // MARK: Shown elsewhere

    /// Beside AOM's icon.
    func rings(now: Date) -> [AgentRing] { AgentLimits.rings(limits, at: now) }

    /// The agents that stand still, for the island.
    func stopped(now: Date) -> [AgentLimit] {
        limits.filter { $0.isReached && !$0.isOver(at: now) && dismissed[$0.id] == nil }
    }

    func dismiss(_ id: String) {
        dismissed[id] = Date()
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    /// "62%, resets 4:10 PM", "New since 4:10 PM".
    nonisolated static func words(_ limit: AgentLimit, now: Date) -> String {
        if limit.isOver(at: now) { return limit.resets.map { "New since \(clock($0, now: now))" } ?? "New" }
        let state = limit.isReached ? "Limit reached" : "\(limit.percent)% used"
        return [state, limit.resets.map { "resets \(clock($0, now: now))" }].compactMap { $0 }.joined(separator: ", ")
    }

    /// "as of 12 min. ago", once a value is old.
    nonisolated static func age(_ limit: AgentLimit, now: Date) -> String? {
        limit.isOld(at: now) && !limit.isOver(at: now) ? "as of \(AOMRelativeTime.string(limit.seen, now: now))" : nil
    }

    /// Why an agent shows nothing, and what would help.
    nonisolated static func words(_ trouble: AgentTrouble, of agent: CodingAgent) -> String {
        let command = agent == .claude ? "claude" : agent == .codex ? "codex" : "agy"
        switch trouble {
        case .missing: return agent == .claude ? "Connect the Claude app in Settings" : "Needs the \(command) command"
        case .old: return "Update the \(command) command"
        case .signedOut: return agent == .claude ? "Connect the Claude app in Settings" : "Sign in with \(command) in Terminal"
        case .none: return "Tells no limits"
        case .silent: return "Didn’t answer"
        }
    }

    func menuItem() -> NSMenuItem? {
        guard isOn, !limits.isEmpty else { return nil }
        let now = Date()
        let item = NSMenuItem(title: "Agent Limits", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: AOMExtra.agentLimits.symbol, accessibilityDescription: nil)
        let menu = NSMenu(title: "Agent Limits")
        for agent in CodingAgent.allCases {
            let own = limits.filter { $0.agent == agent }
            guard !own.isEmpty else { continue }
            menu.addItem(.sectionHeader(title: agent.name))
            for limit in own {
                let title = [limit.group, limit.name].compactMap { $0 }.joined(separator: " ").capitalizedFirst, words = Self.words(limit, now: now) + (Self.age(limit, now: now).map { ", " + $0 } ?? "")
                let row = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                if #available(macOS 14.4, *) { row.subtitle = words } else { row.title = "\(title): \(words)" }
                menu.addItem(row)
            }
        }
        menu.addItem(.separator())
        menu.addItem(SystemToolMenuItem(title: "Agent Limits Settings") {
            MainActor.assumeIsolated { AOMSettingsLink.open(AOMSettingsLink.agentLimits) }
        })
        item.submenu = menu
        return item
    }
}
