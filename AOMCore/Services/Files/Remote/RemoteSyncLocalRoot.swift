import Darwin
import Foundation

/// Local counterpart to RemotePath's wire/listing validation. Pin the selected
/// directory at preview, reject links in its descendants, and recheck directly
/// before each local operation. A missing path component is allowed only for
/// downloads; a dangling symlink is not a missing component.
public struct RemoteSyncLocalRoot: Sendable {
    public enum Failure: LocalizedError {
        case rootChanged, contextChanged, unsafePath, pathUnavailable, fileChanged

        public var errorDescription: String? {
            switch self {
            case .rootChanged: "The local sync folder changed. Choose it again and preview before syncing."
            case .contextChanged: "The sync folders or settings changed. Compare again before syncing."
            case .unsafePath: "Skipped an unsafe local sync path."
            case .pathUnavailable: "The local sync file or folder isn't available."
            case .fileChanged: "The local file changed after the preview. Compare again before syncing."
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
        for path in paths {
            for prefix in prefixes(path) {
                let coordinate = key(prefix)
                if let seen = spellings[coordinate] {
                    if !seen.utf8.elementsEqual(prefix.utf8) { collisions.insert(coordinate) }
                } else {
                    spellings[coordinate] = prefix
                }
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
        let parts = relativePath.split(separator: "/")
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
        guard resolved.path == url.standardizedFileURL.path, resolved.path.hasPrefix(prefix),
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
    public func commitDownload(_ stagedFile: URL, relativePath: String, expected: FileSyncPlanner.Entry?) throws {
        _ = try matchingFile(relativePath, expected: expected)
        guard let relative = RemotePath.syncRelativePath(relativePath) else { throw Failure.unsafePath }
        let parts = relative.split(separator: "/").map(String.init)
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
        }
        let destination = try matchingFile(relativePath, expected: expected)
        var currentParent = stat(), heldParent = stat()
        guard lstat(destination.deletingLastPathComponent().path, &currentParent) == 0,
              fstat(directory, &heldParent) == 0, currentParent.st_mode & S_IFMT == S_IFDIR,
              currentParent.st_dev == heldParent.st_dev, currentParent.st_ino == heldParent.st_ino else {
            throw Failure.unsafePath
        }
        if expected != nil {
            var pathFile = stat(), heldFile = stat()
            guard lstat(destination.path, &pathFile) == 0,
                  fstatat(directory, leaf, &heldFile, AT_SYMLINK_NOFOLLOW) == 0,
                  heldFile.st_mode & S_IFMT == S_IFREG,
                  pathFile.st_dev == heldFile.st_dev, pathFile.st_ino == heldFile.st_ino else {
                throw Failure.fileChanged
            }
        }
        var status = stat()
        guard lstat(stagedFile.path, &status) == 0, status.st_mode & S_IFMT == S_IFREG,
              status.st_dev == device else { throw Failure.pathUnavailable }
        let statusCode = expected == nil
            ? renameatx_np(AT_FDCWD, stagedFile.path, directory, leaf, UInt32(RENAME_EXCL))
            : renameat(AT_FDCWD, stagedFile.path, directory, leaf)
        guard statusCode == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}
