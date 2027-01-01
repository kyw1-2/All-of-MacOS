import AOMCore
import AppKit

/// 9.16: further accounts of Claude Code and Codex, each with its own usage.
/// They are added where the usage is read: a press opens the maker's sign-in
/// in the browser, and the figures appear once somebody signed in there. The
/// command keeps each sign-in in a folder of AOM's own, so the account the
/// agent works with on this Mac stays as it is, and so does `~/.codex` and
/// `~/.claude`.
@MainActor
final class AgentAccounts: ObservableObject {
    static let shared = AgentAccounts()

    struct State: Equatable, Sendable {
        var trouble: AgentTrouble?
        var isAsking = false
        /// The maker's page is open.
        var step: AgentSetUp.Step?
        /// What went wrong, and what to do next.
        var problem: String?
        /// Nobody has signed in yet: it goes again when that is called off.
        var isNew = false
    }

    @Published private(set) var all: [AgentAccount]
    @Published private(set) var states: [String: State] = [:]
    /// Who an agent itself is signed in as, known once there is another account of it.
    @Published private(set) var owners: [CodingAgent: String] = [:]

    private let folders: AgentAccountFolders
    private let commands: @Sendable (CodingAgent) -> [String]
    private let environment: @MainActor () -> [String: String]
    /// One after the other, with the agents' own questions.
    private let queue: DispatchQueue
    private var runs: [String: AgentSignInRun] = [:]
    private var calledOff: Set<String> = []
    private var asked: [String: Date] = [:]
    private var identified: Set<CodingAgent> = []
    private var isConnecting: Set<String> = []
    private var isRunning = false
    private var generation = 0

    init(folders: AgentAccountFolders = AgentAccountFolders(), queue: DispatchQueue = AgentLimitsMonitor.askQueue,
         environment: @escaping @MainActor () -> [String: String] = { PaletteAgentSession.environment },
         commands: @escaping @Sendable (CodingAgent) -> [String] = { AgentLimitsMonitor.commands(of: $0) }) {
        (self.folders, self.queue, self.environment, self.commands) = (folders, queue, environment, commands)
        all = folders.read()
    }

    func state(of id: String) -> State { states[id] ?? State() }

    #if DEBUG || AOM_INTERNAL_PREVIEWS
    /// Made-up accounts, for the pictures AOM takes of itself.
    func showSample(_ accounts: [AgentAccount], _ states: [String: State]) {
        guard PresetManager.isUIPreview else { return }
        (all, self.states) = (accounts, states)
    }
    #endif

    func accounts(of agent: CodingAgent) -> [AgentAccount] { all.filter { $0.agent == agent } }
    var isAsking: Bool { states.values.contains(where: \.isAsking) }

    private func change(_ id: String, _ edit: (inout State) -> Void) {
        guard all.contains(where: { $0.id == id }) else { return }
        var state = states[id] ?? State()
        edit(&state)
        if states[id] != state { states[id] = state }
    }

    // MARK: With the limits

    func start() {
        guard !isRunning else { return }
        isRunning = true
        for id in folders.unfinished(all) { try? folders.remove(id) }
    }

    func stop() {
        guard isRunning else { return }
        (isRunning, generation) = (false, generation + 1)
        for run in runs.values { run.stop() }
        runs.removeAll()
        let unfinished = all.filter { state(of: $0.id).isNew }.map(\.id)
        all.removeAll { unfinished.contains($0.id) }
        for id in unfinished { try? folders.remove(id) }
        (states, asked) = ([:], [:])
    }

    // MARK: Adding one

    /// The agents that can have another account now: their command is here.
    func canAdd(_ agent: CodingAgent) -> Bool {
        PresetManager.isUIPreview ? agent.takesAccounts : agent.takesAccounts && commands(agent).contains(where: FileManager.default.isExecutableFile)
    }

    /// One press: the row is there, and the maker's page opens.
    func add(_ agent: CodingAgent) {
        guard agent.takesAccounts, !PresetManager.isUIPreview else { return }
        // A second press while the page waits brings that page back.
        if let open = all.first(where: { $0.agent == agent && state(of: $0.id).isNew }) { return signIn(open.id) }
        let account = AgentAccount(id: AgentAccountFolders.newID(among: all.map(\.id)), agent: agent,
                                   name: AgentAccount.freeName(for: agent, among: all))
        all.append(account)
        states[account.id] = State(isNew: true)
        signIn(account.id)
    }

    /// Opens the page, or opens it again.
    func signIn(_ id: String) {
        guard let account = all.first(where: { $0.id == id }), !PresetManager.isUIPreview else { return }
        if let step = state(of: id).step {
            if case .browser(let page?) = step { NSWorkspace.shared.open(page) }
            return
        }
        guard let command = commands(account.agent).first(where: FileManager.default.isExecutableFile) else {
            return change(id) { $0.problem = AgentLimitsMonitor.words(.missing, of: account.agent) }
        }
        let folder: URL, work = AOMSupportDirectory.file("Agents/empty")
        do {
            folder = try folders.make(id)
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        } catch { return change(id) { $0.problem = "AOM couldn’t make a folder for this account: \(error.localizedDescription)" } }
        let run = AgentSignInRun(), agent = account.agent
        runs[id] = run
        change(id) { ($0.step, $0.problem) = (.browser(nil), nil) }
        let environment = AgentSignIn.environment(environment(), for: account, folder: folder)
        let ended: @Sendable (AgentSignInRun.End) -> Void = { [weak self] end in
            AOMMain.async { if let self, self.runs[id] === run { self.ended(end, id) } }
        }
        Task.detached(priority: .userInitiated) { [weak self] in
            guard ClaudeAppLink.isTrusted(command) else { return ended(.failed) }
            run.begin(agent, with: command, environment: environment, folder: work, page: { page in
                AOMMain.async { if let self, self.runs[id] === run { self.change(id) { $0.step = .browser(page) } } }
            }, end: ended)
        }
    }

    func cancel(_ id: String) {
        guard let run = runs[id] else {
            if state(of: id).isNew { drop(id) }
            return
        }
        calledOff.insert(id)
        run.stop()
    }

    private func ended(_ end: AgentSignInRun.End, _ id: String) {
        runs[id] = nil
        let wasCalledOff = calledOff.remove(id) != nil
        if end == .stopped, wasCalledOff, state(of: id).isNew { return drop(id) }
        change(id) { state in
            state.step = nil
            state.problem = AgentSetUp.words(end, calledOff: wasCalledOff)
            if end == .signedIn { (state.isNew, state.trouble) = (false, nil) }
        }
        guard end == .signedIn else { return }
        save()
        isConnecting.insert(id)
        identify(id)
        ask(ifOlderThan: 0, [id])
    }

    /// One whose sign-in was called off leaves nothing behind.
    private func drop(_ id: String) {
        all.removeAll { $0.id == id }
        states[id] = nil
        try? folders.remove(id)
    }

    private func save() {
        do { try folders.write(all.filter { !state(of: $0.id).isNew }) } catch { AOMApp.log("agents").error("accounts not saved: \(error.localizedDescription, privacy: .public)") }
    }

    // MARK: Who it is

    /// The browser may have been signed in to the account the agent has
    /// already. Then the two rows would show the same figures, and it is said.
    private func identify(_ id: String) {
        guard let account = all.first(where: { $0.id == id }), let folder = folders.folder(of: id) else { return }
        let commands = commands(account.agent).filter(FileManager.default.isExecutableFile), environment = environment(), session = generation
        queue.async { [weak self] in
            let own = Self.who(account.agent, commands, AgentSignIn.environment(environment, for: account, folder: folder))
            let agents = Self.who(account.agent, commands, Self.agentsOwn(environment, account.agent))
            AOMMain.async {
                guard let self, self.generation == session, let index = self.all.firstIndex(where: { $0.id == id }) else { return }
                self.identified.insert(account.agent)
                self.owners[account.agent] = agents
                guard let own else { return }
                self.all[index].email = own
                self.save()
                let twin = self.all.first { $0.id != id && $0.agent == account.agent && $0.email?.lowercased() == own.lowercased() }?.title
                    ?? (agents?.lowercased() == own.lowercased() ? "\(account.agent.name) on this Mac" : nil)
                if let twin { self.change(id) { $0.problem = "The same account as \(twin). To add another, press Sign In and choose it on the page." } }
            }
        }
    }

    /// Once there are two, which is which: asked once while AOM runs.
    private func identifyAgents() {
        for agent in Set(all.map(\.agent)) where identified.insert(agent).inserted {
            let commands = commands(agent).filter(FileManager.default.isExecutableFile), environment = Self.agentsOwn(environment(), agent), session = generation
            queue.async { [weak self] in
                let email = Self.who(agent, commands, environment)
                AOMMain.async { if let self, self.generation == session { self.owners[agent] = email } }
            }
        }
    }

    /// As the agent's own limits are asked for.
    nonisolated private static func agentsOwn(_ environment: [String: String], _ agent: CodingAgent) -> [String: String] {
        guard agent == .claude, FileManager.default.fileExists(atPath: ClaudeAppLink.signInMark.path) else { return environment }
        return AgentSignIn.environment(environment, for: .claude, claudeFolder: ClaudeAppLink.signInFolder)
    }

    nonisolated private static func who(_ agent: CodingAgent, _ commands: [String], _ environment: [String: String]) -> String? {
        let folder = AOMSupportDirectory.file("Agents/empty")
        for command in commands.prefix(3) where ClaudeAppLink.isTrusted(command) {
            let email = agent == .claude
                ? AgentIdentity.claude(AOMProcessRunner.run(command, AgentIdentity.claudeArguments, timeout: 20, environment: environment, currentDirectory: folder).stdout)
                : AgentAsk.converse(CodexWho(), with: command, CodexTalk.arguments, environment: environment, folder: folder, timeout: 20)?.email
            if let email { return email }
        }
        return nil
    }

    // MARK: Asking

    /// Asks the added accounts what is left, but not one that was asked less than `age` ago.
    func ask(ifOlderThan age: TimeInterval = 120, _ ids: Set<String>? = nil) {
        guard isRunning else { return }
        if !all.isEmpty { identifyAgents() }
        let environment = environment(), now = Date(), session = generation
        for account in all where ids?.contains(account.id) ?? true {
            let state = state(of: account.id)
            guard !state.isNew, !state.isAsking, state.step == nil, let folder = folders.folder(of: account.id),
                  now.timeIntervalSince(asked[account.id] ?? .distantPast) >= AgentLimitsMonitor.retryDelay(age: age, trouble: state.trouble) else { continue }
            let commands = commands(account.agent).filter(FileManager.default.isExecutableFile)
            let own = AgentSignIn.environment(environment, for: account, folder: folder)
            change(account.id) { $0.isAsking = true }
            queue.async { [weak self] in
                let answer = Self.question(account.agent, commands, own, folder: folder)
                AOMMain.async { if let self, self.generation == session { self.heard(answer, account.id) } }
            }
        }
    }

    nonisolated private static func question(_ agent: CodingAgent, _ commands: [String], _ environment: [String: String], folder: URL) -> AgentAnswer {
        // Codex refuses a folder that isn't there; then nobody is signed in to it.
        guard FileManager.default.fileExists(atPath: folder.path) else { return .trouble(.signedOut) }
        let empty = AOMSupportDirectory.file("Agents/empty")
        try? FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        var answer = AgentAnswer.trouble(.missing)
        for command in commands.prefix(3) where ClaudeAppLink.isTrusted(command) {
            answer = agent == .claude ? AgentAsk.hold(ClaudeTalk(), with: command, ClaudeTalk.arguments, environment: environment, folder: empty)
                : AgentAsk.hold(CodexTalk(), with: command, CodexTalk.arguments, environment: environment, folder: empty)
            if case .limits = answer { break }
            if answer == .trouble(.signedOut) { break }
        }
        return answer
    }

    private func heard(_ answer: AgentAnswer, _ id: String) {
        guard let account = all.first(where: { $0.id == id }) else { return }
        asked[id] = Date()
        let isFirst = isConnecting.remove(id) != nil
        switch answer {
        case .limits(let limits):
            change(id) { ($0.isAsking, $0.trouble) = (false, nil) }
            AgentLimitsMonitor.shared.heard(limits, of: account)
            if isFirst {
                AOMExtraNotice.say("\(account.title) is connected", AgentLimits.summary(limits.map { $0.of(account) }, at: Date()),
                                   symbol: AOMExtra.agentLimits.symbol, key: "agentSetUp", for: 4)
            }
        case .trouble(let trouble): change(id) { ($0.isAsking, $0.trouble) = (false, trouble) }
        }
    }

    // MARK: Its name, and taking it away

    func rename(_ id: String, _ text: String) {
        guard let name = AgentAccount.cleanName(text), let index = all.firstIndex(where: { $0.id == id }), all[index].name != name else { return }
        all[index].name = name
        save()
        AgentLimitsMonitor.shared.retitle(all[index])
    }

    /// The command ends its sign-in first, in this account's folder; then the
    /// folder goes. What the agent itself is signed in to isn't touched.
    func remove(_ id: String) {
        guard let account = all.first(where: { $0.id == id }) else { return }
        let run = runs.removeValue(forKey: id), wasNew = state(of: id).isNew
        run?.stop()
        all.removeAll { $0.id == id }
        (states[id], asked[id]) = (nil, nil)
        isConnecting.remove(id)
        save()
        AgentLimitsMonitor.shared.forget(account: id)
        let folders = folders, folder = folders.folder(of: id), command = commands(account.agent).first(where: FileManager.default.isExecutableFile)
        let environment = environment()
        queue.async {
            if !wasNew, let folder, let command, FileManager.default.fileExists(atPath: folder.path), ClaudeAppLink.isTrusted(command) {
                _ = AOMProcessRunner.run(command, AgentSignIn.endArguments(account.agent), timeout: 30,
                                         environment: AgentSignIn.environment(environment, for: account, folder: folder), currentDirectory: AOMSupportDirectory.root)
            }
            try? folders.remove(id)
        }
    }

    static func removeAlert(_ account: AgentAccount) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Remove “\(account.title)” from AOM?"
        alert.informativeText = "AOM signs out of this account and stops reading its usage. \(account.agent.name) itself stays signed in on this Mac."
        alert.addButton(withTitle: "Remove").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        return alert
    }

    func confirmRemoval(_ id: String) {
        guard let account = all.first(where: { $0.id == id }), !PresetManager.isUIPreview else { return }
        guard AOMOverlayActivation.runModal(Self.removeAlert(account)) == .alertFirstButtonReturn else { return }
        remove(id)
    }
}
