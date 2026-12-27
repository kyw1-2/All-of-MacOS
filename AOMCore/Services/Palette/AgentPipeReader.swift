import Foundation

/// 7.21: stdout/stderr bookkeeping for an agent CLI child process.
///
/// Before, the stdout line buffer and the stderr tail were plain captured
/// `var Data`s: the stderr handler appended on its FileHandle queue while the
/// termination handler read it on another (a data race on `Data`), and the
/// termination handler dropped whatever stdout had not been delivered yet —
/// often the final `result` line, so a finished answer showed as
/// "didn't answer". All state is behind one lock, and the exit path reads what is
/// still in the pipe with `drainWithoutWaiting()` (a grandchild such as an MCP
/// server can keep the write end open, so `readDataToEndOfFile` could hang).
public final class AgentPipeReader: @unchecked Sendable {
    private let lock = NSLock()
    private var pending = Data()
    /// How much of it holds no line end, as looked at before.
    private var scanned = 0
    /// In a line that is longer than any answer: the rest of it is let go.
    private var skipping = false
    private let lineLimit: Int
    private var errorTail = Data()
    private let errorLimit: Int

    public init(errorLimit: Int = 4000, lineLimit: Int = 64 << 20) { (self.errorLimit, self.lineLimit) = (errorLimit, lineLimit) }

    /// Appends a stdout chunk; returns the complete lines it finished.
    public func appendOutput(_ chunk: Data) -> [String] {
        guard !chunk.isEmpty else { return [] }
        lock.lock(); defer { lock.unlock() }
        pending.append(chunk)
        return takeLines(includingPartial: false)
    }

    /// Everything left: the chunk read at exit plus an unterminated last line.
    public func finishOutput(_ rest: Data) -> [String] {
        lock.lock(); defer { lock.unlock() }
        pending.append(rest)
        return takeLines(includingPartial: true)
    }

    public func appendError(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        errorTail.append(chunk)
        if errorTail.count > errorLimit { errorTail = Data(errorTail.suffix(errorLimit)) }
    }

    public func errorText(_ rest: Data = Data()) -> String {
        appendError(rest)
        lock.lock(); defer { lock.unlock() }
        return String(decoding: errorTail.suffix(2000), as: UTF8.self)
    }

    private func takeLines(includingPartial: Bool) -> [String] {
        var lines: [String] = []
        var start = pending.startIndex, from = start + scanned
        // 9.6.2: a long line was searched again from its beginning at each piece.
        while let newline = pending[from...].firstIndex(of: 0x0A) {
            if skipping { skipping = false } else { lines.append(String(decoding: pending[start..<newline], as: UTF8.self)) }
            start = pending.index(after: newline)
            from = start
        }
        if includingPartial, start < pending.endIndex {
            if !skipping { lines.append(String(decoding: pending[start...], as: UTF8.self)) }
            start = pending.endIndex
        }
        // Once: taken off per line, the rest moved forward each time.
        pending.removeSubrange(pending.startIndex..<start)
        if pending.count > lineLimit || skipping {
            skipping = !pending.isEmpty || skipping
            pending = Data()
        }
        scanned = pending.count
        return lines
    }

    /// A write into the pipe of an agent that already exited raises SIGPIPE,
    /// whose default action terminates AOM. Marks the write end so it returns
    /// EPIPE (a thrown error) instead.
    public static func disableSIGPIPE(_ handle: FileHandle) {
        _ = fcntl(handle.fileDescriptor, F_SETNOSIGPIPE, 1)
    }
}
