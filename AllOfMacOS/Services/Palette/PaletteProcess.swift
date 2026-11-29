import Foundation

/// Runs a helper tool with an argument array (never a shell) and a timeout,
/// off the main thread. Both pipes are drained while the process runs, so a
/// large answer can't fill a pipe and stall it.
enum PaletteProcess {
    struct Output: Equatable {
        var status: Int32
        var standardOutput: String
        var standardError: String
        var timedOut: Bool
    }

    /// 7.27: through the shared `AOMProcessRunner` (SIGTERM, SIGKILL after
    /// its grace, pipes drained without waiting for end of file).
    static func run(_ executable: String, arguments: [String], timeout: TimeInterval) async -> Output {
        let result = await AOMProcessRunner.run(executable, arguments, timeout: timeout)
        if let launchError = result.launchError {
            return Output(status: -1, standardOutput: "", standardError: launchError, timedOut: false)
        }
        return Output(status: result.timedOut ? -1 : result.status, standardOutput: result.stdoutText,
                      standardError: result.stderrText, timedOut: result.timedOut)
    }
}
