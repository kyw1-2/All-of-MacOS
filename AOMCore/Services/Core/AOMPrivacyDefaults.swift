import Foundation

/// 7.27: the one list of password managers that start excluded. Clipboard
/// history, Click Hints, Text Actions and the menu bar each kept a copy, and
/// the clipboard's copy lacked macOS 15's Passwords app.
public enum AOMPrivacyDefaults {
    /// 1Password 8 and 7, Bitwarden, Keychain Access and Passwords.
    public static let passwordManagerBundleIDs = ["com.1password.1password", "com.agilebits.onepassword7",
                                           "com.bitwarden.desktop", "com.apple.keychainaccess",
                                           "com.apple.Passwords"]
}
