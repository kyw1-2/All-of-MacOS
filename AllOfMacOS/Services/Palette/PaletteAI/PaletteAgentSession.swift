import AOMCore
import AppKit
import Combine

/// 7.0: one Claude Code process kept up for the conversation
/// (`claude -p --input-format stream-json`): each question is a line on its
/// stdin, the answer streams back on stdout, and the process waits for the
/// next one. Measured on this Mac: the first answer starts ~1.3 s after
/// launch, a follow-up within 0.1 s. Read-only (plan mode), no MCP servers
/// (they slow the start); ⌘J resumes the same session in Terminal with
/// everything. Ends after ten idle minutes, a model change or New Chat, or
/// soon after nobody can ask any more: the next question resumes it.
@MainActor
final class PaletteAgentSession {
    var onEvents: (([PaletteAIEvent]) -> Void)?
    var onExit: ((Int32, String) -> Void)?
    private var process: Process?
    private var input: FileHandle?
    private var key: String?
    private var idleTimer: Timer?
    private var idleSince: TimeInterval = 0
    private var unusedLooks = 0
    /// Whether the next question may be typed now: the launcher or AI Chat is open.
    var isInUse: () -> Bool = { true }
    private(set) var isBusy = false
    /// 9.3.1: goes up as a session is stopped. One that was still says its
    /// last words, its id among them: they went to the next question, and a
    /// new chat could go on in the old one's session.
    private var launches = 0

    static var environment: [String: String] {
        var environment = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        // A GUI app gets launchd's PATH; the CLIs need the user's.
        environment["PATH"] = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.npm-global/bin",
                               "/usr/bin", "/bin", "/usr/sbin", "/sbin"].joined(separator: ":")
        environment["TERM"] = "dumb"
        return environment
    }

    /// Pure: the warm session's arguments.
    nonisolated static func arguments(model: String, system: String, resume: String?) -> [String] {
        var args = ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--include-partial-messages",
                    "--verbose", "--permission-mode", "plan", "--strict-mcp-config", "--append-system-prompt", system]
        if model != "default", !model.isEmpty { args += ["--model", model] }
        if let resume { args += ["--resume", resume] }
        return args
    }

    /// Pure: one question as a stream-json input line.
    nonisolated static func inputLine(_ text: String) -> Data {
        let object: [String: Any] = ["type": "user", "message": ["role": "user", "content": [["type": "text", "text": text]]]]
        var data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        data.append(0x0A)
        return data
    }

    func start(executable: String, model: String, system: String, resume: String?) {
        let key = "\(executable)|\(model)"
        if let process, process.isRunning, self.key == key { return }
        stop()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = Self.arguments(model: model, system: system, resume: resume)
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        process.environment = Self.environment
        let output = Pipe(), errors = Pipe(), stdin = Pipe()
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = stdin
        let reader = AgentPipeReader()
        let launch = launches
        output.onAgentData { [weak self] chunk in
            let events = reader.appendOutput(chunk).flatMap { PaletteAIEvent.parse($0, provider: .claude) }
            guard !events.isEmpty else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.launches == launch else { return }
                    self.deliver(events)
                }
            }
        }
        errors.onAgentData { reader.appendError($0) }
        process.terminationHandler = { [weak self] finished in
            AgentPipeReader.stopReading(output: output, errors: errors)
            let status = finished.terminationStatus
            let tail = reader.finishOutput(output.fileHandleForReading.drainWithoutWaiting())
                .flatMap { PaletteAIEvent.parse($0, provider: .claude) }
            let stderr = reader.errorText(errors.fileHandleForReading.drainWithoutWaiting())
            AOMMain.async {
                guard let self, self.process === finished else { return }
                if !tail.isEmpty { self.deliver(tail) }
                self.process = nil
                self.input = nil
                self.isBusy = false
                self.onExit?(status, stderr)
            }
        }
        do {
            try process.run()
            self.process = process
            AgentPipeReader.disableSIGPIPE(stdin.fileHandleForWriting)
            self.input = stdin.fileHandleForWriting
            self.key = key
            armIdleTimer()
        } catch {
            AgentPipeReader.stopReading(output: output, errors: errors)
            onExit?(-1, error.localizedDescription)
        }
    }

    /// 7.27: a turn that shows no output for this long ends the session
    /// (it stayed busy forever behind a hung network call or MCP server).
    static let silentTurnLimit: TimeInterval = 120
    /// One for the turn (9.2, re-review 06-17: each piece of an answer set up
    /// another, and all of them came due two minutes later).
    private var watchdog: Timer?
    private var heardAt: TimeInterval = 0

    private func heard() { heardAt = ProcessInfo.processInfo.systemUptime }

    private func watch(for seconds: TimeInterval) {
        watchdog?.invalidate()
        let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.checkSilence() } }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        watchdog = timer
    }

    private func checkSilence() {
        watchdog = nil
        guard isBusy else { return }
        let left = Self.silentTurnLimit - (ProcessInfo.processInfo.systemUptime - heardAt)
        if left > 0 { watch(for: left + 1); return }
        stop()
        onExit?(-1, "Claude Code sent nothing for \(Int(Self.silentTurnLimit)) seconds and was stopped. Ask again to start a new session.")
    }

    private func deliver(_ events: [PaletteAIEvent]) {
        heard()
        if events.contains(where: { if case .done = $0 { return true }; if case .failure = $0 { return true }; return false }) {
            isBusy = false
            watchdog?.invalidate(); watchdog = nil
            armIdleTimer()
        }
        onEvents?(events)
    }

    func send(_ text: String) {
        guard let input, process?.isRunning == true else { onExit?(-1, "Claude Code isn't running"); return }
        isBusy = true
        idleTimer?.invalidate()
        heard()
        watch(for: Self.silentTurnLimit)
        // 9.2: a pipe takes 64 KB; past that a write waits until the CLI
        // reads, which it does only after a second or so of starting up.
        let line = Self.inputLine(text)
        writer.async { [weak self] in
            do { try input.write(contentsOf: line) } catch {
                AOMMain.async { [weak self] in
                    guard let self, self.input === input else { return }
                    self.onExit?(-1, error.localizedDescription)
                }
            }
        }
    }

    /// What goes into the pipe, in order, and its closing.
    private let writer = DispatchQueue(label: "com.kyw.allofmacos.agent-input", qos: .userInitiated)

    func stop() {
        launches += 1
        watchdog?.invalidate(); watchdog = nil
        idleTimer?.invalidate()
        idleTimer = nil
        isBusy = false
        // A write still waiting ends with the process that reads it, and the
        // pipe closes after that.
        if let input { writer.async { try? input.close() } }
        input = nil
        if let process, process.isRunning { process.terminate() }
        process = nil
        key = nil
    }

    private func armIdleTimer() {
        idleTimer?.invalidate()
        idleSince = ProcessInfo.processInfo.systemUptime
        unusedLooks = 0
        let timer = Timer(timeInterval: 45, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.checkUse() } }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        idleTimer = timer
    }

    /// 9.2 (re-review 06-24): the process stayed for ten minutes after the
    /// last question, launcher closed or not.
    private func checkUse() {
        unusedLooks = isInUse() ? 0 : unusedLooks + 1
        let idle = ProcessInfo.processInfo.systemUptime - idleSince
        if unusedLooks >= 2 || idle >= PaletteAIChat.idleReset { stop() }
    }
}

extension Pipe {
    func onAgentData(_ receive: @escaping @Sendable (Data) -> Void) {
        fileHandleForReading.readabilityHandler = { handle in
            // Leaving the handler installed at EOF spins until the process exits.
            let chunk = handle.availableData
            if chunk.isEmpty { handle.readabilityHandler = nil } else { receive(chunk) }
        }
    }
}

extension AgentPipeReader {
    static func stopReading(output: Pipe, errors: Pipe) {
        output.fileHandleForReading.readabilityHandler = nil
        errors.fileHandleForReading.readabilityHandler = nil
    }
}
