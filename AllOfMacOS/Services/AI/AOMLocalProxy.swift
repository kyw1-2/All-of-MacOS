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

    /// The script's SHA-256, read through a descriptor that refuses a link.
    static func scriptHash(folder: URL) -> String? {
        let fd = open(folder.appendingPathComponent(script).path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        guard let data = try? handle.read(upToCount: 4 << 20), !data.isEmpty else { return nil }
        return data.sha256Hex
    }

    @MainActor private static var isAsking = false

    /// Asks once per version of the script (main thread).
    @MainActor
    static func userTrustsScript(folder: URL) -> Bool {
        guard let hash = scriptHash(folder: folder) else { return false }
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
        return (usesVenv ? venv : URL(fileURLWithPath: "/usr/bin/python3"), [script])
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
        var info = stat()
        guard stat(resolved, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return false }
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
        guard isLocal(base), canStart(folder: folder), !PresetManager.isUIPreview,
              userTrustsScript(folder: folder) else { return false }
        if let starting { return await starting.value }
        let task = Task { @MainActor () -> Bool in
            guard start(folder: folder) else { return false }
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

    @MainActor
    private static func start(folder: URL) -> Bool {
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
        process.standardInput = FileHandle.nullDevice
        let log = folder.appendingPathComponent("proxy.log")
        // 7.27: kept under 5 MB (the previous log moves to proxy.log.1).
        if let size = try? FileManager.default.attributesOfItem(atPath: log.path)[.size] as? Int, size > 5_000_000 {
            let old = folder.appendingPathComponent("proxy.log.1")
            try? FileManager.default.removeItem(at: old)
            try? FileManager.default.moveItem(at: log, to: old)
        }
        if !FileManager.default.fileExists(atPath: log.path) { FileManager.default.createFile(atPath: log.path, contents: nil) }
        if let handle = try? FileHandle(forWritingTo: log) {
            handle.seekToEndOfFile()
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
