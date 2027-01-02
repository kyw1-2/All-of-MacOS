import AOMCore
import Foundation

/// 9.4 (new feature 1): `AllOfMacOS limits`, a status line of Claude Code. It
/// takes the two limits out of what it is handed, puts them where AOM looks,
/// and lets the status line that was there before say what it always said.
/// Nothing else of what it is handed is kept.
enum AgentLimitsCommand {
    static let word = "limits"
    static let thenFlag = "--then"
    static var file: URL { AOMSupportDirectory.file("Agents/claude-limits.json") }

    static func run(_ arguments: [String]) -> Never {
        signal(SIGPIPE, SIG_IGN)
        let input = FileHandle.standardInput.readDataToEndOfFile()
        let limits = AgentLimits.claudeStatus(input, at: Date())
        keep(limits, in: file)
        guard let flag = arguments.firstIndex(of: thenFlag), arguments.indices.contains(flag + 1) else {
            print(limits.map { "\($0.short) \($0.percent)%" }.joined(separator: " · "))
            exit(0)
        }
        exit(pass(input, to: arguments[flag + 1]))
    }

    /// The same as a moment ago isn't written again: Claude Code asks for its
    /// status line several times a second while it answers.
    static func keep(_ limits: [AgentLimit], in file: URL, now: Date = Date()) {
        guard !limits.isEmpty else { return }
        if let old = stored(in: file), old.count == limits.count,
           zip(old, limits).allSatisfy({ previous, next in
               previous.id == next.id && previous.used == next.used && previous.resets == next.resets
                   && (0..<60).contains(now.timeIntervalSince(previous.seen))
           }) { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(limits).write(to: file, options: .atomic)
    }

    static func stored(in file: URL) -> [AgentLimit]? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([AgentLimit].self, from: $0) }
    }

    /// Its output is this command's, as it comes.
    static func pass(_ input: Data, to command: String, output: FileHandle = .standardOutput, timeout: TimeInterval = 60) -> Int32 {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        process.standardInput = pipe
        process.standardOutput = output
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        do { try process.run() } catch { return 1 }
        let writer = AOMProcessRunner.InputWriter(pipe.fileHandleForWriting)
        writer.send(input, final: true)
        defer { writer.cancel() }
        guard exited.wait(timeout: .now() + timeout) == .success else {
            AOMProcessRunner.stop(process)
            _ = exited.wait(timeout: .now() + AOMProcessRunner.killGrace + 1)
            return 124
        }
        return process.terminationStatus
    }

    // MARK: Setting it up

    /// The status line Claude Code has, if it has one. Nothing else in its
    /// settings is looked at.
    static func present(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String? {
        guard let data = try? Data(contentsOf: home.appendingPathComponent(".claude/settings.json")),
              let settings = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return (settings["statusLine"] as? [String: Any])?["command"] as? String
    }

    static func isSetUp(_ present: String?) -> Bool { present?.contains("/AllOfMacOS' \(word)") == true }

    static func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// The line for `~/.claude/settings.json`; what was there goes on inside it.
    static func setting(present: String?, executable: String = Bundle.main.executablePath ?? "") -> String {
        var command = "\(quoted(executable)) \(word)"
        if let present, isSetUp(present) { command = present } else if let present, !present.isEmpty { command += " \(thenFlag) \(quoted(present))" }
        let line = (try? JSONSerialization.data(withJSONObject: ["type": "command", "command": command], options: [.sortedKeys, .withoutEscapingSlashes]))
            .map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        return "\"statusLine\": \(line)"
    }
}
