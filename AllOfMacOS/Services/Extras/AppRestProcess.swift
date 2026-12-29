import Darwin
import Foundation

/// The same PID after its process exits is not the same application. Hold
/// the original process birth time (microseconds) and only ever affect a
/// current-user, non-zombie process. The kernel still accepts a numeric PID
/// for kill/setpriority; this is a check immediately before the syscall, not
/// an atomic check-and-signal interface.
struct AppRestProcess: Equatable, Codable, Sendable {
    let pid: pid_t
    let started: UInt64

    static func sample(_ pid: pid_t, from info: PaletteProcesses.BSD?) -> Self? {
        guard pid > 1, pid != getpid(), let info, info.uid == geteuid(), !info.zombie, info.started != 0 else { return nil }
        return .init(pid: pid, started: info.started)
    }

    static func current(_ pid: pid_t) -> Self? { sample(pid, from: PaletteProcesses.bsd(pid)) }

    enum Change: Equatable {
        case stop, slow, resume, restorePriority
        func apply(_ pid: pid_t) {
            switch self {
            case .stop: _ = kill(pid, SIGSTOP)
            case .slow: _ = setpriority(PRIO_DARWIN_PROCESS, id_t(pid), PRIO_DARWIN_BG)
            case .resume: _ = kill(pid, SIGCONT)
            case .restorePriority: _ = setpriority(PRIO_DARWIN_PROCESS, id_t(pid), 0)
            }
        }
    }

    func perform(_ change: Change, read: (pid_t) -> Self? = AppRestProcess.current,
                 issue: (Change, pid_t) -> Void = { $0.apply($1) }) {
        guard pid > 1, pid != getpid(), started != 0, read(pid) == self else { return }
        issue(change, pid)
    }
}

/// Pin the executable too when putting an app to rest. When giving its
/// original scheduling state back, match the birth (not a pathname which
/// can change during an app update while the process is suspended).
struct AppRestMember: Equatable, Sendable {
    let process: AppRestProcess
    let executable: String

    static func current(_ pid: pid_t) -> Self? {
        guard let process = AppRestProcess.current(pid), let path = PaletteProcesses.path(pid) else { return nil }
        return .init(process: process, executable: path)
    }
}

/// Pure data, never shell code. The guard runs the installed executable in
/// this recovery-only mode if the app dies. It cannot request STOP/slow.
enum AppRestRecovery {
    static let flag = "--aom-restore-app-rest"

    struct Entry: Equatable, Codable {
        let process: AppRestProcess
        let resume: Bool
    }

    static func encode(_ entries: [Entry]) -> String? {
        guard !entries.isEmpty else { return nil }
        // Repeated calls with unchanged state must not replace the guard.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let bytes = try? encoder.encode(entries) else { return nil }
        return String(decoding: bytes, as: UTF8.self)
    }

    static func valid(_ entries: [Entry]) -> Bool {
        !entries.isEmpty && entries.allSatisfy { $0.process.pid > 1 && $0.process.started != 0 }
    }

    static func entries(in payload: String) -> [Entry]? {
        guard let entries = try? JSONDecoder().decode([Entry].self, from: Data(payload.utf8)), valid(entries) else { return nil }
        return entries
    }

    static func restore(_ entries: [Entry], read: (pid_t) -> AppRestProcess? = AppRestProcess.current,
                        issue: (AppRestProcess.Change, pid_t) -> Void = { $0.apply($1) }) {
        for entry in entries {
            entry.process.perform(entry.resume ? .resume : .restorePriority, read: read, issue: issue)
        }
    }
}
