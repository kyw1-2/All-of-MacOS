import AOMCore
import AppKit

/// Runs the helper commands behind the 3.3.5 System Tools. Every command is a
/// fixed executable with an argument array (never `sh -c` with interpolated
/// input), and success means exit status 0.
enum SystemToolsCommand {
    struct Output: Equatable {
        let status: Int32
        let stdout: String
        let stderr: String
        var succeeded: Bool { status == 0 }
    }

    /// Runs to completion and captures both streams. Blocking: call it off
    /// the main thread. Standard error is drained on a background queue so a
    /// chatty helper can't fill one pipe while the other is being read.
    /// 7.27: through the shared `AOMProcessRunner`, now with a time limit
    /// (there was none) and both pipes drained the same way.
    static let timeout: TimeInterval = 600

    static func run(_ path: String, _ arguments: [String]) throws -> Output {
        let result = AOMProcessRunner.run(path, arguments, timeout: timeout)
        if let launchError = result.launchError {
            throw SystemToolError.commandFailed(command: URL(fileURLWithPath: path).lastPathComponent, status: -1, message: launchError)
        }
        return Output(status: result.timedOut ? -1 : result.status,
                      stdout: result.stdoutText,
                      stderr: (result.timedOut ? "Stopped after \(Int(timeout)) seconds. " : "")
                        + result.stderrText.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    @discardableResult
    static func runChecked(_ path: String, _ arguments: [String]) throws -> Output {
        let output = try run(path, arguments)
        guard output.succeeded else {
            throw SystemToolError.commandFailed(command: URL(fileURLWithPath: path).lastPathComponent,
                                                status: output.status, message: output.stderr)
        }
        return output
    }

    // MARK: - Administrator

    /// The `do shell script` line for fixed commands: each argument is shell
    /// quoted, then the whole line is escaped for an AppleScript string
    /// literal (backslash and double quote). `wish` ends the sentence "All of
    /// MacOS wants to …" in macOS's dialog, which would name osascript.
    static func administratorScript(_ commands: [MacMagicSystemToolService.ToolCommand], wish: String) -> String {
        func literal(_ text: String) -> String {
            "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        let shell = commands.map { command in
            ([command.path] + command.arguments).map(ShellQuote.single).joined(separator: " ")
        }.joined(separator: " && ")
        return "do shell script \(literal(shell)) with prompt \(literal("All of MacOS wants to \(wish).")) with administrator privileges"
    }

    /// Long enough to look for the password and to copy a large app.
    static let administratorTimeout: TimeInterval = 3_600

    /// The standard macOS authorization dialog, started only by the user's
    /// click. 9.2: in a process of its own. NSAppleScript runs on the main
    /// thread, so all of AOM stood still until the password was typed and the
    /// command was done, its shortcuts and gestures included.
    static func runAsAdministrator(_ commands: [MacMagicSystemToolService.ToolCommand], wish: String) async -> MacMagicSystemToolService.AdministratorResult {
        administratorResult(await AOMProcessRunner.run("/usr/bin/osascript", ["-e", administratorScript(commands, wish: wish)], timeout: administratorTimeout))
    }

    /// The same, blocking: for a caller with a queue of its own.
    static func runAsAdministratorBlocking(_ commands: [MacMagicSystemToolService.ToolCommand], wish: String) -> MacMagicSystemToolService.AdministratorResult {
        administratorResult(AOMProcessRunner.run("/usr/bin/osascript", ["-e", administratorScript(commands, wish: wish)], timeout: administratorTimeout))
    }

    /// osascript says "12:34: execution error: What went wrong. (-128)"; that
    /// number means Cancel.
    static func administratorResult(_ result: AOMProcessRunner.Result) -> MacMagicSystemToolService.AdministratorResult {
        if result.succeeded { return .done }
        if let launchError = result.launchError { return .failed(launchError) }
        if result.timedOut { return .failed("Stopped after an hour without an answer.") }
        var message = result.stderrText.trimmingCharacters(in: .whitespacesAndNewlines)
        if message.hasSuffix("(-128)") { return .cancelled }
        if let place = message.range(of: #"^\d+:\d+: [^:]*: "#, options: .regularExpression) { message.removeSubrange(place) }
        if let number = message.range(of: #"\s*\(-?\d+\)$"#, options: .regularExpression) { message.removeSubrange(number) }
        return .failed(message.isEmpty ? "macOS refused the request." : message)
    }

    // MARK: - Session and processes

    /// The user's own system UI processes that relaunch by themselves when
    /// they quit (Dock, the menu bar). `killall` without -9 lets them save.
    static func restartProcesses(_ names: [String]) throws {
        var failures: [String] = []
        for name in names {
            let output = try run("/usr/bin/killall", [name])
            if !output.succeeded { failures.append("\(name): \(output.stderr.isEmpty ? "exit \(output.status)" : output.stderr)") }
        }
        guard failures.isEmpty else {
            throw SystemToolError.commandFailed(command: "killall", status: 1, message: failures.joined(separator: "; "))
        }
    }
}
