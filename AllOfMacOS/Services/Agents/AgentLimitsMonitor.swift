import AOMCore
import AppKit

/// 9.4 (new feature 1): keeps what the coding agents say of their limits.
/// It wakes when one of them writes, and once when a limit begins anew. 9.5:
/// it asks them too, as AOM starts, as a view of the limits opens and as a
/// limit begins anew. 9.5.2: also as an agent's app comes to the front, while
/// somebody works in it, and as the Mac wakes.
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
    /// The agents this Mac has, as an app or as a command.
    @Published private(set) var present: Set<CodingAgent> = []
    private var asked: [CodingAgent: Date] = [:]
    @Published private(set) var asking: Set<CodingAgent> = []
    /// One after the other: an agent takes some hundred megabytes while it answers.
    nonisolated static let askQueue = DispatchQueue(label: "com.kyw.allofmacos.agent-ask", qos: .utility)
    /// Reached limits whose line on the island was put away, until they begin anew.
    private var dismissed: [String: Date] = [:]
    private var watcher: RepositoryWatcher?
    private var renewal: Timer?
    private var historyWatcher: ResilientFileWatcher?
    private var workspaceObservers: [NSObjectProtocol] = []
    @Published private(set) var claudeInstalled = false
    @Published private(set) var claudeReceived = false {
        didSet { if oldValue != claudeReceived { changed() } }
    }
    private var isOn: Bool { reader != nil }
    private var wakeRefresh: DispatchWorkItem?
    private var generation = UUID()
    private var pending = Set<CodingAgent>()
    private var queued = [CodingAgent: DispatchWorkItem]()
    private var pathsAsked = [CodingAgent: [String]]()

    /// If a sign-in or install finishes during an older request, ask again once.
    func sourceChanged(_ agent: CodingAgent) {
        guard isOn else { return }
        if asking.contains(agent) { pending.insert(agent) }
        else { ask(ifOlderThan: 0, [agent]) }
    }

    private var alerts: Bool { UserDefaults.standard.object(forKey: Self.alertsKey) as? Bool ?? true }

    /// Presence and quota figures come from the very same read. Nil means
    /// this batch did not examine that source, false means it was empty.
    struct Reports: Sendable {
        var levels: [AgentLimit] = []
        var harnessHere: Bool?
        var linkReceived: Bool?

        init(paths: [String], link: String, harness: String, read: (String) -> [AgentLimit]) {
            var seen = Set<String>()
            for path in paths where seen.insert(path).inserted {
                let values = read(path)
                if path == link { linkReceived = !values.isEmpty }
                if path == harness { harnessHere = !values.isEmpty }
                levels += values
            }
        }
    }

    /// The session that enqueued the work must still be running when its
    /// turn arrives. A new session never revives the old queue.
    final class ReadQueue: @unchecked Sendable {
        private let queue: DispatchQueue
        private let active = AOMLocked(true)
        init(queue: DispatchQueue = DispatchQueue(label: "com.kyw.allofmacos.agent-limits", qos: .utility)) {
            self.queue = queue
        }
        func async(_ work: @escaping @Sendable () -> Void) {
            queue.async { [active] in if active.value { work() } }
        }
        func stop() { active.value = false }
    }

    /// Read off the main thread, one after the other.
    private final class Reader: @unchecked Sendable {
        let queue = ReadQueue()
        private var tail = AgentRecordTail()
        let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath()

        var folders: [String] {
            [AgentLimitsCommand.file.deletingLastPathComponent().path, home.path + "/.codex/sessions", home.path + "/.claude/projects",
             home.path + Self.antigravity]
        }

        /// The app's own conversations. Only that they change is looked at.
        static let antigravity = "/.gemini/antigravity/conversations"

        /// The add-on in DeepSeek Harness writes it, once a minute at most.
        static var harness: URL { AOMSupportDirectory.file("Agents/dsh-codex.json") }

        private var historyDate: Date?

        /// On `queue`: what Claude's app wrote down itself, when that is new.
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
            if path.hasSuffix("/" + Self.harness.lastPathComponent) { return (try? Data(contentsOf: Self.harness)).map { AgentLimits.harness($0, now: Date()) } ?? [] }
            guard path.hasSuffix(".jsonl") else { return [] }
            if path.contains("/.codex/sessions/") {
                return AgentLimits.latestCodex(tail.lines(of: path, with: "\"rate_limits\""))
            }
            return tail.lines(of: path, with: "\"quotaLimits\"").suffix(3).compactMap(AgentLimits.claudeRecord)
        }

        func reports(_ paths: [String]) -> Reports {
            Reports(paths: paths, link: ClaudeAppLink.file.path, harness: Self.harness.path, read: read)
        }

        /// On `queue`: what there is as AOM starts.
        func first() -> Reports {
            historyDate = nil
            tail = AgentRecordTail()
            var batch = recent(CodingAgent.allCases)
            batch.levels += history()
            return batch
        }

        /// Also cover the first session file created before a new folder was watched.
        func recent(_ agents: [CodingAgent]) -> Reports {
            var files: [String] = []
            if agents.contains(.claude) { files += [AgentLimitsCommand.file.path, ClaudeAppLink.file.path] }
            if agents.contains(.harness) { files.append(Self.harness.path) }
            var batch = reports(files)
            // The direct agent query follows the recent-record batch. If an
            // enormous history can't be listed promptly, skip its partial
            // snapshot and let that query answer; it isn't known to be newest.
            if agents.contains(.codex) {
                let listing = AgentRecentFiles.listing(home: home, layout: .codex, limit: 3, deadline: Date().addingTimeInterval(2))
                for entry in listing.confirmedNewest ?? [] {
                    let limits = read(entry.url.path)
                    batch.levels += limits
                    if !limits.isEmpty { break }
                }
            }
            guard agents.contains(.claude) else { return batch }
            let cutoff = Date().addingTimeInterval(-24 * 3600)
            let listing = AgentRecentFiles.listing(home: home, layout: .claude, limit: 12, deadline: Date().addingTimeInterval(2))
            for entry in listing.confirmedNewest ?? [] {
                guard entry.date > cutoff else { break }
                batch.levels += read(entry.url.path)
            }
            return batch
        }
    }
    private var reader: Reader?

    func start() {
        guard !isOn, !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        let reader = Reader()
        self.reader = reader
        let session = generation
        present = Set(CodingAgent.allCases.filter { $0 != .harness && Self.isHere($0) })
        AgentAccounts.shared.start()
        AgentAccounts.shared.watchCodex { [weak self] change in self?.codexOwnerChanged(change) }
        try? FileManager.default.createDirectory(at: AgentLimitsCommand.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        ClaudeAppLink.begin()
        claudeInstalled = ClaudeAppLink.isConnected()
        let center = NSWorkspace.shared.notificationCenter
        localeObserver = NotificationCenter.default.addObserver(
            forName: NSLocale.currentLocaleDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.statusText = StatusText() }
        }
        workspaceObservers = [
            center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
                MainActor.assumeIsolated {
                    guard let agent = CodingAgent.allCases.first(where: { $0.appID == id }) else { return }
                    self?.sourceChanged(agent)
                }
            },
            center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
                MainActor.assumeIsolated {
                    guard let agent = CodingAgent.allCases.first(where: { $0.appID == id }) else { return }
                    self?.ask(ifOlderThan: 600, [agent])
                }
            },
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                // The network is back a little after the Mac.
                MainActor.assumeIsolated {
                    guard let self, self.generation == session else { return }
                    self.wakeRefresh?.cancel()
                    let work = DispatchWorkItem { [weak self] in
                        MainActor.assumeIsolated {
                            guard let self, self.generation == session else { return }
                            self.wakeRefresh = nil
                            self.ask(ifOlderThan: 600)
                            AgentAccounts.shared.ask(ifOlderThan: 600)
                        }
                    }
                    self.wakeRefresh = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: work)
                }
            }
        ]
        let watcher = RepositoryWatcher(latency: 0.5) { paths in
            reader.queue.async {
                let batch = reader.reports(paths)
                let activity = [(CodingAgent.antigravity, Reader.antigravity), (.claude, "/.claude/projects/")].compactMap { agent, folder in
                    paths.contains(where: { $0.contains(folder) }) ? agent : nil
                }
                guard !activity.isEmpty || !batch.levels.isEmpty || batch.harnessHere != nil || batch.linkReceived != nil else { return }
                DispatchQueue.main.async {
                    let monitor = AgentLimitsMonitor.shared
                    guard monitor.generation == session else { return }
                    if batch.linkReceived != nil { monitor.claudeInstalled = ClaudeAppLink.isConnected() }
                    monitor.accept(batch)
                    for agent in activity { monitor.worked(agent) }
                }
            }
        }
        self.watcher = watcher
        watchSources()
        reader.queue.async {
            let found = reader.first()
            DispatchQueue.main.async {
                let monitor = AgentLimitsMonitor.shared
                guard monitor.generation == session else { return }
                monitor.accept(found)
                // Harness has no command. Its report was just read above.
                monitor.ask(ifOlderThan: 120, CodingAgent.allCases.filter { $0 != .harness })
                AgentAccounts.shared.ask()
            }
        }
    }

    func stop() {
        statusText = StatusText()
        guard isOn else { return }
        reader?.queue.stop()
        reader = nil
        AgentAccounts.shared.stop()
        wakeRefresh?.cancel()
        wakeRefresh = nil
        generation = UUID()
        for work in queued.values { work.cancel() }
        queued.removeAll()
        asking.removeAll()
        pending.removeAll()
        pathsAsked.removeAll()
        // Switched off, not only ended with AOM: what was told last is of use as it starts again.
        if !AOMExtras.isOn(.agentLimits) { ClaudeAppLink.end() }
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        workspaceObservers.removeAll()
        if let localeObserver { NotificationCenter.default.removeObserver(localeObserver) }
        localeObserver = nil
        historyWatcher?.stop()
        historyWatcher = nil
        claudeReceived = false
        claudeInstalled = false
        watcher?.stop()
        watcher = nil
        renewal?.invalidate()
        renewal = nil
        (limits, paces, dismissed) = ([], [:], [:])
        (troubles, present, asked) = ([:], [], [:])
        changed()
    }

    private func accept(_ batch: Reports) {
        let before = present
        if let here = batch.harnessHere, here != present.contains(.harness) {
            if here { present.insert(.harness) } else { present.remove(.harness) }
        }
        if let received = batch.linkReceived, claudeReceived != (claudeInstalled && received) {
            claudeReceived = claudeInstalled && received
        }
        let prior = limits
        // Codex's records of before it changed its account tell of the other one.
        let since = AgentAccounts.shared.externalSince ?? AgentAccounts.shared.inCodex?.inCodexSince ?? .distantPast
        let levels = batch.levels.filter { $0.agent != .codex || $0.seen >= since }
        if !levels.isEmpty { found(levels) }
        if before != present && prior == limits { changed() }
    }

    /// An installed extension hasn't necessarily run in a conversation.
    func updateClaudeLink() {
        guard let reader else { return }
        let installed = ClaudeAppLink.isConnected()
        if installed != claudeInstalled {
            claudeInstalled = installed
            changed()
        }
        guard claudeInstalled else { claudeReceived = false; return }
        reader.queue.async {
            let received = !reader.read(ClaudeAppLink.file.path).isEmpty
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isOn, self.reader === reader, self.claudeInstalled else { return }
                self.claudeReceived = received
            }
        }
    }

    /// Re-arm session directories that appeared after AOM launched.
    private func watchSources() {
        guard let reader else { return }
        watcher?.watch(reader.folders.filter { FileManager.default.fileExists(atPath: $0) })
        guard historyWatcher == nil, Self.isHere(.claude) else { return }
        let session = generation
        historyWatcher = ResilientFileWatcher(path: reader.home.path + ClaudeAppLink.history) {
            reader.queue.async {
                let found = reader.history()
                guard !found.isEmpty else { return }
                DispatchQueue.main.async {
                    let monitor = AgentLimitsMonitor.shared
                    if monitor.generation == session { monitor.found(found) }
                }
            }
        }
        historyWatcher?.start()
    }

    // MARK: Before the switch was ever touched

    /// 9.16: an agent that is on this Mac shows its usage by itself, with
    /// nothing to find and switch on first. Once somebody touched the switch,
    /// it stays as they left it.
    static func showByItself(in defaults: UserDefaults, isHere: @MainActor (CodingAgent) -> Bool = AgentLimitsMonitor.isHere) {
        guard defaults.object(forKey: AOMExtra.agentLimits.key) == nil, CodingAgent.allCases.contains(where: { isHere($0) }) else { return }
        defaults.set(true, forKey: AOMExtra.agentLimits.key)
    }

    // MARK: The added accounts

    /// What an added account's command answered.
    func heard(_ new: [AgentLimit], of account: AgentAccount) {
        let own = new.map { $0.of(account) }
        found(own, next: AgentLimits.answered(limits, by: account.agent, account: account.id, own))
    }

    func forget(account id: String) {
        for limit in limits where limit.account == id { (paces[limit.id], dismissed[limit.id]) = (nil, nil) }
        limits.removeAll { $0.account == id }
        waitForRenewal()
        changed()
    }

    /// Codex works with another account now. Its figures are Codex's own at
    /// once, and both are asked again.
    func exchanged(arriving: AgentAccount, leaving: AgentAccount?) {
        guard isOn else { return }
        func renamed<Value>(_ kept: [String: Value]) -> [String: Value] { AgentLimits.exchanged(kept, arriving: arriving.id, leaving: leaving?.id) }
        limits = AgentLimits.exchanged(limits, arriving: arriving, leaving: leaving)
        (paces, dismissed) = (renamed(paces), renamed(dismissed))
        if let told = UserDefaults.standard.decoded([String: AgentLimits.Told].self, forKey: Self.toldKey) {
            UserDefaults.standard.setEncoded(renamed(told), forKey: Self.toldKey)
        }
        troubles[.codex] = nil
        waitForRenewal()
        changed()
        sourceChanged(.codex)
        if let leaving { AgentAccounts.shared.ask(ifOlderThan: 0, [leaving.id]) }
    }

    private func codexOwnerChanged(_ change: AgentAccounts.OwnerChange) {
        guard isOn else { return }
        if case .switched(let old, let new) = change,
           let told = UserDefaults.standard.decoded([String: AgentLimits.Told].self, forKey: Self.toldKey) {
            let next = AgentLimits.ownerChanged(told, leaving: old, arriving: new)
            if next != told { UserDefaults.standard.setEncoded(next, forKey: Self.toldKey) }
        }
        let current = Set(AgentAccounts.shared.added.map(\.id))
        for limit in limits where limit.agent == .codex && !current.contains(limit.account ?? "") {
            (paces[limit.id], dismissed[limit.id]) = (nil, nil)
        }
        limits.removeAll { $0.agent == .codex && !current.contains($0.account ?? "") }
        troubles[.codex] = nil
        waitForRenewal()
        sourceChanged(.codex)
        changed()
    }

    func retitle(_ account: AgentAccount) {
        limits = limits.map { $0.account == account.id ? $0.of(account) : $0 }
        changed()
    }

    /// Everything that is shown in the list: the agents and the added accounts.
    func askAll(ifOlderThan age: TimeInterval = 120) {
        ask(ifOlderThan: age)
        AgentAccounts.shared.ask(ifOlderThan: age)
    }

    // MARK: Asking

    nonisolated static func retryDelay(age: TimeInterval, trouble: AgentTrouble?) -> TimeInterval {
        guard age > 0, let trouble, trouble != .silent else { return age }
        return max(age, 600)
    }

    /// Asks the agents on this Mac what is left, but not one that was asked
    /// less than `age` ago.
    func ask(ifOlderThan age: TimeInterval = 120, _ agents: [CodingAgent] = CodingAgent.allCases) {
        guard let reader else { return }
        let previous = watcher?.paths
        watchSources()
        let rescan = age == 0 || previous != watcher?.paths
        let session = generation
        reader.queue.async {
            var batch = rescan ? reader.recent(agents) : reader.reports(agents.contains(.harness) ? [Reader.harness.path] : [])
            if agents.contains(.claude) { batch.levels = reader.history() + batch.levels }
            guard !batch.levels.isEmpty || batch.harnessHere != nil || batch.linkReceived != nil else { return }
            let result = batch
            DispatchQueue.main.async {
                let monitor = AgentLimitsMonitor.shared
                if monitor.generation == session { monitor.accept(result) }
            }
        }
        let before = present, failures = troubles
        defer { if before != present || failures != troubles { changed() } }
        let now = Date(), environment = PaletteAgentSession.environment
        for agent in agents where agent != .harness && !asking.contains(agent) {
            let commands = Self.commands(of: agent).filter(FileManager.default.isExecutableFile)
            let sourceChanged = pathsAsked[agent] != commands
            let wait = Self.retryDelay(age: age, trouble: troubles[agent])
            guard sourceChanged || now.timeIntervalSince(asked[agent] ?? .distantPast) >= wait else { continue }
            pathsAsked[agent] = commands
            guard !commands.isEmpty else {
                if Self.isHere(agent) { present.insert(agent) } else { present.remove(agent) }
                troubles[agent] = present.contains(agent) ? .missing : nil
                asked[agent] = nil
                continue
            }
            present.insert(agent)
            asking.insert(agent)
            let started = Date()
            let work = DispatchWorkItem {
                let answer = Self.question(agent, to: commands, environment: environment)
                DispatchQueue.main.async {
                    let monitor = AgentLimitsMonitor.shared
                    guard monitor.generation == session else { return }
                    monitor.queued[agent] = nil
                    monitor.heard(answer, from: agent, started: started)
                }
            }
            queued[agent] = work
            Self.askQueue.async(execute: work)
        }
    }

    /// An agent that writes no figures down was at work. Where Claude Code
    /// itself tells AOM, the last word is young and it isn't asked.
    private func worked(_ agent: CodingAgent) {
        let last = limits.filter { $0.agent == agent && $0.account == nil }.map(\.seen).max() ?? .distantPast
        if troubles[agent] == nil, Date().timeIntervalSince(last) > 600 { ask(ifOlderThan: 600, [agent]) }
    }

    nonisolated static func newerReadings(_ limits: [AgentLimit], for agent: CodingAgent,
                                         since start: Date, now: Date) -> [AgentLimit] {
        limits.filter { $0.agent == agent && $0.account == nil && $0.seen > start && !$0.isOver(at: now) && !$0.isStale(at: now) }
    }

    private func heard(_ answer: AgentAnswer, from agent: CodingAgent, started: Date) {
        asking.remove(agent)
        guard isOn else { return }
        if pending.remove(agent) != nil {
            ask(ifOlderThan: 0, [agent])
            return
        }
        asked[agent] = Date()
        let recent = Self.newerReadings(limits, for: agent, since: started, now: Date())
        switch answer {
        case .limits(let new):
            troubles[agent] = nil
            found(new, next: AgentLimits.merged(AgentLimits.answered(limits, by: agent, new), recent))
        case .trouble(let trouble):
            if !recent.isEmpty {
                troubles[agent] = nil
                AgentSetUp.shared.heard(.limits(recent), from: agent)
                return
            }
            troubles[agent] = trouble
            changed()
        }
        AgentSetUp.shared.heard(answer, from: agent)
    }

    /// The person's own launcher first, as in the launcher's AI.
    nonisolated static func commands(of agent: CodingAgent, home: String = FileManager.default.homeDirectoryForCurrentUser.path) -> [String] {
        switch agent {
        // 9.5.2: and the one Claude's desktop app brings.
        case .claude: PaletteAIProvider.claude.candidates + [ClaudeAppLink.command()].compactMap { $0 }
        case .codex: PaletteAIProvider.codex.candidates
        case .antigravity: ["\(home)/.local/bin/agy", "/opt/homebrew/bin/agy", "/usr/local/bin/agy", "\(home)/.gemini/bin/agy"]
        case .harness: []
        }
    }

    /// Without its command an agent may still be here, as an app.
    static func isHere(_ agent: CodingAgent) -> Bool {
        guard agent != .harness else { return false }
        if NSWorkspace.shared.urlForApplication(withBundleIdentifier: agent.appID) != nil { return true }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        switch agent {
        case .claude: return FileManager.default.fileExists(atPath: home + "/.claude/projects")
        case .codex: return FileManager.default.fileExists(atPath: home + "/.codex/sessions")
        case .antigravity, .harness: return false
        }
    }

    /// Off the main thread. Of two copies of a command only one may be signed in.
    nonisolated private static func question(_ agent: CodingAgent, to commands: [String], environment: [String: String]) -> AgentAnswer {
        let folder = AOMSupportDirectory.file("Agents/empty")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var answer = AgentAnswer.trouble(.missing)
        for command in commands.prefix(3) {
            switch agent {
            case .claude: answer = claude(command, environment: environment, folder: folder)
            case .codex: answer = AgentAsk.hold(CodexTalk(), with: command, CodexTalk.arguments, environment: environment, folder: folder)
            case .antigravity: answer = antigravity(command, environment: AgentSignIn.environment(environment, for: agent), folder: folder)
            case .harness: break
            }
            if case .limits = answer { break }
        }
        return answer
    }

    /// First with the sign-in made from AOM, where there is one.
    nonisolated private static func claude(_ command: String, environment: [String: String], folder: URL) -> AgentAnswer {
        guard ClaudeAppLink.isTrusted(command) else { return .trouble(.missing) }
        if FileManager.default.fileExists(atPath: ClaudeAppLink.signInMark.path) {
            let own = AgentSignIn.environment(environment, for: .claude, claudeFolder: ClaudeAppLink.signInFolder)
            let answer = AgentAsk.hold(ClaudeTalk(), with: command, ClaudeTalk.arguments, environment: own, folder: folder)
            if case .limits = answer { return answer }
        }
        return AgentAsk.hold(ClaudeTalk(), with: command, ClaudeTalk.arguments, environment: environment, folder: folder)
    }

    nonisolated private static func antigravity(_ command: String, environment: [String: String], folder: URL) -> AgentAnswer {
        func run(_ arguments: [String]) -> AOMProcessRunner.Result {
            AOMProcessRunner.run(command, arguments, timeout: 40, environment: environment, currentDirectory: folder)
        }
        let told = run(AntigravityUsage.arguments)
        if told.launchError != nil { return .trouble(.missing) }
        if let answer = AntigravityUsage.answer(told.stdout, error: told.stderrText, at: Date()) { return answer }
        let isSignedIn = run(AntigravityUsage.signedInArguments)
        return .trouble(isSignedIn.status == 1 ? .signedOut : .silent)
    }

    // MARK: What was told

    private func found(_ new: [AgentLimit]) { found(new, next: AgentLimits.merged(limits, new)) }

    private func found(_ new: [AgentLimit], next: [AgentLimit]) {
        guard isOn else { return }
        let now = Date()
        for limit in new.sorted(by: { $0.seen < $1.seen }) { sample(limit, now: now) }
        guard next != limits else { return }
        limits = next
        for limit in new where limit.account == nil && !limit.isStale(at: now) && !limit.isOver(at: now) {
            troubles[limit.agent] = nil
        }
        var told = UserDefaults.standard.decoded([String: AgentLimits.Told].self, forKey: Self.toldKey) ?? [:]
        let before = told
        for limit in next where !limit.isStale(at: now) {
            guard let step = AgentLimits.step(for: limit, told: &told, now: now) else { continue }
            if alerts { say(step, of: limit) }
        }
        if told != before { UserDefaults.standard.setEncoded(told, forKey: Self.toldKey) }
        waitForRenewal()
        changed()
    }

    private func sample(_ limit: AgentLimit, now: Date) {
        var samples = (paces[limit.id] ?? []).filter { now.timeIntervalSince($0.at) <= 1800 }
        if let last = samples.last {
            guard limit.seen > last.at else { return }
            if limit.used < last.used { samples = [] }
        }
        samples.append(.init(at: limit.seen, used: limit.used))
        paces[limit.id] = samples
    }

    private func say(_ step: Int, of limit: AgentLimit) {
        let back = limit.resets.map { "back at \(Self.clock($0))" }
        let detail = [limit.name, back].compactMap { $0 }.joined(separator: ", ")
        AOMExtraNotice.say(step >= 100 ? "\(limit.owner) is at its limit" : "\(limit.owner) used \(limit.percent)%",
                           step >= 100 ? detail : limit.name, symbol: AOMExtra.agentLimits.symbol, key: "agentLimit", for: step >= 100 ? 5 : 3)
    }

    /// "16:10", or "Thu 16:10" when that isn't today. As the schedule beside it
    /// on Today and in the panel has it: one page had two clocks (9.9).
    nonisolated static func clock(_ date: Date, now: Date = Date()) -> String {
        let time = AOMDayRibbon.clock(of: date)
        return Calendar.current.isDate(date, inSameDayAs: now) ? time : date.formatted(.dateTime.weekday(.abbreviated)) + " " + time
    }

    /// By the clock on the wall, so a Mac that slept through it tells on waking.
    private func waitForRenewal() {
        renewal?.invalidate()
        let now = Date()
        let changes = limits.flatMap { [$0.validUntil, $0.staleAt] }
        guard let next = changes.filter({ $0 > now }).min() else { renewal = nil; return }
        let timer = Timer(fire: next.addingTimeInterval(1), interval: 0, repeats: false) { _ in
            MainActor.assumeIsolated { AgentLimitsMonitor.shared.renewed(since: now) }
        }
        RunLoop.main.add(timer, forMode: .common)
        renewal = timer
    }

    private func renewed(since scheduled: Date) {
        let now = Date()
        var told = UserDefaults.standard.decoded([String: AgentLimits.Told].self, forKey: Self.toldKey) ?? [:]
        // Only one that had nearly run out is news.
        let ready = limits.filter { $0.resets != nil && $0.isOver(at: now) && (told[$0.id]?.step ?? 0) >= 90 }
        for limit in limits where limit.isOver(at: now) { told[limit.id] = nil; paces[limit.id] = nil; dismissed[limit.id] = nil }
        UserDefaults.standard.setEncoded(told, forKey: Self.toldKey)
        // The weekly limit may be the one that holds it back.
        if alerts, let limit = ready.first(where: { ready in !limits.contains { $0.agent == ready.agent && $0.account == ready.account && $0.group == ready.group && $0.isReached && !$0.isOver(at: now) } }) {
            AOMExtraNotice.say("\(limit.owner) is ready again", "A new \(limit.name) began", symbol: AOMExtra.agentLimits.symbol, key: "agentLimit", for: 5)
        }
        waitForRenewal()
        changed()
        // What is used of the new round, before anybody works in it, and what is
        // used now where the last word is a round old. One that can't tell isn't
        // asked for that.
        let due = limits.filter { limit in [limit.validUntil, limit.staleAt].contains { $0 > scheduled && $0 <= now } }
        let agents = Set(due.filter { $0.account == nil }.map(\.agent)).filter { troubles[$0] == nil }
        if !agents.isEmpty { ask(ifOlderThan: 0, Array(agents)) }
        let accounts = Set(due.compactMap(\.account)).filter { AgentAccounts.shared.state(of: $0).trouble == nil }
        if !accounts.isEmpty { AgentAccounts.shared.ask(ifOlderThan: 0, accounts) }
    }

    private func changed() {
        NotificationCenter.default.post(name: Self.didChange, object: nil)
        AOMMenuBarStatus.changed()
    }

    // MARK: Shown elsewhere

    /// Beside AOM's icon.
    func rings(now: Date) -> [AgentRing] {
        // One without limits would stand there empty for good.
        AgentLimits.rings(limits, at: now, waiting: present.filter { troubles[$0] != AgentTrouble.none })
    }

    func cells(now: Date) -> [AOMAgentUsage.Cell] {
        let accounts = AgentAccounts.shared
        return AOMAgentUsage.cells(limits, troubles: troubles, present: present, steps: AgentSetUp.shared.steps, asking: asking, titles: accounts.titles, now: now)
            + (isOn ? AOMAgentUsage.cells(of: accounts.added, limits, states: accounts.states, now: now) : [])
    }

    /// Something is being read now.
    var isAsking: Bool { !asking.isEmpty || AgentAccounts.shared.isAsking }

    /// Whether `cells(now:)` has at least one line: an agent seen on this Mac,
    /// one whose usage was read, or an account added on this Mac while the
    /// monitor is on. Same inputs as the cells, without building their words.
    var hasCells: Bool {
        Self.hasCells(limits: limits, present: present, isOn: isOn, addedAccounts: AgentAccounts.shared.added.count)
    }

    nonisolated static func hasCells(limits: [AgentLimit], present: Set<CodingAgent>,
                                     isOn: Bool, addedAccounts: Int) -> Bool {
        limits.contains { $0.account == nil } || !present.isEmpty || (isOn && addedAccounts > 0)
    }

    private var localeObserver: NSObjectProtocol?
    private var statusText = StatusText()

    func statusHelp(now: Date) -> String {
        statusText.help(limits, troubles: troubles, present: present, steps: AgentSetUp.shared.steps,
                        asking: asking, now: now)
    }

    /// A pinned CPU/network reading may change every two seconds. Keep only
    /// the adjacent help text while none of its inputs has changed. Relative
    /// ages need their own clock, so they always use the live formatter.
    struct StatusText {
        private struct Key: Equatable {
            let limits: [AgentLimit]
            let troubles: [CodingAgent: AgentTrouble]
            let present: Set<CodingAgent>
            let asking: Set<CodingAgent>
            let calendar: Calendar
            let locale: Locale
        }
        private var last: (key: Key, from: Date, until: Date, text: String)?

        @MainActor mutating func help(_ limits: [AgentLimit], troubles: [CodingAgent: AgentTrouble],
                                      present: Set<CodingAgent>, steps: [CodingAgent: AgentSetUp.Step],
                                      asking: Set<CodingAgent>, now: Date) -> String {
            let key = Key(limits: limits, troubles: troubles, present: present, asking: asking,
                          calendar: .current, locale: .current)
            if steps.isEmpty, let last, now >= last.from, now < last.until, last.key == key { return last.text }
            last = nil
            let text = AOMAgentUsage.cells(limits, troubles: troubles, present: present, steps: steps,
                                           asking: asking, now: now).map(\.help).joined(separator: "\n\n")
            guard steps.isEmpty, !limits.isEmpty, limits.count <= 64, text.utf8.count <= 16384,
                  var end = key.calendar.dateInterval(of: .day, for: now)?.end else { return text }
            for limit in limits {
                if !limit.isOver(at: now) {
                    guard !limit.isOld(at: now) else { return text }
                    end = min(end, limit.validUntil, limit.seen.addingTimeInterval(600))
                }
                if !limit.isStale(at: now) { end = min(end, limit.staleAt) }
            }
            last = (key, now, end, text)
            return text
        }
    }

    /// The agents that stand still, for the island: an added account holds
    /// nobody up on this Mac.
    func stopped(now: Date) -> [AgentLimit] {
        limits.filter { $0.account == nil && $0.isReached && !$0.isOver(at: now) && dismissed[$0.id] == nil }
    }

    func dismiss(_ id: String) {
        dismissed[id] = Date()
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    /// "62%, resets 16:10", "New since 16:10".
    nonisolated static func words(_ limit: AgentLimit, now: Date) -> String {
        if limit.isOver(at: now) { return limit.resets.map { "New since \(clock($0, now: now))" } ?? "Previous period, \(limit.percent)% used" }
        let state = limit.isReached ? "Limit reached" : "\(limit.percent)% used"
        return [state, limit.resets.map { "resets \(clock($0, now: now))" }].compactMap { $0 }.joined(separator: ", ")
    }

    /// "as of 12 min. ago", once a value is old.
    nonisolated static func age(_ limit: AgentLimit, now: Date) -> String? {
        limit.isOld(at: now) && !limit.isOver(at: now) ? "as of \(AOMRelativeTime.string(limit.seen, now: now))" : nil
    }

    /// Why an agent shows nothing, and what would help.
    nonisolated static func words(_ trouble: AgentTrouble, of agent: CodingAgent) -> String {
        switch trouble {
        case .missing: return agent == .claude ? "Open the Code tab in Claude once" : agent == .codex ? "No recent usage in Codex sessions. Open Codex or check setup." : "For a direct reading, connect Google’s agy command"
        case .old: return "Its command is too old to be asked"
        case .signedOut: return "Sign in to see its limits"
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
        let owners = CodingAgent.allCases.map { (agent: $0, account: nil as AgentAccount?) } + AgentAccounts.shared.added.map { ($0.agent, $0) }
        for (agent, account) in owners {
            let own = limits.filter { $0.agent == agent && $0.account == account?.id }
            guard !own.isEmpty else { continue }
            menu.addItem(.sectionHeader(title: account?.title ?? AgentAccounts.shared.titles[agent] ?? agent.name))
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
