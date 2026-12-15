import Foundation

/// A helper process whose output arrives while it runs (Homebrew's upgrade
/// log, a cleanup, `tailscale up`). Same rules as `SystemToolsCommand`: a
/// fixed executable and an argument array, never `sh -c`. On top of that it
/// has an explicit environment, a timeout and Cancel.
///
/// Both pipes are drained by readability handlers as data arrives, so a
/// large answer (`brew info --json=v2 --installed` is about 400 KB) never
/// fills a pipe and stalls the child. Cancel sends SIGINT first (what ⌃C in
/// Terminal sends, which Homebrew handles cleanly), then SIGTERM after 3 s
/// and SIGKILL after 6 s; a timeout does the same.
public final class StreamingCommand: @unchecked Sendable {
    public struct Result: Equatable, Sendable {
        public let status: Int32
        public let stdout: String
        public let stderr: String
        public let timedOut: Bool
        public let cancelled: Bool
        public var succeeded: Bool { status == 0 && !timedOut && !cancelled }

        /// Standard error, else the last lines of standard output: the part
        /// of a failed run worth showing.
        public var failureDetail: String {
            let error = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if !error.isEmpty { return String(error.suffix(600)) }
            let lines = stdout.split(whereSeparator: \.isNewline).suffix(4)
            return lines.joined(separator: "\n")
        }

        public init(status: Int32, stdout: String, stderr: String, timedOut: Bool, cancelled: Bool) {
            self.status = status; self.stdout = stdout; self.stderr = stderr; self.timedOut = timedOut
            self.cancelled = cancelled
        }
    }

    public enum Stream: Sendable { case stdout, stderr }

    public enum Failure: LocalizedError, Equatable {
        case notExecutable(String)
        public var errorDescription: String? {
            switch self {
            case .notExecutable(let path): return "\(path) isn't there or can't be run."
            }
        }
    }

    public let executable: URL
    public let arguments: [String]
    public let environment: [String: String]?
    public let timeout: TimeInterval
    /// 7.3 (7.2.1 audit B14): where the command runs (a script's own folder).
    public let currentDirectory: URL?
    private let captureLimit: Int
    private let liveLineLimit: Int?
    /// The longest unfinished line kept for `onLine` before it is passed on
    /// as it is (7.3: output without newlines grew without limit).
    public static let partialLineLimit = 64 * 1024
    /// The most output kept per stream for parsing; the live log keeps its own tail.
    public static let storedLimit = 16 * 1024 * 1024

    private let lock = NSLock()
    private let process = Process()
    private var stdoutData = Data()
    private var stderrData = Data()
    private var partial: [Stream: Data] = [.stdout: Data(), .stderr: Data()]
    private var discardingLongLines: Set<Stream> = []
    private var didTimeOut = false
    private var didCancel = false
    private var started = false
    private var finished = false
    /// 7.3 (7.2.1 audit B19): Cancel before the process started was lost.
    private var cancelledBeforeStart = false
    /// 7.27: each stream leaves the group once, by EOF or by the grace timer.
    private var streamEnded: Set<Stream> = []
    /// How long output may stay open after the process exits. A grandchild
    /// that inherited the pipes (a daemon `brew services` starts) kept EOF
    /// from ever coming, so the call never returned.
    public static let drainGrace: TimeInterval = 3

    public init(_ executable: URL, _ arguments: [String], environment: [String: String]? = nil, timeout: TimeInterval,
         currentDirectory: URL? = nil, captureLimit: Int = StreamingCommand.storedLimit, liveLineLimit: Int? = nil) {
        self.executable = executable
        self.arguments = arguments
        self.environment = environment
        self.timeout = timeout
        self.currentDirectory = currentDirectory
        self.captureLimit = max(0, captureLimit)
        self.liveLineLimit = liveLineLimit.map { max(1, $0) }
    }

    public var isRunning: Bool { locked { started && !finished } }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    /// Runs to completion. `onLine` gets every complete output line (split
    /// on newlines and carriage returns) on a background queue, in order per
    /// stream. Task cancellation cancels the process.
    public func run(onLine: (@Sendable (Stream, String) -> Void)? = nil) async throws -> Result {
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw Failure.notExecutable(executable.path)
        }
        if locked({ cancelledBeforeStart }) || Task.isCancelled {
            return Result(status: -1, stdout: "", stderr: "", timedOut: false, cancelled: true)
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Result, Error>) in
                do {
                    try start(onLine: onLine) { continuation.resume(returning: $0) }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            self.cancel()
        }
    }

    private func start(onLine: (@Sendable (Stream, String) -> Void)?, completion: @escaping (Result) -> Void) throws {
        let out = Pipe(), err = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        if let environment { process.environment = environment }
        if let currentDirectory { process.currentDirectoryURL = currentDirectory }
        if locked({ cancelledBeforeStart }) {
            completion(Result(status: -1, stdout: "", stderr: "", timedOut: false, cancelled: true))
            return
        }
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice

        let group = DispatchGroup()
        group.enter(); group.enter(); group.enter()
        let handles: [Stream: FileHandle] = [.stdout: out.fileHandleForReading, .stderr: err.fileHandleForReading]
        // Strong captures: the command lives until its completion has run.
        let endStream: (Stream) -> Void = { stream in
            let first: Bool = self.locked { self.streamEnded.insert(stream).inserted }
            guard first else { return }
            handles[stream]?.readabilityHandler = nil
            self.flush(stream, onLine: onLine)
            group.leave()
        }
        for (stream, handle) in handles {
            handle.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty { endStream(stream) } else { self.append(data, to: stream, onLine: onLine) }
            }
        }
        process.terminationHandler = { _ in
            group.leave()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + Self.drainGrace) {
                endStream(.stdout); endStream(.stderr)
            }
        }
        do {
            try process.run()
        } catch {
            out.fileHandleForReading.readabilityHandler = nil
            err.fileHandleForReading.readabilityHandler = nil
            throw error
        }
        let cancelDuringLaunch = locked { started = true; return cancelledBeforeStart }
        if cancelDuringLaunch { stopSequence() }
        // The parent's copies of the write ends must close, or EOF never comes.
        try? out.fileHandleForWriting.close()
        try? err.fileHandleForWriting.close()

        let deadline = DispatchTime.now() + timeout
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: deadline) { [weak self] in
            guard let self, self.isRunning else { return }
            self.locked { self.didTimeOut = true }
            self.stopSequence()
        }
        group.notify(queue: .global(qos: .userInitiated)) {
            let result: Result = self.locked {
                self.finished = true
                return Result(status: self.process.terminationStatus,
                              stdout: String(decoding: self.stdoutData, as: UTF8.self),
                              stderr: String(decoding: self.stderrData, as: UTF8.self),
                              timedOut: self.didTimeOut, cancelled: self.didCancel)
            }
            completion(result)
        }
    }

    /// Stops the process (SIGINT, then SIGTERM, then SIGKILL). Safe to call
    /// more than once and before or after the process ends.
    public func cancel() {
        let running: Bool = locked {
            guard started else { cancelledBeforeStart = true; didCancel = true; return false }
            guard !finished else { return false }
            didCancel = true
            return true
        }
        if running { stopSequence() }
    }

    private func stopSequence() {
        guard process.isRunning else { return }
        process.interrupt()
        let pid = process.processIdentifier
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.process.isRunning else { return }
            self.process.terminate()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3) { [weak self] in
                guard let self, self.process.isRunning, pid > 0 else { return }
                kill(pid, SIGKILL)
            }
        }
    }

    private func append(_ data: Data, to stream: Stream, onLine: (@Sendable (Stream, String) -> Void)?) {
        var lines: [String] = []
        locked {
            switch stream {
            case .stdout: stdoutData.append(data.prefix(max(0, captureLimit - stdoutData.count)))
            case .stderr: stderrData.append(data.prefix(max(0, captureLimit - stderrData.count)))
            }
            guard onLine != nil else { return }
            var buffer = partial[stream, default: Data()]
            if discardingLongLines.contains(stream) {
                guard let separator = data.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) else { return }
                discardingLongLines.remove(stream)
                buffer.append(data.suffix(from: data.index(after: separator)))
            } else {
                buffer.append(data)
            }
            lines = Self.takeLines(from: &buffer, limit: liveLineLimit)
            if buffer.count > (liveLineLimit ?? Self.partialLineLimit) {
                if liveLineLimit == nil {
                    lines.append(String(decoding: buffer, as: UTF8.self))
                } else {
                    // A plugin action must never be built from a truncated
                    // line or from the remainder arriving in the next read.
                    discardingLongLines.insert(stream)
                }
                buffer.removeAll(keepingCapacity: false)
            }
            partial[stream] = buffer
        }
        lines.forEach { onLine?(stream, $0) }
    }

    private func flush(_ stream: Stream, onLine: (@Sendable (Stream, String) -> Void)?) {
        let rest: String? = locked {
            guard let buffer = partial[stream], !buffer.isEmpty else { return nil }
            partial[stream] = Data()
            return String(decoding: buffer, as: UTF8.self)
        }
        if let rest, !rest.isEmpty { onLine?(stream, rest) }
    }

    /// Complete lines from the front of `buffer`; the unfinished tail stays.
    /// A carriage return ends a line too (progress output rewrites one line).
    public static func takeLines(from buffer: inout Data, limit: Int? = nil) -> [String] {
        var lines: [String] = []
        var start = buffer.startIndex
        var index = buffer.startIndex
        while index < buffer.endIndex {
            let byte = buffer[index]
            if byte == 0x0A || byte == 0x0D {
                if limit.map({ index - start <= $0 }) ?? true,
                   !(byte == 0x0A && index > buffer.startIndex && buffer[buffer.index(before: index)] == 0x0D && index == start) {
                    lines.append(String(decoding: buffer[start..<index], as: UTF8.self))
                }
                start = buffer.index(after: index)
            }
            index = buffer.index(after: index)
        }
        buffer = Data(buffer[start..<buffer.endIndex])
        return lines
    }
}
