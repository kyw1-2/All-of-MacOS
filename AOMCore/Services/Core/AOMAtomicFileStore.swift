import Foundation

/// 7.27: the shared rules for AOM's private data files: a 0700 folder that is
/// not a link, an atomic 0600 write, and an unreadable file kept aside under
/// `.unreadable-<stamp>` instead of being overwritten.
public enum AOMAtomicFileStore {
    public enum Failure: LocalizedError {
        case linkedFolder(String)
        public var errorDescription: String? {
            switch self {
            case .linkedFolder(let path): return "\(path) is a link; AOM writes only into a real folder."
            }
        }
    }

    /// Creates `folder` (0700) if needed; refuses a link in its place.
    public static func prepare(_ folder: URL) throws {
        if AOMPathPolicy.isSymlink(folder) { throw Failure.linkedFolder(folder.path) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
    }

    /// Writes `data` atomically with 0600 permissions.
    public static func write(_ data: Data, to url: URL) throws {
        try prepare(url.deletingLastPathComponent())
        if AOMPathPolicy.isSymlink(url) { try FileManager.default.removeItem(at: url) }
        try data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Moves an unreadable file aside and returns where it went.
    @discardableResult
    public static func quarantine(_ url: URL, now: Date = Date()) -> URL? {
        let stamp = AOMFormatters.date("yyyyMMdd-HHmmss").string(from: now)
        let target = AOMPathPolicy.uniqueURL(url.deletingLastPathComponent()
            .appendingPathComponent(url.lastPathComponent + ".unreadable-" + stamp))
        do { try FileManager.default.moveItem(at: url, to: target); return target } catch { return nil }
    }
}
