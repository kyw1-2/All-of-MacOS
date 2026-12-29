import Foundation

/// 9.5.2: an agent's own sign-in, begun from AOM. Each command opens its
/// maker's page in the browser and ends once somebody signed in there. The
/// command keeps the sign-in; AOM is told that it worked and nothing more.
public enum AgentSignIn {
    public static func arguments(_ agent: CodingAgent) -> [String] {
        agent == .claude ? ["auth", "login", "--claudeai"] : ["login"]
    }

    /// The page, as the command prints it for a browser that didn't open: only
    /// one of its maker's.
    public static func page(in text: String, of agent: CodingAgent) -> URL? {
        let hosts: [String] = switch agent {
        case .claude: ["claude.ai", "claude.com", "platform.claude.com", "console.anthropic.com"]
        case .codex: ["auth.openai.com"]
        case .antigravity: ["accounts.google.com"]
        case .harness: []
        }
        return text.split { $0.isWhitespace || "\"'<>\u{1B}\u{07}".contains($0) }.lazy
            .filter { $0.hasPrefix("https://") }
            .compactMap { URL(string: String($0)) }
            .first { url in url.user == nil && url.port == nil && hosts.contains(url.host ?? "") }
    }

    /// What the command is started with. `claudeFolder` is where Claude Code
    /// keeps a sign-in made from AOM, so the one in Terminal stays as it is; a
    /// key or a server named for Terminal would stand in its way.
    public static func environment(_ all: [String: String], for agent: CodingAgent, claudeFolder: URL? = nil) -> [String: String] {
        var all = all
        switch agent {
        case .claude:
            guard let claudeFolder else { return all }
            all = all.filter { !$0.key.hasPrefix("ANTHROPIC_") && !$0.key.hasPrefix("CLAUDE") }
            all["CLAUDE_CONFIG_DIR"] = claudeFolder.path
        case .codex, .harness: break
        case .antigravity:
            all["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true"
            // Signed in through Google Cloud it knows of no limits.
            all["AGY_ADC_AUTH"] = nil
        }
        return all
    }
}

/// One sign-in that waits for the browser.
public final class AgentSignInRun: @unchecked Sendable {
    public enum End: Equatable, Sendable { case signedIn, stopped, failed }

    private struct State {
        var process: Process?
        /// Held open: a command that also takes a code by hand reads from it.
        var input: Pipe?
        var text = ""
        var page: URL?
        var isStopped = false
    }

    private let state = AOMLocked(State())

    public init() {}

    /// `page` and `end` are called on any thread, `end` once.
    public func begin(_ agent: CodingAgent, with executable: String, _ arguments: [String]? = nil, environment: [String: String], folder: URL,
                      timeout: TimeInterval = 900, page: @escaping @Sendable (URL) -> Void, end: @escaping @Sendable (End) -> Void) {
        // Stopped before it began: the browser stays as it is.
        guard !state.withValue({ $0.isStopped }) else { return end(.stopped) }
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments ?? AgentSignIn.arguments(agent)
        process.environment = environment
        process.currentDirectoryURL = folder
        process.standardInput = input
        process.standardOutput = output
        process.standardError = output
        // 9.5.6: a command that ends at once was heard to end before its page
        // was read. Reading and ending take turns: what is left is read first.
        let isClosed = AOMLocked(false)
        let hear: @Sendable (Data) -> Void = { [state] chunk in
            let found = state.withValue { state -> URL? in
                guard state.page == nil, state.text.count < 64_000 else { return nil }
                state.text += String(decoding: chunk, as: UTF8.self)
                // A page still being written has no end yet.
                guard let last = state.text.lastIndex(where: \.isWhitespace) else { return nil }
                state.page = AgentSignIn.page(in: String(state.text[..<last]), of: agent)
                return state.page
            }
            if let found { page(found) }
        }
        output.fileHandleForReading.readabilityHandler = { handle in
            isClosed.withValue { isClosed in
                guard !isClosed else { return }
                let chunk = handle.availableData
                if chunk.isEmpty { handle.readabilityHandler = nil; isClosed = true } else { hear(chunk) }
            }
        }
        process.terminationHandler = { [state] process in
            isClosed.withValue { isClosed in
                output.fileHandleForReading.readabilityHandler = nil
                let rest = isClosed ? Data() : output.fileHandleForReading.drainWithoutWaiting(limit: 64_000)
                isClosed = true
                // Nothing more comes: the last word is whole.
                hear(rest + Data("\n".utf8))
            }
            let isStopped = state.withValue { state in
                (state.process, state.input) = (nil, nil)
                return state.isStopped
            }
            end(isStopped ? .stopped : process.terminationStatus == 0 ? .signedIn : .failed)
        }
        do { try process.run() } catch {
            output.fileHandleForReading.readabilityHandler = nil
            end(.failed)
            return
        }
        let isStopped = state.withValue { state in
            if process.isRunning { (state.process, state.input) = (process, input) }
            return state.isStopped
        }
        if isStopped { AOMProcessRunner.stop(process) }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) { [weak self] in self?.stop() }
    }

    public func stop() {
        let process = state.withValue { state in
            state.isStopped = true
            return state.process
        }
        if let process { AOMProcessRunner.stop(process) }
    }
}
