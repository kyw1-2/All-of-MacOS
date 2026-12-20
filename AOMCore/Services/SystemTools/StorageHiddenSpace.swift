import Foundation

/// 8.17 (utility spec v2, U11, after DaisyDisk's "hidden space" and its
/// Collector — R47, R50, R53): space the map can't attribute to a folder,
/// said in words, and a review basket that touches nothing until Move to
/// Trash. Clone-accurate accounting is left out: the spec asks for a spike
/// first, and the map says which figures are estimates.
public enum StorageHiddenSpace {
    public struct Report: Equatable, Sendable {
        public var total: Int64
        /// What macOS counts as free right now.
        public var free: Int64
        /// Free plus what macOS would clear for an important task (purgeable).
        public var freeForImportant: Int64
        public var snapshots: [String]
        /// nil when the snapshot list couldn't be read.
        public var snapshotsRead: Bool

        public var purgeable: Int64 { max(0, freeForImportant - free) }

        public init(total: Int64, free: Int64, freeForImportant: Int64, snapshots: [String], snapshotsRead: Bool) {
            self.total = total; self.free = free; self.freeForImportant = freeForImportant
            self.snapshots = snapshots; self.snapshotsRead = snapshotsRead
        }

        /// The lines the map shows, estimates named as such.
        public var lines: [String] {
            var lines = ["Purgeable: about \(ByteCountFormatter.string(fromByteCount: purgeable, countStyle: .file)). macOS clears it by itself when space is needed (an estimate from macOS)."]
            if !snapshotsRead {
                lines.append("Local snapshots: couldn't be listed.")
            } else if snapshots.isEmpty {
                lines.append("Local snapshots: none.")
            } else {
                lines.append("Local snapshots: \(snapshots.count), from Time Machine or system updates. macOS removes them as space runs low; their size isn't reported.")
            }
            lines.append("Clones and other volumes in the same container aren't counted per folder, so freeing a folder can return less than its size.")
            return lines
        }
    }

    /// Names from `tmutil listlocalsnapshots /` ("com.apple.TimeMachine.2026-12-20-101010.local").
    public static func parseSnapshots(_ output: String) -> [String] {
        output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("com.apple.") && !$0.contains(" ") }
    }

    public static func read(volume: URL = URL(fileURLWithPath: "/"),
                            listSnapshots: () -> String? = { StorageHiddenSpace.runTmutil() }) -> Report? {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        guard let values = try? volume.resourceValues(forKeys: keys), let total = values.volumeTotalCapacity else { return nil }
        let free = Int64(values.volumeAvailableCapacity ?? 0)
        let important = values.volumeAvailableCapacityForImportantUsage ?? free
        let output = listSnapshots()
        return Report(total: Int64(total), free: free, freeForImportant: important,
                      snapshots: output.map(parseSnapshots) ?? [], snapshotsRead: output != nil)
    }

    /// Read-only listing; nil when tmutil fails or takes over 5 seconds.
    public static func runTmutil() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tmutil")
        process.arguments = ["listlocalsnapshots", "/"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let deadline = Date().addingTimeInterval(5)
        while process.isRunning && Date() < deadline { usleep(50_000) }
        if process.isRunning { process.terminate(); return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }
}

/// The Collector: files and folders gathered from the map for one review.
/// Adding and removing change nothing on disk.
public enum StorageCollector {
    /// Why an item can't be collected, or nil.
    public static func refusal(_ url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String? {
        let path = url.standardizedFileURL.path
        let homePath = home.standardizedFileURL.path
        if path == "/" || path == homePath { return "a disk or your home folder can't be collected" }
        let protected = ["/System", "/usr", "/bin", "/sbin", "/private", "/Library", "/Applications/Utilities", "/cores", "/opt"]
        if protected.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) { return "macOS and system folders can't be collected" }
        if path.hasPrefix("/Volumes/"), path.split(separator: "/").count == 2 { return "a disk can't be collected" }
        let homeTops = ["Library", "Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public", "Applications"]
        if homeTops.contains(where: { path == homePath + "/" + $0 }) { return "a folder macOS made in your home can't be collected; pick what's inside" }
        return nil
    }

    /// The basket's paths without one inside another already collected.
    public static func adding(_ url: URL, to basket: [URL]) -> [URL] {
        let path = url.standardizedFileURL.path
        if basket.contains(where: { path == $0.standardizedFileURL.path || path.hasPrefix($0.standardizedFileURL.path + "/") }) {
            return basket
        }
        return basket.filter { !$0.standardizedFileURL.path.hasPrefix(path + "/") } + [url]
    }
}
