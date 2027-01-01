import Foundation

/// What both sides of a pair of folders held after their last two-way sync:
/// a file for each pair, in a folder for each connection. 9.2 (re-review
/// 11-16): they were kept in the app's settings, which are read whole at each
/// launch, and stayed there after the connection was removed.
public struct RemoteSyncBaselines: Sendable {
    public typealias Baseline = [String: FileSyncPlanner.Baseline]

    public static let shared = RemoteSyncBaselines(folder: FilesStorage.directory.appendingPathComponent("Sync", isDirectory: true))
    /// A pair not synced for this long is forgotten. Its next sync copies what
    /// one side lacks and deletes nothing.
    static let retention: TimeInterval = 365 * 86_400
    static let settingsKey = "AOMRemoteSyncBaselines"

    let folder: URL
    /// The connections removed since AOM was opened. A sync that was still under
    /// way for one would make its folder again.
    private let removed = AOMLocked<Set<UUID>>([])

    /// `key`: `RemoteFilesModel.SyncContext.baselineKey`.
    public func load(_ key: String, connection: UUID) -> Baseline {
        for file in [file(key, connection), file(key, nil)] {
            do {
                guard let data = try AOMCheckedFile.readIfPresent(file) else { continue }
                // Pruning runs after a save. The first comparison after a long
                // absence must already ignore an expired record.
                guard let written = try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                      Date().timeIntervalSince(written) <= Self.retention else { return [:] }
                return try JSONDecoder().decode(Baseline.self, from: data)
            } catch {
                // An older baseline can turn a missing remote file into a local deletion.
                GestureLog.shared.logFromAnyThread("Files: couldn't read the last sync comparison", level: .error)
                return [:]
            }
        }
        return [:]
    }

    public func save(_ baseline: Baseline, _ key: String, connection: UUID, now: Date = Date()) {
        let current = file(key, connection), earlier = file(key, nil)
        guard removed.withValue({ removed in
            guard !removed.contains(connection) else { return false }
            do {
                // Keep damaged bytes in place until a separate copy exists. Moving
                // them first would expose the older baseline on a failed write.
                for url in [current, earlier] {
                    guard let data = try AOMCheckedFile.readIfPresent(url),
                          (try? JSONDecoder().decode(Baseline.self, from: data)) == nil else { continue }
                    try data.write(to: url.appendingPathExtension("unreadable-\(UUID().uuidString)"), options: .withoutOverwriting)
                }
                try AOMAtomicFileStore.write(JSONEncoder().encode(baseline), to: current)
                try? FileManager.default.removeItem(at: earlier)
                return true
            } catch {
                GestureLog.shared.logFromAnyThread("Files: couldn't save the last sync comparison", level: .error)
                return false
            }
        }) else { return }
        dropOld(now: now)
    }

    /// The connection was removed.
    public func forget(connection: UUID) {
        removed.withValue {
            $0.insert(connection)
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(connection.uuidString, isDirectory: true))
        }
    }

    /// Once, after an update from before 9.2. A key doesn't tell whose it is,
    /// so these wait together until their pair is synced again.
    public func takeOver(from defaults: UserDefaults) {
        guard let kept = defaults.dictionary(forKey: Self.settingsKey) else { return }
        for (key, value) in kept {
            guard let data = value as? Data, key.hasPrefix(Self.prefix), !FileManager.default.fileExists(atPath: file(key, nil).path) else { continue }
            guard (try? AOMAtomicFileStore.write(data, to: file(key, nil))) != nil else { return }
        }
        defaults.removeObject(forKey: Self.settingsKey)
    }

    private static let prefix = "sync-v2:"

    private func file(_ key: String, _ connection: UUID?) -> URL {
        let name = key.replacingOccurrences(of: Self.prefix, with: "").filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return folder.appendingPathComponent(connection?.uuidString ?? "Earlier", isDirectory: true).appendingPathComponent(name + ".json")
    }

    private func dropOld(now: Date) {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])
        while let file = files?.nextObject() as? URL {
            guard file.pathExtension == "json", let written = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  now.timeIntervalSince(written) > Self.retention else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }
}
