import Foundation

/// 9.4 (Repositories): one git repository as `git status --porcelain=v2
/// --branch --show-stash` tells of it.
public struct RepositoryStatus: Equatable, Sendable {
    /// Nil on a commit without a branch, or before the first commit.
    public var branch: String?
    public var hasCommits = true
    public var upstream: String?
    public var ahead = 0
    public var behind = 0
    /// Files git follows that were changed, added or removed.
    public var changed = 0
    public var untracked = 0
    public var conflicts = 0
    public var stashes = 0
    /// Has somewhere to push to (read from its configuration).
    public var hasRemote = false

    public init() {}

    public static let arguments = ["--no-optional-locks", "-c", "core.fsmonitor=false", "-c", "color.ui=false",
                                   "status", "--porcelain=v2", "--branch", "--show-stash"]

    /// Pure.
    public init(porcelain text: String) {
        for line in text.split(separator: "\n") {
            let words = line.split(separator: " ", maxSplits: 3).map(String.init)
            switch words.first {
            case "#" where words.count > 2:
                switch words[1] {
                case "branch.oid": hasCommits = words[2] != "(initial)"
                case "branch.head": branch = words[2] == "(detached)" ? nil : words[2]
                case "branch.upstream": upstream = words[2]
                case "branch.ab" where words.count > 3:
                    ahead = Int(words[2].dropFirst()) ?? 0
                    behind = Int(words[3].dropFirst()) ?? 0
                case "stash": stashes = Int(words[2]) ?? 0
                default: break
                }
            case "1", "2": changed += 1
            case "u": conflicts += 1
            case "?": untracked += 1
            default: break
            }
        }
    }

    // MARK: What waits for the person

    /// The one thing to say of it first.
    public enum Waiting: Equatable, Sendable {
        case conflicts(Int), changes(Int), unpushed(Int), noUpstream

        public var text: String {
            switch self {
            case .conflicts(let count): count == 1 ? "1 conflict to resolve" : "\(count) conflicts to resolve"
            case .changes(let count): count == 1 ? "1 file not committed" : "\(count) files not committed"
            case .unpushed(let count): count == 1 ? "1 commit not pushed" : "\(count) commits not pushed"
            case .noUpstream: "Branch not pushed yet"
            }
        }
    }

    public var waiting: [Waiting] {
        var list: [Waiting] = []
        if conflicts > 0 { list.append(.conflicts(conflicts)) }
        if changed + untracked > 0 { list.append(.changes(changed + untracked)) }
        if ahead > 0 { list.append(.unpushed(ahead)) }
        if hasRemote, hasCommits, branch != nil, upstream == nil { list.append(.noUpstream) }
        return list
    }

    /// What is worth knowing and waits for nobody.
    public var notes: [String] {
        var list: [String] = []
        if behind > 0 { list.append(behind == 1 ? "1 commit behind" : "\(behind) commits behind") }
        if stashes > 0 { list.append(stashes == 1 ? "1 stash" : "\(stashes) stashes") }
        return list
    }
}

/// Which folders are repositories.
public enum RepositoryFinder {
    /// Pure enough: the folder with `.git` at or over `path`, not the home
    /// folder itself nor one over it.
    public static func root(of path: String, home: String = NSHomeDirectory(),
                            exists: (String) -> Bool = FileManager.default.fileExists(atPath:)) -> String? {
        var current = (path as NSString).standardizingPath as NSString
        while current.length > 1, current as String != home {
            if exists(current.appendingPathComponent(".git")) { return current as String }
            current = current.deletingLastPathComponent as NSString
        }
        return nil
    }

    /// Folders that hold other people's code or built files, not projects.
    static let skipped: Set<String> = ["node_modules", "Library", "Pods", "Carthage", "DerivedData", "vendor", "venv", ".venv", "target", "build", "dist"]

    /// The repositories in a folder the person chose: itself, or those up to
    /// three folders down. It doesn't look inside a repository, an app or a
    /// hidden folder, and stops at 2,000 folders.
    public static func repositories(in folder: String, depth: Int = 3, limit: Int = 2_000,
                                    files: FileManager = .default) -> [String] {
        var found: [String] = [], seen = 0
        var level = [URL(fileURLWithPath: folder, isDirectory: true)]
        for step in 0...depth {
            var next: [URL] = []
            for url in level {
                seen += 1
                guard seen <= limit else { return found }
                if files.fileExists(atPath: url.appendingPathComponent(".git").path) { found.append(url.path); continue }
                guard step < depth else { continue }
                let inside = (try? files.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey],
                                                            options: [.skipsHiddenFiles])) ?? []
                next += inside.filter { child in
                    guard !skipped.contains(child.lastPathComponent),
                          let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]) else { return false }
                    return values.isDirectory == true && values.isPackage != true && values.isSymbolicLink != true
                }.sorted { $0.path < $1.path }
            }
            level = next
        }
        return found
    }

    /// Whether the repository has a remote: a `[remote "…"]` in its own
    /// configuration, or in that of the one it is a worktree of.
    public static func hasRemote(_ repository: String) -> Bool {
        let git = URL(fileURLWithPath: repository).appendingPathComponent(".git")
        var folder = git
        if let pointer = try? String(contentsOf: git, encoding: .utf8), pointer.hasPrefix("gitdir:") {
            let path = pointer.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespacesAndNewlines)
            folder = URL(fileURLWithPath: path, relativeTo: URL(fileURLWithPath: repository, isDirectory: true))
            if let common = try? String(contentsOf: folder.appendingPathComponent("commondir"), encoding: .utf8) {
                folder = URL(fileURLWithPath: common.trimmingCharacters(in: .whitespacesAndNewlines),
                             relativeTo: URL(fileURLWithPath: folder.path, isDirectory: true))
            }
        }
        let config = (try? String(contentsOf: folder.appendingPathComponent("config"), encoding: .utf8)) ?? ""
        return config.contains("[remote \"")
    }

    /// A real git: `/usr/bin/git` only asks to install Apple's tools on a Mac
    /// without them, so it is never run itself.
    public static func git(exists: (String) -> Bool = FileManager.default.isExecutableFile(atPath:)) -> String? {
        ["/opt/homebrew/bin/git", "/usr/local/bin/git", "/Library/Developer/CommandLineTools/usr/bin/git",
         "/Applications/Xcode.app/Contents/Developer/usr/bin/git", "/Applications/Xcode-beta.app/Contents/Developer/usr/bin/git"].first(where: exists)
    }
}
