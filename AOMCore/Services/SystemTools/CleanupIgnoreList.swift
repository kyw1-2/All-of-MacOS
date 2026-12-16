import Foundation

/// 8.8 (R-110, CleanMyMac 5's ignore list): items the user chose never to see
/// again in Free Up Space. An ignored folder hides everything inside it. The
/// list only hides rows; it never moves, deletes or protects a file.
public struct CleanupIgnoreList: Equatable, Sendable {
    public static let defaultsKey = "AOMFreeUpSpaceIgnoredPaths"
    /// Enough for a lifetime of "don't show again", small enough to scan.
    public static let limit = 500

    /// Standardised absolute paths, oldest first.
    public private(set) var paths: [String]

    public init(paths: [String] = []) {
        var seen = Set<String>()
        self.paths = paths.compactMap(Self.normalized).filter { seen.insert($0).inserted }
        if self.paths.count > Self.limit { self.paths.removeFirst(self.paths.count - Self.limit) }
    }

    public init(defaults: UserDefaults) {
        self.init(paths: defaults.stringArray(forKey: Self.defaultsKey) ?? [])
    }

    public func save(to defaults: UserDefaults) {
        if paths.isEmpty { defaults.removeObject(forKey: Self.defaultsKey) } else { defaults.set(paths, forKey: Self.defaultsKey) }
    }

    static func normalized(_ path: String) -> String? {
        guard path.hasPrefix("/") else { return nil }
        let standard = URL(fileURLWithPath: path).standardizedFileURL.path
        guard standard != "/" else { return nil }
        return standard.count > 1 && standard.hasSuffix("/") ? String(standard.dropLast()) : standard
    }

    /// True for an ignored path and for anything inside an ignored folder.
    public func ignores(_ url: URL) -> Bool {
        guard let path = Self.normalized(url.path) else { return false }
        return paths.contains { path == $0 || path.hasPrefix($0 + "/") }
    }

    /// The rows to show and how many the list hid.
    public func filter(_ candidates: [CleanupCandidate]) -> (kept: [CleanupCandidate], hidden: Int) {
        guard !paths.isEmpty else { return (candidates, 0) }
        let kept = candidates.filter { !ignores($0.url) }
        return (kept, candidates.count - kept.count)
    }

    @discardableResult
    public mutating func add(_ url: URL) -> Bool {
        guard let path = Self.normalized(url.path), !paths.contains(path) else { return false }
        paths.append(path)
        if paths.count > Self.limit { paths.removeFirst(paths.count - Self.limit) }
        return true
    }

    @discardableResult
    public mutating func remove(_ path: String) -> Bool {
        guard let path = Self.normalized(path), let index = paths.firstIndex(of: path) else { return false }
        paths.remove(at: index)
        return true
    }

    public mutating func removeAll() { paths.removeAll() }
}
