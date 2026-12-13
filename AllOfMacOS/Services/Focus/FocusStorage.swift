import AOMCore
import Foundation
import os

private let focusLog = AOMApp.log("focus")

/// Where Focus keeps its files, and small JSON helpers.
///
/// - App: ~/Library/Application Support/AllOfMacOS/Focus/
/// - Isolated UI preview: <preview data folder>/Focus/
/// - Unit tests: a per-process folder in the temporary directory (tests
///   that need a clean folder pass their own).
///
/// Lists people make (distracting apps, idle-app rules, input-source rules)
/// and the logs live here, not in UserDefaults, so Settings › Data › Reset
/// Preferences never deletes them; it only resets `FocusSettings`.
enum FocusStorage {
    static let folderName = "Focus"
    private static let queue = DispatchQueue(label: "com.kyw.allofmacos.focus.storage", qos: .utility)

    static var defaultDirectory: URL {
        if let preview = PresetManager.previewDirectory {
            return preview.appendingPathComponent(folderName, isDirectory: true)
        }
        if PresetManager.isRunningTests { return AOMSupportDirectory.testFolder("Focus") }
        return AOMSupportDirectory.folder(folderName)
    }

    /// For files that hold no history (the timer's state): anything that
    /// can't be read starts fresh. Lists and logs use `loadChecked`.
    static func load<T: Decodable>(_ type: T.Type, named name: String, in directory: URL) -> T? {
        let url = directory.appendingPathComponent(name)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(T.self, from: data)
    }

    /// What reading a file found (7.54: `AOMCheckedFile.Loaded`, in AOMCore).
    typealias Loaded<T> = AOMCheckedFile.Loaded<T>

    /// 7.2.3 (audit B08): an unreadable sessions.json was taken for an empty
    /// log and replaced at the next save. As Folder Rules does with
    /// rules.json, a file that can't be decoded is kept as
    /// "<name>.unreadable-<date>.json" before anything is saved, and one that
    /// can't be read at all blocks saving.
    static func loadChecked<T: Decodable>(_ type: T.Type, named name: String, in directory: URL,
                                          now: Date = Date()) -> Loaded<T> {
        AOMCheckedFile.load(directory.appendingPathComponent(name), owner: "Focus", now: now) { data in
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .secondsSince1970
            return try decoder.decode(T.self, from: data)
        }
    }

    /// Encodes on the caller's thread and writes atomically on a utility queue.
    /// 7.3 (Codex 7.2.3 report): the snapshot is encoded on the queue too,
    /// in the order the saves came, so a long history no longer holds the
    /// main thread while it is encoded.
    static func save<T: Encodable>(_ value: T, named name: String, in directory: URL) {
        let url = directory.appendingPathComponent(name)
        queue.async {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .secondsSince1970
            encoder.outputFormatting = [.sortedKeys]
            guard let data = try? encoder.encode(value) else { return }
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
            } catch {
                focusLog.error("Focus could not save \(name, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Waits for every pending write (tests and termination).
    static func flush() { queue.sync {} }
}
