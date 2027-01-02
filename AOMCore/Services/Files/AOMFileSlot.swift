import Darwin
import Foundation

/// 9.6.2: the place a file that is being made will have, as it was when that
/// place was chosen. The file is written beside it and gets the name when it is
/// complete: a file somebody else put there meanwhile is never written over,
/// and one that was to be replaced is replaced only while it is still the same.
public struct AOMFileSlot: Equatable, Sendable {
    public enum Failure: LocalizedError, Equatable {
        case changed(String)

        public var errorDescription: String? {
            switch self {
            case .changed(let name): "“\(name)” was made or changed by something else meanwhile, so it was left as it is. Save under another name."
            }
        }
    }

    struct Stamp: Equatable, Sendable {
        let device: Int32
        let file: UInt64
        let size: Int64
        let seconds: Int
        let nanoseconds: Int
        let kind: mode_t
        let changedSeconds: Int
        let changedNanos: Int

        init(device: Int32, file: UInt64, size: Int64, seconds: Int, nanoseconds: Int,
             kind: mode_t = 0, changedSeconds: Int = 0, changedNanos: Int = 0) {
            (self.device, self.file, self.size, self.seconds, self.nanoseconds) = (device, file, size, seconds, nanoseconds)
            (self.kind, self.changedSeconds, self.changedNanos) = (kind, changedSeconds, changedNanos)
        }

        init(_ info: stat) {
            self.init(device: info.st_dev, file: UInt64(info.st_ino), size: Int64(info.st_size),
                      seconds: info.st_mtimespec.tv_sec, nanoseconds: info.st_mtimespec.tv_nsec,
                      kind: info.st_mode & S_IFMT, changedSeconds: info.st_ctimespec.tv_sec,
                      changedNanos: info.st_ctimespec.tv_nsec)
        }

        /// The same item under its new name. Some network disks number a file
        /// by its name, so a rename alone changes the number there.
        func isCopy(_ before: Stamp) -> Bool {
            kind == before.kind && size == before.size
                && (file == before.file || (seconds, nanoseconds) == (before.seconds, before.nanoseconds))
        }
    }

    public let url: URL
    let stamp: Stamp?

    public init(_ url: URL) {
        self.url = url
        stamp = Self.stamp(url.path)
    }

    static func stamp(_ path: String) -> Stamp? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        // Restoring an old mtime (or replacing a leaf with a different kind)
        // does not make it the version the user agreed to replace.
        return Stamp(info)
    }

    /// A hidden name on the same disk, for the file while it is written.
    public func staged() -> URL {
        url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).partial")
    }

    /// Gives the finished file its name.
    public func publish(_ staged: URL) throws {
        let name = url.lastPathComponent
        // A previously occupied name that disappeared is a new destination too.
        // Never fall through to a replacing rename after a failed lookup.
        let current = Self.stamp(url.path)
        guard let stamp, let current else {
            do { try Self.nameNew(staged.path, url.path) } catch let error as POSIXError where error.code == .EEXIST { throw Failure.changed(name) }
            return
        }
        guard current == stamp else { throw Failure.changed(name) }
        guard rename(staged.path, url.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    /// Prefer an atomic no-replace move. For volumes without RENAME_EXCL use
    /// Foundation's non-replacing move, including for directories. An empty
    /// file at the destination is not proof that we own it, even on failure.
    public static func nameNew(_ from: String, _ to: String) throws {
        if renamex_np(from, to, UInt32(RENAME_EXCL)) == 0 { return }
        let code = errno
        guard code == ENOTSUP || code == EINVAL else { throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }
        try moveWithoutReplacing(from, to)
    }

    static func moveWithoutReplacing(_ from: String, _ to: String) throws {
        do {
            try FileManager.default.moveItem(atPath: from, toPath: to)
        } catch let error as CocoaError where error.code == .fileWriteFileExists {
            throw POSIXError(.EEXIST)
        }
    }
}
