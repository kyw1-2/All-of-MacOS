import AppKit
import CryptoKit
import Darwin
import Foundation
import os
import AOMCore

private let mcpLog = AOMApp.log("mcp")

// AOM MCP — lets local AI tools (Claude Code, Codex, Cursor, Claude Desktop…)
// search and manage the clipboard history, like Paste 7's "Paste MCP".
//
// Transport: AI tools launch `AllOfMacOS --mcp` as a stdio MCP server. That
// bridge process connects to the running app over a Unix-domain socket in
// ~/Library/Application Support/AllOfMacOS (directory 0700, socket 0600) and
// authenticates with a per-tool token. Only SHA-256 hashes of tokens are
// stored. Nothing listens on the network. MCP is off until the user turns it
// on and connects a tool; secrets detected by Intelligent Clipboard are never
// returned.

/// A read can finish one request and start another. Only the unfinished
/// line is kept between reads, and each new byte is scanned just once.
struct ClipboardMCPLines {
    let limit: Int
    private(set) var pending = Data()
    init(limit: Int) { self.limit = limit }

    mutating func append(_ chunk: ArraySlice<UInt8>, maximumLines: Int = .max) -> [String]? {
        var lines: [String] = []
        var start = chunk.startIndex
        for end in chunk.indices where chunk[end] == 10 {
            guard pending.count + (end - start) <= limit else { return nil }
            pending.append(contentsOf: chunk[start..<end])
            if !pending.isEmpty {
                // Do not repair invalid input bytes into a different tool
                // argument. A malformed frame closes the transport.
                guard lines.count < maximumLines, let line = String(data: pending, encoding: .utf8) else { return nil }
                lines.append(line)
            }
            pending.removeAll(keepingCapacity: pending.count <= 65536)
            start = end + 1
        }
        guard pending.count + (chunk.endIndex - start) <= limit else { return nil }
        pending.append(contentsOf: chunk[start...])
        return lines
    }
}

/// Bound work before crossing to the main actor, not only after parsing or
/// serialising a reply. A reservation lives until the work actually returns,
/// including a disconnected client's still-running background read.
final class MCPIngressBudget: @unchecked Sendable {
    final class Lease: @unchecked Sendable {
        private let owner: MCPIngressBudget
        private let count: Int, bytes: Int
        fileprivate init(_ owner: MCPIngressBudget, count: Int, bytes: Int) { self.owner = owner; self.count = count; self.bytes = bytes }
        deinit { owner.returnLease(count: count, bytes: bytes) }
    }
    private let lock = NSLock()
    private let maximumCount: Int, maximumBytes: Int
    private var count = 0, bytes = 0
    init(count: Int, bytes: Int) { maximumCount = max(0, count); maximumBytes = max(0, bytes) }
    func reserve(count requestedCount: Int = 1, bytes requested: Int) -> Lease? {
        lock.lock(); defer { lock.unlock() }
        guard requestedCount > 0, requestedCount <= maximumCount - count,
              requested >= 0, requested <= maximumBytes - bytes else { return nil }
        count += requestedCount; bytes += requested
        return Lease(self, count: requestedCount, bytes: requested)
    }
    private func returnLease(count returnedCount: Int, bytes returnedBytes: Int) {
        lock.lock(); defer { lock.unlock() }
        count -= returnedCount; bytes -= returnedBytes
    }
}

/// The I/O queue can retire a connection before its previously queued main
/// actor callbacks become runnable. Those callbacks must no longer act.
final class MCPConnectionLifetime: @unchecked Sendable {
    private let lock = NSLock()
    private enum State { case active, finalDenial, retired }
    private var state = State.active
    var isActive: Bool { lock.lock(); defer { lock.unlock() }; return state == .active }
    var maySend: Bool { lock.lock(); defer { lock.unlock() }; return state != .retired }
    func retire() { lock.lock(); state = .retired; lock.unlock() }
    /// An authentication denial can be flushed, but no new requests enter.
    func drainFinalDenial() {
        lock.lock(); defer { lock.unlock() }
        if state == .active { state = .finalDenial }
    }
}

@MainActor
final class ClipboardMCPServer {
    static let shared = ClipboardMCPServer()
    private var generation = UUID()
    private var listenFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private let connectionBudget = MCPIngressBudget(count: 16, bytes: 0)
    private let requestBudget = MCPIngressBudget(count: 4_096, bytes: 16 * 1_024 * 1_024)
    private var connections: [ObjectIdentifier: Connection] = [:]
    private let queue = DispatchQueue(label: "com.kyw.allofmacos.mcp")

    /// Starts or stops listening to match the setting.
    func refresh() {
        let settings = ClipboardMCPSettings.shared
        if settings.enabled && !settings.tools.isEmpty && !PresetManager.isRunningTests { start() } else { stop() }
    }

    func stopForTermination() { stop() }

    /// Why the last start didn't listen (nil while listening or off).
    private(set) var startFailure: String?

    /// Pure: what the log says when the socket can't be opened.
    nonisolated static func failureMessage(step: String, code: Int32) -> String {
        "Clipboard MCP isn't listening: \(step) failed (\(String(cString: strerror(code))))"
    }

    private func failed(_ step: String, _ code: Int32) {
        let message = Self.failureMessage(step: step, code: code)
        startFailure = message
        mcpLog.error("\(message, privacy: .public)")
        GestureLog.shared.log(message, level: .error)
    }
    nonisolated static func removeSocket(at path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return errno == ENOENT }
        guard info.st_mode & S_IFMT == S_IFSOCK, info.st_uid == geteuid() else {
            errno = EEXIST
            return false
        }
        return unlink(path) == 0 || errno == ENOENT
    }

    private func start() {
        guard listenFD < 0 else { return }
        let url = ClipboardMCPSettings.socketURL
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard Self.removeSocket(at: url.path) else { failed("socket path", errno); return }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { failed("socket", errno); return }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = Array(url.path.utf8CString)
        guard path.count <= MemoryLayout.size(ofValue: address.sun_path) else { close(fd); failed("path", ENAMETOOLONG); return }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            path.withUnsafeBytes { raw.copyMemory(from: $0) }
        }
        let previous = umask(0o177)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        umask(previous)
        guard bound == 0 else { let code = errno; close(fd); failed("bind", code); return }
        guard chmod(url.path, 0o600) == 0, fcntl(fd, F_SETFD, FD_CLOEXEC) == 0,
              fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK) == 0, listen(fd, 8) == 0 else {
            let code = errno
            close(fd)
            _ = Self.removeSocket(at: url.path)
            failed("listen", code)
            return
        }
        startFailure = nil
        let session = generation
        let budget = connectionBudget
        listenFD = fd
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in
            let client = accept(fd, nil, nil)
            guard client >= 0 else { return }
            _ = fcntl(client, F_SETFD, FD_CLOEXEC)
            // Same-user peers only.
            var uid: uid_t = 0, gid: gid_t = 0
            guard getpeereid(client, &uid, &gid) == 0, uid == getuid(), Self.keepsQuiet(client) else { close(client); return }
            // Pending accepts count against the same limit as active
            // connections. Keep the existing listener generation fence.
            guard let permit = budget.reserve(bytes: 0) else { Darwin.close(client); return }
            Task { @MainActor [weak self] in
                guard let self, self.generation == session else { Darwin.close(client); return }
                self.adopt(client, permit: permit)
            }
        }
        // 7.27: the listener closes in the cancel handler, after the queue
        // can no longer run `accept(fd)`; closing it right after cancel()
        // raced a pending accept against a reused descriptor number.
        source.setCancelHandler { Darwin.close(fd) }
        source.resume()
        acceptSource = source
    }

    /// 7.27: a cap on open connections, and how long one may stay
    /// unauthenticated, so slow or hostile local peers cannot use up AOM's
    /// descriptors.
    static let maximumConnections = 16
    static let authenticationTimeout: TimeInterval = 5

    private func stop() {
        acceptSource?.cancel()
        acceptSource = nil
        startFailure = nil
        generation = UUID()
        if listenFD >= 0 { listenFD = -1; _ = Self.removeSocket(at: ClipboardMCPSettings.socketURL.path) }
        for connection in Array(connections.values) { connection.close() }
        connections.removeAll()
    }

    func dropConnections(of toolID: UUID) {
        for (key, connection) in Array(connections) where connection.toolID == toolID {
            connection.close(); connections[key] = nil
        }
        refresh()
    }

    private func adopt(_ fd: Int32, permit: MCPIngressBudget.Lease) {
        guard listenFD >= 0, connections.count < Self.maximumConnections else {
            let openCount = connections.count
            mcpLog.notice("Refusing a connection (\(openCount) open)")
            Darwin.close(fd); return
        }
        let connection = Connection(fd: fd, queue: queue, permit: permit, globalRequests: requestBudget)
        let key = ObjectIdentifier(connection)
        connections[key] = connection
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.authenticationTimeout) { [weak connection] in
            MainActor.assumeIsolated {
                guard let connection, connection.toolID == nil else { return }
                connection.close()
            }
        }
        connection.onLine = { [weak self, weak connection] line in
            guard let self, let connection else { return }
            await self.handle(line, on: connection)
        }
        connection.onClose = { [weak self] in self?.connections[key] = nil }
        connection.start()
    }

    private func handle(_ line: String, on connection: Connection) async {
        guard !Task.isCancelled, connection.isOpen, ClipboardMCPSettings.shared.enabled else { return }
        guard let data = line.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            // JSON-RPC 2.0: an unparseable request still gets an answer (with a
            // null id), so the client is never left waiting for a reply.
            if connection.toolID == nil {
                connection.send(["aom_mcp_auth": "denied"]); connection.closeAfterFlush()
            } else {
                connection.send(ClipboardMCPHandler.parseError)
            }
            return
        }
        if connection.toolID == nil {
            // First line authenticates the bridge.
            guard let token = object["aom_mcp_auth"] as? String,
                  let tool = ClipboardMCPSettings.shared.tool(forToken: token), ClipboardMCPSettings.shared.enabled else {
                connection.send(["aom_mcp_auth": "denied"]); connection.closeAfterFlush(); return
            }
            connection.toolID = tool.id
            connection.send(["aom_mcp_auth": "ok"])
            return
        }
        guard let toolID = connection.toolID,
              let tool = ClipboardMCPSettings.shared.tools.first(where: { $0.id == toolID }) else {
            connection.close(); return
        }
        ClipboardMCPSettings.shared.markUsed(toolID)
        let authorized: @MainActor () -> Bool = {
            !Task.isCancelled && connection.isOpen && connection.toolID == toolID && ClipboardMCPSettings.shared.enabled &&
                ClipboardMCPSettings.shared.tools.contains { $0.id == toolID && $0.automationAccess == tool.automationAccess }
        }
        if let response = await ClipboardMCPHandler.respond(to: object, store: .shared, automationAccess: tool.allowsAutomation,
                                                          shouldCommit: { authorized() && connection.peerIsPresent() }),
           authorized() {
            connection.send(response)
        }
    }

    /// 9.4: whether a write to the other side of `fd` fails once that side is
    /// gone, instead of ending AOM with SIGPIPE. macOS refuses to set it on a
    /// connection that was closed before it was taken; such a one gets no answer.
    nonisolated static func keepsQuiet(_ fd: Int32) -> Bool {
        var on: Int32 = 1
        return setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size)) == 0
    }

    /// One bridge connection. Reading, writing and teardown run on the
    /// server's private queue; `send` and `close` are called on the main actor.
    ///
    /// Every reply is delivered whole or the connection is closed — never a
    /// truncated line:
    /// - Darwin's `accept()` hands back a socket that inherits the listener's
    ///   O_NONBLOCK. The old `send` wrote in a loop and gave up on the first
    ///   short write, so once a large reply filled the socket buffer `write`
    ///   returned EAGAIN and the rest of the line, newline included, was
    ///   dropped (audit F03: 4,096 of 1,000,015 bytes arrived). Unsent bytes
    ///   now stay in an outbox that a write source drains as the peer reads,
    ///   without ever blocking the main thread.
    /// - A bridge that has exited (its AI tool closed it) turned the next
    ///   `write` into SIGPIPE, whose default action terminated all of AOM
    ///   (audit F02). The socket carries SO_NOSIGPIPE, as Apple recommends for
    ///   BSD sockets, so EPIPE just closes this one connection.
    ///
    /// Unchecked: each property belongs to `queue` or to the main actor, as
    /// marked below, and is touched only there.
    final class Connection: @unchecked Sendable {
        let fd: Int32
        private let queue: DispatchQueue
        private let readSource: DispatchSourceRead
        private let writeSource: DispatchSourceWrite
        private let permit: MCPIngressBudget.Lease?
        private let globalRequests: MCPIngressBudget
        private let unsentReplies = MCPIngressBudget(count: 1_024, bytes: 64 * 1_024 * 1_024)
        private let lifetime = MCPConnectionLifetime()
        // Queue-confined state.
        private var input = ClipboardMCPLines(limit: Connection.maximumLineBytes)
        private var readSuspended = false
        private var outbox = Data()
        private var outboxOffset = 0
        /// A fresh dispatch source is inactive; it is resumed only while
        /// output waits for the socket to become writable.
        private var writeSuspended = true
        private var shutDown = false
        // Main-actor state.
        private var started = false
        private var closed = false
        var isOpen: Bool { !closed && lifetime.isActive }
        // Reading is suspended while a batch runs, so EOF need not have
        // reached the read source yet. Never consume the next queued request.
        func peerIsPresent() -> Bool {
            guard isOpen else { return false }
            var event = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            if poll(&event, 1, 0) > 0 {
                if event.revents & Int16(POLLHUP | POLLERR | POLLNVAL) != 0 { return false }
                var byte: UInt8 = 0
                if recv(fd, &byte, 1, MSG_PEEK | MSG_DONTWAIT) == 0 { return false }
            }
            return isOpen
        }

        private var batch: Task<Void, Never>?
        var toolID: UUID?
        var onLine: (@MainActor (String) async -> Void)?
        var onClose: (@MainActor () -> Void)?

        /// Output a peer has not read beyond this means it stopped reading;
        /// the connection is closed instead of buffering without bound.
        static let maximumPendingBytes = 64 * 1_024 * 1_024
        static let maximumLineBytes = 4 * 1_024 * 1_024
        /// A client that sends many calls at once is served; the connection closes over a flood only.
        static let maximumBatchLines = 512
        /// A peer that takes no bytes at all for this long while a reply
        /// waits has stopped reading (its AI tool hung): only this connection
        /// is closed. Any progress, however slow, restarts the clock.
        static let defaultStallTimeout: TimeInterval = 30
        private let stallTimeout: TimeInterval
        // Queue-confined.
        private var lastProgress = DispatchTime.now()
        private var stallCheckPending = false

        init(fd: Int32, queue: DispatchQueue, permit: MCPIngressBudget.Lease? = nil,
             globalRequests: MCPIngressBudget = MCPIngressBudget(count: 4_096, bytes: 16 * 1_024 * 1_024),
             stallTimeout: TimeInterval = Connection.defaultStallTimeout) {
            self.fd = fd
            self.queue = queue
            self.permit = permit
            self.globalRequests = globalRequests
            self.stallTimeout = stallTimeout
            _ = ClipboardMCPServer.keepsQuiet(fd)
            // Non-blocking by design rather than by inheritance from the listener.
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
            readSource = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            writeSource = DispatchSource.makeWriteSource(fileDescriptor: fd, queue: queue)
        }

        func start() {
            guard !started else { return }
            started = true
            // The descriptor is closed once, after both sources are cancelled.
            let fd = fd, permit = permit
            let remaining = CancelCountdown(2) {
                _ = withExtendedLifetime(permit) { Darwin.close(fd) }
            }
            readSource.setEventHandler { [weak self] in self?.readAvailable() }
            readSource.setCancelHandler { remaining.tick() }
            writeSource.setEventHandler { [weak self] in self?.flush() }
            writeSource.setCancelHandler { remaining.tick() }
            readSource.resume()
        }

        deinit {
            // `close()` normally tore the sources down already. One that was
            // never started or closed must still not release an inactive or
            // suspended dispatch source, which libdispatch traps on.
            guard !shutDown else { return }
            readSource.cancel(); writeSource.cancel()
            if !started { readSource.resume(); Darwin.close(fd) }
            else if readSuspended { readSource.resume() }
            if writeSuspended { writeSource.resume() }
        }

        private func readAvailable() {
            guard !shutDown, !readSuspended, lifetime.isActive else { return }
            var chunk = [UInt8](repeating: 0, count: 65_536)
            let count = read(fd, &chunk, chunk.count)
            if count < 0 {
                // A spurious wake-up or a signal is not the end of the stream.
                if errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR { return }
                fail(); return
            }
            // EOF, an error or an oversized line: stop the (level-triggered)
            // sources now rather than once main has run close().
            guard count > 0 else { fail(); return }
            guard let lines = input.append(chunk[..<count], maximumLines: Self.maximumBatchLines) else { fail(); return }
            guard !lines.isEmpty else { return }
            let bytes = lines.reduce(0) { $0 + $1.utf8.count }
            guard let reservation = globalRequests.reserve(count: lines.count, bytes: bytes) else { fail(); return }
            // Preserve main's socket backpressure: at most one batch per
            // connection, no new Task chain per line. Reserve globally until
            // the actual batch exits, even on cancellation/disconnection.
            readSuspended = true
            readSource.suspend()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isOpen else { return }
                self.batch = Task { @MainActor [weak self] in
                    defer { withExtendedLifetime(reservation) {} }
                    for line in lines {
                        guard !Task.isCancelled, let self, self.isOpen, let handle = self.onLine else { break }
                        await handle(line)
                    }
                    self?.resumeReading()
                }
            }
        }

        private func resumeReading() {
            queue.async { [self] in
                guard readSuspended, !shutDown, !closeWhenDrained, lifetime.isActive else { return }
                readSuspended = false
                readSource.resume()
            }
        }

        /// Serialises on the caller's thread and queues the whole line.
        func send(_ object: [String: Any]) {
            guard !closed, lifetime.maySend, var data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) else { return }
            data.append(0x0A)
            guard let pending = unsentReplies.reserve(bytes: data.count) else { close(); return }
            queue.async { [self] in withExtendedLifetime(pending) { enqueue(data) } }
        }

        private func enqueue(_ data: Data) {
            guard !shutDown, lifetime.maySend else { return }
            // An idle connection's stall clock starts with its next reply.
            if outboxOffset >= outbox.count { lastProgress = .now() }
            if outboxOffset > 0, outboxOffset >= outbox.count / 2 {
                outbox.removeSubrange(0..<outboxOffset)
                outboxOffset = 0
            }
            outbox.append(data)
            guard outbox.count - outboxOffset <= Self.maximumPendingBytes else {
                let pendingBytes = outbox.count - outboxOffset
                mcpLog.notice("Closing a connection whose client stopped reading (\(pendingBytes) bytes pending)")
                fail(); return
            }
            flush()
        }

        /// Writes as much of the outbox as the socket takes, then waits for
        /// writability if anything is left.
        private func flush() {
            guard !shutDown else { return }
            while outboxOffset < outbox.count {
                guard lifetime.maySend else { fail(); return }
                let written = outbox.withUnsafeBytes { raw -> Int in
                    write(fd, raw.baseAddress! + outboxOffset, raw.count - outboxOffset)
                }
                if written > 0 { outboxOffset += written; lastProgress = .now(); continue }
                if written < 0, errno == EINTR { continue }
                if written < 0, errno == EAGAIN || errno == EWOULDBLOCK {
                    if writeSuspended { writeSuspended = false; writeSource.resume() }
                    armStallCheck()
                    return
                }
                // EPIPE, ECONNRESET or a zero-length write: the peer is gone.
                fail(); return
            }
            outbox.removeAll(keepingCapacity: outbox.count <= 1_024 * 1_024)
            outboxOffset = 0
            if !writeSuspended { writeSuspended = true; writeSource.suspend() }
            if closeWhenDrained { fail() }
        }

        /// The output deadline (audit 2026-10-28 F03: "출력 큐 상한과 기한").
        private func armStallCheck() {
            guard !stallCheckPending else { return }
            stallCheckPending = true
            queue.asyncAfter(deadline: lastProgress + stallTimeout) { [weak self] in self?.checkStall() }
        }

        private func checkStall() {
            stallCheckPending = false
            guard !shutDown, outboxOffset < outbox.count else { return }
            let idle = Double(DispatchTime.now().uptimeNanoseconds &- lastProgress.uptimeNanoseconds) / 1e9
            guard idle >= stallTimeout else { armStallCheck(); return }
            let pendingBytes = outbox.count - outboxOffset
            mcpLog.notice("Closing a connection whose client read nothing for \(idle, format: .fixed(precision: 1)) s (\(pendingBytes) bytes pending)")
            fail()
        }

        /// Queue side: stop all I/O now and report the close on main.
        private func fail() {
            shutDownSources()
            finish()
        }

        private func shutDownSources() {
            lifetime.retire()
            guard !shutDown else { return }
            shutDown = true
            input = ClipboardMCPLines(limit: Self.maximumLineBytes)
            outbox = Data(); outboxOffset = 0
            readSource.cancel()
            writeSource.cancel()
            // A cancelled source runs its cancel handler only once resumed.
            if readSuspended { readSuspended = false; readSource.resume() }
            if writeSuspended { writeSuspended = false; writeSource.resume() }
        }

        // Queue-confined: set by `closeAfterFlush`.
        private var closeWhenDrained = false

        /// 7.27: closes once everything queued so far reached the socket (a
        /// denial used to be discarded by an immediate close). The stall
        /// deadline still applies, so a peer that never reads is dropped.
        func closeAfterFlush() {
            guard !closed else { return }
            lifetime.drainFinalDenial()
            onLine = nil
            queue.async { [self] in
                guard !shutDown else { return }
                if outboxOffset >= outbox.count { fail() } else { closeWhenDrained = true; armStallCheck() }
            }
        }

        private func finish() {
            DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.close() } }
        }

        func close() {
            guard !closed else { return }
            closed = true
            lifetime.retire()
            onLine = nil
            batch?.cancel()
            batch = nil
            // A never-started connection still needs its sources activated
            // (and cancel handlers installed) before they can be released.
            start()
            queue.async { [self] in shutDownSources() }
            let callback = onClose
            onClose = nil
            MainActor.assumeIsolated { callback?() }
        }
    }

    /// Runs `action` when `tick()` has been called `count` times. Used by the
    /// two cancel handlers of one connection, both on its serial queue.
    private final class CancelCountdown {
        private var count: Int
        private let action: () -> Void
        init(_ count: Int, action: @escaping () -> Void) { self.count = count; self.action = action }
        func tick() {
            count -= 1
            if count == 0 { action() }
        }
    }
}
