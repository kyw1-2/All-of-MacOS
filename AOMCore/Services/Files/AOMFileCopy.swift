import Darwin
import Foundation

/// 9.3 (U1): copies an item as Finder does — a clone on the same APFS disk, else
/// every byte; the dates, permissions, tags and other attributes with it, a link
/// as a link — and says how much of it is there. It stops inside a big file.
/// FileManager's copy does the same work, but is silent until it is over.
public enum AOMFileCopy {
    /// What `copyfile` is told and tells while it runs.
    private final class Watch {
        let isCancelled: () -> Bool
        let copied: (Int64) -> Void
        /// What was said of the file it is at.
        var told: Int64 = 0
        var isStopped = false
        var failed: (path: String, code: Int32)?

        init(isCancelled: @escaping () -> Bool, copied: @escaping (Int64) -> Void) {
            self.isCancelled = isCancelled
            self.copied = copied
        }

        func reached(_ bytes: Int64) {
            guard bytes > told else { return }
            copied(bytes - told)
            told = bytes
        }

        /// A file is there: a clone comes with all its bytes at once.
        func finished(_ info: stat) {
            if info.st_mode & S_IFMT == S_IFREG { reached(Int64(info.st_size)) }
        }
    }

    /// `copied` hears the bytes of the files since it last did; all of them add
    /// up to `size(of:)`. What was made before a stop or an error is the
    /// caller's to remove.
    public static func item(at source: URL, to destination: URL, isCancelled: () -> Bool = { false },
                            copied: (Int64) -> Void = { _ in }) throws {
        try item(at: source, to: destination, COPYFILE_CLONE | COPYFILE_ACL, isCancelled: isCancelled, copied: copied)
    }

    /// The bytes of the files in it, or its own.
    public static func size(of source: URL, isCancelled: () -> Bool = { false }) throws -> Int64 {
        let path = strdup(source.path)
        defer { free(path) }
        var paths = [path, nil]
        guard let tree = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR, nil) else { throw error(errno, source.path) }
        defer { fts_close(tree) }
        var bytes: Int64 = 0
        while let entry = fts_read(tree) {
            if isCancelled() { throw CancellationError() }
            if Int32(entry.pointee.fts_info) == FTS_F { bytes += Int64(entry.pointee.fts_statp.pointee.st_size) }
        }
        return bytes
    }

    /// What `copyfile` does where a disk can't clone.
    static let everyByte = COPYFILE_ALL | COPYFILE_EXCL | COPYFILE_NOFOLLOW_SRC

    static func item(at source: URL, to destination: URL, _ way: Int32, isCancelled: () -> Bool, copied: (Int64) -> Void) throws {
        if isCancelled() { throw CancellationError() }
        var from = stat(), there = stat()
        guard lstat(source.path, &from) == 0 else { throw error(errno, source.path) }
        // copyfile puts an item inside a folder of that name.
        guard lstat(destination.path, &there) != 0 else { throw error(EEXIST, destination.path) }
        guard let state = copyfile_state_alloc() else { throw error(ENOMEM, source.path) }
        defer { copyfile_state_free(state) }
        let flags = from.st_mode & S_IFMT == S_IFDIR ? way | COPYFILE_RECURSIVE : way
        try withoutActuallyEscaping(isCancelled) { isCancelled in
            try withoutActuallyEscaping(copied) { copied in
                let watch = Watch(isCancelled: isCancelled, copied: copied)
                let code: Int32 = withExtendedLifetime(watch) {
                    copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(heard, to: UnsafeRawPointer.self))
                    copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), Unmanaged.passUnretained(watch).toOpaque())
                    return copyfile(source.path, destination.path, state, copyfile_flags_t(flags)) == 0 ? 0 : errno
                }
                if watch.isStopped { throw CancellationError() }
                if let failed = watch.failed { throw error(failed.code, failed.path) }
                guard code == 0 else { throw error(code, source.path) }
                watch.finished(from)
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
            watch.reached(written)
        } else if what == COPYFILE_RECURSE_FILE, stage == COPYFILE_START {
            watch.told = 0
        } else if what == COPYFILE_RECURSE_FILE, stage == COPYFILE_FINISH, let source {
            var info = stat()
            if lstat(source, &info) == 0 { watch.finished(info) }
        }
        guard watch.isCancelled() else { return COPYFILE_CONTINUE }
        watch.isStopped = true
        return COPYFILE_QUIT
    }

    /// A move between volumes deletes the source only after its published
    /// copy has identical bytes and directory entries. Metadata alone cannot
    /// demonstrate that, especially on disks that round modification times.
    /// Never follow a link, cross a mount point, open a pipe, or accept a
    /// partial listing. A caller can still stop during a large verification.
    static func verifyContents(of source: URL, and destination: URL, isCancelled: () -> Bool) throws -> Bool {
        guard let firstRoot = AOMFileSlot.stamp(source.path), let secondRoot = AOMFileSlot.stamp(destination.path) else { return false }
        var pending = [(source, destination)]
        let fm = FileManager.default

        func sameObservation(_ file: URL, _ version: AOMFileSlot.Stamp) -> Bool {
            AOMFileSlot.stamp(file.path) == version
        }
        func opened(_ file: URL, _ expected: AOMFileSlot.Stamp) throws -> FileHandle {
            let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { throw error(errno, file.path) }
            var actual = stat()
            guard fstat(fd, &actual) == 0, actual.st_mode & S_IFMT == S_IFREG, AOMFileSlot.Stamp(actual) == expected else {
                Darwin.close(fd)
                throw CocoaError(.fileReadUnknown)
            }
            return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        }
        func compareRegular(_ a: URL, _ b: URL, _ av: AOMFileSlot.Stamp, _ bv: AOMFileSlot.Stamp) throws -> Bool {
            guard av.size == bv.size else { return false }
            let x = try opened(a, av)
            defer { try? x.close() }
            let y = try opened(b, bv)
            defer { try? y.close() }
            var total: Int64 = 0
            while true {
                if isCancelled() { throw CancellationError() }
                let next = try autoreleasepool { () throws -> (equal: Bool, count: Int64) in
                    let one = try x.read(upToCount: 1 << 20) ?? Data()
                    let two = try y.read(upToCount: 1 << 20) ?? Data()
                    return (one == two, Int64(one.count))
                }
                if !next.equal { return false }
                if next.count == 0 { break }
                let read = total.addingReportingOverflow(next.count)
                guard !read.overflow, read.partialValue <= av.size else { return false }
                total = read.partialValue
            }
            var afterA = stat(), afterB = stat()
            return total == av.size && fstat(x.fileDescriptor, &afterA) == 0 && fstat(y.fileDescriptor, &afterB) == 0
                && AOMFileSlot.Stamp(afterA) == av && AOMFileSlot.Stamp(afterB) == bv
        }

        while let (a, b) = pending.popLast() {
            if isCancelled() { throw CancellationError() }
            guard let av = AOMFileSlot.stamp(a.path), let bv = AOMFileSlot.stamp(b.path), av.kind == bv.kind,
                  av.device == firstRoot.device, bv.device == secondRoot.device else { return false }
            switch av.kind {
            case S_IFREG:
                guard try compareRegular(a, b, av, bv) else { return false }
            case S_IFLNK:
                let x = try fm.destinationOfSymbolicLink(atPath: a.path), y = try fm.destinationOfSymbolicLink(atPath: b.path)
                guard x.utf8.elementsEqual(y.utf8) else { return false }
            case S_IFDIR:
                let left = try fm.contentsOfDirectory(at: a, includingPropertiesForKeys: nil, options: [])
                let right = try fm.contentsOfDirectory(at: b, includingPropertiesForKeys: nil, options: [])
                guard left.count == right.count else { return false }
                // String equality folds equivalent Unicode spellings. A
                // volume that holds both distinct aliases cannot be mapped
                // safely to a normalized destination, so refuse ambiguity.
                let leftNames = Set(left.map(\.lastPathComponent))
                let rightNames = Dictionary(grouping: right, by: \.lastPathComponent)
                guard leftNames.count == left.count, rightNames.count == right.count else { return false }
                for item in left {
                    guard let match = rightNames[item.lastPathComponent]?.first else { return false }
                    pending.append((item, match))
                }
            default: return false
            }
            guard sameObservation(a, av), sameObservation(b, bv) else { return false }
        }
        return true
    }

    /// Gives an item a name nothing has. False: the name is on another disk, so
    /// the item has to be copied there.
    static func rename(_ source: URL, to destination: URL) throws -> Bool {
        if renamex_np(source.path, destination.path, UInt32(RENAME_EXCL)) == 0 { return true }
        if errno == EXDEV { return false }
        // It says why in macOS's words, or knows a way on a disk that can't
        // rename like this.
        try FileManager.default.moveItem(at: source, to: destination)
        return true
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
