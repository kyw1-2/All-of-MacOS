import Darwin
import Foundation

/// 7.27: the one way AOM runs a helper process. Seven wrappers (Files,
/// Folder Rules, System Tools, Palette, the AI shell probe, Mac Magic, the
/// recording focus switch) each re-implemented the same rules, and some had
/// lost one: a pipe read only after exit (a full 64 KB pipe stalled the
/// child), no timeout, or SIGTERM without SIGKILL.
///
/// Rules: a fixed executable and an argument array (never `sh -c`), standard
/// input closed unless given, both pipes drained while the child runs, each
/// stream kept up to `outputLimit` (the rest is read and dropped), a timeout
/// that sends SIGTERM and then SIGKILL, and no wait on a pipe a grandchild
/// kept open after the child exited.
enum AOMProcessRunner {
    struct Result: Equatable {
        var status: Int32
        var stdout: Data
        var stderr: Data
        var timedOut = false
        var cancelled = false
        /// Set when the executable could not start at all.
        var launchError: String?
        var succeeded: Bool { status == 0 && !timedOut && !cancelled && launchError == nil }
        var stdoutText: String { String(decoding: stdout, as: UTF8.self) }
        var stderrText: String { String(decoding: stderr, as: UTF8.self) }
    }

    /// Cancels a running process from another thread (SIGTERM, then SIGKILL).
    final class Handle: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?
        private var cancelled = false
        init() {}
        var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
        func cancel() {
            lock.lock(); cancelled = true; let running = process; lock.unlock()
            if let running, running.isRunning { AOMProcessRunner.stop(running) }
        }
        fileprivate func attach(_ process: Process) -> Bool {
            lock.lock(); defer { lock.unlock() }
            self.process = process
            return !cancelled
        }
    }

    static let defaultOutputLimit = 16 << 20
    /// SIGTERM's grace before SIGKILL.
    static let killGrace: TimeInterval = 3

    /// Runs to completion. Blocking: call off the main thread (or use the
    /// async variant).
    static func run(_ executable: String, _ arguments: [String], timeout: TimeInterval,
                    environment: [String: String]? = nil, currentDirectory: URL? = nil, input: Data? = nil,
                    outputLimit: Int = defaultOutputLimit, handle: Handle? = nil) -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment { process.environment = environment }
        if let currentDirectory { process.currentDirectoryURL = currentDirectory }
        let inputPipe = input.map { _ in Pipe() }
        process.standardInput = inputPipe ?? FileHandle.nullDevice
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        let collected = Collector(limit: outputLimit)
        // At end of file a handler removes itself (it would be called again
        // and again with empty data).
        out.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty { handle.readabilityHandler = nil } else { collected.append(chunk, error: false) }
        }
        err.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty { handle.readabilityHandler = nil } else { collected.append(chunk, error: true) }
        }
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do { try process.run() } catch {
            out.fileHandleForReading.readabilityHandler = nil
            err.fileHandleForReading.readabilityHandler = nil
            return Result(status: -1, stdout: Data(), stderr: Data(), launchError: error.localizedDescription)
        }
        if let inputPipe, let input {
            // Written on its own thread so a child that does not read cannot block this one.
            DispatchQueue.global(qos: .utility).async {
                try? inputPipe.fileHandleForWriting.write(contentsOf: input)
                try? inputPipe.fileHandleForWriting.close()
            }
        }
        var cancelled = false
        if let handle, !handle.attach(process) { cancelled = true; stop(process) }
        var timedOut = false
        if finished.wait(timeout: .now() + max(0.05, timeout)) == .timedOut {
            timedOut = !(handle?.isCancelled ?? false)
            stop(process)
            if finished.wait(timeout: .now() + killGrace + 1) == .timedOut { process.waitUntilExit() }
        }
        cancelled = cancelled || (handle?.isCancelled ?? false)
        out.fileHandleForReading.readabilityHandler = nil
        err.fileHandleForReading.readabilityHandler = nil
        // Not readDataToEndOfFile: a grandchild that kept the pipe open would
        // hold this call after the child itself had exited.
        collected.append(out.fileHandleForReading.drainWithoutWaiting(limit: outputLimit), error: false)
        collected.append(err.fileHandleForReading.drainWithoutWaiting(limit: outputLimit), error: true)
        let (stdout, stderr) = collected.data
        return Result(status: process.terminationStatus, stdout: stdout, stderr: stderr,
                      timedOut: timedOut, cancelled: cancelled && !timedOut)
    }

    /// `run` on a background queue; Swift task cancellation cancels the process.
    static func run(_ executable: String, _ arguments: [String], timeout: TimeInterval,
                    environment: [String: String]? = nil, currentDirectory: URL? = nil, input: Data? = nil,
                    outputLimit: Int = defaultOutputLimit) async -> Result {
        let handle = Handle()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Result, Never>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(returning: run(executable, arguments, timeout: timeout, environment: environment,
                                                       currentDirectory: currentDirectory, input: input,
                                                       outputLimit: outputLimit, handle: handle))
                }
            }
        } onCancel: { handle.cancel() }
    }

    /// SIGTERM now, SIGKILL after `killGrace` if it is still running.
    static func stop(_ process: Process) {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        process.terminate()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + killGrace) {
            if process.isRunning, pid > 0 { kill(pid, SIGKILL) }
        }
    }

    private final class Collector: @unchecked Sendable {
        private let lock = NSLock()
        private let limit: Int
        private var out = Data()
        private var err = Data()
        init(limit: Int) { self.limit = max(0, limit) }
        func append(_ chunk: Data, error: Bool) {
            guard !chunk.isEmpty else { return }
            lock.lock(); defer { lock.unlock() }
            if error {
                if err.count < limit { err.append(chunk.prefix(limit - err.count)) }
            } else if out.count < limit {
                out.append(chunk.prefix(limit - out.count))
            }
        }
        var data: (Data, Data) { lock.lock(); defer { lock.unlock() }; return (out, err) }
    }
}

extension FileHandle {
    /// What is buffered in the pipe now, without waiting for end of file: a
    /// grandchild that inherited the write end would keep EOF from coming.
    func drainWithoutWaiting(limit: Int = 16 << 20) -> Data {
        let fd = fileDescriptor
        let flags = fcntl(fd, F_GETFL)
        guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else { return Data() }
        defer { _ = fcntl(fd, F_SETFL, flags) }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while data.count < limit {
            let count = Darwin.read(fd, &buffer, buffer.count)
            guard count > 0 else { break }
            data.append(buffer, count: count)
        }
        return data
    }
}
