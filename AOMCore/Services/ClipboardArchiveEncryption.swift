import CryptoKit
import Foundation
import Security

/// The history payload is authenticated and encrypted; its key lives in this
/// user's login Keychain, never alongside the archive or in UserDefaults.
public enum ClipboardArchiveEncryption {
    private static let service = "com.kyw.allofmacos.clipboard-history"
    private static let account = "history-v2-aes256"
    private static let keyLock = NSRecursiveLock()
    private static var cachedKey: SymmetricKey?

    public enum Failure: LocalizedError {
        case keychain(OSStatus), invalidKey, missingKey
        public var errorDescription: String? {
            switch self {
            case .keychain: return "Unlock the login Keychain to access clipboard history. Your saved history has been preserved."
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

    private static func loadKey(createIfMissing: Bool) throws -> SymmetricKey {
        keyLock.lock()
        defer { keyLock.unlock() }
        if let cachedKey { return cachedKey }
        let store = AOMKeychain(service: service)
        let (status, storedData) = store.read(account)
        if status == errSecSuccess {
            guard let data = storedData, data.count == 32 else { throw Failure.invalidKey }
            let key = SymmetricKey(data: data)
            cachedKey = key
            return key
        }
        guard status == errSecItemNotFound else { throw Failure.keychain(status) }
        guard createIfMissing else { throw Failure.missingKey }
        let key = SymmetricKey(size: .bits256)
        let data = key.withUnsafeBytes { Data($0) }
        let added = store.add(data, account: account, label: "All of MacOS Clipboard History",
                              accessibility: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
        if added == errSecDuplicateItem { return try loadKey(createIfMissing: false) }
        guard added == errSecSuccess else { throw Failure.keychain(added) }
        cachedKey = key
        return key
    }
}
