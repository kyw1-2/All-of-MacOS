import AppKit

/// 7.40: an app's name for a bundle identifier, for lists that showed the raw
/// identifier ("com.apple.Safari"). Each identifier is looked up once; an app
/// that isn't installed keeps its identifier, so the row still says something.
enum AOMAppDisplayName {
    private final class Store: @unchecked Sendable {
        let lock = NSLock()
        var names: [String: String] = [:]
    }

    private static let store = Store()

    /// The password managers AOM leaves out from the start, so a list says their
    /// names on a Mac that hasn't them.
    private static let knownNames: [String: String] = [
        "com.1password.1password": "1Password", "com.agilebits.onepassword7": "1Password 7",
        "com.bitwarden.desktop": "Bitwarden", "com.apple.keychainaccess": "Keychain Access", "com.apple.passwords": "Passwords"
    ]

    static func name(_ bundleID: String) -> String {
        store.lock.lock()
        defer { store.lock.unlock() }
        if let cached = store.names[bundleID] { return cached }
        let resolved = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map {
            FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "")
        } ?? knownNames[bundleID.lowercased()] ?? bundleID
        store.names[bundleID] = resolved
        return resolved
    }
}
