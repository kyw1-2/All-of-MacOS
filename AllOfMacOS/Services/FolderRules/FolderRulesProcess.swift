import Darwin
import Foundation

/// Runs the helpers behind Folder Rules (ditto, hdiutil, shortcuts) as a
/// fixed executable with an argument array (never `sh -c`), with standard
/// input closed and a timeout. Blocking: call it off the main thread.
enum FolderRulesProcess {
    struct Request: Equatable {
        var executable: String
        var arguments: [String]
        var timeout: TimeInterval

        init(_ executable: String, _ arguments: [String], timeout: TimeInterval) {
            self.executable = executable
            self.arguments = arguments
            self.timeout = timeout
        }

        var name: String { URL(fileURLWithPath: executable).lastPathComponent }
    }

    struct Result: Equatable {
        var status: Int32
        var stdout: Data
        var stderr: String
        var timedOut = false
        /// Set when the executable couldn't start at all.
        var launchError: String?

        var succeeded: Bool { status == 0 && !timedOut && launchError == nil }

        /// Why it failed, in one line, for the activity log.
        func failure(_ request: Request) -> String {
            if let launchError { return "\(request.name) couldn't start: \(launchError)" }
            if timedOut { return "\(request.name) took longer than \(Int(request.timeout)) seconds and was stopped." }
            let message = FolderRulesProcess.meaningfulLines(stderr)
            return message.isEmpty ? "\(request.name) failed (exit status \(status))." : "\(request.name) failed: \(message)"
        }
    }

    /// 7.27: runs through the shared `AOMProcessRunner`.
    static func run(_ request: Request) -> Result {
        let result = AOMProcessRunner.run(request.executable, request.arguments, timeout: max(0.1, request.timeout))
        if let launchError = result.launchError {
            return Result(status: -1, stdout: Data(), stderr: "", launchError: launchError)
        }
        return Result(status: result.status, stdout: result.stdout, stderr: result.stderrText, timedOut: result.timedOut)
    }

    /// stderr without hdiutil's "is deprecated" notes, joined on one line.
    static func meaningfulLines(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.localizedCaseInsensitiveContains("is deprecated") }
            .joined(separator: " ")
    }
}
