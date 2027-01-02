import Foundation
import Security
import CryptoKit
import Darwin

final class Runner: NSObject, ScriptRunnerProtocol {
    private let lock = NSLock()
    private var active = 0
    private var cancelled = false
    private let capacity: ScriptRunnerCapacity
    init(capacity: ScriptRunnerCapacity) { self.capacity = capacity; super.init() }
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    private func isCancelled() -> Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    func run(_ kind: String, source: String, timeout: Double, reply: @escaping (Int32, String, Bool) -> Void) {
        guard ScriptRunnerKinds.allowed.contains(kind), source.utf8.count <= 1_048_576, timeout.isFinite else { reply(-1, "Invalid request", false); return }
        lock.lock()
        guard active == 0, !cancelled, let permit = capacity.admit() else {
            lock.unlock(); reply(-1, "Script runner is busy or disconnected", false); return
        }
        active += 1; lock.unlock()
        DispatchQueue.global(qos: .utility).async {
            // A client watchdog/invalidation is not proof the process ended.
            // If waitpid has not returned, this helper still owns the permit.
            let result = self.execute(kind, source, min(120, max(0.1, timeout)))
            self.lock.lock(); self.active -= 1; self.lock.unlock()
            self.capacity.finished(permit)
            reply(result.0, result.1, result.2)
        }
    }
    private func execute(_ kind: String, _ source: String, _ timeout: Double) -> (Int32, String, Bool) {
        guard !isCancelled() else { return (-1, "Script request cancelled", false) }
        guard let command = ScriptRunnerKinds.command(for: kind) else { return (-1, "Invalid request", false) }
        let executable = command.executable
        // A private temp file avoids argv limits and keeps script contents out of ps.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let descriptor = open(file.path, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return (-1, "Cannot prepare script", false) }
        defer { try? FileManager.default.removeItem(at: file) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        do { try handle.write(contentsOf: Data(source.utf8)); try handle.close() }
        catch { try? handle.close(); return (-1, "Cannot prepare script", false) }
        var fds: [Int32] = [0, 0]
        guard pipe(&fds) == 0 else { return (-1, "Cannot create output pipe", false) }
        var writeFD = fds[1]
        defer { close(fds[0]); if writeFD >= 0 { close(writeFD) } }
        guard fcntl(fds[0], F_SETFD, FD_CLOEXEC) == 0,
              fcntl(fds[1], F_SETFD, FD_CLOEXEC) == 0,
              fcntl(fds[0], F_SETFL, O_NONBLOCK) == 0 else { return (-1, "Cannot configure output pipe", false) }
        var actions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { return (-1, "Cannot prepare script descriptors", false) }
        defer { posix_spawn_file_actions_destroy(&actions) }
        guard posix_spawn_file_actions_adddup2(&actions, fds[1], STDOUT_FILENO) == 0,
              posix_spawn_file_actions_adddup2(&actions, fds[1], STDERR_FILENO) == 0,
              posix_spawn_file_actions_addclose(&actions, fds[0]) == 0,
              posix_spawn_file_actions_addclose(&actions, fds[1]) == 0,
              posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0) == 0 else {
            return (-1, "Cannot prepare script descriptors", false)
        }
        var attr: posix_spawnattr_t?
        guard posix_spawnattr_init(&attr) == 0 else { return (-1, "Cannot prepare script process group", false) }
        defer { posix_spawnattr_destroy(&attr) }
        guard posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP)) == 0,
              posix_spawnattr_setpgroup(&attr, 0) == 0 else { return (-1, "Cannot prepare script process group", false) }
        // Keep the Swift String array distinct from the C argv pointers.
        // macOS 15 Xcode otherwise infers UnsafePointer<CChar> for the literal.
        let arguments: [String] = [executable] + command.arguments + [file.path]
        let strings: [UnsafeMutablePointer<CChar>?] =
            arguments.map { value in value.withCString { strdup($0) } }
        defer { strings.forEach { free($0) } }
        let environment = ProcessInfo.processInfo.environment.map { strdup("\($0.key)=\($0.value)") }
        defer { environment.forEach { free($0) } }
        var envp = environment + [nil]
        var argv = strings + [nil]; var pid: pid_t = 0
        // Serialize launch admission with cancellation. Cancellation after
        // posix_spawn returns is handled by the process-group wait below.
        lock.lock()
        guard !cancelled else { lock.unlock(); return (-1, "Script request cancelled", false) }
        let result = posix_spawn(&pid, executable, &actions, &attr, &argv, &envp)
        lock.unlock()
        close(writeFD); writeFD = -1
        guard result == 0, pid > 0 else { return (-1, "Cannot spawn script", false) }
        // 7.27: woken by the output and by the exit (dispatch sources), not a
        // 10 ms sleep loop (a hundred wake-ups a second for a long script).
        let io = DispatchQueue(label: "com.kyw.allofmacos.scriptrunner.io")
        // 7.27.1: the exit is watched on its own queue, so a script that
        // writes without pause can no longer starve it on the reader's queue.
        let exitQueue = DispatchQueue(label: "com.kyw.allofmacos.scriptrunner.exit")
        var output = Data(); var buffer = [UInt8](repeating: 0, count: 8192)
        var reachedEOF = false
        /// Reads at most `limit` chunks; true at end of file. Bounded so one
        /// event cannot run for ever against an endless writer (7.27.0 looped
        /// until the pipe was empty, and `io.sync` then never returned).
        func drain(limit: Int) -> Bool {
            var chunks = 0
            while chunks < limit {
                let count = read(fds[0], &buffer, buffer.count)
                if count == 0 { return true }
                if count < 0 { if errno == EINTR { continue }; return false }
                chunks += 1
                if output.count < 65536 { output.append(contentsOf: buffer.prefix(min(count, 65536 - output.count))) }
            }
            return false
        }
        let exited = DispatchSemaphore(value: 0)
        let reader = DispatchSource.makeReadSource(fileDescriptor: fds[0], queue: io)
        reader.setEventHandler {
            // A read source stays readable at end of file; 7.27.0 kept being
            // woken there (a busy loop while a script ran with stdout closed).
            if drain(limit: 32) { reachedEOF = true; reader.cancel() }
        }
        let watcher = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: exitQueue)
        watcher.setEventHandler { exited.signal() }
        reader.resume(); watcher.resume()
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var status: Int32 = 0; var timedOut = false; var reaped = false; var waitFailed = false
        while true {
            let left = deadline - ProcessInfo.processInfo.systemUptime
            // Woken at the exit, or every 250 ms to notice a cancel.
            if exited.wait(timeout: .now() + max(0, min(0.25, left))) == .success { break }
            let observed = waitpid(pid, &status, WNOHANG)
            if observed == pid { reaped = true; break } // an exit before the source armed
            if observed < 0, errno != EINTR { waitFailed = true; break }
            // Do not signal a numeric process group after losing the waitpid
            // evidence that it is still this runner's own child.
            if isCancelled() || ProcessInfo.processInfo.systemUptime >= deadline {
                timedOut = true; kill(-pid, SIGKILL)
                break
            }
        }
        if !reaped, !waitFailed {
            var waited: pid_t
            repeat { waited = waitpid(pid, &status, 0) } while waited < 0 && errno == EINTR
            reaped = waited == pid
        }
        reader.cancel(); watcher.cancel()
        io.sync {}
        // Whatever is still buffered, in a bounded pass; no wait for a
        // grandchild holding the pipe open.
        if !reachedEOF { _ = drain(limit: 64) }
        guard reaped else { return (-1, "Script exit could not be confirmed", timedOut) }
        let code: Int32 = (status & 0x7f) == 0 ? (status >> 8) & 0xff : 128 + (status & 0x7f)
        return (code, String(decoding: output, as: UTF8.self), timedOut)
    }
}

final class ListenerDelegate: NSObject, NSXPCListenerDelegate {
    private let capacity = ScriptRunnerCapacity()
    // XPC applies this requirement to the peer of the actual connection,
    // including subsequent messages. Never identify a caller by looking up
    // its numerical PID. Like the hardware helper, bind the identifier to our
    // own signing certificate (AOM Dev or Developer ID); ad-hoc fails closed.
    private let callerRequirement: String? = {
        var own: SecCode?, code: SecStaticCode?, raw: CFDictionary?
        guard SecCodeCopySelf([], &own) == errSecSuccess, let own,
              SecCodeCopyStaticCode(own, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &raw) == errSecSuccess,
              let certs = (raw as? [String: Any])?[kSecCodeInfoCertificates as String] as? [SecCertificate],
              let leaf = certs.first else { return nil }
        // H"…" in the platform's requirement language takes the SHA-1 certificate fingerprint.
        let fingerprint = Insecure.SHA1.hash(data: SecCertificateCopyData(leaf) as Data)
            .map { String(format: "%02x", $0) }.joined()
        return #"identifier "com.kyw.allofmacos" and certificate leaf = H"\#(fingerprint)""#
    }()

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard connection.effectiveUserIdentifier == getuid(), let callerRequirement else { return false }
        connection.setCodeSigningRequirement(callerRequirement)
        let runner = Runner(capacity: capacity)
        connection.exportedInterface = NSXPCInterface(with: ScriptRunnerProtocol.self)
        connection.exportedObject = runner
        connection.invalidationHandler = { runner.cancel() }
        connection.interruptionHandler = { runner.cancel() }
        connection.resume(); return true
    }
}
@main
enum ServiceMain {
    static func main() {
        let delegate = ListenerDelegate()
        let listener = NSXPCListener.service()
        listener.delegate = delegate
        listener.resume()
    }
}
