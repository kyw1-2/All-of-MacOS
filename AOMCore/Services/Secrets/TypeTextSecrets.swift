import Foundation
import Security

/// 8.18 (spec U05; Strongbox, 1Password Quick Access): a Type Text step can
/// type a value kept in the login Keychain. The preset keeps only the item's
/// name, so the value is never in `master_preset.json`, its backups, an
/// export or a log.
///
/// AOM is signed with its own certificate without a Team ID, so the
/// Keychain ties the item's access to each build: after an update macOS asks
/// once for the login password before AOM can read it again (8.17 moved the
/// clipboard key out of the Keychain for the same reason; a stored password
/// is worth that one question).
public enum TypeTextSecrets {
    public static let service = "com.kyw.allofmacos.type-text"

    public enum Failure: Error, Equatable, LocalizedError {
        case missing(String)
        case denied
        case keychain(OSStatus)
        case invalidName

        public var errorDescription: String? {
            switch self {
            case .missing(let name): "There is no Keychain item named “\(name)” for Type Text."
            case .denied: "macOS didn't hand over the Keychain item. Nothing was typed."
            case .keychain(let status): "The Keychain answered \(status). Nothing was typed."
            case .invalidName: "Name the Keychain item with 1 to 60 characters."
            }
        }
    }

    /// 1–60 characters, no line breaks.
    public static func isValidName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return (1...60).contains(trimmed.count) && !trimmed.contains(where: \.isNewline)
    }

    public static func label(_ name: String) -> String { "All of MacOS Type Text: \(name)" }

    /// Stores or replaces the value. An empty value removes the item.
    @discardableResult
    public static func store(_ value: String, name: String, keychain: AOMKeychain = AOMKeychain(service: service)) -> Result<Void, Failure> {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidName(trimmed) else { return .failure(.invalidName) }
        let status = keychain.set(value.isEmpty ? nil : Data(value.utf8), account: trimmed, label: label(trimmed))
        return status == errSecSuccess ? .success(()) : .failure(.keychain(status))
    }

    public static func read(_ name: String, keychain: AOMKeychain = AOMKeychain(service: service)) -> Result<String, Failure> {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidName(trimmed) else { return .failure(.invalidName) }
        let (status, data) = keychain.read(trimmed)
        switch status {
        case errSecSuccess:
            guard let data, let text = String(data: data, encoding: .utf8) else { return .failure(.keychain(errSecDecode)) }
            return .success(text)
        case errSecItemNotFound: return .failure(.missing(trimmed))
        case errSecUserCanceled, errSecAuthFailed, errSecInteractionNotAllowed: return .failure(.denied)
        default: return .failure(.keychain(status))
        }
    }

    /// Whether an item exists, without reading its value (no password prompt).
    public static func exists(_ name: String, service: String = service) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidName(trimmed) else { return false }
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: trimmed, kSecReturnAttributes as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        return SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess
    }

    /// The names AOM stored, for the editor's menu (attributes only).
    public static func names(service: String = service) -> [String] {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitAll]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let items = result as? [[String: Any]] else { return [] }
        return items.compactMap { $0[kSecAttrAccount as String] as? String }.sorted()
    }
}

/// 8.18 (spec U05, "옮기는 순서"): after a typed value moves to the Keychain,
/// the copies of it left in preset backups are removed. Works on the JSON
/// tree, so fields this build doesn't know survive; only string values
/// exactly equal to the secret go (the key is dropped). A secret shorter
/// than four characters is never searched for: too many innocent strings
/// would match.
public enum PresetSecretScrubber {
    public static let minimumLength = 4

    /// The file's new bytes, or nil when it holds no copy (or isn't JSON).
    public static func scrub(_ data: Data, secret: String) -> (data: Data, removed: Int)? {
        guard secret.count >= minimumLength,
              let root = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return nil }
        var removed = 0
        let cleaned = strip(root, secret: secret, removed: &removed)
        guard removed > 0,
              let out = try? JSONSerialization.data(withJSONObject: cleaned, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        else { return nil }
        return (out, removed)
    }

    /// Whether any string value equals the secret.
    public static func contains(_ data: Data, secret: String) -> Bool {
        guard secret.count >= minimumLength,
              let root = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return false }
        var removed = 0
        _ = strip(root, secret: secret, removed: &removed)
        return removed > 0
    }

    private static func strip(_ value: Any, secret: String, removed: inout Int) -> Any {
        if let dict = value as? [String: Any] {
            var out: [String: Any] = [:]
            for (key, child) in dict {
                if let text = child as? String, text == secret { removed += 1; continue }
                out[key] = strip(child, secret: secret, removed: &removed)
            }
            return out
        }
        if let array = value as? [Any] {
            return array.compactMap { child -> Any? in
                if let text = child as? String, text == secret { removed += 1; return nil }
                return strip(child, secret: secret, removed: &removed)
            }
        }
        return value
    }
}
