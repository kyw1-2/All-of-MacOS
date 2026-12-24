import Foundation

/// Bytes into an open file, for the archives and the server sync.
enum AOMFileBytes {
    /// All of `bytes`, straight from the buffer with write(2): no copy of each
    /// piece. Nil once they are written, else the reason: a full disk or a
    /// drive that is gone is an answer here, not an exception.
    static func write(_ bytes: UnsafeRawBufferPointer, to descriptor: Int32) -> String? {
        var offset = 0
        while offset < bytes.count {
            let written = Darwin.write(descriptor, bytes.baseAddress! + offset, bytes.count - offset)
            if written < 0, errno == EINTR { continue }
            guard written > 0 else { return String(cString: strerror(errno)) }
            offset += written
        }
        return nil
    }
}

/// What tells an item from another one put in its place. Beside the bytes, so
/// that the archive preview, which compiles these files itself, has it too.
public enum AOMFileIdentity {
    /// Device and inode, type and modification time of any item (folders too).
    public static func any(_ url: URL) -> String? {
        var status = stat()
        guard lstat(url.path, &status) == 0 else { return nil }
        return "\(status.st_dev):\(status.st_ino):\(status.st_mode & S_IFMT):\(status.st_mtimespec.tv_sec).\(status.st_mtimespec.tv_nsec)"
    }
}

/// An item's extended attributes, for the archive preview as well.
public enum AOMFileAttribute {
    /// Reads an extended attribute without following a symbolic link.
    public static func read(_ name: String, at path: String, limit: Int = 64 * 1024) -> Data? {
        let length = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
        guard length > 0, length <= limit else { return nil }
        var data = Data(count: length)
        let read = data.withUnsafeMutableBytes { buffer in
            getxattr(path, name, buffer.baseAddress, length, 0, XATTR_NOFOLLOW)
        }
        guard read > 0 else { return nil }
        return data.prefix(read)
    }

    @discardableResult
    public static func write(_ name: String, _ data: Data, at path: String) -> Bool {
        data.withUnsafeBytes { buffer in
            setxattr(path, name, buffer.baseAddress, data.count, 0, XATTR_NOFOLLOW) == 0
        }
    }
}
