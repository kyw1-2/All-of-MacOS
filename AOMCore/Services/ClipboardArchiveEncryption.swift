import CryptoKit
import Darwin
import Foundation
import Security

/// The history payload is authenticated and encrypted. Its key lives in a
/// 0600 file under Application Support/AllOfMacOS/Keys (8.17; it was in the
/// login Keychain), never in the archive itself or in UserDefaults.
public enum ClipboardArchiveEncryption {
    private static let service = "com.kyw.allofmacos.clipboard-history"
    private static let account = "history-v2-aes256"
    private static let keyLock = NSRecursiveLock()
    private static var cachedKey: SymmetricKey?

    public enum Failure: LocalizedError {
        case keychain(OSStatus), invalidKey, missingKey
        public var errorDescription: String? {
            switch self {
            case .keychain: return "macOS didn't hand over the clipboard key from the login Keychain this time. Your saved history is kept; AOM asks again at the next launch."
            case .invalidKey, .missingKey: return "The clipboard encryption key is unavailable. Your saved history has been preserved."
            }
        }
    }

    /// Bytes `encrypt` adds: the 12-byte nonce and the 16-byte tag of a
    /// combined AES-GCM box (7.29: a blob's payload size without opening it).
    public static let overhead = 28

    public static func encrypt(_ data: Data) throws -> Data {
        let key = try loadKey(createIfMissing: true)
        guard let sealed = try AES.GCM.seal(data, using: key).combined else { throw Failure.invalidKey }
        return sealed
    }

    public static func decrypt(_ data: Data) throws -> Data {
        let key = try loadKey(createIfMissing: false)
        return try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key)
    }

    /// 8.17: the key lives in a file only this user can read, beside AOM's
    /// other data, instead of the login Keychain. The Keychain item's access
    /// list was tied to each build's code hash (AOM is signed with its own
    /// certificate, without a Team ID), so every update asked for the login
    /// password before the history could open. The history never leaves the
    /// Mac either way. The first launch of this build copies the old Keychain
    /// key into the file (macOS asks that one last time); later updates read
    /// the file and ask nothing.
    public static var keyFile: URL {
        AOMSupportDirectory.resolve("Keys", preview: AOMUIPreview.directory, testName: "Keys")
            .appendingPathComponent("clipboard-history.key", isDirectory: false)
    }

    /// Where a key comes from, in order: the file, then (once) the old
    /// Keychain item, then a new key. Injected by the tests.
    struct KeySources {
        var readFile: () throws -> Data?
        /// Writes only if no file exists; returns the bytes now in the file.
        var createFile: (Data) throws -> Data
        var readKeychain: () -> (OSStatus, Data?)
    }

    static var sources = KeySources(
        readFile: { try readKeyFile(at: keyFile) },
        createFile: { try createKeyFile(at: keyFile, data: $0) },
        readKeychain: {
            // 9.3.1: a test or a UI preview has a key folder of its own. It asked
            // for the person's old key too, with macOS's password question on
            // their Mac, and left a copy of it under the temporary folder.
            guard !AOMSupportDirectory.isRunningTests, !AOMUIPreview.isActive else { return (errSecItemNotFound, nil) }
            return AOMKeychain(service: service).read(account)
        })

    private static func loadKey(createIfMissing: Bool) throws -> SymmetricKey {
        keyLock.lock()
        defer { keyLock.unlock() }
        if let cachedKey { return cachedKey }
        let key = try resolveKey(createIfMissing: createIfMissing, sources: sources)
        cachedKey = key
        return key
    }

    static func resolveKey(createIfMissing: Bool, sources: KeySources) throws -> SymmetricKey {
        if let data = try sources.readFile() {
            guard data.count == 32 else { throw Failure.invalidKey }
            return SymmetricKey(data: data)
        }
        let (status, stored) = sources.readKeychain()
        if status == errSecSuccess {
            guard let stored, stored.count == 32 else { throw Failure.invalidKey }
            // Moved once; the Keychain item is left as it was and never read again.
            let kept = try sources.createFile(stored)
            guard kept.count == 32 else { throw Failure.invalidKey }
            return SymmetricKey(data: kept)
        }
        guard status == errSecItemNotFound else { throw Failure.keychain(status) }
        guard createIfMissing else { throw Failure.missingKey }
        let fresh = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        let kept = try sources.createFile(fresh)
        guard kept.count == 32 else { throw Failure.invalidKey }
        return SymmetricKey(data: kept)
    }

    /// Open a private Keys directory without following a link in its place.
    /// The caller keeps this descriptor for every operation on the key.
    private static func openKeyDirectory(_ folder: URL, create: Bool) throws -> Int32? {
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        let parent = folder.deletingLastPathComponent()
        var base = open(parent.path, flags)
        if base < 0, errno == ENOENT {
            guard create else { return nil }
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            base = open(parent.path, flags)
        }
        guard base >= 0 else { throw Failure.invalidKey }
        defer { close(base) }
        let leaf = folder.lastPathComponent
        var fd = openat(base, leaf, flags)
        if fd < 0, errno == ENOENT {
            guard create else { return nil }
            guard mkdirat(base, leaf, 0o700) == 0 || errno == EEXIST else { throw Failure.invalidKey }
            fd = openat(base, leaf, flags)
        }
        guard fd >= 0 else { throw Failure.invalidKey }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_mode & S_IFMT == S_IFDIR,
              info.st_mode & 0o7777 == 0o700 else {
            close(fd)
            throw Failure.invalidKey
        }
        return fd
    }

    /// Only a genuinely absent file is a migration/create opportunity.
    static func readKeyFile(at url: URL) throws -> Data? {
        guard let folder = try openKeyDirectory(url.deletingLastPathComponent(), create: false) else { return nil }
        defer { close(folder) }
        return try readKey(in: folder, leaf: url.lastPathComponent)
    }

    private static func readKey(in folder: Int32, leaf: String) throws -> Data? {
        let fd = openat(folder, leaf, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if fd < 0, errno == ENOENT { return nil }
        guard fd >= 0 else { throw Failure.invalidKey }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_mode & S_IFMT == S_IFREG,
              info.st_mode & 0o7777 == 0o600, info.st_nlink == 1, info.st_size == 32 else { throw Failure.invalidKey }
        // A growing file cannot cause an unbounded read.
        var bytes = [UInt8](repeating: 0, count: 33)
        let count = bytes.withUnsafeMutableBytes { buffer -> Int in
            var total = 0
            while total < buffer.count {
                let n = Darwin.read(fd, buffer.baseAddress!.advanced(by: total), buffer.count - total)
                if n < 0, errno == EINTR { continue }
                if n < 0 { return -1 }
                if n == 0 { break }
                total += n
            }
            return total
        }
        guard count == 32 else { throw Failure.invalidKey }
        return Data(bytes.prefix(count))
    }

    /// Each operation returns zero or its errno. Some network home volumes
    /// provide neither Darwin's exclusive rename nor POSIX hard links.
    struct ExclusiveNames {
        var move: (Int32, String, String) -> Int32 = { dir, stage, leaf in
            renameatx_np(dir, stage, dir, leaf, UInt32(RENAME_EXCL)) == 0 ? 0 : errno
        }
        var link: (Int32, String, String) -> Int32 = { dir, stage, leaf in
            linkat(dir, stage, dir, leaf, 0) == 0 ? 0 : errno
        }
    }

    /// Prefer publishing the complete synced staging inode. Where neither
    /// primitive exists, reserve the new name with O_EXCL and populate only
    /// that descriptor. A concurrent reader never accepts a short key.
    static func createKeyFile(at url: URL, data: Data, names: ExclusiveNames = .init()) throws -> Data {
        guard data.count == 32,
              let folder = try openKeyDirectory(url.deletingLastPathComponent(), create: true) else { throw Failure.invalidKey }
        defer { close(folder) }
        let leaf = url.lastPathComponent
        if let existing = try readKey(in: folder, leaf: leaf) { return existing }

        let flags = O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC
        let stage = ".new-" + UUID().uuidString
        let fd = openat(folder, stage, flags, mode_t(0o600))
        guard fd >= 0 else { throw Failure.invalidKey }
        defer { close(fd) }
        var stageExists = true
        defer { if stageExists { _ = unlinkat(folder, stage, 0) } }
        try writeKeyBytes(data, to: fd)
        switch names.move(folder, stage, leaf) {
        case 0: stageExists = false
        case EEXIST: break
        case ENOTSUP, EINVAL, ENOSYS:
            switch names.link(folder, stage, leaf) {
            case 0:
                // Before accepting the key, drop its staging link. Readers
                // (including this one) require the final inode's nlink == 1.
                guard unlinkat(folder, stage, 0) == 0 else { throw Failure.invalidKey }
                stageExists = false
            case EEXIST: break
            case ENOTSUP, EINVAL, ENOSYS, EPERM, EMLINK:
                let dest = openat(folder, leaf, flags, mode_t(0o600))
                if dest >= 0 {
                    defer { close(dest) }
                    // Never unlink the destination by name, even after a
                    // failed write: it might by then belong to someone else.
                    try writeKeyBytes(data, to: dest)
                } else if errno != EEXIST { throw Failure.invalidKey }
            default: throw Failure.invalidKey
            }
        default: throw Failure.invalidKey
        }
        guard let kept = try readKey(in: folder, leaf: leaf) else { throw Failure.invalidKey }
        return kept
    }

    private static func writeKeyBytes(_ data: Data, to fd: Int32) throws {
        let wrote = data.withUnsafeBytes { buffer -> Bool in
            var total = 0
            while total < buffer.count {
                let n = Darwin.write(fd, buffer.baseAddress!.advanced(by: total), buffer.count - total)
                if n < 0, errno == EINTR { continue }
                guard n > 0 else { return false }
                total += n
            }
            return true
        }
        guard wrote, fsync(fd) == 0 else { throw Failure.invalidKey }
    }
}
