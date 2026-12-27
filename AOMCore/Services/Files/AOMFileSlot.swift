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
        return Stamp(device: info.st_dev, file: UInt64(info.st_ino), size: Int64(info.st_size),
                     seconds: info.st_mtimespec.tv_sec, nanoseconds: info.st_mtimespec.tv_nsec)
    }

    /// A hidden name on the same disk, for the file while it is written.
    public func staged() -> URL {
        url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString.prefix(8)).partial")
    }

    /// Gives the finished file its name.
    public func publish(_ staged: URL) throws {
        let name = url.lastPathComponent
        guard let stamp else {
            do { try Self.nameNew(staged.path, url.path) } catch let error as POSIXError where error.code == .EEXIST { throw Failure.changed(name) }
            return
        }
        // Gone by now is no reason to stop: the name is free then.
        if let now = Self.stamp(url.path), now != stamp { throw Failure.changed(name) }
        guard rename(staged.path, url.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    /// Gives an item a name that nothing has; EEXIST where something does. A
    /// disk without that kind of rename (exFAT, some servers) has the name taken
    /// by an empty file of our own first, which nobody else can make then.
    public static func nameNew(_ from: String, _ to: String) throws {
        if renamex_np(from, to, UInt32(RENAME_EXCL)) == 0 { return }
        guard errno == ENOTSUP || errno == EINVAL else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let held = open(to, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0o600)
        guard held >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        close(held)
        var now = stat()
        guard lstat(to, &now) == 0, now.st_size == 0 else { throw POSIXError(.EEXIST) }
        guard rename(from, to) == 0 else {
            let code = errno
            unlink(to)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
    }
}
