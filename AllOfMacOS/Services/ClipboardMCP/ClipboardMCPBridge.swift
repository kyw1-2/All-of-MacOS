import AppKit
import CryptoKit
import Darwin
import Foundation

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
            if let reply = replies.next(fd) { authed = accepted(reply) }
        }
        guard authed else {
            if fd >= 0 { close(fd) }
            let reason = fd < 0 ? "All of MacOS is not running, or MCP is turned off (Settings ▸ Clipboard ▸ MCP & AI Tools)."
                : token.isEmpty ? "AOM_MCP_TOKEN is missing. Connect this tool in All of MacOS Settings ▸ Clipboard ▸ MCP & AI Tools."
                : "The token was rejected. Reconnect this tool in All of MacOS settings."
            failAll(reason)
        }
        let closed = "All of MacOS closed the connection. Reopen it, then restart this MCP server."
        // socket → stdout
        let reader = Thread {
            while let line = replies.next(fd) {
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
        while let line = input.next() {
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
            // An invalid envelope is rejected with a null ID, so it cannot
            // be matched to an outstanding request. Use the same pure
            // envelope policy rather than retaining malformed IDs forever.
            guard let object = Self.message(line), case .request = ClipboardMCPHandler.envelope(object),
                  let key = Self.key(object) else { return }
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
        while let line = input.next() { answer(line, reason) }
        exit(1)
    }

    private static func jsonString(_ value: String) -> String {
        (try? String(decoding: JSONSerialization.data(withJSONObject: [value]), as: UTF8.self)).map { String($0.dropFirst().dropLast()) } ?? "\"\""
    }

    static func accepted(_ line: String) -> Bool {
        guard let reply = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { return false }
        return reply["aom_mcp_auth"] as? String == "ok"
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
        var uid: uid_t = 0, gid: gid_t = 0
        guard result == 0, getpeereid(fd, &uid, &gid) == 0, uid == geteuid() else { close(fd); return -1 }
        // A write after All of MacOS quits must fail with EPIPE, not kill
        // the bridge (and with it the AI tool's request) through SIGPIPE.
        guard ClipboardMCPServer.keepsQuiet(fd) else { close(fd); return -1 }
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

    private static var input = Reader(lines: ClipboardMCPLines(limit: ClipboardMCPServer.Connection.maximumLineBytes))
    private static var replies = Reader(lines: ClipboardMCPLines(limit: maximumLineBytes))

    private struct Reader {
        var lines: ClipboardMCPLines
        var ready = ArraySlice<String>()
        var ended = false

        mutating func next(_ fd: Int32 = STDIN_FILENO) -> String? {
            while ready.isEmpty {
                guard !ended else { return nil }
                var chunk = [UInt8](repeating: 0, count: 65_536)
                let count = read(fd, &chunk, chunk.count)
                if count < 0, errno == EINTR { continue }
                if count <= 0 {
                    ended = true
                    // Preserve readLine's final unterminated stdin line only.
                    guard count == 0, fd == STDIN_FILENO, !lines.pending.isEmpty else { return nil }
                    return String(data: lines.pending, encoding: .utf8)
                }
                guard let batch = lines.append(chunk[..<count]) else { ended = true; return nil }
                ready = batch[...]
            }
            return ready.popFirst()
        }
    }

    static let maximumLineBytes = 64 * 1_024 * 1_024
}
