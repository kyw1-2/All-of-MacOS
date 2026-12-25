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

    /// Intact, and signed by the maker with this team at Apple: what AOM
    /// fetches, and what it finds in another app's folder.
    public static func isValid(_ url: URL, team: String) -> Bool {
        var code: SecStaticCode?, rule: SecRequirement?
        guard team.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
              SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString("anchor apple generic and certificate leaf[subject.OU] = \"\(team)\"" as CFString, [], &rule) == errSecSuccess
        else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), rule) == errSecSuccess
    }

    /// `isValid`, remembered for an hour while the app's executable, its
    /// Info.plist and the list its signature seals are the files they were.
    /// The check hashes every resource of an app: seconds for a large one,
    /// which each question to an agent inside it waited for.
    public static func isStillValid(_ app: URL, now: Date = Date(), check: (URL) -> Bool = isValid) -> Bool {
        let facts = facts(of: app)
        if let facts, let known = known.value[app.path], known.facts == facts, now.timeIntervalSince(known.at) < 3_600 { return true }
        guard check(app) else { known.withValue { $0[app.path] = nil }; return false }
        if let facts { known.withValue { $0[app.path] = (facts, now) } }
        return true
    }

    private static let known = AOMLocked<[String: (facts: [String], at: Date)]>([:])

    private static func facts(of app: URL) -> [String]? {
        guard let bundle = Bundle(url: app), let executable = bundle.executableURL else { return nil }
        let contents = app.appendingPathComponent("Contents")
        var facts: [String] = []
        for file in [executable, contents.appendingPathComponent("Info.plist"), contents.appendingPathComponent("_CodeSignature/CodeResources")] {
            var info = stat()
            guard stat(file.path, &info) == 0 else { return nil }
            facts.append("\(info.st_ino).\(info.st_size).\(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec).\(info.st_ctimespec.tv_sec).\(info.st_ctimespec.tv_nsec)")
        }
        return facts
    }
}
