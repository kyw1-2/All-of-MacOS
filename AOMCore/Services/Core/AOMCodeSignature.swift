import Foundation
import Security

/// 7.27: whether an app or tool on disk carries an intact code signature,
/// before AOM copies code out of it or runs it.
public enum AOMCodeSignature {
    public static func isValid(_ url: URL) -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), nil) == errSecSuccess
    }
}
