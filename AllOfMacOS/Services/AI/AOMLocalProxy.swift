import AOMCore
import AppKit
import Foundation

/// 7.2.1: the local Claude Code router (claude-code-proxy on 127.0.0.1:8082,
/// whose "haiku" route goes to DeepSeek) is started only by the user's
/// `~/.local/bin/claude` wrapper, and nothing brings it back. On 2026-11-21 it
/// had stopped at 10:12 and Ask AI's "Haiku → DeepSeek" answered "Couldn't
/// reach 127.0.0.1. Is Ollama running?". AOM now starts it the way the wrapper
/// does (its own venv, proxy variables removed, output to proxy.log) whenever
/// it doesn't answer, and waits for its health check before asking.
enum AOMLocalProxy {
    static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share/claude-code-proxy", isDirectory: true)
    }

    static let script = "start_proxy.py"

    /// The router can be started from this Mac.
    static func canStart(folder: URL = folder) -> Bool {
        let path = folder.appendingPathComponent(script).path
        return FileManager.default.fileExists(atPath: path) && isPrivate(path) && isPrivate(folder.path)
    }

    /// 7.27: a child process inherits AOM's privacy permissions
    /// (Accessibility, Screen Recording, Full Disk Access…), so the script is
    /// run only when it is the user's own, not writable by anyone else, and
    /// unchanged since the user allowed it (or allowed now).
    static func isPrivate(_ path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) != S_IFLNK else { return false }
        return info.st_uid == getuid() && info.st_mode & (S_IWGRP | S_IWOTH) == 0
    }

    static let trustedHashKey = "AOMLocalProxyTrustedSHA256"

    /// The exact bytes the user authorizes, not a pathname to reopen in Python.
    /// The enclosing folder, owner, type, and bounded length are checked on the
    /// descriptors actually opened. Never hash a prefix of a larger script.
    struct ScriptSnapshot {
        let data: Data
        var hash: String { data.sha256Hex }

        func standardInput() throws -> FileHandle {
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let fd = open(temporary.path, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            guard unlink(temporary.path) == 0 else { try? handle.close(); throw CocoaError(.fileWriteUnknown) }
            try handle.write(contentsOf: data)
            try handle.seek(toOffset: 0)
            return handle
        }
    }

    static func scriptSnapshot(folder: URL) -> ScriptSnapshot? {
        let directory = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directory >= 0 else { return nil }
        defer { close(directory) }
        var parent = stat(), info = stat()
        guard fstat(directory, &parent) == 0, parent.st_uid == getuid(),
              parent.st_mode & (S_IWGRP | S_IWOTH) == 0 else { return nil }
        let fd = openat(directory, script, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        let limit = 4 << 20
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_uid == getuid(), info.st_mode & (S_IWGRP | S_IWOTH) == 0,
              info.st_size > 0, info.st_size <= limit,
              let data = try? handle.read(upToCount: limit + 1), data.count == info.st_size else { return nil }
        return ScriptSnapshot(data: data)
    }

    @MainActor private static var isAsking = false

    /// Asks once per version of the script (main thread).
    @MainActor
    static func userTrustsScript(folder: URL, hash: String) -> Bool {
        if UserDefaults.standard.string(forKey: trustedHashKey) == hash { return true }
        // Tests run a router script they wrote themselves in a temporary folder.
        if PresetManager.isRunningTests { return true }
        // 9.3.1: a second question that waits for the router had its own window over the first.
        guard !PresetManager.isUIPreview, !isAsking else { return false }
        isAsking = true
        defer { isAsking = false }
        let alert = NSAlert()
        alert.messageText = "Start the local AI router?"
        alert.informativeText = "All of MacOS would run \(folder.appendingPathComponent(script).path) with Python. "
            + "A program AOM starts gets AOM's privacy permissions, so run it only if you installed it.\n\nSHA-256 \(hash.prefix(16))…"
        alert.addButton(withTitle: "Start")
        alert.addButton(withTitle: "Don't Start")
        guard AOMOverlayActivation.runModal(alert) == .alertFirstButtonReturn else { return false }
        UserDefaults.standard.set(hash, forKey: trustedHashKey)
        return true
    }

    /// Pure: its own venv's Python, else the system's.
    static func launch(folder: URL, isExecutable: (String) -> Bool = FileManager.default.isExecutableFile(atPath:),
                       isTrusted: (String, URL) -> Bool = isTrustedInterpreter) -> (executable: URL, arguments: [String]) {
        let venv = folder.appendingPathComponent(".venv/bin/python")
        let usesVenv = isExecutable(venv.path) && isTrusted(venv.path, folder)
        // Python must not reopen start_proxy.py after its bytes were approved.
        // Preserve __file__, sys.argv and sibling imports as for the original
        // entry point; the selected Python environment remains trusted software.
        let bootstrap = """
        import os, sys
        __file__ = sys.argv.pop(1)
        sys.argv[0] = __file__
        sys.path[0] = os.path.dirname(__file__)
        exec(compile(sys.stdin.buffer.read(), __file__, "exec", dont_inherit=True), globals())
        """
        return (usesVenv ? venv : URL(fileURLWithPath: "/usr/bin/python3"),
                ["-c", bootstrap, folder.appendingPathComponent(script).path])
    }

    /// 7.27.1: the virtual environment's interpreter runs with AOM's
    /// permissions too. Its folders must be the user's and writable only by
    /// them, and what `python` resolves to (a venv links it to a system or
    /// Homebrew interpreter) owned by the user or root and writable by no one
    /// else. Otherwise the system interpreter runs the script.
    static func isTrustedInterpreter(_ path: String, folder: URL) -> Bool {
        let venv = folder.appendingPathComponent(".venv").path
        guard isPrivate(venv), isPrivate(venv + "/bin") else { return false }
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        let fd = open(resolved, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return false }
        return (info.st_uid == getuid() || info.st_uid == 0) && info.st_mode & (S_IWGRP | S_IWOTH) == 0
    }

    /// Pure: the environment without the proxy variables that break its httpx client
    /// (the wrapper unsets the same ones).
    static func environment(_ base: [String: String]) -> [String: String] {
        let dropped: Set<String> = ["HTTPS_PROXY", "HTTP_PROXY", "ALL_PROXY", "SOCKS_PROXY", "https_proxy", "http_proxy", "all_proxy", "socks_proxy"]
        return base.filter { !dropped.contains($0.key) }
    }

    /// Pure: whether a base URL is on this Mac (only then may AOM start something for it).
    static func isLocal(_ base: String) -> Bool {
        guard let host = URL(string: base)?.host?.lowercased() else { return false }
        return host == "127.0.0.1" || host == "localhost" || host == "::1"
    }

    /// Pure: what a refused connection to a local address means.
    static func unreachableHint(host: String?, port: Int?) -> String {
        guard let host, ["127.0.0.1", "localhost", "::1"].contains(host.lowercased()) else { return "" }
        switch port {
        case 8082: return " The local Claude Code proxy isn't running and couldn't be started from ~/.local/share/claude-code-proxy — run `claude` in Terminal once, or pick another model with ⌘P."
        case 11434: return " Is Ollama running?"
        default: return " Is the local server on port \(port.map(String.init) ?? "?") running?"
        }
    }

    /// Keeps nothing, and is made once.
    private static let session = URLSession(configuration: .ephemeral)

    /// The router's health check: `/health` answering {"status":"healthy"},
    /// or its root naming its /v1/messages endpoint. 7.3 (Codex audit B23):
    /// any 200 counted, so another server on the port passed for the router.
    static func isHealthy(base: String) async -> Bool {
        for path in ["/health", "/"] {
            guard let url = AOMAIClient.endpoint(base, path) else { return false }
            var request = URLRequest(url: url)
            request.timeoutInterval = 1
            if let (data, response) = try? await session.data(for: request), let status = (response as? HTTPURLResponse)?.statusCode,
               status == 200, isRouterAnswer(path: path, data: data) {
                return true
            }
        }
        return false
    }

    /// Pure: the body is claude-code-proxy's own (checked on 2026-11-21:
    /// /health → {"status":"healthy",…}; / → {"message":"Claude-to-… Proxy …",
    /// "endpoints":{"messages":"/v1/messages",…}}).
    static func isRouterAnswer(path: String, data: Data) -> Bool {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
        if path == "/health" { return (object["status"] as? String)?.lowercased() == "healthy" }
        if let endpoints = object["endpoints"] as? [String: Any], (endpoints["messages"] as? String)?.hasSuffix("/v1/messages") == true { return true }
        return (object["message"] as? String)?.localizedCaseInsensitiveContains("proxy") == true && object["status"] as? String == "running"
    }

    /// The process AOM started last (kept so its exit is reaped).
    @MainActor private(set) static var started: Process?
    @MainActor private static var starting: Task<Bool, Never>?

    /// Answers at once when the router is up; otherwise starts it (once,
    /// however many questions wait) and polls its health for `wait` seconds.
    @MainActor
    static func ensureRunning(base: String = AOMAIConfig.baseURL(for: .localProxy), folder: URL = folder,
                              wait: TimeInterval = 8) async -> Bool {
        if await isHealthy(base: base) {
            AOMAIConfig.setLocalProxyReachable(true)
            return true
        }
        guard isLocal(base), !PresetManager.isUIPreview else { return false }
        if let starting { return await starting.value }
        guard let snapshot = scriptSnapshot(folder: folder),
              userTrustsScript(folder: folder, hash: snapshot.hash) else { return false }
        let task = Task { @MainActor () -> Bool in
            guard start(folder: folder, snapshot: snapshot) else { return false }
            let deadline = Date().addingTimeInterval(wait)
            while Date() < deadline {
                try? await Task.sleep(for: .milliseconds(250))
                if await isHealthy(base: base) { return true }
            }
            // 7.27: one that never answered is stopped, not left behind.
            if let process = started, process.isRunning { AOMProcessRunner.stop(process) }
            started = nil
            return false
        }
        starting = task
        let ok = await task.value
        starting = nil
        AOMAIConfig.setLocalProxyReachable(ok)
        return ok
    }

    // The proxy writes its own diagnostics. Keep both generations private,
    // and never recursively remove an unexpected directory named proxy.log.1.
    static func openLog(folder: URL) -> FileHandle? {
        let directory = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directory >= 0 else { return nil }
        defer { close(directory) }
        var parent = stat()
        guard fstat(directory, &parent) == 0, parent.st_uid == getuid(),
              parent.st_mode & (S_IWGRP | S_IWOTH) == 0 else { return nil }

        func append(_ name: String, create: Bool) -> (handle: FileHandle, size: off_t)? {
            let flags = O_WRONLY | O_APPEND | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC
            let fd = openat(directory, name, create ? flags | O_CREAT : flags, 0o600)
            guard fd >= 0 else { return nil }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                  info.st_uid == getuid(), info.st_nlink == 1, fchmod(fd, 0o600) == 0 else {
                close(fd)
                return nil
            }
            return (FileHandle(fileDescriptor: fd, closeOnDealloc: true), info.st_size)
        }

        guard let log = append("proxy.log", create: true) else { return nil }
        if log.size > 5_000_000, renameat(directory, "proxy.log", directory, "proxy.log.1") == 0 {
            return append("proxy.log", create: true)?.handle
        }
        // A previous release may have created this with the default umask.
        _ = append("proxy.log.1", create: false)
        return log.handle
    }

    @MainActor
    private static func start(folder: URL, snapshot: ScriptSnapshot) -> Bool {
        // 7.27.1: one AOM started before that stopped answering is stopped,
        // not orphaned when `started` is replaced.
        if let previous = started, previous.isRunning { AOMProcessRunner.stop(previous) }
        started = nil
        let (executable, arguments) = launch(folder: folder)
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = folder
        process.environment = environment(ProcessInfo.processInfo.environment)
        guard let input = try? snapshot.standardInput() else { return false }
        defer { try? input.close() }
        process.standardInput = input
        if let handle = openLog(folder: folder) {
            process.standardOutput = handle
            process.standardError = handle
        } else {
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
        }
        do {
            try process.run()
        } catch {
            GestureLog.shared.logFromAnyThread("Couldn't start the local AI proxy: \(error.localizedDescription)", level: .error)
            return false
        }
        started = process
        GestureLog.shared.logFromAnyThread("Started the local AI proxy (\(folder.path), pid \(process.processIdentifier))", level: .action)
        return true
    }
}
