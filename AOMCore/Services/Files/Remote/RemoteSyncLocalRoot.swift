import Darwin
import Foundation

/// Local counterpart to RemotePath's wire/listing validation. Pin the selected
/// directory at preview, reject links in its descendants, and recheck directly
/// before each local operation. A missing path component is allowed only for
/// downloads; a dangling symlink is not a missing component.
public struct RemoteSyncLocalRoot: Sendable {
    public enum TrashTargetCheck: Sendable {
        case stagedEntry, pinnedFile, fileReference, resolvedParent, resolvedEntry
    }

    public enum Failure: LocalizedError {
        case rootChanged, contextChanged, unsafePath, pathUnavailable, fileChanged
        case privateStageUnavailable, trashRestored, trashUnconfirmed, recovery(URL)
        case unverifiedTrashTarget(TrashTargetCheck)

        public var errorDescription: String? {
            switch self {
            case .rootChanged: "The local sync folder changed. Choose it again and preview before syncing."
            case .contextChanged: "The sync folders or settings changed. Compare again before syncing."
            case .unsafePath: "Remove links from the sync folders or choose a different folder, then preview again."
            case .pathUnavailable: "The local sync file or folder isn't available."
            case .fileChanged: "The local file or its folder changed after the preview. Compare again before syncing."
            case .privateStageUnavailable: "A private staging folder is unavailable. Check disk space and folder permissions, then preview again."
            case .trashRestored: "The file couldn't go to the Trash and was restored. Check Trash or folder permissions, then preview again."
            case .trashUnconfirmed: "The move to Trash couldn't be confirmed. Check the Trash before syncing again."
            case .unverifiedTrashTarget: "The staged file couldn't be verified for Trash and was put back. Compare again before syncing."
            case .recovery: "The file could not be restored without overwriting or leaving the selected folder. It was kept in a recovery folder."
            }
        }
    }

    public let folder: URL
    /// Don't replay deletions from a different folder that reused this path.
    public let baselineIdentity: String
    public let caseSensitiveNames: Bool
    private let selection: URL
    private let device: dev_t
    private let inode: ino_t
    private let createdSeconds: Int
    private let createdNanos: Int

    public init(_ selectedFolder: URL) throws {
        guard selectedFolder.isFileURL else { throw Failure.rootChanged }
        let root = selectedFolder.resolvingSymlinksInPath().standardizedFileURL
        var status = stat()
        guard lstat(root.path, &status) == 0, status.st_mode & S_IFMT == S_IFDIR else {
            throw Failure.rootChanged
        }
        selection = selectedFolder
        folder = root
        device = status.st_dev
        inode = status.st_ino
        createdSeconds = status.st_birthtimespec.tv_sec
        createdNanos = status.st_birthtimespec.tv_nsec
        let volume = try? root.resourceValues(forKeys: [.volumeUUIDStringKey, .volumeSupportsCaseSensitiveNamesKey])
        caseSensitiveNames = volume?.volumeSupportsCaseSensitiveNames == true
        baselineIdentity = "\(volume?.volumeUUIDString ?? "device-\(device)")|\(inode)|\(createdSeconds)|\(createdNanos)"
    }

    /// The same deliberate visibility policy for both sides. A hidden local
    /// entry excluded by Preview cannot justify deleting its server copy.
    public static func includesInPreview(_ path: String) -> Bool {
        !path.hasPrefix(".") && !path.contains("/.") && !path.hasSuffix(".DS_Store")
    }

    /// Do not merge paths which the local volume could map to the same file
    /// or folder. Keep separate wire spellings (including NFC/NFD) until
    /// collision detection; String's canonical equality alone loses them.
    public static func ambiguousNames(_ paths: [String], caseSensitive: Bool) -> Set<String> {
        func prefixes(_ path: String) -> [String] {
            let bytes = path.utf8
            return bytes.indices.filter { bytes[$0] == 47 }.map { index in
                String(decoding: bytes[..<index], as: UTF8.self)
            } + [path]
        }
        let invariantLocale = Locale(identifier: "en_US_POSIX")
        func key(_ path: String) -> String {
            let nfc = path.precomposedStringWithCanonicalMapping
            return caseSensitive ? nfc : nfc.folding(options: [.caseInsensitive], locale: invariantLocale)
        }
        var spellings: [String: String] = [:]
        var collisions = Set<String>()
        // Walk upward. An identical wire spelling has already contributed
        // every ancestor. A canonical/case match is NOT an exact spelling:
        // keep walking to catch an aliased parent as well as the leaf.
        for path in paths {
            var prefix = path
            while true {
                let coordinate = key(prefix)
                if let seen = spellings[coordinate] {
                    if seen.utf8.elementsEqual(prefix.utf8) { break }
                    collisions.insert(coordinate)
                } else {
                    spellings[coordinate] = prefix
                }
                let bytes = prefix.utf8
                guard let slash = bytes.lastIndex(of: 47) else { break }
                prefix = String(decoding: bytes[..<slash], as: UTF8.self)
            }
        }
        guard !collisions.isEmpty else { return [] }
        return Set(paths.filter { path in prefixes(path).contains { collisions.contains(key($0)) } })
    }

    public func checkSelection() throws {
        var status = stat()
        guard selection.resolvingSymlinksInPath().standardizedFileURL.path == folder.path,
              lstat(folder.path, &status) == 0, status.st_mode & S_IFMT == S_IFDIR,
              matchesDirectory(status) else { throw Failure.rootChanged }
    }

    private func matchesDirectory(_ status: stat) -> Bool {
        status.st_dev == device && status.st_ino == inode &&
            status.st_birthtimespec.tv_sec == createdSeconds && status.st_birthtimespec.tv_nsec == createdNanos
    }

    public func file(_ relativePath: String, mayBeMissing: Bool = false) throws -> URL {
        try checkSelection()
        guard let relativePath = RemotePath.syncRelativePath(relativePath) else { throw Failure.unsafePath }
        let parts = RemotePath.pieces(relativePath.utf8)
        var url = folder
        for (index, part) in parts.enumerated() {
            let isParent = index < parts.count - 1
            url.appendPathComponent(String(part), isDirectory: isParent)
            var status = stat()
            if lstat(url.path, &status) == 0 {
                guard status.st_mode & S_IFMT == (isParent ? S_IFDIR : S_IFREG) else {
                    throw Failure.unsafePath
                }
            } else {
                guard errno == ENOENT, mayBeMissing else { throw Failure.pathUnavailable }
            }
        }
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        let prefix = folder.path.hasSuffix("/") ? folder.path : folder.path + "/"
        guard resolved.path == url.standardizedFileURL.path, resolved.path.utf8.starts(with: prefix.utf8),
              resolved.path != folder.path else { throw Failure.unsafePath }
        return resolved
    }

    /// Refuse to apply the old decision to a file added, removed or edited
    /// after Preview. A missing/inaccessible result isn't a matching file.
    public func matchingFile(_ relativePath: String, expected: FileSyncPlanner.Entry?) throws -> URL {
        let url = try file(relativePath, mayBeMissing: true)
        var status = stat()
        guard lstat(url.path, &status) == 0 else {
            guard errno == ENOENT, expected == nil else { throw Failure.fileChanged }
            return url
        }
        guard status.st_mode & S_IFMT == S_IFREG, let expected,
              status.st_size == expected.size else { throw Failure.fileChanged }
        let modified = (try url.resourceValues(forKeys: [.contentModificationDateKey])).contentModificationDate
        guard modified == expected.modified else { throw Failure.fileChanged }
        return url
    }

    /// A preview either saw no file or captured the exact local version.
    /// Never turn an incomplete snapshot into permission to replace a file.
    public func checkDownloadDestination(_ relativePath: String, expected: FileSyncPlanner.Entry?,
                                         reviewedVersion: FileVersion?) throws {
        switch (expected, reviewedVersion) {
        case (nil, nil):
            _ = try matchingFile(relativePath, expected: nil)
        case let (entry?, version?):
            guard version.matchesEntry(entry) else { throw Failure.fileChanged }
            _ = try matchingFile(relativePath, expected: entry)
            let coordinate = try Coordinate(relativePath)
            let parent = try openParent(coordinate, root: openRoot())
            try verifyFile(coordinate, parent, version)
        default:
            throw Failure.fileChanged
        }
    }

    /// The remote client must not write to the destination after awaiting
    /// network IO. Give it a private temporary path on the selected volume.
    public func makeDownloadStage() throws -> URL {
        try checkSelection()
        return try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                            appropriateFor: folder, create: true)
    }

    /// Same-volume atomic replacement. Walk with directory descriptors so
    /// a directory replaced by a symlink after validation isn't followed by
    /// mkdir/rename. A failed download or commit leaves any old file in place.
    /// Returns the version it put there: what a sync remembers.
    @discardableResult
    public func commitDownload(_ stagedFile: URL, relativePath: String, expected: FileSyncPlanner.Entry?,
                               reviewedVersion: FileVersion?) throws -> FileSyncPlanner.Entry {
        try checkDownloadDestination(relativePath, expected: expected, reviewedVersion: reviewedVersion)
        guard let relative = RemotePath.syncRelativePath(relativePath) else { throw Failure.unsafePath }
        let parts = RemotePath.pieces(relative.utf8)
        guard let leaf = parts.last else { throw Failure.unsafePath }

        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        var directory = Darwin.open(folder.path, flags)
        guard directory >= 0 else { throw Failure.rootChanged }
        defer { _ = Darwin.close(directory) }
        var identity = stat()
        guard fstat(directory, &identity) == 0, matchesDirectory(identity) else {
            throw Failure.rootChanged
        }
        for part in parts.dropLast() {
            var next = openat(directory, part, flags)
            if next < 0 && errno == ENOENT {
                if mkdirat(directory, part, mode_t(0o777)) != 0 && errno != EEXIST {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                next = openat(directory, part, flags)
            }
            guard next >= 0 else { throw Failure.unsafePath }
            _ = Darwin.close(directory)
            directory = next
            var parent = stat()
            guard fstat(directory, &parent) == 0, parent.st_dev == device else { throw Failure.unsafePath }
        }
        var status = stat()
        guard lstat(stagedFile.path, &status) == 0, status.st_mode & S_IFMT == S_IFREG,
              status.st_dev == device else { throw Failure.pathUnavailable }
        // Read as a comparison reads it: to a Date the two ways differ by a hair.
        let landed = FileSyncPlanner.Entry(size: status.st_size, modified: try stagedFile.resourceValues(
            forKeys: [.contentModificationDateKey]).contentModificationDate)
        let destination = try matchingFile(relativePath, expected: expected)
        var currentParent = stat(), heldParent = stat()
        guard lstat(destination.deletingLastPathComponent().path, &currentParent) == 0,
              fstat(directory, &heldParent) == 0, currentParent.st_mode & S_IFMT == S_IFDIR,
              currentParent.st_dev == heldParent.st_dev, currentParent.st_ino == heldParent.st_ino else {
            throw Failure.unsafePath
        }
        if let reviewedVersion {
            // Check the old destination, not the newly downloaded bytes.
            // renameat is atomic replacement, not an inode compare-and-swap.
            var pathFile = stat(), heldFile = stat()
            guard lstat(destination.path, &pathFile) == 0,
                  FileVersion(pathFile) == reviewedVersion,
                  fstatat(directory, leaf, &heldFile, AT_SYMLINK_NOFOLLOW) == 0,
                  FileVersion(heldFile) == reviewedVersion else {
                throw Failure.fileChanged
            }
        }
        var statusCode = expected == nil
            ? renameatx_np(AT_FDCWD, stagedFile.path, directory, leaf, UInt32(RENAME_EXCL))
            : renameat(AT_FDCWD, stagedFile.path, directory, leaf)
        if statusCode != 0, expected == nil, errno == ENOTSUP {
            // 9.3.1: a disk that has no such rename (exFAT, some servers) took no
            // new file at all. 9.6.2: an empty file of our own takes the name,
            // which nobody else can make then; one made meanwhile stays.
            let held = openat(directory, leaf, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0o600)
            guard held >= 0 else { throw errno == EEXIST ? Failure.fileChanged : POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            defer { _ = Darwin.close(held) }
            guard Self.ownsReservation(held, in: directory, name: leaf) else { throw Failure.fileChanged }
            statusCode = renameat(AT_FDCWD, stagedFile.path, directory, leaf)
            if statusCode != 0 {
                let code = errno
                if Self.ownsReservation(held, in: directory, name: leaf) { _ = unlinkat(directory, leaf, 0) }
                errno = code
            }
        }
        guard statusCode == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return landed
    }

    static func ownsReservation(_ held: Int32, in directory: Int32, name: String) -> Bool {
        var reserved = stat(), current = stat()
        return fstat(held, &reserved) == 0 && reserved.st_size == 0 &&
            fstatat(directory, name, &current, AT_SYMLINK_NOFOLLOW) == 0 &&
            FileVersion(current) == FileVersion(reserved)
    }
}

extension RemoteSyncLocalRoot {
    /// A previewed file's local identity is not part of the two-way baseline
    /// or the remote protocol. Retain exact metadata for the current plan only.
    public struct FileVersion: Equatable, Sendable {
        fileprivate struct Timestamp: Equatable, Sendable {
            let seconds: Int
            let nanos: Int
            init(_ time: timespec) { seconds = time.tv_sec; nanos = time.tv_nsec }
            var date: Date { Date(timeIntervalSince1970: Double(seconds) + Double(nanos) / 1_000_000_000) }
        }

        fileprivate let device: dev_t
        fileprivate let inode: ino_t
        fileprivate let size: Int64
        fileprivate let mode: mode_t
        fileprivate let links: nlink_t
        fileprivate let owner: uid_t
        fileprivate let group: gid_t
        fileprivate let born: Timestamp
        fileprivate let modified: Timestamp
        fileprivate let changed: Timestamp

        fileprivate init(_ status: stat) {
            device = status.st_dev; inode = status.st_ino; size = status.st_size
            mode = status.st_mode; links = status.st_nlink; owner = status.st_uid; group = status.st_gid
            born = Timestamp(status.st_birthtimespec)
            modified = Timestamp(status.st_mtimespec)
            changed = Timestamp(status.st_ctimespec)
        }

        fileprivate var isRegular: Bool { mode & S_IFMT == S_IFREG }

        fileprivate func matchesEntry(_ entry: FileSyncPlanner.Entry) -> Bool {
            // Foundation Date and POSIX timespec use different floating-point epochs.
            size == entry.size && entry.modified.map { abs($0.timeIntervalSince(modified.date)) < 0.000_001 } == true
        }

        fileprivate func matchesAfterRename(_ other: Self) -> Bool {
            // A successful rename can itself advance ctime. All other previewed
            // fields must still match, and the still-open file must be this inode.
            device == other.device && inode == other.inode && size == other.size &&
                mode == other.mode && links == other.links && owner == other.owner && group == other.group &&
                born == other.born && modified == other.modified
        }
    }

    fileprivate final class Descriptor: @unchecked Sendable {
        let fd: Int32
        init(_ fd: Int32) { self.fd = fd }
        deinit { _ = Darwin.close(fd) }

        func status() throws -> stat {
            var value = stat()
            guard fstat(fd, &value) == 0 else { throw Failure.pathUnavailable }
            return value
        }

        func path() -> URL? {
            var bytes = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            let result = bytes.withUnsafeMutableBytes {
                Darwin.fcntl(fd, F_GETPATH, $0.baseAddress!)
            }
            guard result == 0 else { return nil }
            return bytes.withUnsafeBufferPointer {
                URL(fileURLWithFileSystemRepresentation: $0.baseAddress!, isDirectory: true, relativeTo: nil)
            }
        }
    }

    private struct Coordinate {
        let directories: [String]
        let leaf: String

        init(_ path: String) throws {
            guard let relative = RemotePath.syncRelativePath(path), includesInPreview(relative) else { throw Failure.unsafePath }
            let parts = RemotePath.pieces(relative.utf8)
            guard let last = parts.last else { throw Failure.unsafePath }
            directories = Array(parts.dropLast())
            leaf = last
        }
    }

    private static let directoryFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC

    private func openRoot() throws -> Descriptor {
        try checkSelection()
        let fd = Darwin.open(folder.path, Self.directoryFlags)
        guard fd >= 0 else { throw Failure.rootChanged }
        let handle = Descriptor(fd)
        guard matchesDirectory(try handle.status()) else { throw Failure.rootChanged }
        return handle
    }

    private func openParent(_ coordinate: Coordinate, root: Descriptor) throws -> Descriptor {
        var parent = root
        for name in coordinate.directories {
            let fd = openat(parent.fd, name, Self.directoryFlags)
            guard fd >= 0 else { throw Failure.fileChanged }
            parent = Descriptor(fd)
            guard (try parent.status()).st_dev == device else { throw Failure.unsafePath }
        }
        return parent
    }

    private static func status(_ parent: Descriptor, _ leaf: String) throws -> stat {
        var status = stat()
        guard fstatat(parent.fd, leaf, &status, AT_SYMLINK_NOFOLLOW) == 0 else { throw Failure.fileChanged }
        return status
    }

    private func recheckParent(_ parent: Descriptor, coordinate: Coordinate) throws {
        let current = try openParent(coordinate, root: openRoot())
        guard Self.sameInode(try parent.status(), try current.status()) else { throw Failure.fileChanged }
    }

    private static func sameInode(_ left: stat, _ right: stat) -> Bool {
        left.st_dev == right.st_dev && left.st_ino == right.st_ino &&
            left.st_birthtimespec.tv_sec == right.st_birthtimespec.tv_sec &&
            left.st_birthtimespec.tv_nsec == right.st_birthtimespec.tv_nsec
    }

    private func pinFile(_ coordinate: Coordinate, _ parent: Descriptor, _ expected: FileVersion, flags: Int32) throws -> Descriptor {
        try verifyFile(coordinate, parent, expected)
        let fd = openat(parent.fd, coordinate.leaf, flags | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw Failure.pathUnavailable }
        let pinned = Descriptor(fd)
        guard FileVersion(try pinned.status()) == expected else { throw Failure.fileChanged }
        return pinned
    }

    private func verifyFile(_ coordinate: Coordinate, _ parent: Descriptor, _ expected: FileVersion) throws {
        guard expected.isRegular, expected.device == device else { throw Failure.unsafePath }
        try recheckParent(parent, coordinate: coordinate)
        guard FileVersion(try Self.status(parent, coordinate.leaf)) == expected else { throw Failure.fileChanged }
    }

    /// Capture exact local versions before the preview is presented. Entries
    /// that vanish, hit a link/mount boundary or change during scanning do not
    /// become evidence of absence; the view marks that scan incomplete.
    public func previewVersions(_ entries: [String: FileSyncPlanner.Entry]) throws -> [String: FileVersion] {
        let root = try openRoot()
        var versions: [String: FileVersion] = [:]
        var lastDirectory: [String]?
        var lastParent: Descriptor?
        for (path, entry) in entries.sorted(by: { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) }) {
            guard let coordinate = try? Coordinate(path) else { continue }
            if lastDirectory?.elementsEqual(coordinate.directories, by: { $0.utf8.elementsEqual($1.utf8) }) != true {
                lastDirectory = coordinate.directories
                lastParent = try? openParent(coordinate, root: root)
            }
            guard let parent = lastParent, let status = try? Self.status(parent, coordinate.leaf) else { continue }
            let version = FileVersion(status)
            guard version.device == device, version.isRegular, version.matchesEntry(entry) else { continue }
            versions[path] = version
        }
        try checkSelection()
        return versions
    }

    /// Only a directory created and held by AOM may be used for staging.
    /// Empty stage directories can be removed; never recursively clear one,
    /// because it may contain the only copy of a file waiting for recovery.
    fileprivate final class Stage: @unchecked Sendable {
        let parent: Descriptor
        let directory: Descriptor
        let name: String
        let url: URL

        init(parent: Descriptor, at base: URL, prefix: String) throws {
            self.parent = parent
            let name = prefix + UUID().uuidString
            self.name = name
            url = base.appendingPathComponent(name, isDirectory: true)
            guard mkdirat(parent.fd, name, mode_t(0o700)) == 0 else { throw Failure.privateStageUnavailable }
            let fd = openat(parent.fd, name, directoryFlags)
            guard fd >= 0 else { throw Failure.privateStageUnavailable }
            directory = Descriptor(fd)
            let status = try directory.status()
            guard status.st_uid == geteuid(), status.st_mode & 0o077 == 0,
                  sameInode(status, try RemoteSyncLocalRoot.status(parent, name)) else { throw Failure.privateStageUnavailable }
            // A 0700 directory can still inherit an ACL from a shared folder.
            // Remove only the staging directory's ACL, never a user file's.
            guard let emptyACL = acl_init(0) else { throw Failure.privateStageUnavailable }
            defer { _ = acl_free(UnsafeMutableRawPointer(emptyACL)) }
            if acl_set_fd_np(fd, emptyACL, ACL_TYPE_EXTENDED) != 0 && errno != ENOTSUP {
                throw Failure.privateStageUnavailable
            }
        }

        deinit {
            if let linked = try? RemoteSyncLocalRoot.status(parent, name),
               let held = try? directory.status(), sameInode(held, linked) {
                _ = unlinkat(parent.fd, name, AT_REMOVEDIR)
            }
        }

        func checkPath() throws {
            var linked = stat()
            guard lstat(url.path, &linked) == 0, linked.st_mode & S_IFMT == S_IFDIR,
                  sameInode(try directory.status(), linked) else { throw Failure.privateStageUnavailable }
        }

        func trashReference(for leaf: String, pinned: Descriptor, expected: FileVersion) throws -> URL {
            try checkPath()
            guard let stagedStatus = try? RemoteSyncLocalRoot.status(directory, leaf),
                  expected.matchesAfterRename(FileVersion(stagedStatus)) else {
                throw Failure.unverifiedTrashTarget(.stagedEntry)
            }
            let moved = FileVersion(stagedStatus)
            guard let held = try? pinned.status(), moved == FileVersion(held) else {
                throw Failure.unverifiedTrashTarget(.pinnedFile)
            }
            let staged = url.appendingPathComponent(leaf)
            guard let reference = (staged as NSURL).fileReferenceURL(),
                  let resolved = (reference as NSURL).filePathURL else {
                throw Failure.unverifiedTrashTarget(.fileReference)
            }
            // Foundation may spell a volume differently from the sync root
            // (for example /var versus /private/var). Approve the same held
            // directory and file, not a string-equivalent spelling.
            let fd = Darwin.open(resolved.deletingLastPathComponent().path, directoryFlags)
            guard fd >= 0 else { throw Failure.unverifiedTrashTarget(.resolvedParent) }
            let resolvedParent = Descriptor(fd)
            guard let actualDirectory = try? resolvedParent.status(),
                  let heldDirectory = try? directory.status(),
                  sameInode(actualDirectory, heldDirectory) else {
                throw Failure.unverifiedTrashTarget(.resolvedParent)
            }
            guard let resolvedStatus = try? RemoteSyncLocalRoot.status(resolvedParent, resolved.lastPathComponent),
                  moved == FileVersion(resolvedStatus),
                  let stillStaged = try? RemoteSyncLocalRoot.status(directory, leaf),
                  moved == FileVersion(stillStaged) else {
                throw Failure.unverifiedTrashTarget(.resolvedEntry)
            }
            return reference
        }

        func recoveryFailure(originalRelativePath: String) -> Failure {
            // Keep recovery usable across app restarts. The directory is at
            // the selected root; the note locates the file inside that root.
            let note = "Original location.txt"
            let fd = openat(directory.fd, note, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
            if fd >= 0 {
                let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                try? handle.write(contentsOf: Data("Original path in this sync folder:\n\(originalRelativePath)\n".utf8))
                try? handle.close()
            }
            return .recovery(directory.path() ?? url)
        }
    }

    public final class UploadSnapshot: @unchecked Sendable {
        fileprivate static let name = "contents"
        private let stage: Stage
        public let file: URL

        fileprivate init(stage: Stage) {
            self.stage = stage
            file = stage.url.appendingPathComponent(Self.name)
        }
        deinit { _ = unlinkat(stage.directory.fd, Self.name, 0) }
    }

    /// Copy bytes from the exact opened regular file, never from a reopened
    /// path after awaiting the network. A changed source publishes no upload.
    public func snapshotForUpload(_ relative: String, expected: FileVersion?) throws -> UploadSnapshot {
        guard let expected else { throw Failure.fileChanged }
        let coordinate = try Coordinate(relative)
        let parent = try openParent(coordinate, root: openRoot())
        let source = try pinFile(coordinate, parent, expected, flags: O_RDONLY)
        let scratch = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL
        let scratchFD = Darwin.open(scratch.path, Self.directoryFlags)
        guard scratchFD >= 0 else { throw Failure.privateStageUnavailable }
        let scratchHandle = Descriptor(scratchFD)
        let scratchStatus = try scratchHandle.status()
        guard scratchStatus.st_uid == geteuid(), scratchStatus.st_mode & 0o077 == 0 else { throw Failure.privateStageUnavailable }
        let stage = try Stage(parent: scratchHandle, at: scratch, prefix: "AOM-Remote-Upload-")
        let destFD = openat(stage.directory.fd, UploadSnapshot.name,
                            O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
        guard destFD >= 0 else { throw Failure.privateStageUnavailable }
        let destination = Descriptor(destFD)
        let snapshot = UploadSnapshot(stage: stage)
        try verifyFile(coordinate, parent, expected)
        try Self.copyBytes(from: source.fd, to: destination.fd, count: expected.size)
        let final = try source.status()
        guard FileVersion(final) == expected else { throw Failure.fileChanged }
        try verifyFile(coordinate, parent, expected)
        // sftp uses put -p. Preserve mtime and ordinary mode bits (but keep
        // the app's snapshot owner able to read it and never copy privileged bits).
        let times = [final.st_atimespec, final.st_mtimespec]
        guard fchmod(destination.fd, (expected.mode & 0o777) | 0o400) == 0,
              times.withUnsafeBufferPointer({ futimens(destination.fd, $0.baseAddress!) }) == 0 else {
            throw Failure.privateStageUnavailable
        }
        try stage.checkPath()
        return snapshot
    }

    private static func copyBytes(from source: Int32, to destination: Int32, count: Int64) throws {
        var remaining = count
        var bytes = [UInt8](repeating: 0, count: 256 * 1024)
        while remaining > 0 {
            try Task.checkCancellation()
            let requested = Int(min(Int64(bytes.count), remaining))
            let n = bytes.withUnsafeMutableBytes { Darwin.read(source, $0.baseAddress!, requested) }
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { throw n == 0 ? Failure.fileChanged : Failure.pathUnavailable }
            guard bytes.withUnsafeBytes({ AOMFileBytes.write(UnsafeRawBufferPointer(rebasing: $0.prefix(n)), to: destination) }) == nil else {
                throw Failure.privateStageUnavailable
            }
            remaining -= Int64(n)
        }
    }

    public func trashReviewedFile(_ relative: String, expected: FileVersion?) throws {
        try stageAndTrash(relative, expected: expected) {
            try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
        }
    }

    /// Move to a same-volume, private recovery directory before asking Finder
    /// to Trash. No path in the sync tree is passed directly to the Trash API.
    /// This also provides a small filesystem-only test seam, never a real Trash.
    func stageAndTrash(_ relative: String, expected: FileVersion?, trash: (URL) throws -> Void) throws {
        guard let expected else { throw Failure.fileChanged }
        let coordinate = try Coordinate(relative)
        let root = try openRoot()
        let parent = try openParent(coordinate, root: root)
        let pinned = try pinFile(coordinate, parent, expected, flags: O_EVTONLY)
        // An ID-based URL cannot pick a particular hard link by identity.
        guard expected.links == 1 else { throw Failure.unsafePath }
        let stage = try Stage(parent: root, at: folder, prefix: ".AOM Sync Recovery ")
        try verifyFile(coordinate, parent, expected)
        let leaf = coordinate.leaf
        guard renameatx_np(parent.fd, leaf, stage.directory.fd, leaf, UInt32(RENAME_EXCL)) == 0 else {
            // No fallback to unlink/copy/ordinary rename on an unsupported volume.
            throw Failure.privateStageUnavailable
        }
        var failure = Failure.trashRestored
        do {
            try recheckParent(parent, coordinate: coordinate)
            let reference = try stage.trashReference(for: leaf, pinned: pinned, expected: expected)
            try trash(reference)
            var remaining = stat()
            guard fstatat(stage.directory.fd, leaf, &remaining, AT_SYMLINK_NOFOLLOW) != 0,
                  errno == ENOENT else { throw Failure.trashRestored }
            return
        } catch let reason as Failure {
            failure = reason
        } catch {
            // Do not surface filesystem internals or retry a destructive op.
        }
        var remaining = stat()
        guard fstatat(stage.directory.fd, leaf, &remaining, AT_SYMLINK_NOFOLLOW) == 0 else {
            if errno == ENOENT { throw Failure.trashUnconfirmed }
            throw stage.recoveryFailure(originalRelativePath: relative)
        }
        if (try? recheckParent(parent, coordinate: coordinate)) != nil,
           renameatx_np(stage.directory.fd, leaf, parent.fd, leaf, UInt32(RENAME_EXCL)) == 0 {
            throw failure
        }
        throw stage.recoveryFailure(originalRelativePath: relative)
    }
}
