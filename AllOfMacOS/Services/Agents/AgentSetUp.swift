import AOMCore
import AppKit

/// 9.5.2: sets an agent up from AOM, so nobody has to look for a command in
/// Terminal: gets Google's `agy` where it is missing, and opens the maker's
/// sign-in in the browser. Only the signing in itself is left to the person.
@MainActor
final class AgentSetUp: ObservableObject {
    static let shared = AgentSetUp()

    enum Step: Equatable {
        /// Its command is on the way; how much of it is here.
        case getting(Double?)
        /// The maker's page is open; the page, for a browser that didn't open.
        case browser(URL?)
    }

    @Published private(set) var steps: [CodingAgent: Step] = [:]
    /// What went wrong the last time.
    @Published private(set) var problems: [CodingAgent: String] = [:]
    private var runs: [CodingAgent: AgentSignInRun] = [:]
    private var job: AOMJob?
    private var calledOff: Set<CodingAgent> = []
    /// Just set up: its next answer is news, or leads on to the sign-in.
    private var isNew: Set<CodingAgent> = []

    // MARK: What is offered

    /// The button that helps out of a trouble.
    nonisolated static func title(_ trouble: AgentTrouble?, of agent: CodingAgent) -> String? {
        switch trouble {
        case .missing?: agent == .antigravity ? "Set Up" : "How to Get It"
        case .old?: "Update"
        case .signedOut?: "Sign In"
        // `.none` alone would be nil here.
        case .some(.none), .silent?, nil: nil
        }
    }

    nonisolated static func words(_ step: Step) -> String {
        switch step {
        case .getting(let part): part.map { "Getting Google’s agy command, \(Int($0 * 100))%" } ?? "Getting Google’s agy command…"
        case .browser: "Sign in in your browser, and its limits appear here"
        }
    }

    /// Where its maker tells how to get the command.
    nonisolated static func guide(_ agent: CodingAgent) -> String {
        switch agent {
        case .claude: "https://code.claude.com/docs/en/setup"
        case .codex, .harness: "https://developers.openai.com/codex/cli"
        case .antigravity: "https://antigravity.google/docs/getting-started"
        }
    }

    nonisolated static func actionTitle(_ trouble: AgentTrouble?, of agent: CodingAgent) -> String? {
        switch (agent, trouble) {
        case (.claude, .missing?): "Open Code Tab Help"
        case (.codex, .missing?): "Codex Setup Guide"
        case (.antigravity, .missing?): "Install agy…"
        case (.antigravity, .old?): "Update agy…"
        case (_, .old?): "Update Guide"
        default: title(trouble, of: agent)
        }
    }

    static func downloadAlert(update: Bool) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = update ? "Update Google’s agy command?" : "Install Google’s agy command?"
        alert.informativeText = "To read Antigravity usage, AOM downloads agy from Google’s GitHub release, verifies its signature and installs it in ~/.local/bin.\n\nIf needed, Google sign-in opens in your browser."
        alert.addButton(withTitle: update ? "Update" : "Install")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        return alert
    }

    private func confirmDownload(update: Bool) {
        let alert = Self.downloadAlert(update: update)
        guard AOMOverlayActivation.runModal(alert) == .alertFirstButtonReturn,
              steps[.antigravity] == nil else { return }
        fetch(update: update)
    }

    func begin(_ agent: CodingAgent) {
        guard !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        if case .browser(let page?) = steps[agent] { NSWorkspace.shared.open(page) }
        guard steps[agent] == nil else { return }
        problems[agent] = nil
        switch AgentLimitsMonitor.shared.troubles[agent] {
        case .missing? where agent == .antigravity: confirmDownload(update: false)
        case .old? where agent == .antigravity: confirmDownload(update: true)
        case .missing? where agent == .claude:
            let alert = NSAlert()
            alert.messageText = "Open the Code tab in Claude"
            alert.informativeText = "Opening Code once lets Claude prepare its built-in command. Return here and refresh usage. If Code is unavailable, see the setup guide."
            alert.addButton(withTitle: "Done")
            alert.addButton(withTitle: "Setup Guide")
            if AOMOverlayActivation.runModal(alert) == .alertSecondButtonReturn,
               let url = URL(string: Self.guide(agent)) { NSWorkspace.shared.open(url) }
        case .missing?, .old?: URL(string: Self.guide(agent)).map { _ = NSWorkspace.shared.open($0) }
        default: signIn(agent)
        }
    }

    func cancel(_ agent: CodingAgent) {
        if let run = runs[agent] { calledOff.insert(agent); run.stop() }
        if agent == .antigravity { job?.stop() }
    }

    // MARK: Signing in

    private func signIn(_ agent: CodingAgent) {
        guard let command = AgentLimitsMonitor.commands(of: agent).first(where: FileManager.default.isExecutableFile) else { return }
        let folder = AOMSupportDirectory.file("Agents/empty"), own = agent == .claude ? ClaudeAppLink.signInFolder : nil
        for place in [folder, own].compactMap({ $0 }) { try? FileManager.default.createDirectory(at: place, withIntermediateDirectories: true) }
        let run = AgentSignInRun()
        (runs[agent], steps[agent]) = (run, .browser(nil))
        let environment = AgentSignIn.environment(PaletteAgentSession.environment, for: agent, claudeFolder: own)
        let ended: @Sendable (AgentSignInRun.End) -> Void = { end in
            AOMMain.async { if self.runs[agent] === run { self.ended(end, agent) } }
        }
        Task.detached(priority: .userInitiated) {
            guard ClaudeAppLink.isTrusted(command) else { return ended(.failed) }
            run.begin(agent, with: command, environment: environment, folder: folder, page: { page in
                AOMMain.async { if self.runs[agent] === run { self.steps[agent] = .browser(page) } }
            }, end: ended)
        }
    }

    private func ended(_ end: AgentSignInRun.End, _ agent: CodingAgent) {
        (runs[agent], steps[agent]) = (nil, nil)
        problems[agent] = Self.words(end, calledOff: calledOff.remove(agent) != nil)
        guard end == .signedIn else { return }
        if agent == .claude { try? Data().write(to: ClaudeAppLink.signInMark) }
        isNew.insert(agent)
        AgentLimitsMonitor.shared.sourceChanged(agent)
    }

    /// 9.16: a sign-in that came to nothing says what to do next. Until then
    /// one nobody finished in time only went away.
    nonisolated static func words(_ end: AgentSignInRun.End, calledOff: Bool) -> String? {
        switch end {
        case .signedIn: nil
        case .failed: "The sign-in didn’t finish. Press Sign In to open the page again."
        case .stopped: calledOff ? "Sign-in cancelled. Press Sign In to start again." : "Nobody signed in within 15 minutes. Press Sign In to open the page again."
        }
    }

    /// Ends the sign-in made from AOM. The one in Terminal, and the app's, stay.
    func signOutOfClaude() {
        guard let command = AgentLimitsMonitor.commands(of: .claude).first(where: FileManager.default.isExecutableFile) else { return }
        let folder = ClaudeAppLink.signInFolder
        let environment = AgentSignIn.environment(PaletteAgentSession.environment, for: .claude, claudeFolder: folder)
        Task {
            _ = await AOMProcessRunner.run(command, ["auth", "logout"], timeout: 30, environment: environment)
            try? FileManager.default.removeItem(at: folder)
            objectWillChange.send()
            AgentLimitsMonitor.shared.sourceChanged(.claude)
        }
    }

    // MARK: Google's command

    private func fetch(update: Bool) {
        let job = AOMJobs.shared.start(.transfer, update ? "Update Google’s agy Command" : "Get Google’s agy Command", AOMJobProgress("Getting it", unit: .bytes), isOnItsOwn: true)
        (self.job, steps[.antigravity]) = (job, .getting(nil))
        let line = job.line
        let work = Task.detached(priority: .userInitiated) { () -> Result<Void, Error> in
            do {
                try await AntigravityCommand.install(replacing: update) { done, total in
                    line.report(AOMJobProgress("Getting it", done: done, total: total, unit: .bytes))
                    AOMMain.async { AgentSetUp.shared.got(done, of: total) }
                }
                return .success(())
            } catch { return .failure(error) }
        }
        job.onStop = { work.cancel() }
        Task {
            let result = await work.value
            (self.job, steps[.antigravity]) = (nil, nil)
            switch result {
            case .success:
                job.end(AOMJobEnd(.done, "agy is in ~/.local/bin"))
                isNew.insert(.antigravity)
                AgentLimitsMonitor.shared.sourceChanged(.antigravity)
            case .failure where line.isStopped: job.end(AOMJobEnd(.stopped, "Stopped; nothing was put on this Mac"))
            case .failure(let error):
                problems[.antigravity] = error.localizedDescription
                job.onRetry = { AgentSetUp.shared.begin(.antigravity) }
                job.end(AOMJobEnd(.failed, error.localizedDescription))
            }
        }
    }

    private func got(_ done: Int64, of total: Int64?) {
        guard case .getting(let before) = steps[.antigravity], let total, total > 0 else { return }
        let part = min(1, Double(done) / Double(total))
        if Int((before ?? -1) * 100) != Int(part * 100) { steps[.antigravity] = .getting(part) }
    }

    // MARK: What came of it

    /// Each answer of an agent. The command may be signed in already, through
    /// its maker's app: then nothing more is asked of the person.
    func heard(_ answer: AgentAnswer, from agent: CodingAgent) {
        guard isNew.remove(agent) != nil else { return }
        switch answer {
        case .limits(let limits):
            AOMExtraNotice.say("\(agent.name) is connected", AgentLimits.summary(limits, at: Date()), symbol: AOMExtra.agentLimits.symbol, key: "agentSetUp", for: 4)
        // 9.5.6: the one press on Install covers this. Nobody has to find a second button.
        case .trouble(.signedOut) where agent == .antigravity && !hasAskedForSignIn: hasAskedForSignIn = true; signIn(agent)
        case .trouble(let trouble): problems[agent] = AgentLimitsMonitor.words(trouble, of: agent)
        }
    }

    /// Once for each time AOM runs: a sign-in that didn't take is not begun
    /// again and again.
    private var hasAskedForSignIn = false
}

/// Google's `agy`, from the page its makers publish it on.
enum AntigravityCommand {
    /// Google's, as Apple knows it.
    static let team = "EQHXZ8M8AV"
    static var place: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/agy") }

    static var source: URL {
        #if arch(arm64)
        let kind = "arm64"
        #else
        let kind = "x64"
        #endif
        return URL(string: "https://github.com/google-antigravity/antigravity-cli/releases/latest/download/agy_cli_mac_\(kind).tar.gz")!
    }

    enum Failure: LocalizedError, Equatable {
        case noAnswer(Int), broken, notGoogles, inTheWay

        var errorDescription: String? {
            switch self {
            case .noAnswer(let status): "Google’s download page answered \(status)"
            case .broken: "The download couldn’t be opened"
            case .notGoogles: "What came isn’t signed by Google, and was thrown away"
            case .inTheWay: "Something else is at ~/.local/bin/agy"
            }
        }
    }

    static func install(replacing: Bool, from source: URL = source, to place: URL = place, report: @escaping @Sendable (Int64, Int64?) -> Void) async throws {
        guard replacing || !FileManager.default.fileExists(atPath: place.path) else { throw Failure.inTheWay }
        // 9.6.2: as it is now. One that is put there during the download stays.
        let slot = AOMFileSlot(place)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOM agy \(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let archive = folder.appendingPathComponent("agy.tar.gz")
        try await download(source, to: archive, report: report)
        try Task.checkCancellation()
        try unpack(archive, in: folder.appendingPathComponent("open", isDirectory: true), to: place, slot: slot) { AOMCodeSignature.isValid($0, team: team) }
    }

    /// The one program in the archive, once it is seen whose it is.
    static func unpack(_ archive: URL, in folder: URL, to place: URL, slot: AOMFileSlot? = nil, check: (URL) -> Bool) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        guard AOMProcessRunner.run("/usr/bin/tar", ["-xzf", archive.path, "-C", folder.path], timeout: 180).succeeded else { throw Failure.broken }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
        let files = (manager.enumerator(at: folder, includingPropertiesForKeys: Array(keys))?.allObjects as? [URL] ?? []).compactMap { file -> (URL, Int)? in
            guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true, ["agy", "antigravity"].contains(file.lastPathComponent) else { return nil }
            return (file, values.fileSize ?? 0)
        }
        guard let program = files.max(by: { $0.1 < $1.1 })?.0 else { throw Failure.broken }
        guard check(program) else { throw Failure.notGoogles }
        try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        try manager.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
        let slot = slot ?? AOMFileSlot(place), staged = slot.staged()
        defer { try? manager.removeItem(at: staged) }
        try manager.moveItem(at: program, to: staged)
        try Task.checkCancellation()
        try slot.publish(staged)
    }

    private static func download(_ source: URL, to place: URL, report: @escaping @Sendable (Int64, Int64?) -> Void) async throws {
        let running = AOMLocked<(task: URLSessionDownloadTask?, watch: NSKeyValueObservation?)>((nil, nil))
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                let task = URLSession.shared.downloadTask(with: source) { file, answer, error in
                    running.withValue { $0.watch?.invalidate(); $0 = (nil, nil) }
                    do {
                        if let error { throw error }
                        let status = (answer as? HTTPURLResponse)?.statusCode ?? 200
                        guard status == 200 else { throw Failure.noAnswer(status) }
                        guard let file else { throw Failure.broken }
                        try FileManager.default.moveItem(at: file, to: place)
                        done.resume()
                    } catch { done.resume(throwing: error) }
                }
                let watch = task.observe(\.countOfBytesReceived) { task, _ in
                    report(task.countOfBytesReceived, task.countOfBytesExpectedToReceive > 0 ? task.countOfBytesExpectedToReceive : nil)
                }
                running.value = (task, watch)
                task.resume()
                if Task.isCancelled { task.cancel() }
            }
        } onCancel: { running.value.task?.cancel() }
    }
}
