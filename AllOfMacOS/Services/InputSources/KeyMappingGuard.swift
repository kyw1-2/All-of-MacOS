import AOMCore
import Foundation

/// Gives the keys back if AOM is killed or crashes. hidutil's mapping outlives
/// the process, and a Caps Lock that switched input sources would be a dead
/// key until AOM is opened again. A shell waits on a pipe that only AOM holds:
/// the pipe closing without a word means AOM is gone. Runs only while the key
/// is AOM's. 9.5: apps that rest (`AppRest`) have one of their own, which wakes them.
final class KeyMappingGuard {
    static let shared = KeyMappingGuard()
    private let lock = NSLock()
    private var process: Process?
    private var pipe: Pipe?
    private var json: String?

    /// Waits for a line; end of file first, and it runs what follows the script.
    static let script = "trap '' TERM HUP INT; if read -r word; then exit 0; fi; exec \"$@\""

    /// `json` is the mapping without AOM's keys, as hidutil takes it; nil stands down.
    /// False when it couldn't be started.
    @discardableResult
    func protect(_ json: String?, command: [String] = ["/usr/bin/hidutil", "property", "--set"]) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard json != self.json || (json != nil && process?.isRunning != true) else { return true }
        // Do not release a working guard until its replacement is running.
        // A process-limit or launch error must not strand apps AOM stopped.
        let previousPipe = pipe
        func dismissPrevious() {
            guard let previousPipe else { return }
            try? previousPipe.fileHandleForWriting.write(contentsOf: Data("done\n".utf8))
            try? previousPipe.fileHandleForWriting.close()
        }
        guard let json else {
            dismissPrevious()
            self.json = nil; pipe = nil; process = nil
            return true
        }
        let task = Process(), input = Pipe()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", Self.script, "aom-key-guard"] + command + [json]
        task.standardInput = input
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        // No other program AOM starts may hold the pipe open.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETFD, FD_CLOEXEC)
        // Writing to a guard someone killed is no reason to end.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        do { try task.run() } catch {
            GestureLog.shared.logFromAnyThread("Key guard did not start: \(error.localizedDescription)", level: .error)
            return false
        }
        process = task
        pipe = input
        self.json = json
        dismissPrevious()
        return true
    }
}
