import Foundation
import Security

/// Every Settings control posts this after it writes a value; services in
/// both modules observe it, so it lives with the storage helpers.
extension Notification.Name {
    public static let aomSettingChanged = Notification.Name("AOMSettingChanged")
}

extension UserDefaults {
    public func decoded<Value: Decodable>(_ type: Value.Type, forKey key: String) -> Value? {
        data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    public func setEncoded<Value: Encodable>(_ value: Value, forKey key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        set(data, forKey: key)
    }
}

public struct AOMKeychain {
    public let service: String

    private func item(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    public func read(_ account: String) -> (OSStatus, Data?) {
        var query = item(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        return (status, result as? Data)
    }

    public func add(_ data: Data, account: String, label: String, accessibility: CFString) -> OSStatus {
        var query = item(account)
        query[kSecValueData as String] = data
        query[kSecAttrLabel as String] = label
        query[kSecAttrAccessible as String] = accessibility
        return SecItemAdd(query as CFDictionary, nil)
    }

    public func set(_ data: Data?, account: String, label: String) -> OSStatus {
        let query = item(account)
        guard let data else {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecItemNotFound ? errSecSuccess : status
        }
        let attributes = [kSecValueData as String: data, kSecAttrLabel as String: label] as [String: Any]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status != errSecItemNotFound { return status }
        // 7.27: never restored to another Mac from a backup (credentials for
        // remote file servers and the like stay on this device).
        let added = add(data, account: account, label: label, accessibility: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
        return added == errSecDuplicateItem ? SecItemUpdate(query as CFDictionary, attributes as CFDictionary) : added
    }

    public init(service: String) { self.service = service }
}
