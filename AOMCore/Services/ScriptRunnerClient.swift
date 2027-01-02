import Foundation

@objc(AOMScriptRunnerProtocol)
public protocol ScriptRunnerProtocol {
    func run(_ kind: String, source: String, timeout: Double,
             reply: @escaping (Int32, String, Bool) -> Void)
}

/// Script kinds the helper accepts. Shared by the client and the helper (both
/// compile this file) so the two lists cannot drift apart.
public enum ScriptRunnerKinds {
    /// "javascript" is JavaScript for Automation, run by `osascript -l JavaScript`.
    public static let allowed: Set<String> = ["shell", "applescript", "javascript", "swift"]
    /// Interpreter and leading arguments; the script file path is appended.
    /// Only the XPC helper calls it (XPC/ScriptRunnerMain.swift, built by
    /// XPC/build-runner.sh), so a dead-code scan of the app reports it unused.
    public static func command(for kind: String) -> (executable: String, arguments: [String])? {
        switch kind {
        case "swift": return ("/usr/bin/xcrun", ["swift"])
        case "shell": return ("/bin/zsh", [])
        case "applescript": return ("/usr/bin/osascript", [])
        case "javascript": return ("/usr/bin/osascript", ["-l", "JavaScript"])
        default: return nil
        }
    }
}

/// Process-wide helper admission. A disconnected client may stop waiting long
/// before its process was reaped. Only the actual worker owns/releases a permit.
final class ScriptRunnerCapacity: @unchecked Sendable {
    private let lock = NSLock()
    private let limit: Int
    private var active = Set<UUID>()

    static let maximum = 32
    init(limit: Int = ScriptRunnerCapacity.maximum) { self.limit = max(1, limit) }

    func admit() -> UUID? {
        lock.lock(); defer { lock.unlock() }
        guard active.count < limit else { return nil }
        let id = UUID(); active.insert(id); return id
    }

    func finished(_ id: UUID) {
        lock.lock(); defer { lock.unlock() }
        active.remove(id)
    }
}

/// One connection per invocation. A helper crash never retries a script that
/// may already have performed side effects. Callbacks always resume on main.
public final class ScriptRunnerClient {
    public static let shared = ScriptRunnerClient()
    private var calls: [UUID: (connection: NSXPCConnection, owner: UUID?)] = [:]

    /// The helper watches invalidation and stops the script's process group.
    /// Its permit stays with the worker until it actually exits.
    public func cancel(owner: UUID) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.cancel(owner: owner) }
            return
        }
        for call in calls.values where call.owner == owner { call.connection.invalidate() }
    }

    public func run(kind: String, source: String, timeout: Double = 30, owner: UUID? = nil,
             completion: @escaping (Int32, String, Bool) -> Void) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.run(kind: kind, source: source, timeout: timeout, owner: owner, completion: completion) }
            return
        }
        guard calls.count < ScriptRunnerCapacity.maximum else {
            completion(-1, "Script runner is busy", false); return
        }
        guard source.utf8.count <= 1_048_576, ScriptRunnerKinds.allowed.contains(kind), timeout.isFinite else {
            completion(-1, "Invalid script request", false); return
        }
        let deadline = min(120, max(0.1, timeout))
        let id = UUID()
        let connection = NSXPCConnection(serviceName: "com.kyw.allofmacos.ScriptRunner")
        calls[id] = (connection, owner)
        connection.remoteObjectInterface = NSXPCInterface(with: ScriptRunnerProtocol.self)
        var finished = false
        var watchdog: DispatchWorkItem?
        func finish(_ code: Int32, _ output: String, _ timedOut: Bool) {
            DispatchQueue.main.async {
                guard !finished else { return }; finished = true
                watchdog?.cancel()
                self.calls.removeValue(forKey: id)
                connection.invalidationHandler = nil; connection.interruptionHandler = nil
                connection.invalidate()
                completion(code, output, timedOut)
            }
        }
        connection.interruptionHandler = { finish(-1, "Script helper interrupted", false) }
        connection.invalidationHandler = { finish(-1, "Script helper unavailable", false) }
        connection.resume()
        let item = DispatchWorkItem { finish(-1, "Script helper response timed out", true) }
        watchdog = item; DispatchQueue.main.asyncAfter(deadline: .now() + deadline + 12, execute: item)
        guard let proxy = connection.remoteObjectProxyWithErrorHandler({ _ in finish(-1, "Script helper connection failed", false) }) as? ScriptRunnerProtocol else {
            finish(-1, "Script helper interface missing", false); return
        }
        proxy.run(kind, source: source, timeout: deadline, reply: finish)
    }
}
