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
