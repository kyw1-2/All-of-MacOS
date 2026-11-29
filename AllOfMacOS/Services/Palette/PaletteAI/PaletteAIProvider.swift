import AppKit
import Combine

// 7.27: split out of PaletteAI.swift (one type per file).

enum PaletteAIProvider: String, CaseIterable, Identifiable {
    // 7.0: kept as the agents beside the native models (AOMAIProvider).
    case claude, codex
    /// 7.2.2: DeepSeek Harness's headless profile (AOMDeepSeekHarness).
    case dsh

    var id: String { rawValue }

    var title: String {
        switch self {
        case .claude: return "Claude Code"
        case .codex: return "Codex"
        case .dsh: return "DeepSeek Harness"
        }
    }

    var symbol: String {
        switch self {
        case .claude: return "sparkle"
        case .codex: return "chevron.left.forwardslash.chevron.right"
        case .dsh: return "water.waves"
        }
    }

    /// Where the CLI is on this Mac: the user's own launcher first
    /// (~/.local/bin/claude routes like their terminal), then the installs.
    var candidates: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        switch self {
        case .claude:
            return ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude",
                    "\(home)/.npm-global/bin/claude", "\(home)/.claude/local/claude"]
        case .codex:
            return ["/opt/homebrew/bin/codex", "/usr/local/bin/codex", "\(home)/.local/bin/codex",
                    "\(home)/.npm-global/bin/codex", "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex",
                    "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
                    "/Applications/Codex.app/Contents/Resources/codex"]
        case .dsh:
            return [AOMDeepSeekHarness.executable?.path ?? "/Applications/DeepSeek Harness.app/Contents/MacOS/DeepSeek Harness"]
        }
    }

    var executable: String? {
        candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Pure: the arguments of one read-only turn.
    func arguments(prompt: String, session: String?, model: String = "default") -> [String] {
        switch self {
        case .claude:
            var args = ["-p", prompt, "--output-format", "stream-json", "--include-partial-messages", "--verbose",
                        "--permission-mode", "plan"]
            if let session { args += ["--resume", session] }
            return args
        case .codex:
            var args = ["exec", "--json", "--skip-git-repo-check", "--sandbox", "read-only"]
            if model != "default" { args += ["--model", model] }
            return args + ["--", prompt]
        case .dsh:
            return AOMDeepSeekHarness.arguments(script: AOMDeepSeekHarness.binScript(in: AOMDeepSeekHarness.runtimeFolder()),
                                                prompt: prompt, session: session)
        }
    }

    /// The interactive command that continues a conversation in Terminal.
    func terminalCommand(session: String?, prompt: String?, model: String = "default") -> String {
        let quoted = { (text: String) in "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let exe = quoted(executable ?? (self == .claude ? "claude" : "codex"))
        switch self {
        case .dsh:
            // There is no interactive dsh command; ⌘J opens the app instead.
            return "open -b \(AOMDeepSeekHarness.bundleID)"
        case .claude:
            if let session { return "\(exe) --resume \(quoted(session))" }
            return prompt.map { "\(exe) \(quoted($0))" } ?? exe
        case .codex:
            let command = model == "default" ? exe : "\(exe) --model \(quoted(model))"
            if let session { return "\(command) resume \(quoted(session))" }
            return prompt.map { "\(command) -- \(quoted($0))" } ?? command
        }
    }
}
