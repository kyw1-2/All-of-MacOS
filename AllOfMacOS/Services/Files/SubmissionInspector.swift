import AOMCore
import Darwin
import Foundation

/// 9.7: looks at the files of a submission, away from the main thread. It asks
/// the disk about them and opens none, so nothing is downloaded either.
struct SubmissionInspector: Sendable {
    /// So many at once.
    static let workers = 4

    var mounts: @Sendable () -> Mounts = Mounts.now
    var look: @Sendable (URL, Mounts) -> SubmissionCheck.Seen = { SubmissionInspector.look($0, $1) }

    /// Which disks are there and which of them are another computer's: known
    /// without touching one that doesn't answer.
    struct Mounts: Equatable, Sendable {
        var all: Set<String> = []
        var remote: Set<String> = []

        static func now() -> Mounts {
            // Its own copy: `getmntinfo` hands every caller the same one.
            let count = getfsstat(nil, 0, MNT_NOWAIT)
            guard count > 0 else { return Mounts() }
            var list: [statfs] = Array(repeating: statfs(), count: Int(count) + 4)
            let got = getfsstat(&list, Int32(list.count * MemoryLayout<statfs>.stride), MNT_NOWAIT)
            var mounts = Mounts()
            for disk in list.prefix(max(0, Int(got))) {
                let place = withUnsafeBytes(of: disk.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
                mounts.all.insert(place)
                if disk.f_flags & UInt32(MNT_LOCAL) == 0 { mounts.remote.insert(place) }
            }
            return mounts
        }

        func isRemote(_ path: String) -> Bool { remote.contains { $0 != "/" && (path == $0 || path.hasPrefix($0 + "/")) } }

        /// The disk under /Volumes the file is on, when it isn't there.
        func absentDisk(of path: String) -> String? {
            let parts = path.split(separator: "/", maxSplits: 2).map(String.init)
            guard parts.count >= 2, parts[0] == "Volumes" else { return nil }
            return all.contains { $0.precomposedStringWithCanonicalMapping == "/Volumes/\(parts[1])".precomposedStringWithCanonicalMapping } ? nil : parts[1]
        }
    }

    /// Each as it is seen. One not reached before it was stopped isn't in it.
    func look(at items: [SubmissionCheck.Item]) async -> [UUID: SubmissionCheck.Seen] {
        let mounts = self.mounts(), look = self.look
        return await withTaskGroup(of: (UUID, SubmissionCheck.Seen).self) { group in
            var waiting = items.makeIterator(), seen: [UUID: SubmissionCheck.Seen] = [:]
            func next() {
                guard !Task.isCancelled, let item = waiting.next() else { return }
                group.addTask(priority: .userInitiated) { (item.id, look(item.url, mounts)) }
            }
            for _ in 0..<Self.workers { next() }
            for await (id, one) in group {
                seen[id] = one
                next()
            }
            return seen
        }
    }

    static func look(_ url: URL, _ mounts: Mounts) -> SubmissionCheck.Seen {
        let path = url.path
        if mounts.isRemote(path) { return .obstacle(.server) }
        var file = stat()
        guard lstat(path, &file) == 0 else {
            switch errno {
            case ENOENT, ENOTDIR: return .obstacle(mounts.absentDisk(of: path).map { .disconnected($0) } ?? .missing)
            case EACCES, EPERM: return .obstacle(.noAccess)
            default: return .obstacle(.unreadable)
            }
        }
        switch file.st_mode & S_IFMT {
        case S_IFREG: break
        case S_IFLNK: return .obstacle(.link)
        case S_IFDIR: return .obstacle((try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true ? .package : .folder)
        default: return .obstacle(.special)
        }
        let cloud = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey, .isAliasFileKey])
        if cloud?.isAliasFile == true { return .obstacle(.link) }
        if FolderRuleFileReader.isCloudOnly(ubiquitous: cloud?.isUbiquitousItem ?? false, status: cloud?.ubiquitousItemDownloadingStatus,
                                            flags: UInt32(file.st_flags)) { return .obstacle(.onlineOnly) }
        guard access(path, R_OK) == 0 else { return .obstacle(.noAccess) }
        guard file.st_size >= 0 else { return .obstacle(.unreadable) }
        return .file(.init(volume: Int64(file.st_dev), file: UInt64(file.st_ino), bytes: Int64(file.st_size),
                           changed: Int64(file.st_mtimespec.tv_sec) &* 1_000_000_000 &+ Int64(file.st_mtimespec.tv_nsec)))
    }
}
