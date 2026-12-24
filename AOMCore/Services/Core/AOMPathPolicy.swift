import Foundation

/// 7.27: shared path rules. The same checks lived in a dozen files, and the
/// copies differed (one symlink test followed links, so a dangling link passed).
public enum AOMPathPolicy {
    public static func expandTilde(_ path: String) -> String { (path as NSString).expandingTildeInPath }

    /// The path with `~`, `..` and every symlink resolved.
    public static func canonicalRealPath(_ path: String) -> String {
        URL(fileURLWithPath: expandTilde(path)).standardizedFileURL.resolvingSymlinksInPath().path
    }

    /// lstat: true for any link, including one whose target is gone.
    public static func isSymlink(_ url: URL) -> Bool { isSymlink(atPath: url.path) }

    public static func isSymlink(atPath path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        return (info.st_mode & S_IFMT) == S_IFLNK
    }

    /// Whether `path`, fully resolved, is `root` or lies inside it.
    public static func resolvesInside(_ path: String, root: String) -> Bool {
        let resolved = canonicalRealPath(path), base = canonicalRealPath(root)
        return resolved == base || resolved.hasPrefix(base.hasSuffix("/") ? base : base + "/")
    }

    /// Finder-style free name: "Report.pdf" → "Report 2.pdf" → "Report 3.pdf".
    /// `separator` is " " for the Finder style; recordings use "-". 9.3.1: a
    /// link whose target is gone takes its name too; a file moved there failed.
    public static func uniqueURL(_ desired: URL, separator: String = " ", startingAt first: Int = 2,
                          isTaken: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) || AOMPathPolicy.isSymlink($0) }) -> URL {
        guard isTaken(desired) else { return desired }
        let directory = desired.deletingLastPathComponent()
        let name = desired.lastPathComponent
        let ext = (name as NSString).pathExtension
        let base = ext.isEmpty ? name : (name as NSString).deletingPathExtension
        for number in first...(first + 9_998) {
            let candidateName = ext.isEmpty ? "\(base)\(separator)\(number)" : "\(base)\(separator)\(number).\(ext)"
            let candidate = directory.appendingPathComponent(candidateName, isDirectory: desired.hasDirectoryPath)
            if !isTaken(candidate) { return candidate }
        }
        let tag = UUID().uuidString.prefix(8)
        return directory.appendingPathComponent(ext.isEmpty ? "\(base) \(tag)" : "\(base) \(tag).\(ext)")
    }

    /// Extensions of files a browser is still downloading (Safari, Chrome,
    /// Firefox, Edge and generic partials). Folder rules and Files skip them.
    public static let inProgressDownloadExtensions: Set<String> = ["download", "crdownload", "part", "partial", "opdownload", "filepart", "tmp"]
}
