import CryptoKit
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

    /// nil when there is no file yet.
    static func readKeyFile(at url: URL) throws -> Data? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do { return try Data(contentsOf: url) } catch { throw Failure.invalidKey }
    }

    /// Creates the file exclusively (0600, folder 0700). If another writer
    /// got there first, its key wins and is returned.
    static func createKeyFile(at url: URL, data: Data) throws -> Data {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        if fd < 0 {
            if errno == EEXIST, let existing = try readKeyFile(at: url) { return existing }
            throw Failure.invalidKey
        }
        let written = data.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        let synced = fsync(fd)
        close(fd)
        guard written == data.count, synced == 0 else {
            try? FileManager.default.removeItem(at: url)
            throw Failure.invalidKey
        }
        return data
    }
}
