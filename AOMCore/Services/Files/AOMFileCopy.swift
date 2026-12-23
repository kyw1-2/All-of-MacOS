import Darwin
import Foundation

/// 9.3 (U1): copies an item as Finder does — a clone on the same APFS disk, else
/// every byte; the dates, permissions, tags and other attributes with it, a link
/// as a link — and says how much it wrote. It stops inside a big file.
/// FileManager's copy does the same work, but is silent until it is over.
public enum AOMFileCopy {
    /// What `copyfile` is told and tells while it runs.
    private final class Watch {
        let isCancelled: () -> Bool
        let wrote: (Int64) -> Void
        /// What was said of the file it is at.
        var told: Int64 = 0
        var isStopped = false
        var failed: (path: String, code: Int32)?

        init(isCancelled: @escaping () -> Bool, wrote: @escaping (Int64) -> Void) {
            self.isCancelled = isCancelled
            self.wrote = wrote
        }
    }

    /// `wrote` hears the bytes written since it last did; a clone writes none.
    /// What was made before a stop or an error is the caller's to remove.
    public static func item(at source: URL, to destination: URL, isCancelled: () -> Bool = { false },
                            wrote: (Int64) -> Void = { _ in }) throws {
        try item(at: source, to: destination, COPYFILE_CLONE | COPYFILE_ACL, isCancelled: isCancelled, wrote: wrote)
    }

    /// What `copyfile` does where a disk can't clone.
    static let everyByte = COPYFILE_ALL | COPYFILE_EXCL | COPYFILE_NOFOLLOW_SRC

    static func item(at source: URL, to destination: URL, _ way: Int32, isCancelled: () -> Bool, wrote: (Int64) -> Void) throws {
        if isCancelled() { throw CancellationError() }
        var from = stat(), there = stat()
        guard lstat(source.path, &from) == 0 else { throw error(errno, source.path) }
        // copyfile puts an item inside a folder of that name.
        guard lstat(destination.path, &there) != 0 else { throw error(EEXIST, destination.path) }
        guard let state = copyfile_state_alloc() else { throw error(ENOMEM, source.path) }
        defer { copyfile_state_free(state) }
        let flags = from.st_mode & S_IFMT == S_IFDIR ? way | COPYFILE_RECURSIVE : way
        try withoutActuallyEscaping(isCancelled) { isCancelled in
            try withoutActuallyEscaping(wrote) { wrote in
                let watch = Watch(isCancelled: isCancelled, wrote: wrote)
                let code: Int32 = withExtendedLifetime(watch) {
                    copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(heard, to: UnsafeRawPointer.self))
                    copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), Unmanaged.passUnretained(watch).toOpaque())
                    return copyfile(source.path, destination.path, state, copyfile_flags_t(flags)) == 0 ? 0 : errno
                }
                if watch.isStopped { throw CancellationError() }
                if let failed = watch.failed { throw error(failed.code, failed.path) }
                guard code == 0 else { throw error(code, source.path) }
            }
        }
    }

    private static let heard: copyfile_callback_t = { what, stage, state, source, _, context in
        guard let context else { return COPYFILE_CONTINUE }
        let watch = Unmanaged<Watch>.fromOpaque(context).takeUnretainedValue()
        if stage == COPYFILE_ERR {
            // The first item that can't be copied ends it, by its own name.
            if watch.failed == nil, let source { watch.failed = (String(cString: source), errno) }
            return COPYFILE_QUIT
        }
        if what == COPYFILE_COPY_DATA, stage == COPYFILE_PROGRESS {
            var written: off_t = 0
            copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &written)
            watch.wrote(written - watch.told)
            watch.told = written
        } else if what == COPYFILE_RECURSE_FILE, stage == COPYFILE_START {
            watch.told = 0
        }
        guard watch.isCancelled() else { return COPYFILE_CONTINUE }
        watch.isStopped = true
        return COPYFILE_QUIT
    }

    /// In the words macOS has for it.
    static func error(_ code: Int32, _ path: String) -> Error {
        let reason = NSError(domain: NSPOSIXErrorDomain, code: Int(code))
        let known: CocoaError.Code? = switch code {
        case ENOSPC, EDQUOT: .fileWriteOutOfSpace
        case EROFS: .fileWriteVolumeReadOnly
        case EACCES, EPERM: access(path, R_OK) == 0 ? .fileWriteNoPermission : .fileReadNoPermission
        case ENOENT: .fileReadNoSuchFile
        case EEXIST: .fileWriteFileExists
        default: nil
        }
        guard let known else { return reason }
        return CocoaError(known, userInfo: [NSFilePathErrorKey: path, NSUnderlyingErrorKey: reason])
    }
}
