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
public enum AOMProcessRunner {
    public struct Result: Equatable {
        public var status: Int32
        public var stdout: Data
        public var stderr: Data
        public var timedOut = false
        public var cancelled = false
        /// Set when the executable could not start at all.
        public var launchError: String?
        /// Data was dropped at the cap, or couldn't be read to its end. What a
        /// helper left behind still holds the pipe open doesn't count.
        public var stdoutIncomplete = false
        public var stderrIncomplete = false
        public var succeeded: Bool { status == 0 && !timedOut && !cancelled && launchError == nil }
        public var stdoutText: String { String(decoding: stdout, as: UTF8.self) }
        public var stderrText: String { String(decoding: stderr, as: UTF8.self) }
    }

    /// Cancels a running process from another thread (SIGTERM, then SIGKILL).
    public final class Handle: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?
        private var cancelled = false
        public init() {}
        public var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
        public func cancel() {
            lock.lock(); cancelled = true; let running = process; lock.unlock()
            if let running, running.isRunning { AOMProcessRunner.stop(running) }
        }
        /// 9.6.2: starts it unless it was cancelled first; one that ended in a
        /// moment had already done its work.
        fileprivate func launch(_ process: Process) throws -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard !cancelled else { return false }
            try process.run()
            self.process = process
            return true
        }
    }

    public static let defaultOutputLimit = 16 << 20
    /// SIGTERM's grace before SIGKILL.
    public static let killGrace: TimeInterval = 3

    /// Runs to completion. Blocking: call off the main thread (or use the
    /// async variant).
    public static func run(_ executable: String, _ arguments: [String], timeout: TimeInterval,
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
        let outReader = PipeReader(out.fileHandleForReading, into: collected, error: false)
        let errReader = PipeReader(err.fileHandleForReading, into: collected, error: true)
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            if let handle {
                guard try handle.launch(process) else {
                    outReader.close(draining: false); errReader.close(draining: false)
                    return Result(status: -1, stdout: Data(), stderr: Data(), cancelled: true)
                }
            } else { try process.run() }
        } catch {
            outReader.close(draining: false); errReader.close(draining: false)
            return Result(status: -1, stdout: Data(), stderr: Data(), launchError: error.localizedDescription)
        }
        let writer = inputPipe.map { InputWriter($0.fileHandleForWriting) }
        if let input { writer?.send(input, final: true) }
        var timedOut = false
        var exited = true
        if finished.wait(timeout: .now() + max(0.05, timeout)) == .timedOut {
            timedOut = !(handle?.isCancelled ?? false)
            stop(process)
            // 7.27.1: bounded. `waitUntilExit()` here never returned for a
            // child stuck in the kernel (uninterruptible), even after SIGKILL.
            exited = finished.wait(timeout: .now() + killGrace + 1) == .success
        }
        writer?.cancel()
        let cancelled = handle?.isCancelled ?? false
        // The rest of the output reaches the handlers shortly after the exit;
        // whatever a grandchild still holds open is drained without waiting.
        // Not readDataToEndOfFile: a grandchild that kept the pipe open would
        // hold this call after the child itself had exited.
        let settle = DispatchTime.now() + 0.5
        _ = outReader.eof.wait(timeout: settle); _ = errReader.eof.wait(timeout: settle)
        let outEOF = outReader.close(draining: true, limit: outputLimit)
        let errEOF = errReader.close(draining: true, limit: outputLimit)
        let saved = collected.data
        // terminationStatus raises while the process runs.
        return Result(status: exited ? process.terminationStatus : -1, stdout: saved.out, stderr: saved.err,
                      timedOut: timedOut, cancelled: cancelled && !timedOut,
                      stdoutIncomplete: !outEOF || saved.outDropped, stderrIncomplete: !errEOF || saved.errDropped)
    }

    /// `run` on a background queue; Swift task cancellation cancels the process.
    public static func run(_ executable: String, _ arguments: [String], timeout: TimeInterval,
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
    public static func stop(_ process: Process) {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        process.terminate()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + killGrace) {
            if process.isRunning, pid > 0 { kill(pid, SIGKILL) }
        }
    }

    /// Owns the write end. A descendant may retain the read end indefinitely,
    /// so cancellation must not queue behind a blocking write.
    public final class InputWriter: @unchecked Sendable {
        private let queue = DispatchQueue(label: "com.kyw.allofmacos.process-input")
        private let handle: FileHandle
        private let stopped = AOMLocked(false)
        private var finished = false

        public init(_ handle: FileHandle) {
            self.handle = handle
            let fd = handle.fileDescriptor
            let flags = fcntl(fd, F_GETFL)
            if flags < 0 || fcntl(fd, F_SETNOSIGPIPE, 1) != 0 || fcntl(fd, F_SETFL, flags | O_NONBLOCK) != 0 {
                finish()
            }
        }

        public func send(_ data: Data, final: Bool = false) {
            queue.async { [self] in
                guard !finished else { return }
                let fd = handle.fileDescriptor
                var offset = 0
                while !stopped.value, offset < data.count {
                    let n = data.withUnsafeBytes {
                        Darwin.write(fd, $0.baseAddress! + offset, min(65536, $0.count - offset))
                    }
                    if n > 0 { offset += n; continue }
                    if n < 0, errno == EINTR { continue }
                    if n < 0, errno == EAGAIN || errno == EWOULDBLOCK {
                        var event = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                        if poll(&event, 1, 100) >= 0 || errno == EINTR { continue }
                    }
                    finish()
                    return
                }
                if final || stopped.value { finish() }
            }
        }

        public func cancel() {
            stopped.value = true
            queue.async { [self] in finish() }
        }

        private func finish() {
            guard !finished else { return }
            finished = true
            try? handle.close()
        }
    }

    /// One pipe's reader. 7.27.1: the handler and the final drain take the
    /// same lock, so they never read the descriptor at once (7.27.0 cleared
    /// the handler and drained while a handler call could still be reading;
    /// `availableData` raises on the non-blocking descriptor that left).
    private final class PipeReader: @unchecked Sendable {
        private let lock = NSLock()
        private var closed = false
        private var reachedEOF = false
        private let handle: FileHandle
        private let collected: Collector
        private let error: Bool
        let eof = DispatchSemaphore(value: 0)

        init(_ handle: FileHandle, into collected: Collector, error: Bool) {
            self.handle = handle; self.collected = collected; self.error = error
            handle.readabilityHandler = { [self] handle in
                lock.lock(); defer { lock.unlock() }
                guard !closed else { return }
                let chunk = handle.availableData
                if chunk.isEmpty {
                    // At end of file: removed, or it is called again and again.
                    handle.readabilityHandler = nil; closed = true; reachedEOF = true; eof.signal()
                } else {
                    collected.append(chunk, error: error)
                }
            }
        }

        @discardableResult
        func close(draining: Bool, limit: Int = AOMProcessRunner.defaultOutputLimit) -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard !closed else { return reachedEOF }
            closed = true
            handle.readabilityHandler = nil
            if draining {
                let tail = handle.drainResultWithoutWaiting(limit: limit)
                collected.append(tail.bytes, error: error)
                reachedEOF = tail.ended
            }
            return reachedEOF
        }
    }

    private final class Collector: @unchecked Sendable {
        private let lock = NSLock()
        private let limit: Int
        private var out = Data()
        private var err = Data()
        private var outDropped = false
        private var errDropped = false
        init(limit: Int) { self.limit = max(0, limit) }
        func append(_ chunk: Data, error: Bool) {
            guard !chunk.isEmpty else { return }
            lock.lock(); defer { lock.unlock() }
            if error {
                let space = limit - err.count
                if chunk.count > space { errDropped = true }
                err.append(chunk.prefix(space))
            } else {
                let space = limit - out.count
                if chunk.count > space { outDropped = true }
                out.append(chunk.prefix(space))
            }
        }
        var data: (out: Data, err: Data, outDropped: Bool, errDropped: Bool) {
            lock.lock(); defer { lock.unlock() }
            return (out, err, outDropped, errDropped)
        }
    }
}

extension FileHandle {
    /// What is buffered in the pipe now, without waiting for end of file: a
    /// grandchild that inherited the write end would keep EOF from coming.
    public func drainWithoutWaiting(limit: Int = 16 << 20) -> Data {
        drainResultWithoutWaiting(limit: limit).bytes
    }

    fileprivate func drainResultWithoutWaiting(limit: Int) -> (bytes: Data, ended: Bool) {
        let fd = fileDescriptor
        let flags = fcntl(fd, F_GETFL)
        guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else { return (Data(), false) }
        defer { _ = fcntl(fd, F_SETFL, flags) }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while data.count < limit {
            let count = Darwin.read(fd, &buffer, min(buffer.count, limit - data.count))
            if count == 0 { return (data, true) }
            if count < 0 {
                if errno == EINTR { continue }
                // Empty, though another process still holds it open.
                return (data, errno == EAGAIN)
            }
            data.append(buffer, count: count)
        }
        // The cap: there may be more.
        return (data, false)
    }
}
