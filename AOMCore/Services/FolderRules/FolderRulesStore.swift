import Foundation

/// One line of the activity log: which rule did what to which file, when,
/// and how it went. Undo works from `steps`.
// 7.55: handed to the rule queue as before the move to AOMCore, where a
// public type no longer has Sendable inferred. 7.57 (audit F01): checked —
// every field is a Sendable value.
public struct FolderRuleActivity: Codable, Identifiable, Equatable, Sendable {
    public enum Result: String, Codable, Sendable { case succeeded, skipped, failed, info }

    public var id: UUID
    public var date: Date
    public var ruleID: UUID?
    public var ruleName: String
    public var folderName: String
    /// 9.6.2: two folders can have one name. Nil in lines from before.
    public var folderID: UUID?
    public var fileName: String
    public var result: Result
    /// What happened, step by step ("Moved to ~/Pictures/Screenshots · Tagged “Receipt”").
    public var detail: String
    public var steps: [FolderRuleStepRecord]
    var originalPath: String?
    public var finalPath: String?
    public var undone = false
    private(set) var lostSteps = false

    public init(id: UUID = UUID(), date: Date, ruleID: UUID?, ruleName: String, folderName: String, fileName: String,
                result: Result, detail: String, steps: [FolderRuleStepRecord] = [], originalPath: String? = nil,
                finalPath: String? = nil, folderID: UUID? = nil) {
        self.id = id
        self.date = date
        self.ruleID = ruleID
        self.ruleName = ruleName
        self.folderName = folderName
        self.folderID = folderID
        self.fileName = fileName
        self.result = result
        self.detail = detail
        self.steps = steps
        self.originalPath = originalPath
        self.finalPath = finalPath
    }

    /// The activity line for a finished run.
    public init(_ record: FolderRuleRunRecord, date: Date) {
        let outcome = record.outcome
        let result: Result
        if outcome.failed {
            result = .failed
        } else if outcome.steps.allSatisfy({ $0.result == .skipped }) {
            result = .skipped
        } else {
            result = .succeeded
        }
        let detail = outcome.failed
            ? "Couldn't finish: " + (outcome.failure ?? "a step failed.")
            : outcome.steps.map(\.summary).joined(separator: " · ")
        self.init(date: date, ruleID: record.ruleID, ruleName: record.ruleName, folderName: record.folderName,
                  fileName: record.fileName, result: result, detail: detail, steps: outcome.steps,
                  originalPath: record.originalPath, finalPath: outcome.finalURL?.path, folderID: record.folderID)
    }

    public enum CodingKeys: String, CodingKey {
        case id, date, ruleID, ruleName, folderName, folderID, fileName, result, detail, steps, originalPath, finalPath, undone
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        date = try c.decodeIfPresent(Date.self, forKey: .date) ?? Date()
        ruleID = try c.decodeIfPresent(UUID.self, forKey: .ruleID)
        ruleName = try c.decodeIfPresent(String.self, forKey: .ruleName) ?? ""
        folderName = try c.decodeIfPresent(String.self, forKey: .folderName) ?? ""
        folderID = try? c.decodeIfPresent(UUID.self, forKey: .folderID)
        fileName = try c.decodeIfPresent(String.self, forKey: .fileName) ?? ""
        result = (try? c.decodeIfPresent(Result.self, forKey: .result)) ?? .info
        detail = try c.decodeIfPresent(String.self, forKey: .detail) ?? ""
        do {
            steps = try c.decodeIfPresent([FolderRuleStepRecord].self, forKey: .steps) ?? []
            lostSteps = steps.contains(where: \.lostUndo)
        } catch {
            steps = []
            lostSteps = true
        }
        originalPath = try c.decodeIfPresent(String.self, forKey: .originalPath)
        finalPath = try c.decodeIfPresent(String.self, forKey: .finalPath)
        undone = try c.decodeIfPresent(Bool.self, forKey: .undone) ?? false
    }

    public var canUndo: Bool { !undone && steps.contains(where: \.canUndo) }
}

/// Reads and writes rules.json, activity.json and state.json under
/// Application Support/AllOfMacOS/FolderRules (a throwaway folder in UI
/// previews and tests). Writes are atomic; an unreadable rules.json is kept
/// beside the new one, never deleted.
public final class FolderRulesStore: Sendable {
    public let directory: URL

    public init(directory: URL = FolderRulesStore.defaultDirectory) {
        self.directory = directory
    }

    public static var defaultDirectory: URL {
        AOMSupportDirectory.resolve("FolderRules", preview: AOMUIPreview.directory)
    }

    public var configURL: URL { directory.appendingPathComponent("rules.json") }
    var activityURL: URL { directory.appendingPathComponent("activity.json") }
    var stateURL: URL { directory.appendingPathComponent("state.json") }

    /// The most activity kept: the newest 1,000 lines from the last 30 days.
    static let activityLimit = 1_000
    static let activityRetention: TimeInterval = 30 * 86_400

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    public struct LoadedConfig {
        public var config: FolderRulesConfig
        /// False on first launch (no rules.json yet).
        var existed: Bool
        /// Where an unreadable or partly damaged rules.json was kept.
        public var setAside: URL?
        /// rules.json is there but could not be read or kept: nothing may
        /// be saved over it (Codex audit F03). Says why.
        public var savesBlocked: String?
    }

    /// Missing, unreadable, whole and partly damaged files are four cases
    /// (Codex audit F03): only a missing file starts fresh. A damaged file
    /// is copied aside before anything can save over it; when the file can't
    /// be read or kept, saving is blocked instead of writing defaults.
    func loadConfig(defaults: () -> FolderRulesConfig) -> LoadedConfig {
        let files = FileManager.default
        let data: Data
        do {
            guard let bytes = try AOMCheckedFile.readIfPresent(configURL) else {
                return LoadedConfig(config: defaults(), existed: false, setAside: nil)
            }
            data = bytes
        } catch {
            return LoadedConfig(config: defaults(), existed: true, setAside: nil,
                                savesBlocked: "rules.json is there but couldn't be read, so Folder Rules won't save over it. Check its permissions, then reopen All of MacOS.")
        }
        if let config = try? Self.decoder().decode(FolderRulesConfig.self, from: data) {
            guard config.version <= FolderRulesConfig.currentVersion else {
                return LoadedConfig(config: config, existed: true, setAside: nil,
                                    savesBlocked: "A newer version of AOM wrote rules.json. Open that version to save changes.")
            }
            guard config.decodeLosses > 0 else { return LoadedConfig(config: config, existed: true, setAside: nil) }
            guard let copy = keepCopy(of: data, "rules.damaged") else {
                return LoadedConfig(config: config, existed: true, setAside: nil,
                                    savesBlocked: "Part of rules.json couldn't be read and a copy couldn't be kept, so Folder Rules won't save over it.")
            }
            return LoadedConfig(config: config, existed: true, setAside: copy)
        }
        let aside = directory.appendingPathComponent("rules.unreadable-\(Self.stamp()).json")
        do {
            try files.moveItem(at: configURL, to: aside)
            return LoadedConfig(config: defaults(), existed: false, setAside: aside)
        } catch {
            return LoadedConfig(config: defaults(), existed: true, setAside: nil,
                                savesBlocked: "rules.json couldn't be read or set aside, so Folder Rules won't save over it.")
        }
    }

    private static func stamp() -> String {
        AOMFormatters.iso8601.string(from: Date()).replacingOccurrences(of: ":", with: "-")
    }

    /// Keeps a file that is damaged under a name of its own, once. 9.3.1: it was
    /// copied anew at each launch and, with a damaged list of handled files, each
    /// time something changed in a watched folder.
    private func keepCopy(of data: Data, _ name: String) -> URL? {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for file in files.sorted() where file.hasPrefix(name + "-") {
            let kept = directory.appendingPathComponent(file)
            if (try? Data(contentsOf: kept)) == data { return kept }
        }
        let copy = AOMPathPolicy.uniqueURL(directory.appendingPathComponent("\(name)-\(Self.stamp()).json"))
        do { try data.write(to: copy, options: .withoutOverwriting) } catch { return nil }
        return copy
    }

    public func save(_ config: FolderRulesConfig) throws {
        try write(Self.encoder().encode(config), to: configURL)
    }

    /// nil means that saving even one new line would lose the only copy.
    func loadActivity() -> [FolderRuleActivity]? {
        let data: Data
        do {
            guard let bytes = try AOMCheckedFile.readIfPresent(activityURL) else { return [] }
            data = bytes
        } catch { return nil }
        let activity = try? Self.decoder().decode([FolderRuleActivity].self, from: data)
        if let activity, !activity.contains(where: \.lostSteps) { return activity }
        guard keepCopy(of: data, "activity.damaged") != nil else { return nil }
        return activity ?? []
    }

    public func save(activity: [FolderRuleActivity]) throws {
        try write(Self.compact().encode(activity), to: activityURL)
    }

    /// Nobody reads the activity or the memory by eye, and they are written after
    /// most runs: no line and indent for each value.
    private static func compact() -> JSONEncoder {
        let encoder = Self.encoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    /// 7.35 (P1-04): the handled-items memory and, when it couldn't be read,
    /// why — an empty memory would let every rule act again on files it
    /// already handled. A missing file is a first run, not a problem.
    public struct LoadedMemory {
        public var memory: FolderRuleMemory
        public var problem: String?
        /// The file holds it as it is.
        var isSaved = false
    }

    func loadMemoryReport() -> LoadedMemory {
        let data: Data
        do {
            guard let bytes = try AOMCheckedFile.readIfPresent(stateURL) else { return LoadedMemory(memory: FolderRuleMemory()) }
            data = bytes
        } catch {
            return LoadedMemory(memory: FolderRuleMemory(),
                                problem: "Folder Rules can't read which files it already handled (state.json), so automatic runs wait until it can.")
        }
        do {
            var memory = try Self.decoder().decode(FolderRuleMemory.self, from: data)
            let isSaved = !memory.shortenSignatures()
            return LoadedMemory(memory: memory, isSaved: isSaved)
        } catch {
            let kept = keepCopy(of: data, "state.damaged").map { "kept as \($0.lastPathComponent)" } ?? "a copy couldn't be kept"
            return LoadedMemory(memory: FolderRuleMemory(),
                                problem: "The list of files Folder Rules already handled is damaged (\(kept)), so automatic runs wait.")
        }
    }

    public func save(memory: FolderRuleMemory) throws {
        try write(Self.compact().encode(memory), to: stateURL)
    }

    private func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    /// Newest first, at most `activityLimit`, none older than the retention.
    public static func trimmed(_ activity: [FolderRuleActivity], now: Date) -> [FolderRuleActivity] {
        Array(activity.filter { now.timeIntervalSince($0.date) < activityRetention }
            .sorted { $0.date > $1.date }
            .prefix(activityLimit))
    }
}

/// The folders Folder Rules starts with and the templates use. In isolated
/// UI previews they are sample folders inside the preview's data folder, so
/// a preview never reads or changes the real Downloads or Desktop.
public enum FolderRulesLocations {
    public static var home: URL { FileManager.default.homeDirectoryForCurrentUser }

    /// The preview's stand-ins for the user's folders, nil outside previews.
    static var sampleRoot: URL? {
        AOMUIPreview.directory?.appendingPathComponent("FolderRulesSamples", isDirectory: true)
    }

    private static func sample(_ name: String) -> URL? {
        guard let root = sampleRoot else { return nil }
        let url = root.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    public static var downloads: URL {
        sample("Downloads")
            ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? home.appendingPathComponent("Downloads")
    }
    public static var desktop: URL {
        sample("Desktop")
            ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first ?? home.appendingPathComponent("Desktop")
    }
    public static var documents: URL {
        sample("Documents")
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? home.appendingPathComponent("Documents")
    }
    public static var pictures: URL {
        sample("Pictures")
            ?? FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first ?? home.appendingPathComponent("Pictures")
    }

    /// Where macOS saves screenshots (Screenshot app › Options › Save to),
    /// read from its preferences; the Desktop when unset.
    public static var screenshots: URL {
        if sampleRoot != nil { return desktop }
        if let location = CFPreferencesCopyAppValue("location" as CFString, "com.apple.screencapture" as CFString) as? String {
            let path = (location as NSString).expandingTildeInPath
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
        }
        return desktop
    }

    static func defaultConfig() -> FolderRulesConfig {
        FolderRulesConfig(isEnabled: false, folders: [FolderRuleFolder(path: downloads.path), FolderRuleFolder(path: desktop.path)])
    }
}
