import Foundation

/// Runs a tool with an argument array (never a shell), reads its output while
/// it runs so a full pipe can't stall it, and stops it after `timeout`.
/// Blocking: call from a background thread or `Task.detached`.
public enum FilesProcess {
    public struct Output: Equatable {
        public var status: Int32
        public var stdout: String
        public var stderr: String
        public var timedOut: Bool
        public var succeeded: Bool { status == 0 && !timedOut }
    }

    public enum Failure: LocalizedError, Equatable {
        case couldNotStart(String)
        case timedOut(String)
        case failed(String, Int32, String)

        public var errorDescription: String? {
            switch self {
            case .couldNotStart(let tool): return "\(tool) couldn't start"
            case .timedOut(let tool): return "\(tool) took too long and was stopped"
            case .failed(let tool, let status, let message):
                return message.isEmpty ? "\(tool) failed (exit status \(status))" : "\(tool) failed: \(message)"
            }
        }
    }

    /// Cancels a running tool from another thread.
    public typealias Handle = AOMProcessRunner.Handle

    /// 7.27: runs through the shared `AOMProcessRunner`.
    public static func run(_ path: String, _ arguments: [String], timeout: TimeInterval, handle: Handle? = nil) -> Output {
        let result = AOMProcessRunner.run(path, arguments, timeout: timeout, handle: handle)
        if let launchError = result.launchError { return Output(status: -1, stdout: "", stderr: launchError, timedOut: false) }
        return Output(status: result.status, stdout: result.stdoutText, stderr: result.stderrText, timedOut: result.timedOut)
    }

    /// Throws a readable error for a failed or stopped run.
    public static func checked(_ path: String, _ arguments: [String], timeout: TimeInterval, handle: Handle? = nil) throws -> Output {
        let tool = URL(fileURLWithPath: path).lastPathComponent
        let output = run(path, arguments, timeout: timeout, handle: handle)
        if output.status == -1 && !output.timedOut { throw Failure.couldNotStart(tool) }
        if output.timedOut { throw Failure.timedOut(tool) }
        guard output.status == 0 else {
            throw Failure.failed(tool, output.status, output.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return output
    }
}
