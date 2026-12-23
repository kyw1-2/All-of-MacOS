import AppKit
import CoreAudio
import Combine
import Darwin

/// The running apps Kill Apps lists: regular (Dock) apps, the ones that can
/// be quit first by memory footprint (Activity Monitor's order, so the
/// heavy app is on top), then the ones AOM never quits from here.
enum PaletteKillApps {
    struct Entry: Equatable, Identifiable {
        let pid: pid_t
        let name: String
        let bundleID: String?
        /// The running copy's path; an action quits this copy only.
        let path: String?
        let memory: UInt64?
        let isHidden: Bool
        let isProtected: Bool

        var id: String { "kill.\(pid)" }
    }

    static func entries(from running: [NSRunningApplication] = NSWorkspace.shared.runningApplications,
                        footprint: (pid_t) -> UInt64? = memoryFootprint) -> [Entry] {
        let own = ProcessInfo.processInfo.processIdentifier
        let apps = running.filter { !$0.isTerminated && $0.activationPolicy == .regular && $0.processIdentifier != own }
        return ordered(apps.map { app in
            Entry(pid: app.processIdentifier,
                  name: app.localizedName ?? app.bundleURL?.deletingPathExtension().lastPathComponent ?? "PID \(app.processIdentifier)",
                  bundleID: app.bundleIdentifier, path: app.bundleURL?.standardizedFileURL.path,
                  memory: footprint(app.processIdentifier), isHidden: app.isHidden,
                  isProtected: PaletteAppControl.isProtected(app.bundleIdentifier))
        })
    }

    /// Pure: quittable apps by memory (largest first, then by name), then
    /// the protected ones by name.
    static func ordered(_ entries: [Entry]) -> [Entry] {
        let byName: (Entry, Entry) -> Bool = { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let quittable = entries.filter { !$0.isProtected }.sorted { lhs, rhs in
            let left = lhs.memory ?? 0, right = rhs.memory ?? 0
            return left != right ? left > right : byName(lhs, rhs)
        }
        return quittable + entries.filter(\.isProtected).sorted(by: byName)
    }

    /// The process's physical footprint (Activity Monitor's Memory column);
    /// readable for the user's own processes without any permission.
    static func memoryFootprint(_ pid: pid_t) -> UInt64? {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return status == 0 ? info.ri_phys_footprint : nil
    }

    static func memoryDescription(_ bytes: UInt64?) -> String? {
        guard let bytes, bytes > 0 else { return nil }
        return (bytes >= 1 << 30 ? gigabytes : megabytes).string(fromByteCount: Int64(bytes))
    }

    /// Two for the app (9.2): one was made for each of 500 processes.
    private static let gigabytes = formatter(.useGB), megabytes = formatter(.useMB)
    private static func formatter(_ units: ByteCountFormatter.Units) -> ByteCountFormatter {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .memory
        formatter.allowedUnits = units
        return formatter
    }

    /// The instance the row named, again: same PID and the same copy. A
    /// relaunch, or another copy now at that PID, is not the target.
    static func resolve(_ entry: Entry) -> NSRunningApplication? {
        guard let app = NSRunningApplication(processIdentifier: entry.pid), !app.isTerminated,
              app.bundleURL?.standardizedFileURL.path == entry.path,
              app.bundleIdentifier == entry.bundleID else { return nil }
        return app
    }

    /// After this long a quit that has not finished reads "Still running".
    static let quitPatience: TimeInterval = 10

    enum QuitState: Equatable { case quitting, stillRunning }

    /// Pure: the row's state after a normal quit was asked at `asked`.
    static func quitState(askedAt asked: Date?, now: Date) -> QuitState? {
        guard let asked else { return nil }
        return now.timeIntervalSince(asked) >= quitPatience ? .stillRunning : .quitting
    }
}
