import AOMCore
import AppKit

/// 9.16: further accounts of Claude Code and Codex, each with its own usage.
/// They are added where the usage is read: a press opens the maker's sign-in
/// in the browser, and the figures appear once somebody signed in there. The
/// command keeps each sign-in in a folder of AOM's own, so the account the
/// agent works with on this Mac stays as it is, and so does `~/.codex` and
/// `~/.claude`. 9.18: until somebody has Codex work with another one
/// (`CodexSwitch`); then the two sign-ins change places.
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
    private let codexHome: URL
    private let commands: @Sendable (CodingAgent) -> [String]
    private let environment: @MainActor () -> [String: String]
    /// One after the other, with the agents' own questions.
    private let queue: DispatchQueue
    private var runs: [String: AgentSignInRun] = [:]
    private var calledOff: Set<String> = []
    private var asked: [String: Date] = [:]
    private var identified: Set<CodingAgent> = []
    private var codexWatcher: ResilientFileWatcher?
    enum OwnerChange {
        /// First observation or alias membership only: keep delivered notifications.
        case refreshed
        /// A known owner changed; nil denotes a sign-in with no saved alias.
        case switched(leaving: String?, arriving: String?)
    }
    private var ownerChanged: (@MainActor (OwnerChange) -> Void)?
    private var ownerRevision = 0
    private var ownerInFlight: Int?
    private var standaloneOwner: CodexWho.Owner?
    private let readStandalone: @Sendable ([String], [String: String]) -> CodexWho.Owner?
    private var lastLogin: CodexLogin?
    private var readLogin = false
    private(set) var externalSince: Date?
    @Published private var alsoCurrent: Set<String> = []
    private var isConnecting: Set<String> = []
    private var isRunning = false
    private var generation = 0
    /// Their sign-ins are changing places: nobody asks, signs in or removes them.
    private var held: Set<String> = []

    init(folders: AgentAccountFolders = AgentAccountFolders(),
         codexHome: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex", isDirectory: true), queue: DispatchQueue = AgentLimitsMonitor.askQueue,
         environment: @escaping @MainActor () -> [String: String] = { PaletteAgentSession.environment },
         commands: @escaping @Sendable (CodingAgent) -> [String] = { AgentLimitsMonitor.commands(of: $0) },
         readStandalone: @escaping @Sendable ([String], [String: String]) -> CodexWho.Owner? = AgentAccounts.commandOwner) {
        self.readStandalone = readStandalone
        (self.folders, self.codexHome, self.queue, self.environment, self.commands) = (folders, codexHome, queue, environment, commands)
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

    /// Those beside the one the agent itself works with.
    var added: [AgentAccount] { all.filter { $0.inCodexSince == nil && !alsoCurrent.contains($0.id) } }
    func accounts(of agent: CodingAgent) -> [AgentAccount] { added.filter { $0.agent == agent } }
    /// The one of these Codex itself works with, once it was ever changed.
    var inCodex: AgentAccount? { all.first { $0.agent == .codex && $0.inCodexSince != nil } ?? all.first { alsoCurrent.contains($0.id) } }
    /// What the agents' own rows are called, where that isn't the agent's name.
    var titles: [CodingAgent: String] { inCodex.map { [.codex: $0.title] } ?? [:] }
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
        putRight()
        guard !exchange.isUnderWay else { return }
        for id in folders.unfinished(all) { try? folders.remove(id) }
    }

    func stop() {
        guard isRunning else { return }
        (isRunning, generation) = (false, generation + 1)
        codexWatcher?.stop()
        codexWatcher = nil
        ownerChanged = nil
        ownerRevision += 1
        ownerInFlight = nil
        standaloneOwner = nil
        calledOff.removeAll()
        isConnecting.removeAll()
        (readLogin, lastLogin, alsoCurrent, externalSince) = (false, nil, [], nil)
        identified.removeAll()
        owners.removeAll()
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
        guard let account = all.first(where: { $0.id == id }), !held.contains(id), !PresetManager.isUIPreview else { return }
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
        let opened: @Sendable (URL) -> Void = { [weak self] page in
            AOMMain.async { if let self, self.runs[id] === run { self.change(id) { $0.step = .browser(page) } } }
        }
        Task.detached(priority: .userInitiated) {
            guard ClaudeAppLink.isTrusted(command) else { return ended(.failed) }
            run.begin(agent, with: command, environment: environment, folder: work, page: opened, end: ended)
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

    @discardableResult private func save() -> Bool {
        do {
            try folders.write(all.filter { !state(of: $0.id).isNew })
            return true
        } catch {
            AOMApp.log("agents").error("accounts not saved: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    // MARK: Who it is

    /// The browser may have been signed in to the account the agent has
    /// already. Then the two rows would show the same figures, and it is said.
    private func identify(_ id: String) {
        guard let account = all.first(where: { $0.id == id }), let folder = folders.folder(of: id) else { return }
        let commands = commands(account.agent).filter(FileManager.default.isExecutableFile), environment = environment(), session = generation
        let observed = account.agent == .codex && ownerChanged != nil, revision = ownerRevision
        let exchange = exchange, others = all.filter { $0.agent == .codex && $0.id != id }
        queue.async { [weak self] in
            let own = Self.who(account.agent, commands, AgentSignIn.environment(environment, for: account, folder: folder))
            // With the watcher active a (slower) same-email response cannot
            // identify a workspace or supersede its newer owner observation.
            let agents = observed ? nil : Self.who(account.agent, commands, Self.agentsOwn(environment, account.agent))
            let twins = observed ? exchange.twins(of: account, among: others) : nil
            AOMMain.async {
                guard let self, self.generation == session, let index = self.all.firstIndex(where: { $0.id == id }) else { return }
                let maySetOwner = !observed && (account.agent != .codex || self.ownerRevision == revision)
                if maySetOwner {
                    self.identified.insert(account.agent)
                    self.owners[account.agent] = agents
                }
                guard let own else { return }
                self.all[index].email = own
                self.save()
                // Two Codex workspaces can share an address, so theirs are told
                // apart by the sign-ins; the live watcher knows Codex's own.
                let twin = self.all.first { $0.id != id && $0.agent == account.agent && $0.email?.lowercased() == own.lowercased()
                    && !(twins.map { kept in !kept.contains($0.id) } ?? false) }?.title
                    ?? (agents?.lowercased() == own.lowercased() ? "\(account.agent.name) on this Mac" : nil)
                if let twin { self.change(id) { $0.problem = "The same account as \(twin). To add another, press Sign In and choose it on the page." } }
            }
        }
    }

    func watchCodex(onChange: @escaping @MainActor (OwnerChange) -> Void) {
        ownerChanged = onChange
        refreshCodex()
    }

    private func refreshCodex() {
        guard isRunning, ownerChanged != nil, held.isEmpty else { return }
        let accounts = all.filter { $0.agent == .codex && !state(of: $0.id).isNew }
        ownerRevision += 1
        // At most one slow owner query and one trailing reading. A pending
        // read from before stop/restart may not clear the new worker's token.
        guard ownerInFlight == nil else { return }
        let standalone = accounts.isEmpty
        let candidates = standalone ? commands(.codex).filter(FileManager.default.isExecutableFile) : []
        guard !standalone || !candidates.isEmpty else {
            codexWatcher?.stop()
            codexWatcher = nil
            owners[.codex] = nil
            standaloneOwner = nil
            alsoCurrent = []
            return
        }
        if codexWatcher == nil {
            codexWatcher = ResilientFileWatcher(path: codexHome.appendingPathComponent("auth.json").path) { [weak self] in
                MainActor.assumeIsolated { self?.refreshCodex() }
            }
            codexWatcher?.start()
        }
        identified.insert(.codex)
        let revision = ownerRevision, exchange = exchange, readStandalone = readStandalone
        let env = standalone ? environment() : [:]
        ownerInFlight = revision
        queue.async { [weak self] in
            // No saved account: use the official account/read response only.
            // The watcher observes file metadata, not its bytes.
            let reported = standalone ? readStandalone(candidates, env) : nil
            let result = standalone ? nil : try? exchange.current(among: accounts)
            AOMMain.async {
                guard let self, self.ownerInFlight == revision else { return }
                self.ownerInFlight = nil
                guard self.ownerRevision == revision else { self.refreshCodex(); return }
                guard self.held.isEmpty else { return }
                if standalone {
                    self.alsoCurrent = []
                    self.owners[.codex] = reported?.email
                    guard let reported else { return }
                    let previous = self.standaloneOwner
                    self.standaloneOwner = reported
                    if let previous, previous != reported {
                        self.externalSince = Date()
                        self.ownerChanged?(.switched(leaving: nil, arriving: nil))
                    }
                    return
                }
                guard let (login, matches) = result else {
                    // An unsupported store or a partial write is not proof of sign-out.
                    self.identified.remove(.codex)
                    self.identifyAgents()
                    return
                }
                let wasKnown = self.readLogin
                let oldAlias = self.inCodex?.id
                let same: Bool
                if let old = self.lastLogin, let login { same = old.isSame(as: login) }
                else { same = self.lastLogin == nil && login == nil }
                let changed = wasKnown ? !same :
                    !matches.isEmpty || self.inCodex?.email?.lowercased() != login?.email?.lowercased()
                let prior = self.alsoCurrent
                self.readLogin = true
                self.lastLogin = login
                if let email = login?.email { self.standaloneOwner = .named(email.lowercased()) }
                else { self.standaloneOwner = login == nil ? .signedOut : .other }
                self.identified.insert(.codex)
                if let index = self.all.firstIndex(where: { $0.agent == .codex && $0.inCodexSince != nil }),
                   login == nil || !matches.isEmpty || (wasKnown && changed) || (self.all[index].email != nil && login?.email != nil &&
                    self.all[index].email?.lowercased() != login?.email?.lowercased()) {
                    self.all[index].inCodexSince = nil
                    self.save()
                }
                if prior != matches { self.alsoCurrent = matches }
                self.owners[.codex] = login?.email ?? self.inCodex?.email
                guard changed || prior != matches else { return }
                self.externalSince = Date()
                for id in prior.subtracting(matches) {
                    self.asked[id] = nil
                    if self.state(of: id).problem?.hasPrefix("The same account as Codex on this Mac.") == true {
                        self.change(id) { $0.problem = nil }
                    }
                }
                self.ownerChanged?(wasKnown && changed ? .switched(leaving: oldAlias, arriving: self.inCodex?.id) : .refreshed)
                self.askAdded(ifOlderThan: 0, Set(self.accounts(of: .codex).map(\.id)))
            }
        }
    }

    /// The agent command also works with sign-ins kept outside the usual file.
    private func identifyAgents() {
        for agent in Set(all.map(\.agent)) where identified.insert(agent).inserted {
            let commands = commands(agent).filter(FileManager.default.isExecutableFile), environment = Self.agentsOwn(environment(), agent), session = generation
            let revision = ownerRevision
            queue.async { [weak self] in
                let email = Self.who(agent, commands, environment)
                AOMMain.async {
                    guard let self, self.generation == session, agent != .codex || self.ownerRevision == revision else { return }
                    self.heardOwner(email, of: agent)
                }
            }
        }
    }

    /// Somebody may have signed in to another one in Codex itself since. Then
    /// the one AOM brought there is out, and its row says so with Sign In.
    private func heardOwner(_ email: String?, of agent: CodingAgent) {
        if agent == .codex, let email, !alsoCurrent.isEmpty, let prior = owners[agent], prior.lowercased() != email.lowercased() {
            let oldAlias = inCodex?.id
            alsoCurrent = []
            readLogin = false
            externalSince = Date()
            ownerChanged?(.switched(leaving: oldAlias, arriving: nil))
        }
        owners[agent] = email ?? (agent == .codex ? inCodex?.email : nil)
        guard agent == .codex, held.isEmpty, let email, let known = inCodex?.email, known.lowercased() != email.lowercased(),
              let index = all.firstIndex(where: { $0.inCodexSince != nil }) else { return }
        all[index].inCodexSince = nil
        save()
    }

    /// As the agent's own limits are asked for.
    nonisolated private static func agentsOwn(_ environment: [String: String], _ agent: CodingAgent) -> [String: String] {
        guard agent == .claude, FileManager.default.fileExists(atPath: ClaudeAppLink.signInMark.path) else { return environment }
        return AgentSignIn.environment(environment, for: .claude, claudeFolder: ClaudeAppLink.signInFolder)
    }

    nonisolated static func commandOwner(_ commands: [String], _ environment: [String: String]) -> CodexWho.Owner? {
        let folder = AOMSupportDirectory.file("Agents/empty")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for command in commands.prefix(3) where ClaudeAppLink.isTrusted(command) {
            if let owner = AgentAsk.converse(CodexWho(), with: command, CodexTalk.arguments, environment: environment,
                                             folder: folder, timeout: 20)?.owner { return owner }
        }
        return nil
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
        if ownerChanged != nil && (age == 0 || codexWatcher == nil) {
            refreshCodex()
        }
        if !all.isEmpty { identifyAgents() }
        askAdded(ifOlderThan: age, ids)
    }

    private func askAdded(ifOlderThan age: TimeInterval, _ ids: Set<String>?) {
        let environment = environment(), now = Date(), session = generation
        for account in added where !held.contains(account.id) && (ids?.contains(account.id) ?? true) {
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
        if alsoCurrent.contains(id) || account.inCodexSince != nil {
            change(id) { $0.isAsking = false }
            return
        }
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

    // MARK: Codex works with another one

    private var exchange: CodexExchange { CodexExchange(home: codexHome, folders: folders) }

    /// Whether somebody is signed in to it still, asked of Codex's command.
    func isSignedOut(_ id: String) async -> Bool {
        guard let account = all.first(where: { $0.id == id }), let folder = folders.folder(of: id) else { return true }
        let commands = commands(account.agent).filter(FileManager.default.isExecutableFile)
        let own = AgentSignIn.environment(environment(), for: account, folder: folder)
        let answer = await onQueue { Self.question(account.agent, commands, own, folder: folder) }
        heard(answer, id)
        return answer == .trouble(.signedOut)
    }

    /// Changes the places of Codex's own sign-in and this account's, with
    /// Codex closed. The one that leaves becomes an account here, one press away.
    func exchange(_ id: String) async throws {
        guard let arriving = all.first(where: { $0.id == id && $0.agent == .codex && $0.inCodexSince == nil }), held.isEmpty else { throw CodexExchangeTrouble.signedOut }
        guard !alsoCurrent.contains(id) else { throw CodexExchangeTrouble.same }
        ownerRevision += 1
        held = [id]
        defer { held = []; refreshCodex() }
        let exchange = exchange, accounts = all
        var leaving: AgentAccount?, isNew = false
        switch try await onQueue({ Result { try exchange.place(for: id, among: accounts) } }).get() {
        case .nobody: break
        case .known(let known): leaving = all.first { $0.id == known }
        case .new(let email):
            leaving = AgentAccount(id: AgentAccountFolders.newID(among: all.map(\.id)), agent: .codex, name: AgentAccount.firstName(among: all), email: email)
            isNew = true
        }
        if let leaving { held.insert(leaving.id) }
        // In the list before its sign-in is in the folder: a folder nobody knows
        // goes on the next start. Until they have changed places it is the one in use.
        if isNew, var new = leaving {
            new.inCodexSince = Date()
            all.append(new)
            guard save() else {
                all.removeAll { $0.id == new.id }
                throw CodexExchangeTrouble.notWritten
            }
        }
        do {
            let (to, new) = (leaving?.id, isNew)
            try await onQueue { Result { try exchange.run(arriving: id, leaving: to, isNew: new) } }.get()
        } catch {
            // Broken off halfway, both stay for the next start to look at.
            if isNew, let leaving, error as? CodexExchangeTrouble != .brokenOff {
                all.removeAll { $0.id == leaving.id }
                save()
                try? folders.remove(leaving.id)
            }
            throw error
        }
        changedPlaces(arriving: id, leaving: leaving?.id, at: Date())
        AgentLimitsMonitor.shared.exchanged(arriving: arriving, leaving: leaving)
    }

    private func changedPlaces(arriving: String, leaving: String?, at now: Date) {
        alsoCurrent = []
        readLogin = false
        lastLogin = nil
        externalSince = nil
        for index in all.indices where all[index].agent == .codex { all[index].inCodexSince = all[index].id == arriving ? now : nil }
        for id in [arriving, leaving].compactMap({ $0 }) { (states[id], asked[id]) = (nil, nil) }
        owners[.codex] = all.first { $0.id == arriving }?.email
        // Asked again by the next question, of Codex itself.
        identified.remove(.codex)
        // Only once the list says the same as the files.
        if save() { exchange.finish() }
    }

    /// AOM, or the Mac, ended in the middle of it the last time.
    private func putRight() {
        let exchange = exchange
        switch exchange.recover() {
        case .nothing, .later: return
        case .moved(let arriving, let leaving): changedPlaces(arriving: arriving, leaving: leaving, at: Date())
        case .stayed(let made):
            if let made {
                all.removeAll { $0.id == made }
                try? folders.remove(made)
            }
            if save() { exchange.finish() }
        case .unclear: exchange.finish()
        }
        AOMApp.log("agents").notice("a change of Codex’s account was broken off and has been put right")
    }

    private func onQueue<Value: Sendable>(_ work: @escaping @Sendable () -> Value) async -> Value {
        await withCheckedContinuation { done in queue.async { done.resume(returning: work()) } }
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
        guard let account = all.first(where: { $0.id == id }), !held.contains(id) else { return }
        let run = runs.removeValue(forKey: id), wasNew = state(of: id).isNew
        run?.stop()
        all.removeAll { $0.id == id }
        (states[id], asked[id]) = (nil, nil)
        isConnecting.remove(id)
        save()
        AgentLimitsMonitor.shared.forget(account: id)
        if account.agent == .codex { refreshCodex() }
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

    func confirmRemoval(_ id: String) {
        guard let account = all.first(where: { $0.id == id }), !PresetManager.isUIPreview else { return }
        guard AOMDelete.ask(.forGood, "Remove “\(account.title)” from AOM?",
                            "AOM signs out of this account and stops reading its usage. \(account.agent.name) itself stays signed in on this Mac.",
                            button: "Remove Account") else { return }
        remove(id)
    }
}
