import AOMCore
import Foundation

/// 9.5.1: connects Claude's desktop app. Connecting puts the extension
/// (`ClaudeExtension`) into `~/.claude/skills`; disconnecting takes away what
/// was put there and nothing else.
enum ClaudeAppLink {
    /// What the extension writes. AOM lays it out empty while it wants to know.
    static var file: URL { AOMSupportDirectory.file("Agents/claude-app.json") }
    static let history = "/Library/Application Support/Claude/plan-usage-history.json"

    /// Where Claude Code keeps a sign-in made from AOM, apart from the one in
    /// Terminal (9.5.2). The mark is there once somebody signed in.
    static var signInFolder: URL { AOMSupportDirectory.file("Agents/claude") }
    static var signInMark: URL { signInFolder.appendingPathComponent("signed-in") }

    /// The `claude` the desktop app brings for its Code tab, the newest one.
    static func command(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String? {
        let folder = home.appendingPathComponent("Library/Application Support/Claude/claude-code", isDirectory: true), manager = FileManager.default
        func inside(_ folder: URL) -> [URL] { ((try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []) }
        let versions = inside(folder).filter { $0.lastPathComponent.first?.isNumber == true }
            .sorted { $0.lastPathComponent.compare($1.lastPathComponent, options: .numeric) == .orderedDescending }
        return versions.lazy.flatMap { [$0] + inside($0) }
            .map { $0.appendingPathComponent("claude.app/Contents/MacOS/claude").path }
            .first(where: manager.isExecutableFile)
    }

    /// Anthropic's, as Apple knows it.
    static let team = "Q6L2SF6YDW"

    /// A command inside the app's folder is run only as its maker signed it.
    /// Not on the main thread: the first look reads all of it.
    static func isTrusted(_ command: String) -> Bool {
        guard command.contains("/claude.app/") else { return true }
        let app = URL(fileURLWithPath: command).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return AOMCodeSignature.isStillValid(app) { AOMCodeSignature.isValid($0, team: team) }
    }

    static func folder(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent(".claude/skills/\(ClaudeExtension.name)", isDirectory: true)
    }

    /// Whoever has used Claude Code has its folder.
    static func isPossible(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        FileManager.default.fileExists(atPath: home.appendingPathComponent(".claude").path)
    }

    static func isConnected(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        FileManager.default.fileExists(atPath: folder(home: home).appendingPathComponent(".claude-plugin/plugin.json").path)
    }

    static func connect(home: URL = FileManager.default.homeDirectoryForCurrentUser, target: URL = file) throws {
        let folder = folder(home: home)
        for (path, text) in ClaudeExtension.files(target: target.path) {
            let place = folder.appendingPathComponent(path)
            if (try? String(contentsOf: place, encoding: .utf8)) == text { continue }
            try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: place, atomically: true, encoding: .utf8)
        }
    }

    /// Its own files, and of the folders those left empty.
    static func disconnect(home: URL = FileManager.default.homeDirectoryForCurrentUser) throws {
        let folder = folder(home: home), manager = FileManager.default
        for path in ClaudeExtension.files(target: "").keys {
            let place = folder.appendingPathComponent(path)
            if manager.fileExists(atPath: place.path) { try manager.removeItem(at: place) }
        }
        for place in [".claude-plugin", "hooks", ""].map({ $0.isEmpty ? folder : folder.appendingPathComponent($0) })
        where (try? manager.contentsOfDirectory(atPath: place.path))?.allSatisfy({ $0 == ".DS_Store" }) == true {
            try manager.removeItem(at: place)
        }
    }

    /// As the limits are switched on, or AOM starts with them on: the
    /// extension as this version has it, and the file it writes.
    static func begin(home: URL = FileManager.default.homeDirectoryForCurrentUser, target: URL = file) {
        guard isConnected(home: home) else { return }
        try? connect(home: home, target: target)
        guard !FileManager.default.fileExists(atPath: target.path) else { return }
        try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("{}".utf8).write(to: target)
    }

    /// Without the file the extension writes nothing.
    static func end(target: URL = file) { try? FileManager.default.removeItem(at: target) }
}
