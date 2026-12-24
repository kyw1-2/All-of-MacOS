import Foundation

/// 9.4 (Repositories): the folders Claude Code and Codex worked in, from the
/// lists they keep of them. Only the folders' names are taken from those
/// files.
public enum AgentProjects {
    /// Newest first; those not worked in for `days` are left out.
    public static func folders(home: URL = FileManager.default.homeDirectoryForCurrentUser, now: Date = Date(),
                               days: Double = 30, limit: Int = 40) -> [String] {
        let sessions = home.appendingPathComponent(".claude/projects")
        let dated = claude(home.appendingPathComponent(".claude.json")).compactMap { path -> (String, Date)? in
            let folder = sessions.appendingPathComponent(sessionFolder(path))
            guard let date = (try? folder.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                  now.timeIntervalSince(date) < days * 86_400 else { return nil }
            return (path, date)
        }.sorted { $0.1 > $1.1 }.map(\.0)
        let codex = (try? String(contentsOf: home.appendingPathComponent(".codex/config.toml"), encoding: .utf8)).map(codex) ?? []
        var seen = Set<String>()
        return Array((dated + codex).filter { seen.insert($0).inserted }.prefix(limit))
    }

    private static func claude(_ file: URL) -> [String] {
        guard let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size < 64 << 20,
              let data = try? Data(contentsOf: file) else { return [] }
        return claude(data)
    }

    /// Pure: the names in `"projects": { "/a/folder": … }`.
    static func claude(_ data: Data) -> [String] {
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return (object?["projects"] as? [String: Any]).map { Array($0.keys) }?.filter { $0.hasPrefix("/") }.sorted() ?? []
    }

    /// Pure: how Claude Code names the folder a project's sessions are in.
    static func sessionFolder(_ path: String) -> String {
        String(path.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) && $0.isASCII ? Character($0) : "-" })
    }

    /// Pure: the folders of `[projects."/a/folder"]` in Codex's configuration.
    static func codex(_ text: String) -> [String] {
        text.split(separator: "\n").compactMap { line in
            let line = line.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("[projects.\""), line.hasSuffix("\"]") else { return nil }
            return String(line.dropFirst("[projects.\"".count).dropLast(2))
        }.filter { $0.hasPrefix("/") }
    }
}
