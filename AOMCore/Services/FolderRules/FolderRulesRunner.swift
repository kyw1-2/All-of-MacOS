import Darwin
import Foundation

// MARK: - Memory, stability and limits

/// What Folder Rules remembers between passes (state.json). Like Hazel, a
/// rule that ran on an item leaves it alone afterwards, unless the rule's
/// conditions change or the item stops matching and later matches again.
// 7.55: handed to the rule queue as before the move to AOMCore, where a
// public type no longer has Sendable inferred. 7.57 (audit F01): checked —
// every field is a Sendable value.
public struct FolderRuleMemory: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var signature: String
        /// The rule ran successfully, or the person chose Skip.
        public var handled: Bool
        public var failures: Int
        public var lastSeen: Date
        /// How far a failed run came.
        var progress: Progress? = nil
    }

    /// The steps a run had done when one failed. 9.3.1: the next try goes on
    /// after them. It began at the first again: with a drive that wasn't
    /// connected, "Rename, then Move" put the date on a file three times, and
    /// "Copy, then Move" left three copies.
    struct Progress: Codable, Equatable, Sendable {
        var steps: Int
        /// These steps as they were: a rule that was edited begins anew.
        var actions: String
        /// The item as the last of them left it.
        var path: String
        var identity: String

        init?(_ steps: Int, of actions: [FolderRuleAction], item: URL) {
            guard steps > 0, steps < actions.count, let identity = FolderRulesSafety.identity(item) else { return nil }
            self.steps = steps
            self.actions = Self.signature(actions.prefix(steps))
            self.identity = identity
            path = item.path
        }

        /// What to go on with: the item, or what the steps made of it. Nil:
        /// that is gone or the steps were edited, so from the first step on.
        func item(from url: URL, _ actions: [FolderRuleAction]) -> URL? {
            guard steps > 0, steps < actions.count, !self.actions.isEmpty,
                  Self.signature(actions.prefix(steps)) == self.actions else { return nil }
            return [url, URL(fileURLWithPath: path)].first { FolderRulesSafety.identity($0) == identity }
        }

        private static func signature(_ actions: ArraySlice<FolderRuleAction>) -> String {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            guard let data = try? encoder.encode(Array(actions)) else { return "" }
            return FolderRule.signature(ofConditions: String(decoding: data, as: UTF8.self))
        }
    }

    /// A rule stops retrying an item after this many failed runs in a row
    /// (until the item or the rule changes).
    static let maxFailures = 3
    /// Entries for items not seen for this long are dropped.
    public static let retention: TimeInterval = 30 * 86_400

    /// What a PDF's first page says to a rule that reads it — never what is on it.
    struct PDFAnswer: Codable, Equatable, Sendable {
        enum Kind: Int, Codable, Sendable { case no, yes, review }
        var kind: Kind
        /// The version of the file it was read in.
        var modified: Double
        var size: Int64
        // Optional so the old verdict store is still decoded. A real old
        // verdict without change time will simply be read again.
        var changedSeconds: Int?
        var changedNanos: Int?

        init(_ kind: Kind, _ info: FolderRuleFileInfo) {
            self.kind = kind
            modified = info.dateModified?.timeIntervalSinceReferenceDate ?? 0
            size = info.size
            changedSeconds = info.reviewedVersion?.changedSeconds
            changedNanos = info.reviewedVersion?.changedNanos
        }

        func isFor(_ info: FolderRuleFileInfo) -> Bool { self == PDFAnswer(kind, info) }

        private enum CodingKeys: String, CodingKey { case kind = "a", modified = "m", size = "s", changedSeconds = "c", changedNanos = "n" }
    }

    struct PDFAnswers: Codable, Equatable, Sendable {
        /// What the rule asked (`FolderRule.pdfQuestion`).
        var question: String
        /// By volume and inode.
        var files: [String: PDFAnswer] = [:]
    }

    public var entries: [String: Entry] = [:]
    /// The next `{counter}` per rule.
    public var counters: [String: Int] = [:]
    /// By rule. 9.2 (re-review 11-5): a page was kept for ten minutes and 64
    /// files, so a folder with more had its PDFs opened, and scans recognized,
    /// in every pass.
    var pdfAnswers: [String: PDFAnswers] = [:]

    public init() {}

    public enum CodingKeys: String, CodingKey { case entries, counters, pdfAnswers }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Only a missing legacy field is empty. A malformed present field must
        // reach loadMemoryReport, or old files may be handled again.
        entries = c.contains(.entries) ? try c.decode([String: Entry].self, forKey: .entries) : [:]
        counters = c.contains(.counters) ? try c.decode([String: Int].self, forKey: .counters) : [:]
        // These can be found again.
        pdfAnswers = (try? c.decodeIfPresent([String: PDFAnswers].self, forKey: .pdfAnswers)) ?? [:]
    }

    static func fileKey(_ info: FolderRuleFileInfo) -> String { "\(info.device)|\(info.inode)" }

    func pdfAnswer(to question: String, of rule: UUID, _ info: FolderRuleFileInfo) -> PDFAnswer.Kind? {
        guard let answers = pdfAnswers[rule.uuidString], answers.question == question,
              let answer = answers.files[Self.fileKey(info)], answer.isFor(info) else { return nil }
        return answer.kind
    }

    mutating func note(_ kind: PDFAnswer.Kind, to question: String, of rule: UUID, _ info: FolderRuleFileInfo) {
        if pdfAnswers[rule.uuidString]?.question != question { pdfAnswers[rule.uuidString] = PDFAnswers(question: question) }
        pdfAnswers[rule.uuidString]?.files[Self.fileKey(info)] = PDFAnswer(kind, info)
    }

    /// Keeps the answers of these files.
    mutating func keepPDFAnswers(of files: Set<String>) {
        for (rule, answers) in pdfAnswers where answers.files.contains(where: { !files.contains($0.key) }) {
            pdfAnswers[rule]?.files = answers.files.filter { files.contains($0.key) }
        }
    }

    /// The item's identity: volume, inode and creation date, so a rename or
    /// a move keeps it and a new file with a reused inode doesn't inherit it.
    public static func key(rule: UUID, device: UInt64, inode: UInt64, created: Date?) -> String {
        "\(rule.uuidString)|\(device)|\(inode)|\(Int((created ?? .distantPast).timeIntervalSince1970))"
    }

    public static func key(rule: UUID, _ info: FolderRuleFileInfo) -> String {
        key(rule: rule, device: info.device, inode: info.inode, created: info.dateCreated)
    }

    /// Before 9.2 an entry held the rule's conditions, not their signature.
    /// Returns whether one did.
    mutating func shortenSignatures() -> Bool {
        var known: [String: String] = [:]
        for (key, entry) in entries where !FolderRule.isSignature(entry.signature) {
            let short = known[entry.signature] ?? FolderRule.signature(ofConditions: entry.signature)
            known[entry.signature] = short
            entries[key]?.signature = short
        }
        return !known.isEmpty
    }

    /// The rule is done with the item: handled, or out of retries.
    func isSettled(_ key: String, signature: String) -> Bool {
        guard let entry = entries[key], entry.signature == signature else { return false }
        return entry.handled || entry.failures >= Self.maxFailures
    }

    mutating func markHandled(_ key: String, signature: String, now: Date) {
        entries[key] = Entry(signature: signature, handled: true, failures: 0, lastSeen: now)
    }

    mutating func markFailed(_ key: String, signature: String, now: Date, progress: Progress? = nil) {
        var entry = entries[key].flatMap { $0.signature == signature ? $0 : nil }
            ?? Entry(signature: signature, handled: false, failures: 0, lastSeen: now)
        entry.handled = false
        entry.failures += 1
        entry.lastSeen = now
        entry.progress = progress
        entries[key] = entry
    }

    /// What these rules gave up on is tried again.
    mutating func forgetFailures(of rules: Set<UUID>) {
        let rules = Set(rules.map(\.uuidString))
        for (key, entry) in entries where !entry.handled && entry.failures > 0 && rules.contains(Self.rule(of: key)) {
            entries[key]?.failures = 0
        }
    }

    /// The rule's part of a key.
    private static func rule(of key: String) -> String { String(key.prefix { $0 != "|" }) }

    /// Adds what was handled while this couldn't be read.
    mutating func add(_ other: FolderRuleMemory) {
        entries.merge(other.entries) { $1 }
        counters.merge(other.counters) { max($0, $1) }
        pdfAnswers.merge(other.pdfAnswers) { $1 }
    }

    /// 8.19 perf: `lastSeen` only decides the 30-day retention, so a
    /// sighting within half a day of the last one leaves the entry (and the
    /// memory's equality) as it was; every pass used to dirty the memory and
    /// rewrite state.json even when no rule ran.
    static let touchResolution: TimeInterval = 43_200

    public mutating func touch(_ key: String, now: Date) {
        guard let seen = entries[key]?.lastSeen, abs(now.timeIntervalSince(seen)) >= Self.touchResolution else { return }
        entries[key]?.lastSeen = now
    }

    /// The item no longer matches the rule: if it matches again later, the rule runs again.
    public mutating func forget(_ key: String) { entries.removeValue(forKey: key) }

    public mutating func prune(now: Date, ruleIDs: Set<UUID>) {
        let live = Set(ruleIDs.map(\.uuidString))
        entries = entries.filter { key, entry in
            guard live.contains(Self.rule(of: key)) else { return false }
            return now.timeIntervalSince(entry.lastSeen) < Self.retention
        }
        counters = counters.filter { live.contains($0.key) }
        pdfAnswers = pdfAnswers.filter { live.contains($0.key) }
    }

    public func counter(for rule: UUID) -> Int { max(1, counters[rule.uuidString] ?? 1) }
    mutating func advanceCounter(for rule: UUID) { counters[rule.uuidString] = counter(for: rule) + 1 }
}

/// Waits until an item stops changing: a file being written (a download, a
/// copy) keeps its modification time fresh and its size growing.
public struct FolderRuleStability {
    public struct Observation: Equatable {
        public var size: Int64
        public var modified: Date?
        public var since: Date
    }

    /// No write for this long before an item counts.
    static let quietPeriod: TimeInterval = 3
    /// Two looks this far apart must see the same size.
    static let settleInterval: TimeInterval = 2
    /// Untouched this long: not being written, no second look needed.
    static let settledAge: TimeInterval = 60

    public private(set) var observations: [String: Observation] = [:]

    mutating func isStable(_ info: FolderRuleFileInfo, now: Date) -> Bool {
        let path = info.url.path
        let age = info.dateModified.map { now.timeIntervalSince($0) } ?? .infinity
        if age >= Self.settledAge {
            observations.removeValue(forKey: path)
            return true
        }
        let current = Observation(size: info.size, modified: info.dateModified, since: now)
        guard age >= Self.quietPeriod else {
            observations[path] = current
            return false
        }
        if let previous = observations[path], previous.size == info.size, previous.modified == info.dateModified {
            return now.timeIntervalSince(previous.since) >= Self.settleInterval
        }
        observations[path] = current
        return false
    }

    public mutating func prune(keeping paths: Set<String>) {
        observations = observations.filter { paths.contains($0.key) }
    }

    /// 7.1: a pass over some folders forgets only what it looked at. Before,
    /// a Desktop event pruned every other folder's records, so a download
    /// still settling in Downloads started its wait again each time.
    /// Only folders that were listed count (a folder that failed to list
    /// keeps its records), and a folder listed without subfolders covers its
    /// own items only, so a watched folder nested inside it keeps its own.
    public mutating func prune(inFolders folders: [(url: URL, recursive: Bool)], keeping paths: Set<String>) {
        observations = observations.filter { path, _ in
            paths.contains(path) || !folders.contains { Self.covers($0.url, recursive: $0.recursive, path: path) }
        }
    }

    /// Pure: whether a listing of `folder` would have seen `path`.
    public static func covers(_ folder: URL, recursive: Bool, path: String) -> Bool {
        let prefix = folder.path.hasSuffix("/") ? folder.path : folder.path + "/"
        guard path.hasPrefix(prefix) else { return false }
        return recursive || !path.dropFirst(prefix.count).contains("/")
    }
}

/// Rate limits and the loop guard.
public struct FolderRuleRateLimiter {
    /// A rule acts on at most this many items a minute; the rest wait.
    static let perMinute = 120
    /// A rule that acts on items Folder Rules itself just made this many
    /// times within `loopWindow` is in a loop and gets turned off.
    static let loopLimit = 20
    static let loopWindow: TimeInterval = 600

    private var runs: [UUID: [Date]] = [:]
    private var runsOnProduced: [UUID: [Date]] = [:]
    private var produced: [String: Date] = [:]

    public mutating func allows(_ rule: UUID, now: Date) -> Bool {
        let recent = (runs[rule] ?? []).filter { now.timeIntervalSince($0) < 60 }
        runs[rule] = recent
        return recent.count < Self.perMinute
    }

    /// Records a run; true when the rule just tripped the loop guard.
    public mutating func record(_ rule: UUID, now: Date, onProducedItem: Bool) -> Bool {
        runs[rule, default: []].append(now)
        guard onProducedItem else { return false }
        var recent = (runsOnProduced[rule] ?? []).filter { now.timeIntervalSince($0) < Self.loopWindow }
        recent.append(now)
        runsOnProduced[rule] = recent
        return recent.count >= Self.loopLimit
    }

    mutating func noteProduced(device: UInt64, inode: UInt64, now: Date) {
        produced = produced.filter { now.timeIntervalSince($0.value) < Self.loopWindow }
        produced["\(device)|\(inode)"] = now
    }

    func isProduced(_ info: FolderRuleFileInfo, now: Date) -> Bool {
        guard let made = produced["\(info.device)|\(info.inode)"] else { return false }
        return now.timeIntervalSince(made) < Self.loopWindow
    }

    public mutating func reset(_ rule: UUID) {
        runs.removeValue(forKey: rule)
        runsOnProduced.removeValue(forKey: rule)
    }
}

// MARK: - Results

public enum FolderRuleFolderState: Equatable {
    case ok(items: Int)
    case denied
    case missing
    case unreadable(String)

    public var problem: String? {
        switch self {
        case .ok: return nil
        case .denied: return "macOS doesn't let All of MacOS read this folder."
        case .missing: return "The folder is missing."
        case .unreadable(let message): return message
        }
    }
}

/// An item a rule wants to change, waiting for the person's OK.
// 7.55: handed to the rule queue as before the move to AOMCore, where a
// public type no longer has Sendable inferred. 7.57 (audit F01): checked —
// every field is a Sendable value.
public struct FolderRuleApprovalRequest: Identifiable, Equatable, Sendable {
    public var id: String { key }
    public let key: String
    public let ruleID: UUID
    public let folderID: UUID
    public let info: FolderRuleFileInfo
    /// 7.53.6 (Astra 7.53.5 review): the rule as it was when this was
    /// asked. An approval runs only that rule; nil (older callers) is unpinned.
    public var rule: FolderRule? = nil
}

/// One finished run, ready for the activity log.
public struct FolderRuleRunRecord: Equatable {
    public let ruleID: UUID
    public let ruleName: String
    public let folderID: UUID
    public let folderName: String
    public let fileName: String
    let originalPath: String
    public let outcome: FolderRuleRunOutcome
}

public struct FolderRulePassOutput: Equatable {
    public var runs: [FolderRuleRunRecord] = []
    public var approvals: [FolderRuleApprovalRequest] = []
    public var folderStates: [UUID: FolderRuleFolderState] = [:]
    /// Look at these folders again this soon: items still changing, or a rate
    /// limit.
    var rechecks: [UUID: TimeInterval] = [:]
    /// The folders on a server, where macOS doesn't tell of every change.
    var remoteFolders: Set<UUID> = []
    /// Rules the loop guard stopped, with the reason.
    public var stoppedRules: [UUID: String] = [:]
    var consumedGrants: Set<String> = []
    /// Questions there is nothing to ask about any more: the item is gone,
    /// handled, or doesn't match now.
    var withdrawn: Set<String> = []
    /// Show Notification texts per rule, posted once per pass.
    public var notifications: [UUID: [String]] = [:]
    /// 7.2.2: approved or picked items left alone because they changed or
    /// no longer match.
    var skippedApproved = 0
    /// 7.23 (Hazel): cloud-only files left alone by the Leave Them choice,
    /// and those asked to download (rules run once they arrive).
    public var cloudSkipped: [String] = []
    public var cloudDownloading: [String] = []
    /// Requests the provider rejected; these are waiting to retry, not downloading.
    public var cloudFailed: [String] = []

    mutating func recheck(_ folder: UUID, after seconds: TimeInterval) {
        rechecks[folder] = min(rechecks[folder] ?? seconds, seconds)
    }
}

// MARK: - Preview

/// 9.4: what a rule makes of one file: the name and the place it gets, and
/// what else happens to it in words.
public struct FolderRuleChange: Equatable, Sendable {
    public var name: String?
    public var place: String?
    public var others: [String] = []
    /// 9.16: where the item itself ends up, when that is another place or
    /// name; nil for the Trash and for what stays as it is.
    public var target: URL?

    public init(name: String? = nil, place: String? = nil, others: [String] = []) {
        self.name = name
        self.place = place
        self.others = others
    }

    /// The one thing said beside the arrow, and what follows it.
    public var words: (first: String, rest: String?) {
        var parts = [name, place.map { name == nil ? $0 : "in \($0)" }].compactMap { $0 } + others
        guard !parts.isEmpty else { return ("Nothing changes", nil) }
        let first = parts.removeFirst()
        return (first, parts.isEmpty ? nil : parts.joined(separator: ", "))
    }
}

public struct FolderRulePreviewItem: Identifiable, Equatable {
    public enum State: Equatable {
        case willRun
        /// Still downloading or being written.
        case waiting
        /// The rule already ran on it.
        case handled
        /// An earlier rule in the folder takes it first.
        case earlierRule(String)
        /// The rule's conditions don't match (testing one file).
        case noMatch
        /// 7.12 (NEW-2): the rule can't decide this PDF; it stays where it is.
        case needsReview(String)
        /// 7.23: only in iCloud or a file provider (left alone, or downloading first).
        case cloudOnly(FolderRuleCloudPolicy)
    }

    public var id: String
    public var info: FolderRuleFileInfo
    public var state: State
    /// What each action would do ("Move to ~/Pictures/Screenshots/2026-10").
    public var steps: [String]
    /// The same as a new name and place.
    public var change: FolderRuleChange?
    /// The verdict of each condition, in order (✓ / ✗ in the inspector).
    public var conditionResults: [Bool]

    public init(id: String, info: FolderRuleFileInfo, state: State, steps: [String], change: FolderRuleChange? = nil, conditionResults: [Bool]) {
        self.change = change
        self.id = id
        self.info = info
        self.state = state
        self.steps = steps
        self.conditionResults = conditionResults
    }
}

public struct FolderRulePreview: Equatable {
    public var ruleID: UUID
    public var folderState: FolderRuleFolderState
    public var items: [FolderRulePreviewItem]
    /// Unfinished downloads (.crdownload, .download, .part …) left alone.
    public var inProgress: Int
    public var scanned: Int

    public init(ruleID: UUID, folderState: FolderRuleFolderState, items: [FolderRulePreviewItem], inProgress: Int, scanned: Int) {
        self.ruleID = ruleID
        self.folderState = folderState
        self.items = items
        self.inProgress = inProgress
        self.scanned = scanned
    }

    public var willRun: [FolderRulePreviewItem] { items.filter { $0.state == .willRun } }
}

/// Describes what an action would do, without doing it (the dry run).
public enum FolderRulePlanDescriber {
    public static func describe(_ rule: FolderRule, info: FolderRuleFileInfo, now: Date, counter: Int) -> [String] {
        plan(rule, info: info, now: now, counter: counter).steps
    }

    public static func plan(_ rule: FolderRule, info: FolderRuleFileInfo, now: Date, counter: Int) -> (steps: [String], change: FolderRuleChange) {
        var simulated = info
        var lines: [String] = []
        var change = FolderRuleChange()
        for action in rule.actions {
            let context = FolderRulePatterns.Context(info: simulated, now: now, counter: counter)
            let line = describe(action, context: context)
            lines.append(line)
            switch action.kind {
            case .move, .rename: break
            case .moveToTrash: change.place = "the Trash"
            default: change.others.append(line.prefix(1).lowercased() + line.dropFirst())
            }
            switch action.kind {
            case .move, .copy:
                var folder = URL(fileURLWithPath: (action.folderPath as NSString).expandingTildeInPath, isDirectory: true)
                for component in FolderRulePatterns.subfolderComponents(action.subfolderPattern, context) {
                    folder.appendPathComponent(component, isDirectory: true)
                }
                simulated.url = folder.appendingPathComponent(simulated.name)
                if action.kind == .move { change.place = FolderRulesSafety.display(folder) }
            case .rename:
                if let name = FolderRulePatterns.fileName(action.pattern, context) {
                    if name != info.name { change.name = name }
                    simulated.name = name
                    simulated.url = simulated.url.deletingLastPathComponent().appendingPathComponent(name)
                }
            case .compress:
                simulated.name += ".zip"
                simulated.url = simulated.url.deletingLastPathComponent().appendingPathComponent(simulated.name)
                simulated.contentType = "public.zip-archive"
            case .optimizeImage:
                if info.isScreenCapture, FolderRulesImageOptimizer.Format.of(simulated.contentType) == .png,
                   action.image.screenshotOutput != .keep {
                    let format: FolderRulesImageOptimizer.Format = action.image.screenshotOutput == .jpeg ? .jpeg : .heic
                    simulated.name = "\(simulated.baseName).\(format.fileExtension)"
                    simulated.contentType = format.type.identifier
                }
            default:
                break
            }
            if action.kind.endsChain { break }
        }
        let end = simulated.url.deletingLastPathComponent().appendingPathComponent(simulated.name)
        if change.place != "the Trash", end.standardizedFileURL.path != info.url.standardizedFileURL.path { change.target = end }
        return (lines, change)
    }

    public static func describe(_ action: FolderRuleAction, context: FolderRulePatterns.Context) -> String {
        switch action.kind {
        case .move, .copy:
            var folder = URL(fileURLWithPath: (action.folderPath as NSString).expandingTildeInPath, isDirectory: true)
            for component in FolderRulePatterns.subfolderComponents(action.subfolderPattern, context) {
                folder.appendPathComponent(component, isDirectory: true)
            }
            return "\(action.kind == .move ? "Move" : "Copy") to \(FolderRulesSafety.display(folder))"
        case .rename:
            guard let name = FolderRulePatterns.fileName(action.pattern, context) else { return "Rename (the pattern leaves no name)" }
            return "Rename to “\(name)”"
        case .addTags:
            let tags = action.tags.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            return "Add \(tags.count == 1 ? "the tag" : "the tags") \(tags.map { "“\($0)”" }.joined(separator: ", "))"
        case .setColorLabel:
            return action.colorLabel == .none ? "Remove the color label" : "Set the \(action.colorLabel.title.lowercased()) label"
        case .moveToTrash:
            return "Move to the Trash"
        case .compress:
            return "Compress to “\(context.info.name).zip”" + (action.trashOriginal ? ", then move the original to the Trash" : "")
        case .extract:
            return "Extract the archive" + (action.trashOriginal ? ", then move it to the Trash" : "")
        case .optimizeImage:
            var parts: [String] = []
            if action.image.maxDimension > 0 { parts.append("longest side at most \(action.image.maxDimension) px") }
            parts.append("quality \(Int((action.image.clampedQuality * 100).rounded()))%")
            if action.image.stripLocation { parts.append("no location") }
            if action.image.screenshotOutput != .keep, context.info.isScreenCapture,
               FolderRulesImageOptimizer.Format.of(context.info.contentType) == .png {
                parts.append("as \(action.image.screenshotOutput.title)")
            }
            let original = action.image.original == .trash ? "original to the Trash" : "overwrite"
            return "Optimize (\(parts.joined(separator: ", ")); \(original))"
        case .installApp:
            return "Install the app" + (action.install.trashDiskImage ? ", then move the disk image to the Trash" : "")
        case .openWith:
            if action.appPath.isEmpty { return "Open with the default app" }
            return "Open with \(URL(fileURLWithPath: action.appPath).deletingPathExtension().lastPathComponent)"
        case .notify:
            let text = action.message.trimmingCharacters(in: .whitespacesAndNewlines)
            return "Show “\(text.isEmpty ? context.info.name : FolderRulePatterns.expand(text, context))”"
        case .runAutomation:
            return action.automationName.isEmpty ? "Run an automation" : "Run “\(action.automationName)”"
        case .runShortcut:
            return "Run the “\(action.shortcutName.trimmingCharacters(in: .whitespaces))” shortcut"
        }
    }
}

// MARK: - Runner

/// A provider request is not a completed download. Remember the next time a
/// request may be made on the runner's queue, independently of how frequently
/// folder events trigger another pass.
struct FolderRuleCloudRequests {
    enum Observation: Equatable {
        case local, skipped
        case requested(after: TimeInterval)
        case failed(String, after: TimeInterval)
    }

    private struct State {
        var device: UInt64
        var inode: UInt64
        var firstAttempt: Date
        var nextAttempt: Date
        var lastSeen: Date
        var error: String?
    }
    private var states: [String: State] = [:]

    mutating func observe(_ info: FolderRuleFileInfo, policy: FolderRuleCloudPolicy, now: Date,
                          download: (URL) throws -> Void) -> Observation {
        let path = info.url.path
        guard info.isCloudOnly else { states.removeValue(forKey: path); return .local }
        guard policy == .download else { states.removeValue(forKey: path); return .skipped }
        var state = states[path] ?? Self.fresh(info, at: now)
        // A different file took the name, or the clock went back.
        if state.device != info.device || state.inode != info.inode || now < state.lastSeen {
            state = Self.fresh(info, at: now)
        }
        state.lastSeen = now
        if now >= state.nextAttempt {
            do {
                try download(info.url)
                state.error = nil
            } catch {
                state.error = FolderRuleFailure.wrapping(error, "The download request failed.").message
            }
            let wait = FolderRulesRunner.cloudWait(asked: now.timeIntervalSince(state.firstAttempt))
            state.nextAttempt = now.addingTimeInterval(wait)
        }
        states[path] = state
        let delay = max(0, state.nextAttempt.timeIntervalSince(now))
        if let error = state.error { return .failed(error, after: delay) }
        return .requested(after: delay)
    }

    private static func fresh(_ info: FolderRuleFileInfo, at now: Date) -> State {
        State(device: info.device, inode: info.inode, firstAttempt: now, nextAttempt: now, lastSeen: now, error: nil)
    }

    mutating func reset() { states.removeAll() }

    mutating func prune(keeping paths: Set<String>, coveredBy folders: [(url: URL, recursive: Bool)], now: Date) {
        // Only a successful relevant listing can tell us its file is gone.
        // Inactive/unread folders don't retain requests indefinitely either.
        states = states.filter { path, state in
            paths.contains(path) ||
                (now.timeIntervalSince(state.lastSeen) < 86_400 &&
                 !folders.contains { FolderRuleStability.covers($0.url, recursive: $0.recursive, path: path) })
        }
    }
}

/// Runs passes, approved runs, previews and undo on one serial queue, and
/// owns what is remembered between them. Every method here is synchronous
/// and expects to be on `queue` (the engine dispatches; tests call directly),
/// which is what makes the unchecked Sendable conformance hold.
public final class FolderRulesRunner: @unchecked Sendable {
    public let queue = DispatchQueue(label: "com.kyw.allofmacos.folder-rules", qos: .utility)
    public var environment: FolderRulesEnvironment
    public private(set) var memory: FolderRuleMemory
    /// 8.19 perf: the memory as last written (on `queue`); an unchanged
    /// memory is not written again.
    var savedMemory: FolderRuleMemory?
    /// 9.3.1: `memory` holds what the file on the disk lacks: writing it failed.
    /// Reading that file again forgot it, and the rules ran again on what they
    /// had just handled.
    var isUnsaved = false
    /// 9.3.1: what was handled before couldn't be read, so `memory` isn't all of
    /// it and mustn't be written over the file: a run by hand did, and every rule
    /// then acted again on all it had handled.
    private(set) var isPartial = false
    /// Writes `memory` during a long pass, so that AOM quitting in the middle of
    /// one doesn't have its files handled again.
    var keep: (@Sendable () -> Void)?
    var keptAt = ProcessInfo.processInfo.systemUptime
    static let keepsEvery: TimeInterval = 5
    private var stability = FolderRuleStability()
    private var limiter = FolderRuleRateLimiter()
    /// 7.12 (NEW-2): PDFs already recorded as needing review, by key, with
    /// the version seen — recorded once per version, not once per pass.
    private var reviewed: [String: Date] = [:]
    /// What was read of the folders, for the next pass.
    private(set) var readings = FolderRuleReadings()

    func discardReadings() {
        readings = FolderRuleReadings()
    }
    /// A run that failed is tried again after this long, if nothing happens
    /// in the folder before.
    static let retryDelay: TimeInterval = 300
    /// How soon to look again at a folder something is being copied into.
    static let fillingDelay: TimeInterval = 10
    /// At most this many runs per pass, so one pass never holds the queue long.
    static let maxRunsPerPass = 200
    private var cloudRequests = FolderRuleCloudRequests()

    /// How long to wait for a file that was asked of the cloud: as long again
    /// as so far, from 5 seconds to 5 minutes. 9.2: one that couldn't come,
    /// with the Mac offline, was looked for every 5 seconds for as long as
    /// that lasted. One that comes is noticed as a change of its folder.
    static func cloudWait(asked: TimeInterval) -> TimeInterval { min(300, max(5, asked)) }

    private let encodeSignature: (FolderRule) -> String

    public convenience init(environment: FolderRulesEnvironment, memory: FolderRuleMemory = FolderRuleMemory()) {
        self.init(environment: environment, memory: memory, encodeSignature: { $0.conditionSignature })
    }

    init(environment: FolderRulesEnvironment, memory: FolderRuleMemory = FolderRuleMemory(),
         encodeSignature: @escaping (FolderRule) -> String) {
        self.environment = environment
        self.memory = memory
        self.encodeSignature = encodeSignature
    }

    /// Only the serialized conditions are reusable, and only within one immutable
    /// config/draft. Never reuse a match, approval, item check or action outcome.
    private func signature<Key: Hashable>(_ rule: FolderRule, key: Key, cache: inout [Key: String]) -> String {
        if let value = cache[key] { return value }
        let value = encodeSignature(rule)
        cache[key] = value
        return value
    }

    private var executor: FolderRuleExecutor { FolderRuleExecutor(environment: environment) }

    // 7.55: handed to the rule queue; 7.57 (audit F01): checked.
    public struct PassInput: Sendable {
        public var config: FolderRulesConfig
        /// Only these folders; nil for all.
        var folderIDs: Set<UUID>?
        /// Items already waiting for approval.
        public var pending: Set<String> = []
        /// Items the person approved in advance (Turn On after the preview).
        public var granted: Set<String> = []
        /// Where the items waiting for approval were, by folder and key.
        var asked: [UUID: [String: String]] = [:]
    }

    /// One pass over the watched folders: each item goes to the first rule
    /// that matches it and hasn't handled it yet (Hazel's order).
    public func pass(_ input: PassInput) -> FolderRulePassOutput {
        var output = FolderRulePassOutput()
        let now = environment.now()
        var seenPaths: Set<String> = []
        var listed: [(url: URL, recursive: Bool)] = []
        var runsThisPass = 0
        var pdfs = Set<String>()
        var pending = input.pending
        if input.config.cloudFiles == .skip { cloudRequests.reset() }
        if input.folderIDs == nil { readings.startFullPass() }
        for folder in input.config.folders where input.folderIDs?.contains(folder.id) ?? true {
            let rules = input.config.rules(in: folder.id).filter { $0.isEnabled && $0.problems.isEmpty }
            guard !rules.isEmpty else { continue }
            // Preserve the first-ID lookup for settled checks, but record the
            // executing rule's own signature even if an import duplicated an ID.
            let signatures = rules.map(encodeSignature)
            let first = Dictionary(zip(rules.map(\.id), signatures), uniquingKeysWith: { a, _ in a })
            let listing = readings.list(folder.url, includeSubfolders: rules.contains(where: \.includeSubfolders))
            if !readings.isLocal { output.remoteFolders.insert(folder.id) }
            let entries: [(url: URL, depth: Int)]
            switch listing {
            case .failure(let error):
                output.folderStates[folder.id] = Self.state(error)
                continue
            case .success(let found):
                entries = found
                listed.append((folder.url, rules.contains(where: \.includeSubfolders)))
                output.folderStates[folder.id] = .ok(items: found.count)
                // 9.3.1: put away by hand, or renamed and asked about anew below.
                // The question stayed, and its answer did nothing.
                for (key, path) in input.asked[folder.id] ?? [:] where !FolderRulesSafety.exists(path) {
                    pending.remove(key)
                    output.withdrawn.insert(key)
                }
            }
            let sizes = rules.contains { $0.conditions.contains { $0.attribute == .size } }
            for entry in entries {
                guard var info = readings.read(entry.url, depth: entry.depth, directorySizes: sizes) else { continue }
                seenPaths.insert(info.url.path)
                guard stability.isStable(info, now: now) else {
                    output.recheck(folder.id, after: FolderRuleStability.quietPeriod + 0.5)
                    continue
                }
                // 7.23 (Hazel): a placeholder has no content to match or move.
                switch cloudRequests.observe(info, policy: input.config.cloudFiles,
                                             now: info.isCloudOnly ? environment.now() : now, download: environment.download) {
                case .local: break
                case .skipped:
                    output.cloudSkipped.append(info.name)
                    continue
                case .requested(let delay):
                    output.cloudDownloading.append(info.name)
                    output.recheck(folder.id, after: delay)
                    continue
                case .failed(let reason, let delay):
                    output.cloudFailed.append("\(info.name): \(reason)")
                    output.recheck(folder.id, after: delay)
                    continue
                }
                let asked = askPDF(&info, for: rules, signatures: signatures, first: first, pending: pending, now: now)
                if !asked.isEmpty { pdfs.insert(FolderRuleMemory.fileKey(info)) }
                for (index, rule) in rules.enumerated() {
                    let key = FolderRuleMemory.key(rule: rule.id, info)
                    let known = asked[index]?.known
                    if known == .review { break }
                    // 7.12 (NEW-2): a PDF the rule can't decide is recorded for
                    // review and given to no later rule in this pass.
                    if known == nil, let reason = Self.reviewReason(rule, info, now: now) {
                        if !memory.isSettled(key, signature: first[rule.id] ?? signatures[index]), reviewed[key] != (info.dateModified ?? .distantPast) {
                            if reviewed.count > 2_000 { reviewed.removeAll() }
                            reviewed[key] = info.dateModified ?? .distantPast
                            output.runs.append(Self.reviewRecord(rule, info: info, folder: folder, reason: reason))
                        }
                        note(.review, asked[index], info)
                        break
                    }
                    guard known.map({ $0 == .yes }) ?? FolderRuleMatcher.matches(rule, info, now: now) else {
                        note(.no, asked[index], info)
                        memory.forget(key)
                        if pending.contains(key) { output.withdrawn.insert(key) }
                        continue
                    }
                    note(.yes, asked[index], info)
                    memory.touch(key, now: now)
                    if memory.isSettled(key, signature: first[rule.id] ?? signatures[index]) {
                        // Run from the preview while the question was on its way.
                        if pending.contains(key) { output.withdrawn.insert(key) }
                        continue
                    }
                    if pending.contains(key) { break }
                    // 9.3.1: a folder that is copied or unpacked here changes
                    // inside, not itself, once its first items are there.
                    if info.isDirectory {
                        let state = FolderRuleFileReader.fillState(info.url, now: now)
                        // A download can stay paused indefinitely. Its rename
                        // or removal will notify the existing folder watcher.
                        if state == .writing { output.recheck(folder.id, after: Self.fillingDelay) }
                        if state != .quiet { break }
                    }
                    if rule.needsApproval, !input.granted.contains(key) {
                        output.approvals.append(FolderRuleApprovalRequest(key: key, ruleID: rule.id, folderID: folder.id, info: info, rule: rule))
                        break
                    }
                    // A checkpoint can fail mid-pass, before the engine sees
                    // the write error. Leave later grants and files untouched.
                    guard !isUnsaved else {
                        output.recheck(folder.id, after: Self.retryDelay)
                        break
                    }
                    guard runsThisPass < Self.maxRunsPerPass, limiter.allows(rule.id, now: now) else {
                        output.recheck(folder.id, after: runsThisPass >= Self.maxRunsPerPass ? 1 : 15)
                        break
                    }
                    runsThisPass += 1
                    if input.granted.contains(key) { output.consumedGrants.insert(key) }
                    run(rule, signature: signatures[index], info: info, key: key, folder: folder, now: now, into: &output)
                    if !memory.isSettled(key, signature: signatures[index]) { output.recheck(folder.id, after: Self.retryDelay) }
                    break
                }
            }
        }
        if input.folderIDs != nil {
            stability.prune(inFolders: listed, keeping: seenPaths)
        } else {
            stability.prune(keeping: seenPaths)
            readings.endFullPass(seen: seenPaths)
            memory.keepPDFAnswers(of: pdfs)
            // 9.3.1: each look at one folder went through every item remembered.
            memory.prune(now: now, ruleIDs: Set(input.config.rules.map(\.id)))
        }
        cloudRequests.prune(keeping: seenPaths, coveredBy: listed, now: now)
        return output
    }

    /// A rule that reads this PDF, and what the page said to it if that is known.
    private struct PDFQuestion {
        var rule: FolderRule
        var question: String
        var known: FolderRuleMemory.PDFAnswer.Kind?
    }

    /// The rules the PDF's text decides for, by their place in `rules`. The
    /// page is opened when one has no answer for this version of the file, or
    /// is about to act on it: its actions may need the text.
    private func askPDF(_ info: inout FolderRuleFileInfo, for rules: [FolderRule], signatures: [String],
                        first: [UUID: String], pending: Set<String>, now: Date) -> [Int: PDFQuestion] {
        guard info.hasPage else { return [:] }
        var asked: [Int: PDFQuestion] = [:]
        for (index, rule) in rules.enumerated() where rule.readsPDFText && FolderRuleMatcher.matchesApartFromPDF(rule, info, now: now) {
            var ask = PDFQuestion(rule: rule, question: rule.pdfQuestion(signatures[index]))
            ask.known = memory.pdfAnswer(to: ask.question, of: rule.id, info)
            if ask.known == .yes {
                let key = FolderRuleMemory.key(rule: rule.id, info)
                if !memory.isSettled(key, signature: first[rule.id] ?? signatures[index]), !pending.contains(key) { ask.known = nil }
            }
            asked[index] = ask
        }
        Self.attachPDF(&info, rules: asked.values.filter { $0.known == nil }.map(\.rule))
        return asked
    }

    /// With “any”, another condition can decide now and not later, so its
    /// answer says nothing about the text.
    private func note(_ kind: FolderRuleMemory.PDFAnswer.Kind, _ asked: PDFQuestion?, _ info: FolderRuleFileInfo) {
        guard let asked, asked.known == nil, asked.rule.match != .any, info.pdf?.isFinal == true else { return }
        memory.note(kind, to: asked.question, of: asked.rule.id, info)
    }

    /// Runs the items the person approved, if they still match.
    func runApproved(_ requests: [FolderRuleApprovalRequest], config: FolderRulesConfig) -> FolderRulePassOutput {
        var output = FolderRulePassOutput()
        let now = environment.now()
        var signatures: [UUID: String] = [:] // first rule with this ID in this config
        for request in requests {
            guard let rule = config.rules.first(where: { $0.id == request.ruleID }),
                  request.rule.map({ $0.sameBehaviour(as: rule) }) ?? true,
                  let folder = config.folder(request.folderID),
                  var info = FolderRuleFileReader.read(request.info.url, depth: request.info.depth,
                                                       directorySizes: rule.conditions.contains { $0.attribute == .size }) else {
                output.skippedApproved += 1; continue
            }
            // The exact reviewed version must still be there, not just its
            // inode. Do this before PDF/OCR, which must not hydrate an item
            // that became cloud-only while the question was on screen.
            guard Self.isSameReviewedVersion(request.info, info) else { output.skippedApproved += 1; continue }
            Self.attachPDF(&info, rules: [rule])
            guard Self.reviewReason(rule, info, now: now) == nil, FolderRuleMatcher.matches(rule, info, now: now),
                  !(info.isDirectory && FolderRuleFileReader.isFilling(info.url, now: now)),
                  info.reviewedVersion == AOMFileSlot.stamp(info.url.path) else {
                output.skippedApproved += 1; continue
            }
            let key = FolderRuleMemory.key(rule: rule.id, info)
            let encoded = signature(rule, key: rule.id, cache: &signatures)
            guard !memory.isSettled(key, signature: encoded) else { continue }
            run(rule, signature: encoded, info: info, key: key, folder: folder, now: now, into: &output)
        }
        return output
    }

    /// The rules an item's first page is read for. 7.27: it (and OCR) is read
    /// only when a rule that reads it matches on everything else. When none
    /// does, the text cannot change any rule's verdict (matchesApartFromPDF
    /// assumes the PDF conditions pass), so reading it was wasted. 9.2: in a
    /// preview too, which opened every PDF of the folder.
    static func pdfReaders(_ rules: [FolderRule], of info: FolderRuleFileInfo, now: Date) -> [FolderRule] {
        rules.filter { $0.readsPDFText && FolderRuleMatcher.matchesApartFromPDF($0, info, now: now) }
    }

    /// 7.12 (NEW-2): the first page's text, for PDFs only and only when one
    /// of `rules` reads it; scans are recognized when such a rule asks.
    static func attachPDF(_ info: inout FolderRuleFileInfo, rules: [FolderRule]) {
        let readers = rules.filter(\.readsPDFText)
        guard !readers.isEmpty, info.hasPage, !info.isCloudOnly else { return }
        info.pdf = FolderRulePDFText.read(info, recognizesScans: readers.contains(where: \.recognizesScans))
    }

    /// Why `rule` can't decide this item now, or nil (it can, or it isn't the rule's).
    static func reviewReason(_ rule: FolderRule, _ info: FolderRuleFileInfo, now: Date) -> String? {
        guard rule.readsPDFText else { return nil }
        let info = info.seen(by: rule)
        guard let pdf = info.pdf else {
            // A Rename that reads a PDF, on something that isn't one.
            let renamesFromPDF = rule.actions.contains { $0.kind == .rename && FolderRulePatterns.usesPDFTokens($0.pattern) }
            return renamesFromPDF && FolderRuleMatcher.matches(rule, info, now: now) ? "it isn't a PDF or HWP, so its name can't come from its text" : nil
        }
        let concerns = pdf.state == .read ? FolderRuleMatcher.matches(rule, info, now: now)
            : FolderRuleMatcher.matchesApartFromPDF(rule, info, now: now)
        return concerns ? FolderRulePDFText.reviewReason(rule, pdf) : nil
    }

    static func reviewRecord(_ rule: FolderRule, info: FolderRuleFileInfo, folder: FolderRuleFolder, reason: String) -> FolderRuleRunRecord {
        let step = FolderRuleStepRecord(action: rule.actions.first?.kind ?? .notify, result: .skipped,
                                        summary: "Needs review: \(reason). Left where it is.")
        return FolderRuleRunRecord(ruleID: rule.id, ruleName: rule.name, folderID: folder.id, folderName: folder.name,
                                   fileName: info.name, originalPath: info.url.path,
                                   outcome: FolderRuleRunOutcome(steps: [step], finalURL: info.url))
    }

    /// Pure: whether a re-read item is the one that was shown (same volume
    /// and inode; an item read without them counts as the same).
    static func isSameItem(_ shown: FolderRuleFileInfo, _ now: FolderRuleFileInfo) -> Bool {
        guard shown.inode != 0 else { return true }
        return shown.inode == now.inode && shown.device == now.device
    }

    static func isSameReviewedVersion(_ shown: FolderRuleFileInfo, _ now: FolderRuleFileInfo) -> Bool {
        guard !shown.isCloudOnly, !now.isCloudOnly, let shownVersion = shown.reviewedVersion,
              Self.isSameItem(shown, now), shownVersion == now.reviewedVersion else { return false }
        return true
    }

    /// The manual "Install Disk Image…": no folder rule, the person chose the file.
    func installManually(_ image: URL, options: FolderRuleInstallOptions) -> FolderRuleRunOutcome {
        var outcome = FolderRuleRunOutcome(finalURL: image)
        do {
            let info = FolderRuleFileReader.read(image) ?? FolderRuleFileInfo(url: image)
            let step = try FolderRulesDiskImageInstaller.install(info.url, options: options, environment: environment, interactive: true)
            outcome.steps.append(step.record)
            outcome.finalURL = step.next
            if let produced = step.produced { outcome.produced.append(produced) }
        } catch {
            outcome.failed = true
            outcome.steps.append(FolderRuleStepRecord(action: .installApp, result: .failed,
                                                      summary: FolderRuleFailure.wrapping(error, "The install failed.").message))
        }
        return outcome
    }

    private func run(_ rule: FolderRule, signature: String, info: FolderRuleFileInfo, key: String,
                     folder: FolderRuleFolder, now: Date, into output: inout FolderRulePassOutput) {
        let onProduced = limiter.isProduced(info, now: now)
        let before = memory.entries[key].flatMap { $0.signature == signature ? $0.progress : nil }
        let outcome = executor.run(rule, on: info, in: folder.url, counter: memory.counter(for: rule.id), after: before)
        // The number is on a file now, even if a later step failed.
        if outcome.usedCounter { memory.advanceCounter(for: rule.id) }
        if outcome.failed {
            memory.markFailed(key, signature: signature, now: now, progress: outcome.progress)
        } else {
            memory.markHandled(key, signature: signature, now: now)
        }
        for made in outcome.produced {
            guard let produced = FolderRuleFileReader.read(made) else { continue }
            limiter.noteProduced(device: produced.device, inode: produced.inode, now: now)
            memory.markHandled(FolderRuleMemory.key(rule: rule.id, produced), signature: signature, now: now)
        }
        if limiter.record(rule.id, now: now, onProducedItem: onProduced) {
            output.stoppedRules[rule.id] = "it kept acting on files Folder Rules had just made (\(FolderRuleRateLimiter.loopLimit) times in \(Int(FolderRuleRateLimiter.loopWindow / 60)) minutes), which looks like a loop"
            limiter.reset(rule.id)
        }
        if !outcome.notifications.isEmpty { output.notifications[rule.id, default: []].append(contentsOf: outcome.notifications) }
        output.runs.append(FolderRuleRunRecord(ruleID: rule.id, ruleName: rule.name, folderID: folder.id, folderName: folder.name,
                                               fileName: info.name, originalPath: info.url.path, outcome: outcome))
        let time = ProcessInfo.processInfo.systemUptime
        if let keep, time - keptAt >= Self.keepsEvery {
            keep()
            keptAt = ProcessInfo.processInfo.systemUptime
        }
    }

    /// The person chose Skip: those items count as handled by their rule.
    func markSkipped(_ requests: [FolderRuleApprovalRequest], config: FolderRulesConfig) {
        let now = environment.now()
        var signatures: [UUID: String] = [:] // first rule with this ID in this config
        for request in requests {
            guard let rule = config.rules.first(where: { $0.id == request.ruleID }) else { continue }
            let encoded = signature(rule, key: rule.id, cache: &signatures)
            memory.markHandled(request.key, signature: encoded, now: now)
        }
    }

    /// The memory that was read from the disk (on `queue`), written again only
    /// when it differs from what is there.
    public func adopt(_ memory: FolderRuleMemory, isSaved: Bool = false) {
        adopt(memory, isSaved: isSaved, isPartial: false)
    }

    /// `isPartial`: the file couldn't be read, and `memory` stands in for it.
    func adopt(_ memory: FolderRuleMemory, isSaved: Bool, isPartial: Bool) {
        self.memory = memory
        savedMemory = isSaved ? memory : nil
        isUnsaved = false
        self.isPartial = isPartial
    }

    /// The file can be read now: what was run by hand meanwhile counts too.
    func complete(with memory: FolderRuleMemory, isSaved: Bool) {
        let meanwhile = self.memory
        adopt(memory, isSaved: isSaved)
        self.memory.add(meanwhile)
    }

    /// What these rules gave up on is tried again.
    func tryAgain(_ rules: Set<UUID>) { memory.forgetFailures(of: rules) }

    /// Forgets what a rule did, so it runs on everything that matches again.
    public func forget(rule: UUID) {
        memory.entries = memory.entries.filter { !$0.key.hasPrefix(rule.uuidString + "|") }
        limiter.reset(rule)
    }

    public func undo(_ steps: [FolderRuleStepRecord]) -> (steps: [FolderRuleStepRecord], failure: String?) {
        undo(steps, of: nil)
    }

    /// `rule`: the one that did them. 9.3.1: it leaves what comes back alone. A
    /// file that comes back from another drive is a new one to macOS, so the
    /// rule moved it away again two seconds after the Undo.
    func undo(_ steps: [FolderRuleStepRecord], of rule: FolderRule?) -> (steps: [FolderRuleStepRecord], failure: String?) {
        let result = executor.takeBack(steps)
        if let rule {
            let now = environment.now(), signature = encodeSignature(rule)
            for info in result.places.compactMap({ FolderRuleFileReader.read($0) }) {
                memory.markHandled(FolderRuleMemory.key(rule: rule.id, info), signature: signature, now: now)
            }
        }
        return (result.steps, result.failure)
    }

    /// The dry run: what `rule` would do now in its folder, as if it were on,
    /// with the folder's other rules in their order. Nothing is changed.
    /// 9.2: it ends early for a draft that was edited meanwhile.
    public func preview(_ rule: FolderRule, config: FolderRulesConfig, isCancelled: () -> Bool = { false }) -> FolderRulePreview {
        let now = environment.now()
        guard !isCancelled(), let folder = config.folder(rule.folderID) else {
            return FolderRulePreview(ruleID: rule.id, folderState: .missing, items: [], inProgress: 0, scanned: 0)
        }
        var ordered = config.rules(in: folder.id).filter { $0.isEnabled || $0.id == rule.id }
        if let index = ordered.firstIndex(where: { $0.id == rule.id }) { ordered[index] = rule } else { ordered.append(rule) }
        let listing = FolderRuleFileReader.list(folder.url, includeSubfolders: rule.includeSubfolders)
        guard case .success(let entries) = listing else {
            if case .failure(let error) = listing {
                return FolderRulePreview(ruleID: rule.id, folderState: Self.state(error), items: [], inProgress: 0, scanned: 0)
            }
            return FolderRulePreview(ruleID: rule.id, folderState: .missing, items: [], inProgress: 0, scanned: 0)
        }
        var items: [FolderRulePreviewItem] = []
        var inProgress = 0
        // Key by position, not ID: the draft can differ from the saved rule,
        // and distinct earlier rules can share an ID in an imported config.
        let preceding = ordered.prefix(while: { $0.id != rule.id })
        var signatures: [Int: String] = [:]
        let sizes = rule.conditions.contains { $0.attribute == .size }
        for entry in entries {
            if isCancelled() { break }
            if FolderRuleFileReader.isInProgressName(entry.url.lastPathComponent) { inProgress += 1; continue }
            guard var info = FolderRuleFileReader.read(entry.url, depth: entry.depth, directorySizes: sizes) else { continue }
            if info.isCloudOnly {
                // A content condition may match after download, but preview
                // itself is only a read of metadata, not a download request.
                guard FolderRuleMatcher.matchesApartFromPDF(rule, info, now: now) else { continue }
                let key = FolderRuleMemory.key(rule: rule.id, info)
                let plan = FolderRulePlanDescriber.plan(rule, info: info, now: now, counter: memory.counter(for: rule.id))
                items.append(FolderRulePreviewItem(id: key, info: info, state: .cloudOnly(config.cloudFiles),
                                                   steps: plan.steps, change: plan.change,
                                                   conditionResults: FolderRuleMatcher.evaluate(rule, info, now: now)))
                continue
            }
            Self.attachPDF(&info, rules: Self.pdfReaders(ordered, of: info, now: now))
            let review = Self.reviewReason(rule, info, now: now)
            guard review != nil || FolderRuleMatcher.matches(rule, info, now: now) else { continue }
            if info.isDirectory, FolderRuleFileReader.fillState(info.url, now: now) == .downloading {
                inProgress += 1
                continue
            }
            let key = FolderRuleMemory.key(rule: rule.id, info)
            var state = review.map { FolderRulePreviewItem.State.needsReview($0) } ?? .willRun
            for (index, earlier) in preceding.enumerated() where earlier.problems.isEmpty {
                let earlierKey = FolderRuleMemory.key(rule: earlier.id, info)
                if FolderRuleMatcher.matches(earlier, info, now: now),
                   !memory.isSettled(earlierKey, signature: signature(earlier, key: index, cache: &signatures)) {
                    state = .earlierRule(earlier.name)
                    break
                }
            }
            if state == .willRun {
                if memory.isSettled(key, signature: signature(rule, key: preceding.count, cache: &signatures)) {
                    state = .handled
                } else if let modified = info.dateModified, now.timeIntervalSince(modified) < FolderRuleStability.quietPeriod {
                    state = .waiting
                }
            }
            let plan = FolderRulePlanDescriber.plan(rule, info: info, now: now, counter: memory.counter(for: rule.id))
            items.append(FolderRulePreviewItem(id: key, info: info, state: state, steps: plan.steps, change: plan.change,
                                               conditionResults: FolderRuleMatcher.evaluate(rule, info, now: now)))
        }
        return FolderRulePreview(ruleID: rule.id, folderState: .ok(items: entries.count), items: items,
                                 inProgress: inProgress, scanned: entries.count)
    }

    /// 7.23: the cloud-only files a pass left alone or is downloading, in
    /// Hazel's words — "" when there were none.
    public static func cloudSummary(skipped: Int, downloading: Int, failed: Int = 0) -> String {
        var parts: [String] = []
        if skipped > 0 { parts.append("Skipped \(skipped) cloud-only file\(skipped == 1 ? "" : "s")") }
        if downloading > 0 { parts.append("Download requested for \(downloading) cloud-only file\(downloading == 1 ? "" : "s")") }
        if failed > 0 { parts.append("Couldn't request \(failed) cloud-only file\(failed == 1 ? "" : "s"); will retry") }
        return parts.joined(separator: " · ")
    }

    /// One file against one rule (the inspector's "Test a file").
    public func test(_ rule: FolderRule, file: URL) -> FolderRulePreviewItem? {
        let now = environment.now()
        guard let info = FolderRuleFileReader.read(file, directorySizes: rule.conditions.contains { $0.attribute == .size }) else {
            return nil
        }
        return test(rule, info: info, now: now)
    }

    /// Inspect metadata for a cloud-only item without guessing the active
    /// download policy or opening its contents. Other callers may supply
    /// synthetic observations here without touching a real file provider.
    func test(_ rule: FolderRule, info observed: FolderRuleFileInfo, now: Date) -> FolderRulePreviewItem {
        var info = observed
        if info.isCloudOnly, FolderRuleMatcher.matchesApartFromPDF(rule, info, now: now) {
            return FolderRulePreviewItem(id: FolderRuleMemory.key(rule: rule.id, info), info: info,
                                         state: .needsReview("The file is only in the cloud. Test again after it has downloaded."),
                                         steps: [], conditionResults: FolderRuleMatcher.evaluate(rule, info, now: now))
        }
        Self.attachPDF(&info, rules: [rule])
        let review = Self.reviewReason(rule, info, now: now)
        let matches = review == nil && FolderRuleMatcher.matches(rule, info, now: now)
        let plan = matches ? FolderRulePlanDescriber.plan(rule, info: info, now: now, counter: memory.counter(for: rule.id)) : ([], .init())
        return FolderRulePreviewItem(id: FolderRuleMemory.key(rule: rule.id, info), info: info,
                                     state: review.map { .needsReview($0) } ?? (matches ? .willRun : .noMatch),
                                     steps: plan.steps, change: matches ? plan.change : nil,
                                     conditionResults: FolderRuleMatcher.evaluate(rule, info, now: now))
    }

    public static func state(_ error: FolderRuleFileReader.ListingError) -> FolderRuleFolderState {
        switch error {
        case .denied: return .denied
        case .missing: return .missing
        case .unreadable(let message): return .unreadable(message)
        }
    }
}
