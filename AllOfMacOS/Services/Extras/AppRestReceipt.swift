import Darwin
import Foundation

/// A crash guard gets a random handle, never a caller-supplied process list.
/// Its receipt is outside Home, in a private directory under Darwin's own
/// per-user runtime directory (not an environment-supplied TMPDIR). No key,
/// application names or paths are stored; only AOM's own PID births/actions.
struct AppRestReceiptStore {
    let base: URL
    static let directoryName = "com.kyw.allofmacos.app-rest"
    private static let maxBytes = 1 << 20

    static var system: Self? {
        let key = Int32(_CS_DARWIN_USER_DIR)
        let length = confstr(key, nil, 0)
        guard length > 1, length <= 16_384 else { return nil }
        var path = [CChar](repeating: 0, count: length)
        guard path.withUnsafeMutableBufferPointer({ confstr(key, $0.baseAddress, $0.count) }) == length else { return nil }
        return Self(base: URL(fileURLWithPath: String(cString: path), isDirectory: true))
    }

    private struct Envelope: Codable {
        let version: Int
        let id: String
        let owner: AppRestProcess
        let entries: [AppRestRecovery.Entry]
    }

    private enum Failure: Error { case unavailable }

    /// Held by AOM until normal disarm or a replacement guard is running.
    /// Closing this object's FD alone doesn't delete the crash receipt.
    final class Armed {
        let id: String, plan: String
        private let folder: FileHandle
        private let device: dev_t, inode: ino_t

        fileprivate init(id: String, plan: String, folder: FileHandle, info: stat) {
            self.id = id; self.plan = plan; self.folder = folder
            device = info.st_dev; inode = info.st_ino
        }

        var isPresent: Bool {
            var info = stat()
            return fstatat(folder.fileDescriptor, id, &info, AT_SYMLINK_NOFOLLOW) == 0
                && info.st_dev == device && info.st_ino == inode && AppRestReceiptStore.valid(info)
        }

        func discard() {
            guard isPresent else { return }
            let dir = folder.fileDescriptor, claim = ".discard-" + UUID().uuidString
            guard renameatx_np(dir, id, dir, claim, UInt32(RENAME_EXCL)) == 0 else { return }
            var info = stat()
            if fstatat(dir, claim, &info, AT_SYMLINK_NOFOLLOW) == 0,
               info.st_dev == device, info.st_ino == inode, AppRestReceiptStore.valid(info) {
                _ = unlinkat(dir, claim, 0)
            } else {
                // A name changed between the check and the rename. Never delete
                // the replacement or overwrite another name restoring it.
                _ = renameatx_np(dir, claim, dir, id, UInt32(RENAME_EXCL))
            }
        }
    }

    static var ownProcess: AppRestProcess? {
        guard let bsd = PaletteProcesses.bsd(getpid()), bsd.uid == geteuid(), bsd.started != 0 else { return nil }
        return AppRestProcess(pid: getpid(), started: bsd.started)
    }

    /// An unreadable but still live owner isn't permission to recover.
    static func ownerGone(_ owner: AppRestProcess) -> Bool {
        guard owner.pid > 1, owner.started > 0 else { return false }
        if let bsd = PaletteProcesses.bsd(owner.pid) { return bsd.zombie || (bsd.started > 0 && bsd.started != owner.started) }
        return kill(owner.pid, 0) < 0 && errno == ESRCH
    }

    /// Only the detached helper calls this. Closing the parent's pipe during
    /// exit can precede its observable zombie/dead state. Never take a timeout
    /// (or an unreadable live BSD record) as permission to restore a process.
    static func waitForOwnerExit(_ owner: AppRestProcess,
                                 gone: (AppRestProcess) -> Bool = AppRestReceiptStore.ownerGone,
                                 now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
                                 pause: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }) -> Bool {
        let deadline = now() + 2
        var delay = 0.01
        for _ in 0..<24 {
            if gone(owner) { return true }
            let remaining = deadline - now()
            guard remaining > 0 else { return false }
            pause(min(delay, remaining))
            delay = min(0.2, delay * 2)
        }
        return gone(owner)
    }

    func arm(_ plan: String, owner: AppRestProcess) throws -> Armed {
        guard owner.pid > 1, owner.started > 0, let entries = AppRestRecovery.entries(in: plan),
              let folder = directory(create: true) else { throw Failure.unavailable }
        let id = UUID().uuidString
        let data = try JSONEncoder().encode(Envelope(version: 1, id: id, owner: owner, entries: entries))
        guard data.count <= Self.maxBytes else { throw Failure.unavailable }
        let fd = openat(folder.fileDescriptor, id, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, mode_t(0o600))
        guard fd >= 0 else { throw Failure.unavailable }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var created = stat()
        guard fstat(fd, &created) == 0 else { throw Failure.unavailable }
        do {
            // A process crash does not discard the kernel's page cache. A
            // reboot needs no recovery (there are no suspended processes).
            try handle.write(contentsOf: data)
            var info = stat()
            guard fstat(fd, &info) == 0, Self.valid(info), info.st_size == Int64(data.count) else { throw Failure.unavailable }
            let armed = Armed(id: id, plan: plan, folder: folder, info: info)
            guard armed.isPresent else { throw Failure.unavailable }
            return armed
        } catch {
            var current = stat()
            if fstatat(folder.fileDescriptor, id, &current, AT_SYMLINK_NOFOLLOW) == 0,
               current.st_dev == created.st_dev, current.st_ino == created.st_ino {
                _ = unlinkat(folder.fileDescriptor, id, 0)
            }
            throw error
        }
    }

    /// The only entry reachable from a freshly launched copy. A path or
    /// inline JSON is not a handle. Check the original parent before the
    /// exclusive claim, so neither an early call nor a replay can wake apps.
    func consume(_ id: String, ownerGone: (AppRestProcess) -> Bool = AppRestReceiptStore.ownerGone,
                 restore: ([AppRestRecovery.Entry]) -> Void = { AppRestRecovery.restore($0) }) -> Bool {
        guard UUID(uuidString: id)?.uuidString == id, let folder = directory(create: false) else { return false }
        let dir = folder.fileDescriptor
        defer { try? folder.close() }
        let fd = openat(dir, id, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return false }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var held = stat()
        guard fstat(fd, &held) == 0, Self.valid(held),
              let bytes = try? handle.read(upToCount: Int(held.st_size) + 1), bytes.count == Int(held.st_size),
              let envelope = try? JSONDecoder().decode(Envelope.self, from: bytes),
              envelope.version == 1, envelope.id == id, envelope.owner.pid > 1, envelope.owner.started > 0,
              AppRestRecovery.valid(envelope.entries), ownerGone(envelope.owner) else { return false }

        let claim = ".claimed-" + id
        guard renameatx_np(dir, id, dir, claim, UInt32(RENAME_EXCL)) == 0 else { return false }
        var claimed = stat()
        guard fstatat(dir, claim, &claimed, AT_SYMLINK_NOFOLLOW) == 0, Self.valid(claimed),
              claimed.st_dev == held.st_dev, claimed.st_ino == held.st_ino, claimed.st_size == held.st_size,
              claimed.st_mtimespec.tv_sec == held.st_mtimespec.tv_sec,
              claimed.st_mtimespec.tv_nsec == held.st_mtimespec.tv_nsec else {
            _ = renameatx_np(dir, claim, dir, id, UInt32(RENAME_EXCL))
            return false
        }
        defer { _ = unlinkat(dir, claim, 0) }
        restore(envelope.entries)
        return true
    }

    private static func valid(_ info: stat) -> Bool {
        info.st_uid == geteuid() && info.st_mode & S_IFMT == S_IFREG && info.st_mode & 0o7777 == 0o600
            && info.st_nlink == 1 && info.st_size > 0 && info.st_size <= Int64(maxBytes)
    }

    private func directory(create: Bool) -> FileHandle? {
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        var path = base.path
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        let parent = open(path, flags)
        guard parent >= 0 else { return nil }
        defer { close(parent) }
        var info = stat()
        guard fstat(parent, &info) == 0, info.st_uid == geteuid(), info.st_mode & S_IFMT == S_IFDIR,
              info.st_mode & 0o022 == 0 else { return nil }
        let name = Self.directoryName
        if create, mkdirat(parent, name, 0o700) != 0, errno != EEXIST { return nil }
        let fd = openat(parent, name, flags)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_mode & S_IFMT == S_IFDIR,
              info.st_mode & 0o7777 == 0o700 else { return nil }
        return handle
    }
}
