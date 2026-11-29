import AppKit
import CryptoKit
import Darwin
import Foundation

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

struct ClipboardMCPTool: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var client: String
    var tokenHash: String
    var createdAt = Date()
    var lastUsed: Date?
    /// Absent in older registrations: existing clipboard clients retain their
    /// original access until the user explicitly enables automation for them.
    var automationAccess: Bool?
}

@MainActor
final class ClipboardMCPSettings: ObservableObject {
    static let shared = ClipboardMCPSettings(defaults: PresetManager.isUIPreview || PresetManager.isRunningTests
        ? UserDefaults(suiteName: "AOMMCP.\(UUID().uuidString)")! : .standard)
    static let enabledKey = "AOMMCPEnabled"
    static let toolsKey = "AOMMCPTools"

    private let defaults: UserDefaults
    @Published var enabled: Bool { didSet { defaults.set(enabled, forKey: Self.enabledKey); ClipboardMCPServer.shared.refresh() } }
    @Published private(set) var tools: [ClipboardMCPTool] { didSet { save(); ClipboardMCPServer.shared.refresh() } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = defaults.bool(forKey: Self.enabledKey)
        tools = (defaults.data(forKey: Self.toolsKey)).flatMap { try? JSONDecoder().decode([ClipboardMCPTool].self, from: $0) } ?? []
    }

    private func save() {
        if let data = try? JSONEncoder().encode(tools) { defaults.set(data, forKey: Self.toolsKey) }
    }

    static func hash(_ token: String) -> String {
        SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    enum TokenError: LocalizedError, Equatable {
        case randomnessUnavailable
        var errorDescription: String? {
            switch self {
            case .randomnessUnavailable:
                return "A secure token could not be generated because the system random number generator failed. No AI tool was connected."
            }
        }
    }

    /// The only source of token entropy. Injectable so a test can prove the
    /// fail-closed path; production always reads `SecRandomCopyBytes`.
    static func secureRandomBytes(_ count: Int) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: count)
        guard SecRandomCopyBytes(kSecRandomDefault, count, &bytes) == errSecSuccess else { return nil }
        return bytes
    }

    /// Creates a tool and returns its token. The token is shown once.
    /// Throws — and connects nothing — if the CSPRNG fails, so a degenerate
    /// all-zero token can never be minted.
    @discardableResult
    func connect(name: String, client: String,
                 randomBytes: (Int) -> [UInt8]? = ClipboardMCPSettings.secureRandomBytes) throws -> String {
        guard let bytes = randomBytes(32), bytes.count == 32 else { throw TokenError.randomnessUnavailable }
        let token = "aom_" + Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        tools.append(.init(name: trimmed.isEmpty ? client : String(trimmed.prefix(60)), client: client, tokenHash: Self.hash(token)))
        if !enabled { enabled = true }
        return token
    }

    func disconnect(_ id: UUID) {
        tools.removeAll { $0.id == id }
        ClipboardMCPServer.shared.dropConnections(of: id)
    }

    func setAutomationAccess(_ enabled: Bool, for id: UUID) {
        guard let index = tools.firstIndex(where: { $0.id == id }) else { return }
        tools[index].automationAccess = enabled
        ClipboardMCPServer.shared.dropConnections(of: id)
    }

    func tool(forToken token: String) -> ClipboardMCPTool? {
        let hash = Self.hash(token)
        return tools.first { $0.tokenHash == hash }
    }

    func markUsed(_ id: UUID) {
        guard let index = tools.firstIndex(where: { $0.id == id }) else { return }
        if let last = tools[index].lastUsed, Date().timeIntervalSince(last) < 60 { return }
        tools[index].lastUsed = Date()
    }

    nonisolated static var socketURL: URL {
        let base = PresetManager.previewDirectory ?? (PresetManager.isRunningTests
            ? FileManager.default.temporaryDirectory
            : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("AllOfMacOS", isDirectory: true))
        return base.appendingPathComponent("mcp.sock")
    }

    static var executablePath: String { Bundle.main.executablePath ?? "/Applications/All of MacOS.app/Contents/MacOS/AllOfMacOS" }

    enum Client: String, CaseIterable, Identifiable {
        case claudeCode = "Claude Code", codex = "Codex", cursor = "Cursor", claudeDesktop = "Claude Desktop", custom = "Custom Tool"
        var id: String { rawValue }
    }

    /// What the on-screen snippet shows in place of the token.
    static let hiddenToken = "‹token: use Copy with Token›"

    /// 7.6 (Codex SEC01): the setup text with its token goes on the clipboard
    /// marked concealed and transient (nspasteboard.org), so clipboard
    /// histories that honour the markers — AOM's own included — skip it, and
    /// it is cleared after `seconds` only if nothing else was copied since.
    @MainActor
    static func copyPrivately(_ text: String, seconds: Double = 90, pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        pasteboard.writeObjects([item])
        let written = pasteboard.changeCount
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            if pasteboard.changeCount == written { pasteboard.clearContents() }
        }
    }

    /// Setup instructions for `client` with a freshly created `token`.
    static func instructions(for client: Client, token: String) -> (summary: String, snippet: String) {
        let exe = executablePath
        let json = """
        {
          "mcpServers": {
            "all-of-macos": {
              "command": "\(exe)",
              "args": ["--mcp"],
              "env": { "AOM_MCP_TOKEN": "\(token)" }
            }
          }
        }
        """
        switch client {
        case .claudeCode:
            return ("Run this command in Terminal, then start Claude Code and check /mcp.",
                    "claude mcp add --scope user all-of-macos --env AOM_MCP_TOKEN=\(token) -- \"\(exe)\" --mcp")
        case .codex:
            return ("Run this command in Terminal. Codex starts the server when it needs it.",
                    "codex mcp add all-of-macos --env AOM_MCP_TOKEN=\(token) -- \"\(exe)\" --mcp")
        case .cursor:
            return ("Add this to ~/.cursor/mcp.json (merge with existing servers).", json)
        case .claudeDesktop:
            return ("Add this to ~/Library/Application Support/Claude/claude_desktop_config.json, then restart Claude Desktop.", json)
        case .custom:
            return ("Add this stdio server to your AI tool's MCP configuration.", json)
        }
    }
}

// MARK: - In-app socket server

@MainActor
final class ClipboardMCPServer {
    static let shared = ClipboardMCPServer()
    private var listenFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var connections: [ObjectIdentifier: Connection] = [:]
    private let queue = DispatchQueue(label: "com.kyw.allofmacos.mcp")

    /// Starts or stops listening to match the setting.
    func refresh() {
        let settings = ClipboardMCPSettings.shared
        if settings.enabled && !settings.tools.isEmpty && !PresetManager.isRunningTests { start() } else { stop() }
    }

    func stopForTermination() { stop() }
    private func start() {
        guard listenFD < 0 else { return }
        let url = ClipboardMCPSettings.socketURL
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        unlink(url.path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = Array(url.path.utf8CString)
        guard path.count <= MemoryLayout.size(ofValue: address.sun_path) else { close(fd); return }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            path.withUnsafeBytes { raw.copyMemory(from: $0) }
        }
        let previous = umask(0o177)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        umask(previous)
        guard bound == 0, listen(fd, 8) == 0 else { close(fd); return }
        chmod(url.path, 0o600)
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        listenFD = fd
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in
            let client = accept(fd, nil, nil)
            guard client >= 0 else { return }
            _ = fcntl(client, F_SETFD, FD_CLOEXEC)
            // Same-user peers only.
            var uid: uid_t = 0, gid: gid_t = 0
            guard getpeereid(client, &uid, &gid) == 0, uid == getuid() else { close(client); return }
            Task { @MainActor in self?.adopt(client) }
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
        if listenFD >= 0 { listenFD = -1; unlink(ClipboardMCPSettings.socketURL.path) }
        for connection in connections.values { connection.close() }
        connections.removeAll()
    }

    func dropConnections(of toolID: UUID) {
        for (key, connection) in connections where connection.toolID == toolID {
            connection.close(); connections[key] = nil
        }
        refresh()
    }

    private func adopt(_ fd: Int32) {
        guard listenFD >= 0, connections.count < Self.maximumConnections else {
            NSLog("[AOM MCP] Refusing a connection (%d open)", connections.count)
            Darwin.close(fd); return
        }
        let connection = Connection(fd: fd, queue: queue)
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
            self.handle(line, on: connection)
        }
        connection.onClose = { [weak self] in self?.connections[key] = nil }
        connection.start()
    }

    private func handle(_ line: String, on connection: Connection) {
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
        if let toolID = connection.toolID { ClipboardMCPSettings.shared.markUsed(toolID) }
        let automation = ClipboardMCPSettings.shared.tools.first { $0.id == connection.toolID }?.automationAccess == true
        if let response = ClipboardMCPHandler.handle(object, store: .shared, automationAccess: automation) { connection.send(response) }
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
    final class Connection {
        let fd: Int32
        private let queue: DispatchQueue
        private let readSource: DispatchSourceRead
        private let writeSource: DispatchSourceWrite
        // Queue-confined state.
        private var buffer = Data()
        private var outbox = Data()
        private var outboxOffset = 0
        /// A fresh dispatch source is inactive; it is resumed only while
        /// output waits for the socket to become writable.
        private var writeSuspended = true
        private var shutDown = false
        private var started = false
        // Main-actor state.
        private var closed = false
        var toolID: UUID?
        var onLine: (@MainActor (String) -> Void)?
        var onClose: (@MainActor () -> Void)?

        /// Output a peer has not read beyond this means it stopped reading;
        /// the connection is closed instead of buffering without bound.
        static let maximumPendingBytes = 64 * 1_024 * 1_024
        static let maximumLineBytes = 4 * 1_024 * 1_024
        /// A peer that takes no bytes at all for this long while a reply
        /// waits has stopped reading (its AI tool hung): only this connection
        /// is closed. Any progress, however slow, restarts the clock.
        static let defaultStallTimeout: TimeInterval = 30
        private let stallTimeout: TimeInterval
        // Queue-confined.
        private var lastProgress = DispatchTime.now()
        private var stallCheckPending = false

        init(fd: Int32, queue: DispatchQueue, stallTimeout: TimeInterval = Connection.defaultStallTimeout) {
            self.fd = fd
            self.queue = queue
            self.stallTimeout = stallTimeout
            var on: Int32 = 1
            _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            // Non-blocking by design rather than by inheritance from the listener.
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
            readSource = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            writeSource = DispatchSource.makeWriteSource(fileDescriptor: fd, queue: queue)
        }

        func start() {
            guard !started else { return }
            started = true
            // The descriptor is closed once, after both sources are cancelled.
            let fd = fd
            let remaining = CancelCountdown(2) { Darwin.close(fd) }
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
            if writeSuspended { writeSource.resume() }
        }

        private func readAvailable() {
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
            buffer.append(contentsOf: chunk[0..<count])
            guard buffer.count < Self.maximumLineBytes else { fail(); return }
            while let newline = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer[buffer.startIndex..<newline]
                buffer.removeSubrange(buffer.startIndex...newline)
                // Invalid UTF-8 is decoded lossily so the request is still
                // answered (normally with a JSON-RPC parse error) instead of
                // being dropped while the client waits for a reply forever.
                let line = String(decoding: lineData, as: UTF8.self)
                guard !line.isEmpty else { continue }
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated { self?.onLine?(line) }
                }
            }
        }

        /// Serialises on the caller's thread and queues the whole line.
        func send(_ object: [String: Any]) {
            guard !closed, var data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) else { return }
            data.append(0x0A)
            queue.async { [self] in enqueue(data) }
        }

        private func enqueue(_ data: Data) {
            guard !shutDown else { return }
            // An idle connection's stall clock starts with its next reply.
            if outboxOffset >= outbox.count { lastProgress = .now() }
            if outboxOffset > 0, outboxOffset >= outbox.count / 2 {
                outbox.removeSubrange(0..<outboxOffset)
                outboxOffset = 0
            }
            outbox.append(data)
            guard outbox.count - outboxOffset <= Self.maximumPendingBytes else {
                NSLog("[AOM MCP] Closing a connection whose client stopped reading (%d bytes pending)", outbox.count - outboxOffset)
                fail(); return
            }
            flush()
        }

        /// Writes as much of the outbox as the socket takes, then waits for
        /// writability if anything is left.
        private func flush() {
            guard !shutDown else { return }
            while outboxOffset < outbox.count {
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
            NSLog("[AOM MCP] Closing a connection whose client read nothing for %.1f s (%d bytes pending)",
                  idle, outbox.count - outboxOffset)
            fail()
        }

        /// Queue side: stop all I/O now and report the close on main.
        private func fail() {
            shutDownSources()
            finish()
        }

        private func shutDownSources() {
            guard !shutDown else { return }
            shutDown = true
            outbox = Data(); outboxOffset = 0
            readSource.cancel()
            writeSource.cancel()
            // A cancelled source runs its cancel handler only once resumed.
            if writeSuspended { writeSuspended = false; writeSource.resume() }
        }

        // Queue-confined: set by `closeAfterFlush`.
        private var closeWhenDrained = false

        /// 7.27: closes once everything queued so far reached the socket (a
        /// denial used to be discarded by an immediate close). The stall
        /// deadline still applies, so a peer that never reads is dropped.
        func closeAfterFlush() {
            guard !closed else { return }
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

// MARK: - JSON-RPC / MCP tools

@MainActor
enum ClipboardMCPHandler {
    static let protocolVersion = "2025-06-18"

    /// JSON-RPC 2.0 parse error; the id is null because none could be read.
    static let parseError: [String: Any] = ["jsonrpc": "2.0", "id": NSNull(),
                                            "error": ["code": -32700, "message": "Parse error: the request is not a JSON object."]]

    static func handle(_ message: [String: Any], store: ClipboardStore, automationAccess: Bool = false) -> [String: Any]? {
        let id = message["id"]
        guard let method = message["method"] as? String else {
            // Responses (result/error) and id-less notifications get no reply;
            // a request with an id but no method is an Invalid Request.
            guard let id, message["result"] == nil, message["error"] == nil else { return nil }
            return ["jsonrpc": "2.0", "id": id, "error": ["code": -32600, "message": "Invalid Request: method is missing."]]
        }
        func result(_ value: Any) -> [String: Any]? {
            guard let id else { return nil }
            return ["jsonrpc": "2.0", "id": id, "result": value]
        }
        switch method {
        case "initialize":
            let requested = (message["params"] as? [String: Any])?["protocolVersion"] as? String
            return result([
                "protocolVersion": requested ?? protocolVersion,
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "all-of-macos", "title": "All of MacOS Clipboard",
                               "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1"],
                "instructions": "Search and manage the user's local All of MacOS clipboard history and pinboards. Items that look like secrets are never returned.",
            ])
        case "ping": return result([String: Any]())
        case "tools/list": return result(["tools": tools + (automationAccess ? AutomationMCP.tools : [])])
        case "tools/call":
            let params = message["params"] as? [String: Any] ?? [:]
            let name = params["name"] as? String ?? ""
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            do {
                let value: [String: Any]
                if name.hasPrefix("automation_") {
                    guard automationAccess else { throw ToolError("Automation access is disabled for this client. Enable it in Clipboard > Intelligence > MCP & AI Tools.") }
                    value = try AutomationMCP.call(name, arguments)
                } else { value = try call(name, arguments, store: store) }
                let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
                return result(["content": [["type": "text", "text": String(decoding: data, as: UTF8.self)]],
                               "structuredContent": value, "isError": false])
            } catch {
                return result(["content": [["type": "text", "text": error.localizedDescription]], "isError": true])
            }
        default:
            if method.hasPrefix("notifications/") { return nil }
            guard let id else { return nil }
            return ["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found: \(method)"]]
        }
    }

    struct ToolError: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    private static func schema(_ properties: [String: [String: Any]], required: [String] = []) -> [String: Any] {
        ["type": "object", "properties": properties, "required": required, "additionalProperties": false]
    }
    private static let idProp: [String: Any] = ["type": "string", "description": "Identifier of the clipboard item (from search results)."]
    private static let boardProp: [String: Any] = ["type": "string", "description": "A pinboard id from list_pinboards."]
    private static let confirmProp: [String: Any] = ["type": "boolean", "description": "Call without it to preview; true to really delete."]

    static let tools: [[String: Any]] = [
        ["name": "search", "description": "Search clipboard history and pinboards (newest first). Free text matches titles, text, image text, apps and file paths; supports quotes, -exclude, from:App, type:link|text|image|file|color, board:Name (or pinboard:Name), is:pinned|unpinned, before:/after:/on: with yyyy-MM-dd, today, yesterday or 7d/2w/3m/1y. Items that look like secrets never match free text. Returns summaries; call read_item for full content.",
         "inputSchema": schema(["query": ["type": "string"], "type": ["type": "string", "enum": ["text", "link", "image", "file", "color"]],
                                "app": ["type": "string", "description": "Source app name or bundle id."], "pinboard_id": boardProp,
                                "after": ["type": "string", "description": "ISO-8601 lower bound."], "before": ["type": "string", "description": "ISO-8601 upper bound."],
                                "limit": ["type": "integer", "minimum": 1, "maximum": 100]]),
         "annotations": ["readOnlyHint": true]],
        ["name": "read_item", "description": "Full content of one clipboard item: text, link, color, file paths, or image size and recognized text.",
         "inputSchema": schema(["id": idProp], required: ["id"]), "annotations": ["readOnlyHint": true]],
        ["name": "create_item", "description": "Create a text item in clipboard history (optionally pinned to a pinboard). Does not change the system clipboard.",
         "inputSchema": schema(["content": ["type": "string"], "pinboard_id": boardProp, "title": ["type": "string"]], required: ["content"])],
        ["name": "update_item", "description": "Change the text content and/or title of a text, link or color item.",
         "inputSchema": schema(["id": idProp, "content": ["type": "string"], "title": ["type": "string"]], required: ["id"])],
        ["name": "delete_item", "description": "Delete an item from history and every pinboard, for good. Two-step: call without confirm to preview, then with confirm: true.",
         "inputSchema": schema(["id": idProp, "confirm": confirmProp], required: ["id"]), "annotations": ["destructiveHint": true]],
        ["name": "copy_to_clipboard", "description": "Put an item on the system clipboard so the user can paste it.",
         "inputSchema": schema(["id": idProp, "plain_text": ["type": "boolean"]], required: ["id"])],
        ["name": "list_pinboards", "description": "List pinboards (id, name, color, itemCount).",
         "inputSchema": schema([:]), "annotations": ["readOnlyHint": true]],
        ["name": "create_pinboard", "description": "Create a pinboard.",
         "inputSchema": schema(["name": ["type": "string"], "color": ["type": "string", "enum": ClipboardStore.boardColors]], required: ["name"])],
        ["name": "rename_pinboard", "description": "Rename a pinboard.",
         "inputSchema": schema(["pinboard_id": boardProp, "name": ["type": "string"]], required: ["pinboard_id", "name"])],
        ["name": "delete_pinboard", "description": "Delete a pinboard. Its items stay in history unless delete_items is true, which also deletes the items that are on no other pinboard (as Paste does). Two-step with confirm; the user can undo it in AOM.",
         "inputSchema": schema(["pinboard_id": boardProp, "confirm": confirmProp,
                                "delete_items": ["type": "boolean", "description": "Also delete the items that are only on this pinboard."]],
                               required: ["pinboard_id"]), "annotations": ["destructiveHint": true]],
        ["name": "add_item_to_pinboard", "description": "Pin an item to a pinboard; pinning twice keeps it pinned once. When the user keeps each item on one pinboard, this moves the item from its current pinboard.",
         "inputSchema": schema(["id": idProp, "pinboard_id": boardProp], required: ["id", "pinboard_id"])],
        ["name": "remove_item_from_pinboard", "description": "Unpin an item from a pinboard, keeping it in history.",
         "inputSchema": schema(["id": idProp, "pinboard_id": boardProp], required: ["id", "pinboard_id"])],
        ["name": "get_suggestions", "description": "Intelligent Clipboard: the items the user most likely wants to paste into the frontmost app right now.",
         "inputSchema": schema([:]), "annotations": ["readOnlyHint": true]],
    ]

    private static let iso = ISO8601DateFormatter()

    /// Every representation, at any length, in every kind (audit PA-03):
    /// `itemClass` runs the outbound scanner, and its cache is keyed by the
    /// whole content (PA-04).
    static func isSecret(_ entry: ClipboardEntry) -> Bool {
        ClipboardIntelligence.shared.itemClass(entry) == .secret
    }

    static func summary(_ entry: ClipboardEntry, store: ClipboardStore) -> [String: Any] {
        let preview = String(entry.previewText.prefix(240))
        // The strings about to leave are checked once more, uncached.
        let secret = isSecret(entry) || ClipboardSecretScanner.containsSecret(inText: entry.title)
            || ClipboardSecretScanner.containsSecret(inText: preview)
        var item: [String: Any] = [
            "id": entry.id.uuidString, "type": entry.kind.rawValue,
            "title": secret ? "Hidden secret" : entry.title,
            "preview": secret ? ClipboardSecretScanner.placeholder : preview,
            "timestamp": iso.string(from: entry.lastCopiedAt),
            "pinboards": store.boards.filter { entry.pinboardIDs.contains($0.id) }.map(\.name),
        ]
        if let app = entry.sourceName ?? entry.sourceBundleID { item["app"] = app }
        return item
    }

    /// The final check of a `read_item` reply: every string in it, whole.
    static func replyContainsSecret(_ value: [String: Any]) -> Bool {
        for key in ["title", "preview", "content", "recognized_text"] {
            if let text = value[key] as? String, ClipboardSecretScanner.containsSecret(inText: text) { return true }
        }
        return (value["files"] as? [String])?.contains(where: ClipboardSecretScanner.containsSecret(inText:)) == true
    }

    private static func entry(_ arguments: [String: Any], store: ClipboardStore, key: String = "id") throws -> ClipboardEntry {
        guard let raw = arguments[key] as? String, let id = UUID(uuidString: raw),
              let entry = store.entries.first(where: { $0.id == id }) else {
            throw ToolError("No clipboard item found with id \(arguments[key] as? String ?? "(missing)"). Use search to find ids.")
        }
        return entry
    }

    private static func board(_ arguments: [String: Any], store: ClipboardStore) throws -> ClipboardPinboard {
        guard let raw = arguments["pinboard_id"] as? String, let id = UUID(uuidString: raw),
              let board = store.boards.first(where: { $0.id == id }) else {
            throw ToolError("Unknown pinboard. Use list_pinboards to see valid ids.")
        }
        return board
    }

    static func call(_ name: String, _ arguments: [String: Any], store: ClipboardStore) throws -> [String: Any] {
        switch name {
        case "search":
            var query = (arguments["query"] as? String) ?? ""
            if let app = arguments["app"] as? String, !app.isEmpty { query += " from:\"\(app)\"" }
            let kind = (arguments["type"] as? String).flatMap(ClipboardEntry.Kind.init(rawValue:))
            let boardID = (arguments["pinboard_id"] as? String).flatMap(UUID.init(uuidString:))
            let after = (arguments["after"] as? String).flatMap(iso.date(from:))
            let before = (arguments["before"] as? String).flatMap(iso.date(from:))
            let limit = min(100, max(1, arguments["limit"] as? Int ?? 20))
            var matches = store.filtered(query: query, kind: kind, source: nil, board: boardID, since: after)
                .filter { before == nil || $0.lastCopiedAt < before! }
            // A match on a hidden item's content would tell the client what it
            // holds, one guess at a time; such items answer metadata only.
            if ClipboardSearchQuery(query, boards: store.boards).hasContentTerms {
                matches.removeAll(where: isSecret)
            }
            return ["items": matches.prefix(limit).map { summary($0, store: store) }, "total": matches.count]
        case "read_item":
            let item = try entry(arguments, store: store)
            let refusal = "This item looks like a password, token or key and is not shared with AI tools."
            guard !isSecret(item) else { throw ToolError(refusal) }
            var value = summary(item, store: store)
            if let text = item.text { value["content"] = String(text.prefix(100_000)) }
            if !item.fileURLs.isEmpty { value["files"] = item.fileURLs.map(\.path) }
            if item.kind == .image {
                if let data = item.imageData, let rep = NSBitmapImageRep(data: data) {
                    value["image"] = ["width": rep.pixelsWide, "height": rep.pixelsHigh]
                }
                if let ocr = item.recognizedText { value["recognized_text"] = String(ocr.prefix(50_000)) }
            }
            guard !replyContainsSecret(value) else { throw ToolError(refusal) }
            return value
        case "create_item":
            guard let content = arguments["content"] as? String, !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ToolError("content must be non-empty text.")
            }
            let target = arguments["pinboard_id"] == nil ? nil : try board(arguments, store: store)
            guard let created = store.createTextItem(content) else { throw ToolError(store.lastError ?? "Could not create the item.") }
            if let title = arguments["title"] as? String, !title.isEmpty { store.rename(entryID: created.id, title: title) }
            if let target { store.pin(entryID: created.id, boardID: target.id) }
            return summary(store.entries.first { $0.id == created.id } ?? created, store: store)
        case "update_item":
            let item = try entry(arguments, store: store)
            if let content = arguments["content"] as? String {
                guard [.text, .link, .color].contains(item.kind) else { throw ToolError("Only text, link and color items can be edited.") }
                store.editText(entryID: item.id, text: content)
            }
            if let title = arguments["title"] as? String { store.rename(entryID: item.id, title: title) }
            return summary(store.entries.first { $0.id == item.id } ?? item, store: store)
        case "delete_item":
            let item = try entry(arguments, store: store)
            guard arguments["confirm"] as? Bool == true else {
                return ["preview": summary(item, store: store),
                        "message": "This would delete this item from history and its pinboards, for good. Call again with confirm: true to delete."]
            }
            store.delete(entryIDs: [item.id])
            return ["deleted": item.id.uuidString]
        case "copy_to_clipboard":
            let item = try entry(arguments, store: store)
            guard !isSecret(item) else { throw ToolError("Secrets are not copied on behalf of AI tools. Paste it yourself from the clipboard panel.") }
            guard try store.write(entryIDs: [item.id], plainText: arguments["plain_text"] as? Bool ?? false) else {
                throw ToolError("Could not write to the clipboard.")
            }
            return ["copied": item.id.uuidString]
        case "list_pinboards":
            return ["pinboards": store.boards.map { board in
                ["id": board.id.uuidString, "name": board.name, "color": board.color,
                 "itemCount": store.entries.filter { $0.pinboardIDs.contains(board.id) }.count] as [String: Any]
            }]
        case "create_pinboard":
            guard let name = arguments["name"] as? String, !name.trimmingCharacters(in: .whitespaces).isEmpty else { throw ToolError("name is required.") }
            let color = (arguments["color"] as? String).flatMap { ClipboardStore.boardColors.contains($0) ? $0 : nil } ?? "blue"
            let board = store.createBoard(name: name, color: color)
            guard store.boards.contains(where: { $0.id == board.id }) else { throw ToolError("Could not create the pinboard.") }
            return ["id": board.id.uuidString, "name": board.name, "color": board.color, "itemCount": 0]
        case "rename_pinboard":
            let target = try board(arguments, store: store)
            store.renameBoard(id: target.id, name: arguments["name"] as? String ?? "")
            return ["id": target.id.uuidString, "name": store.boards.first { $0.id == target.id }?.name ?? target.name]
        case "delete_pinboard":
            let target = try board(arguments, store: store)
            let deletingItems = arguments["delete_items"] as? Bool == true
            guard arguments["confirm"] as? Bool == true else {
                let items = store.itemsOnlyOnBoard(target.id)
                return ["message": deletingItems
                    ? "This would delete pinboard \"\(target.name)\" and the \(items) item(s) that are on no other pinboard. Call again with confirm: true."
                    : "This would delete pinboard \"\(target.name)\". Its items stay in history. Call again with confirm: true."]
            }
            let deleted = store.deleteBoard(id: target.id, deletingItems: deletingItems)
            return ["deleted": target.id.uuidString, "deletedItems": deleted]
        case "add_item_to_pinboard", "remove_item_from_pinboard":
            let item = try entry(arguments, store: store)
            let target = try board(arguments, store: store)
            if name == "add_item_to_pinboard" { store.pin(entryID: item.id, boardID: target.id) }
            else { store.unpin(entryID: item.id, boardID: target.id) }
            return ["id": target.id.uuidString, "name": target.name,
                    "itemCount": store.entries.filter { $0.pinboardIDs.contains(target.id) }.count]
        case "get_suggestions":
            let front = NSWorkspace.shared.frontmostApplication
            let ids = ClipboardIntelligence.shared.suggestions(for: front, store: store) { _ in }
            // An excluded app or a password field is not named to the client.
            let context = ClipboardIntelligence.shared.lastContext
            guard !context.blocksSuggestions else { return ["app": "", "kind": ClipboardDestinationKind.unknown.rawValue, "items": [Any]()] }
            return ["app": front?.localizedName ?? "", "kind": context.kind.rawValue,
                    "items": ids.compactMap { id in store.entries.first { $0.id == id } }.map { summary($0, store: store) }]
        default:
            throw ToolError("Unknown tool \(name).")
        }
    }
}

// MARK: - stdio bridge (`AllOfMacOS --mcp`)

enum ClipboardMCPBridge {
    /// Runs before NSApplication starts; never returns.
    static func run(arguments: [String]) -> Never {
        setvbuf(stdout, nil, _IOLBF, 0)
        var token = ProcessInfo.processInfo.environment["AOM_MCP_TOKEN"] ?? ""
        if let i = arguments.firstIndex(of: "--token"), arguments.indices.contains(i + 1) {
            // 7.27: still accepted for old configurations, but a command-line
            // token is visible to every process through `ps`.
            token = arguments[i + 1]
            FileHandle.standardError.write(Data("AOM MCP: --token is visible in the process list; set AOM_MCP_TOKEN instead.\n".utf8))
        }
        let fd = connect(path: ClipboardMCPSettings.socketURL.path)
        var authed = false
        if fd >= 0, !token.isEmpty {
            writeLine(fd, "{\"aom_mcp_auth\":\(jsonString(token))}")
            if let reply = readLine(fd), reply.contains("\"ok\"") { authed = true }
        }
        guard authed else {
            let reason = fd < 0 ? "All of MacOS is not running, or MCP is turned off (Settings ▸ Clipboard ▸ MCP & AI Tools)."
                : token.isEmpty ? "AOM_MCP_TOKEN is missing. Connect this tool in All of MacOS Settings ▸ Clipboard ▸ MCP & AI Tools."
                : "The token was rejected. Reconnect this tool in All of MacOS settings."
            failAll(reason)
        }
        let closed = "All of MacOS closed the connection. Reopen it, then restart this MCP server."
        // socket → stdout
        let reader = Thread {
            while let line = readLine(fd) {
                unanswered.resolve(reply: line)
                writeOutput(line)
            }
            // The app closed the connection: answer every request it left
            // unanswered, then end as before. Until the review of 3.3.1 the
            // bridge exited here at once and requests in flight got no reply.
            for request in unanswered.drain() { answer(request, closed) }
            exit(0)
        }
        reader.start()
        // stdin → socket
        while let line = Swift.readLine(strippingNewline: true) {
            guard !line.isEmpty else { continue }
            unanswered.add(line)
            // All of MacOS quit or dropped the connection: answer this and
            // every later request with an error instead of dying on SIGPIPE.
            if !writeLine(fd, line) { failAll(closed, pending: unanswered.drain()) }
        }
        exit(0)
    }

    /// Requests forwarded to All of MacOS and not answered yet, keyed by
    /// their JSON-RPC id (in JSON form, so 1 and "1" stay apart).
    final class Unanswered: @unchecked Sendable {
        private let lock = NSLock()
        private var requests: [String: String] = [:]
        private static func message(_ line: String) -> [String: Any]? {
            guard let data = line.data(using: .utf8) else { return nil }
            return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        }
        private static func key(_ object: [String: Any]) -> String? {
            guard let id = object["id"], !(id is NSNull), let data = try? JSONSerialization.data(withJSONObject: [id]) else { return nil }
            return String(decoding: data, as: UTF8.self)
        }
        func add(_ line: String) {
            guard let object = Self.message(line), object["method"] != nil, let key = Self.key(object) else { return }
            lock.lock(); requests[key] = line; lock.unlock()
        }
        func resolve(reply line: String) {
            guard let object = Self.message(line), object["method"] == nil, let key = Self.key(object) else { return }
            lock.lock(); requests[key] = nil; lock.unlock()
        }
        /// Takes every unanswered request, so only one thread answers each.
        func drain() -> [String] {
            lock.lock(); defer { lock.unlock() }
            let all = Array(requests.values)
            requests.removeAll()
            return all
        }
    }
    private static let unanswered = Unanswered()
    private static let outputLock = NSLock()

    /// One whole line to stdout; the reader thread and the main thread both write.
    private static func writeOutput(_ line: String) {
        outputLock.lock(); defer { outputLock.unlock() }
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
    }

    /// A JSON-RPC error reply to `line`, if it is a request with an id.
    private static func answer(_ line: String, _ reason: String) {
        guard let data = line.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let id = object["id"], !(id is NSNull) else { return }
        let response: [String: Any] = ["jsonrpc": "2.0", "id": id, "error": ["code": -32000, "message": reason]]
        if let out = try? JSONSerialization.data(withJSONObject: response) {
            writeOutput(String(decoding: out, as: UTF8.self))
        }
    }

    private static func failAll(_ reason: String, pending: [String] = []) -> Never {
        for line in pending { answer(line, reason) }
        while let line = Swift.readLine(strippingNewline: true) { answer(line, reason) }
        exit(1)
    }

    private static func jsonString(_ value: String) -> String {
        (try? String(decoding: JSONSerialization.data(withJSONObject: [value]), as: UTF8.self)).map { String($0.dropFirst().dropLast()) } ?? "\"\""
    }

    static func connect(path: String) -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return -1 }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8CString)
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { close(fd); return -1 }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in bytes.withUnsafeBytes { raw.copyMemory(from: $0) } }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        if result != 0 { close(fd); return -1 }
        // A write after All of MacOS quits must fail with EPIPE, not kill
        // the bridge (and with it the AI tool's request) through SIGPIPE.
        var on: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        return fd
    }

    /// Blocking socket: loops until the whole line is written. Returns false
    /// when the app side is gone.
    @discardableResult
    private static func writeLine(_ fd: Int32, _ line: String) -> Bool {
        let data = Array((line + "\n").utf8)
        var offset = 0
        while offset < data.count {
            let written = data[offset...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            if written < 0, errno == EINTR { continue }
            if written <= 0 { return false }
            offset += written
        }
        return true
    }

    private static var pending = [UInt8]()
    private static func readLine(_ fd: Int32) -> String? {
        while true {
            if let newline = pending.firstIndex(of: 0x0A) {
                let line = String(decoding: pending[..<newline], as: UTF8.self)
                pending.removeSubrange(...newline)
                return line
            }
            var chunk = [UInt8](repeating: 0, count: 65_536)
            let count = read(fd, &chunk, chunk.count)
            if count < 0, errno == EINTR { continue }
            if count <= 0 { return nil }
            pending.append(contentsOf: chunk[0..<count])
            // 7.27: bounded like the app's side (whose outbox stops at 64 MB),
            // so a broken peer cannot grow the bridge without limit.
            if pending.count > maximumLineBytes, !pending.contains(0x0A) { pending.removeAll(); return nil }
        }
    }
    static let maximumLineBytes = 64 * 1_024 * 1_024
}
