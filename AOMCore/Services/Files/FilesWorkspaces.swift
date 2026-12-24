import Foundation

/// 8.17 (utility spec v2, U07, after ForkLift's workspaces — "a set of two
/// locations", saved from its Favorites menu, R16, R19): the two Files panes'
/// folders and tag filters saved under a name and opened in one step. AOM's
/// panes have no tabs, so this first version keeps the two folders (the
/// spec's suggested small start). Opening one only navigates: nothing is
/// moved, copied or transferred, and a folder that is gone is said so and
/// not replaced by another.
public struct FilesWorkspace: Codable, Equatable, Identifiable, Sendable {
    public struct Pane: Codable, Equatable, Sendable {
        public var path: String
        public var tagFilter: [String]
        public init(path: String, tagFilter: [String] = []) { self.path = path; self.tagFilter = tagFilter }
    }

    public var id: UUID
    public var name: String
    public var left: Pane
    public var right: Pane
    public var saved: Date

    public init(id: UUID = UUID(), name: String, left: Pane, right: Pane, saved: Date = Date()) {
        self.id = id; self.name = name; self.left = left; self.right = right; self.saved = saved
    }
}

public enum FilesWorkspaces {
    public static let key = "AOMFilesWorkspaces"
    public static let limit = 30

    public static func load(_ defaults: UserDefaults = .standard) -> [FilesWorkspace] {
        guard let data = defaults.data(forKey: key),
              let list = try? JSONDecoder().decode([FilesWorkspace].self, from: data) else { return [] }
        return list
    }

    public static func save(_ list: [FilesWorkspace], _ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(Array(list.prefix(limit))) { defaults.set(data, forKey: key) }
    }

    /// Undo of a deletion: back in its place, among whatever was saved since.
    public static func putBack(_ workspace: FilesWorkspace, at index: Int, in list: [FilesWorkspace]) -> [FilesWorkspace] {
        guard !list.contains(where: { $0.id == workspace.id }) else { return list }
        var list = list
        list.insert(workspace, at: min(max(0, index), list.count))
        return list
    }

    /// "Work", then "Work (2)", "Work (3)".
    public static func freshName(_ wanted: String, existing: [String]) -> String {
        let base = wanted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Workspace" : wanted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard existing.contains(base) else { return base }
        var number = 2
        while existing.contains("\(base) (\(number))") { number += 1 }
        return "\(base) (\(number))"
    }

    /// Where a saved pane can't be opened now: the volume is off or the
    /// folder moved. Nil when it is there.
    public static func offline(_ pane: FilesWorkspace.Pane, exists: (String) -> Bool = {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: $0, isDirectory: &directory) && directory.boolValue
    }) -> String? {
        guard !exists(pane.path) else { return nil }
        if pane.path.hasPrefix("/Volumes/") {
            let volume = pane.path.split(separator: "/").dropFirst().first.map(String.init) ?? "the disk"
            return "Offline: \(volume) isn't connected"
        }
        return "Missing: the folder was moved or deleted"
    }
}
