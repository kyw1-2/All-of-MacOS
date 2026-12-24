import Foundation
import CryptoKit

/// File hashing, duplicate grouping and folder-size aggregation for the
/// Files tools. Scans only read; anything the user removes afterwards goes
/// through `CleanupTools.moveToTrash`. The grouping and aggregation steps are
/// pure so they are unit tested on plain values.
public enum FileTools {
    // MARK: SHA-256

    /// Streams the file in 1 MB chunks so a multi-gigabyte file never sits in
    /// memory. `isCancelled` is polled between chunks.
    public static func sha256Hex(fileAt url: URL, isCancelled: () -> Bool = { false }) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        // 9.2: a pool for each chunk, as backups have since 7.27. Without it
        // a file of several gigabytes was in memory by the end.
        while try autoreleasepool(invoking: { () throws -> Bool in
            guard let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty else { return false }
            if isCancelled() { throw CancellationError() }
            hasher.update(data: chunk)
            return true
        }) {}
        return hasher.finalize().hex
    }

    static let edge = 64 * 1024

    /// The hash of a file's first and last 64 KB.
    public static func edgeHash(fileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        if let start = try handle.read(upToCount: edge) { hasher.update(data: start) }
        let size = try handle.seekToEnd()
        try handle.seek(toOffset: size > UInt64(edge) ? size - UInt64(edge) : 0)
        if let end = try handle.read(upToCount: edge) { hasher.update(data: end) }
        return hasher.finalize().hex
    }

    /// A 64-character hex SHA-256 found in the text, for "matches the
    /// clipboard" checks after hashing a download.
    public static func expectedHash(in text: String?) -> String? {
        guard let candidate = text?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              candidate.count == 64, candidate.allSatisfy(\.isHexDigit) else { return nil }
        return candidate
    }

    // MARK: Duplicates

    public struct SizedFile: Equatable, Hashable {
        public let url: URL
        public let size: Int64
        /// Used to pick the copy to keep: the oldest one stays unchecked.
        public let created: Date?
    }

    /// Files with equal size and equal content hash, each group ordered with
    /// the copy to keep first (oldest, then shortest path). Sizes are compared
    /// first so only same-size files are ever hashed; empty files are ignored
    /// (every empty file "matches"). Groups are sorted by wasted space.
    public static func duplicateGroups(_ files: [SizedFile], hash: (URL) throws -> String) -> [[SizedFile]] {
        let bySize = Dictionary(grouping: files.filter { $0.size > 0 }, by: \.size).values.filter { $0.count > 1 }
        var groups: [[SizedFile]] = []
        for sameSize in bySize {
            var byHash: [String: [SizedFile]] = [:]
            for file in sameSize {
                guard let digest = try? hash(file.url) else { continue }
                byHash[digest, default: []].append(file)
            }
            for group in byHash.values where group.count > 1 {
                groups.append(group.sorted { lhs, rhs in
                    switch (lhs.created, rhs.created) {
                    case let (l?, r?) where l != r: return l < r
                    default: return lhs.url.path.count != rhs.url.path.count
                        ? lhs.url.path.count < rhs.url.path.count : lhs.url.path < rhs.url.path
                    }
                })
            }
        }
        return groups.sorted { wasted($0) > wasted($1) }
    }

    /// Bytes freed by keeping one copy.
    public static func wasted(_ group: [SizedFile]) -> Int64 {
        guard let first = group.first else { return 0 }
        return first.size * Int64(group.count - 1)
    }

    /// Regular files of at least `minimumBytes` under `root`, skipping hidden
    /// items, package contents and ~/Library (like Large Files). 9.3.1: and
    /// files whose contents are only in iCloud (or with another provider): they
    /// take no space here, and comparing them downloaded every one of them.
    public static func sizedFiles(in root: URL, minimumBytes: Int64, isCancelled: () -> Bool = { false }) -> [SizedFile] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .creationDateKey]
        let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library").standardizedFileURL.path
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                              options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                                              errorHandler: { _, _ in true }) else { return [] }
        var files: [SizedFile] = []
        // 7.27: the key set once, and a pool per item, so a walk over a
        // whole disk frees its URLs and resource values as it goes.
        let keySet = Set(keys)
        var finished = false
        while !finished { autoreleasepool {
            guard let url = enumerator.nextObject() as? URL else { finished = true; return }
            if isCancelled() { finished = true; return }
            if url.standardizedFileURL.path == library { enumerator.skipDescendants(); return }
            guard let values = try? url.resourceValues(forKeys: keySet), values.isRegularFile == true,
                  let size = values.fileSize, Int64(size) >= minimumBytes, !isCloudOnly(url) else { return }
            files.append(SizedFile(url: url, size: Int64(size), created: values.creationDate))
        } }
        return files
    }

    /// A placeholder: the file's data lives with its provider.
    static func isCloudOnly(_ url: URL) -> Bool {
        var status = stat()
        guard lstat(url.path, &status) == 0 else { return false }
        return FolderRuleFileReader.isCloudOnly(ubiquitous: false, status: nil, flags: UInt32(status.st_flags))
    }

    /// Review rows: every copy listed, the one to keep unchecked.
    public static func duplicateCandidates(_ groups: [[SizedFile]], home: String = FileManager.default.homeDirectoryForCurrentUser.path)
        -> (items: [CleanupCandidate], preselected: Set<String>) {
        var items: [CleanupCandidate] = []
        var selected = Set<String>()
        for (index, group) in groups.enumerated() {
            for (position, file) in group.enumerated() {
                let folder = file.url.deletingLastPathComponent().path.replacingOccurrences(of: home, with: "~")
                let note = position == 0 ? "Set \(index + 1) · keep (oldest) · \(folder)" : "Set \(index + 1) · copy · \(folder)"
                let item = CleanupCandidate(url: file.url, size: file.size, note: note)
                items.append(item)
                if position > 0 { selected.insert(item.id) }
            }
        }
        return (items, selected)
    }

    // MARK: Duplicates, checked again before the Trash (7.5, Codex D01)

    /// What lstat says about a file: the same item (device and inode) with
    /// the same size and modification time.
    public struct Fingerprint: Equatable, Hashable {
        public let identity: String
        public let size: Int64
        public let modified: TimeInterval
    }

    public static func fingerprint(_ url: URL) -> Fingerprint? {
        var status = stat()
        guard lstat(url.path, &status) == 0, (status.st_mode & S_IFMT) == S_IFREG else { return nil }
        let modified = TimeInterval(status.st_mtimespec.tv_sec) + TimeInterval(status.st_mtimespec.tv_nsec) / 1e9
        return Fingerprint(identity: "\(status.st_dev):\(status.st_ino)", size: Int64(status.st_size), modified: modified)
    }

    /// Device and inode, type and modification time of any item (folders too).
    public static func anyIdentity(_ url: URL) -> String? {
        var status = stat()
        guard lstat(url.path, &status) == 0 else { return nil }
        return "\(status.st_dev):\(status.st_ino):\(status.st_mode & S_IFMT):\(status.st_mtimespec.tv_sec).\(status.st_mtimespec.tv_nsec)"
    }

    /// One set of identical files as the scan saw it: the SHA-256 they
    /// share and each copy's fingerprint, the copy to keep first.
    public struct DuplicateSet: Equatable {
        public struct Member: Equatable {
            public let url: URL
            public let fingerprint: Fingerprint
        }
        public let hash: String
        public let members: [Member]
    }

    /// The scan: groups as `duplicateGroups`, with each copy's fingerprint
    /// read before and after its hash, so a file that changed while it was
    /// read is left out of its set. 9.2: the ends of the large files are
    /// compared first. Two videos of one size were both read to their end.
    public static func duplicateSets(_ files: [SizedFile], fingerprint: (URL) -> Fingerprint? = FileTools.fingerprint,
                              edges: (URL) throws -> String = { try FileTools.edgeHash(fileAt: $0) },
                              isCancelled: () -> Bool = { false },
                              hash: (URL) throws -> String) -> [DuplicateSet] {
        var seen: [URL: (Fingerprint, String)] = [:]
        let groups = duplicateGroups(alike(files, edges: edges, identity: { fingerprint($0)?.identity }, isCancelled: isCancelled)) { url in
            if isCancelled() { throw CancellationError() }
            guard let before = fingerprint(url) else { throw CocoaError(.fileNoSuchFile) }
            let digest = try hash(url)
            guard fingerprint(url) == before else { throw CocoaError(.fileReadUnknown) }
            seen[url] = (before, digest)
            return digest
        }
        return groups.compactMap { group in
            let members = group.compactMap { file in seen[file.url].map { DuplicateSet.Member(url: file.url, fingerprint: $0.0) } }
            guard members.count == group.count, let digest = group.first.flatMap({ seen[$0.url]?.1 }) else { return nil }
            return DuplicateSet(hash: digest, members: members)
        }
    }

    /// The files that share their size with another and, when they are large,
    /// their first and last 64 KB too: the only ones that can be duplicates.
    /// 9.3.1: two names of one file (hard links, as pnpm makes them for every
    /// project) are one file. They were read, offered as copies and counted as
    /// space, though moving one frees nothing.
    static func alike(_ files: [SizedFile], edges: (URL) throws -> String, identity: (URL) -> String? = { _ in nil },
                      isCancelled: () -> Bool = { false }) -> [SizedFile] {
        var groups: [String: [SizedFile]] = [:]
        var known = Set<String>()
        for (size, sameSize) in Dictionary(grouping: files.filter { $0.size > 0 }, by: \.size) where sameSize.count > 1 {
            for file in sameSize {
                if isCancelled() { return [] }
                if let one = identity(file.url), !known.insert(one).inserted { continue }
                guard size > Int64(4 * edge) else { groups["\(size)", default: []].append(file); continue }
                guard let ends = try? edges(file.url) else { continue }
                groups["\(size) \(ends)", default: []].append(file)
            }
        }
        return groups.values.filter { $0.count > 1 }.flatMap { $0 }
    }

    /// Review rows of the sets (the same rows `duplicateCandidates` makes).
    public static func duplicateCandidates(_ sets: [DuplicateSet]) -> (items: [CleanupCandidate], preselected: Set<String>) {
        duplicateCandidates(sets.map { set in
            set.members.map { SizedFile(url: $0.url, size: $0.fingerprint.size, created: nil) }
        })
    }

    /// One set's decision: the copies that may go, or why the set stays.
    public enum SetDecision: Equatable {
        case skip
        /// The copies to move, and the copies that stay that passed the check.
        case trash([DuplicateSet.Member], staying: [DuplicateSet.Member], keptFirst: String?)
        case hold(String)
    }

    /// Pure apart from the two readers: whether a set's checked copies may
    /// go. They go only when each checked copy and at least one copy that
    /// stays are still the files the scan hashed (same device and inode,
    /// size, modification time and SHA-256). A set whose copies were all
    /// checked keeps its first one. Anything replaced, changed, gone or
    /// unreadable holds the set back whole.
    public static func decide(_ set: DuplicateSet, label: String, selected: Set<String>,
                       fingerprint: (URL) -> Fingerprint?, hash: (URL) throws -> String) -> SetDecision {
        var chosen = set.members.filter { selected.contains($0.url.path) }
        guard !chosen.isEmpty else { return .skip }
        var staying = set.members.filter { !selected.contains($0.url.path) }
        var keptFirst: String?
        if staying.isEmpty, let first = set.members.first {
            staying = [first]
            chosen.removeAll { $0.url == first.url }
            keptFirst = first.url.lastPathComponent
            guard !chosen.isEmpty else { return .skip }
        }
        func problem(_ member: DuplicateSet.Member) -> String? {
            guard let now = fingerprint(member.url) else { return "\(member.url.lastPathComponent) is gone or isn't a file any more" }
            if now.identity != member.fingerprint.identity { return "\(member.url.lastPathComponent) was replaced by another file" }
            if now.size != member.fingerprint.size || now.modified != member.fingerprint.modified {
                return "\(member.url.lastPathComponent) changed since the scan"
            }
            guard let digest = try? hash(member.url) else { return "\(member.url.lastPathComponent) couldn't be read" }
            return digest == set.hash ? nil : "\(member.url.lastPathComponent)'s contents changed since the scan"
        }
        for member in chosen { if let reason = problem(member) { return .hold("\(label): \(reason)") } }
        var stayingProblem: String?
        var verified: [DuplicateSet.Member] = []
        for member in staying {
            if let reason = problem(member) { stayingProblem = stayingProblem ?? reason } else { verified.append(member) }
        }
        guard verified.isEmpty else { return .trash(chosen, staying: verified, keptFirst: keptFirst) }
        return .hold("\(label): no copy that stays is the same any more (\(stayingProblem ?? "changed"))")
    }

    public struct DuplicateTrashResult: Equatable {
        public var moved: [URL] = []
        public var freed: Int64 = 0
        public var held: [String] = []
        public var keptLast: [String] = []
        /// "name: reason" for copies the Trash refused.
        public var failures: [String] = []

        /// 7.6 (Codex DT02): done only when nothing failed or was held.
        public var succeeded: Bool { held.isEmpty && failures.isEmpty }
        public var summary: String {
            var text = "Moved \(moved.count) cop\(moved.count == 1 ? "y" : "ies") (\(AOMFormatters.fileSize(freed))) to the Trash"
            if !keptLast.isEmpty { text += "; kept \(keptLast.prefix(3).joined(separator: ", ")) (every copy in its set was checked)" }
            if !failures.isEmpty { text += "; \(failures.count) couldn't be moved: " + failures.prefix(3).joined(separator: "; ") }
            if !held.isEmpty { text += "; \(held.count) set\(held.count == 1 ? "" : "s") held back — " + held.prefix(3).joined(separator: "; ") }
            return text
        }
    }

    /// 7.6 (Codex DT01): set by set, each checked and then moved straight
    /// away, every copy's fingerprint read again (with the copy that stays)
    /// just before it goes, so a long batch never acts on an old check.
    public static func trashDuplicates(_ sets: [DuplicateSet], selected: Set<String>,
                                fingerprint: (URL) -> Fingerprint? = FileTools.fingerprint,
                                hash: (URL) throws -> String,
                                trash: (URL) throws -> Void) -> DuplicateTrashResult {
        var result = DuplicateTrashResult()
        for (index, set) in sets.enumerated() {
            let label = "Set \(index + 1)"
            switch decide(set, label: label, selected: selected, fingerprint: fingerprint, hash: hash) {
            case .skip: continue
            case .hold(let reason): result.held.append(reason)
            case .trash(let members, let staying, let keptFirst):
                // Only copies that passed the full check (hash included) can vouch for the set.
                if let keptFirst { result.keptLast.append(keptFirst) }
                for member in members {
                    // The copy that stays must still be there and unchanged right now.
                    guard staying.contains(where: { fingerprint($0.url) == $0.fingerprint }) else {
                        result.held.append("\(label): the copy that stays changed while the Trash was working")
                        break
                    }
                    guard fingerprint(member.url) == member.fingerprint else {
                        result.held.append("\(label): \(member.url.lastPathComponent) changed while the Trash was working")
                        continue
                    }
                    do {
                        try trash(member.url)
                        result.moved.append(member.url)
                        result.freed += member.fingerprint.size
                    } catch {
                        let reason = ((error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError)?.localizedDescription ?? error.localizedDescription
                        result.failures.append("\(member.url.lastPathComponent): \(reason)")
                    }
                }
            }
        }
        return result
    }

    // MARK: Saved application state

    /// The folder macOS restores an app's windows from.
    public static func savedStateFolder(bundleID: String, library: URL) -> URL {
        library.appendingPathComponent("Saved Application State", isDirectory: true)
            .appendingPathComponent(bundleID + ".savedState", isDirectory: true)
    }

    /// Bundle IDs that have saved window state, from the folder names.
    public static func savedStateBundleIDs(library: URL) -> [String] {
        let folder = library.appendingPathComponent("Saved Application State", isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasSuffix(".savedState") }.map { String($0.dropLast(".savedState".count)) }.sorted()
    }

}
