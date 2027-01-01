import CryptoKit
import Foundation

// The Folder Rules data model (3.4.0, Hazel-style folder automation). Every
// type is Codable and decodes leniently: a field added in a later version
// falls back to its default, so an older or hand-edited rules.json still
// loads. Stored in Application Support/AllOfMacOS/FolderRules/rules.json.

/// Everything the user set up: the master switch, the watched folders and
/// their rules. Rules run in array order within their folder.
public struct FolderRulesConfig: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version = FolderRulesConfig.currentVersion
    /// The module's master switch. Off by default, like every template.
    public var isEnabled = false
    public var folders: [FolderRuleFolder] = []
    public var rules: [FolderRule] = []
    /// Entries the last decode skipped or rules it turned off because part
    /// of them could not be read. Never written back.
    public var decodeLosses = 0
    /// 7.23 (Hazel): what rules do with files that are only in the cloud.
    public var cloudFiles: FolderRuleCloudPolicy = .download

    public init(isEnabled: Bool = false, folders: [FolderRuleFolder] = [], rules: [FolderRule] = []) {
        self.isEnabled = isEnabled
        self.folders = folders
        self.rules = rules
    }

    public enum CodingKeys: String, CodingKey { case version, isEnabled, folders, rules, cloudFiles }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? Self.currentVersion
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        cloudFiles = (try? c.decodeIfPresent(FolderRuleCloudPolicy.self, forKey: .cloudFiles)) ?? .download
        // Element by element (Codex audit F02): one malformed rule used to
        // empty the whole list, and the next save wrote that empty list.
        let folderList = try? c.decode(LossyArray<FolderRuleFolder>.self, forKey: .folders)
        let ruleList = try? c.decode(LossyArray<FolderRule>.self, forKey: .rules)
        folders = folderList?.elements ?? []
        rules = ruleList?.elements ?? []
        // Missing legacy lists start empty; present but malformed lists need a copy too.
        decodeLosses = folderList?.dropped ?? (c.contains(.folders) ? 1 : 0)
        decodeLosses += ruleList?.dropped ?? (c.contains(.rules) ? 1 : 0)
        decodeLosses += rules.filter(\.isDamaged).count
    }

    public func rules(in folderID: UUID) -> [FolderRule] { rules.filter { $0.folderID == folderID } }
    public func folder(_ id: UUID) -> FolderRuleFolder? { folders.first { $0.id == id } }
}

/// 7.23 (DeepSeek design reference §2.3): Hazel's two choices for files
/// whose content is only in iCloud or a file provider.
public enum FolderRuleCloudPolicy: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Download first, then apply the rules (the default: rules see every file).
    case download
    /// Leave them as they are; they are counted as skipped.
    case skip

    public var title: String { self == .download ? "Download, Then Apply" : "Leave Them" }
    public var explanation: String {
        switch self {
        case .download: "Cloud-only files are downloaded before rules are applied to them."
        case .skip: "Cloud-only files are left as they are and rules are not applied to them."
        }
    }
}

/// A folder the user picked to watch (Downloads, Desktop, or one added with
/// Add Folder…). Rules only ever act on items inside it.
public struct FolderRuleFolder: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// Absolute, standardized path.
    public var path: String

    public init(id: UUID = UUID(), path: String) {
        self.id = id
        self.path = (path as NSString).standardizingPath
    }

    public var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
    public var name: String { FileManager.default.displayName(atPath: path) }

    public enum CodingKeys: String, CodingKey { case id, path }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        path = ((try c.decode(String.self, forKey: .path)) as NSString).standardizingPath
    }
}

/// How a rule's conditions combine: "If [all] of the following are true".
public enum FolderRuleMatch: String, Codable, CaseIterable, Identifiable, Sendable {
    case all, any, none
}

/// One rule: conditions, then actions run in order on each matching item.
public struct FolderRule: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var folderID: UUID
    public var name: String
    /// Every rule starts off; turning it on shows the preview first.
    public var isEnabled = false
    public var match: FolderRuleMatch = .all
    public var conditions: [FolderRuleCondition] = []
    public var actions: [FolderRuleAction] = []
    /// Top level only by default (Hazel's default too).
    public var includeSubfolders = false
    /// Destructive actions and installs ask first unless this is on.
    public var runWithoutAsking = false
    /// 7.12 (Codex NEW-2): a PDF with no text on its first page has that page
    /// read on this Mac (Vision, Korean and English). Off: such a PDF needs review.
    public var recognizesScans = false
    /// The template this rule was made from, if any.
    public var templateID: String?
    /// A condition or action of this rule could not be read: it was
    /// dropped and the rule turned off, because a rule missing a condition
    /// matches more than it was written to. Never written back.
    public var isDamaged = false

    public init(id: UUID = UUID(), folderID: UUID, name: String, isEnabled: Bool = false, match: FolderRuleMatch = .all,
         conditions: [FolderRuleCondition] = [], actions: [FolderRuleAction] = [],
         includeSubfolders: Bool = false, runWithoutAsking: Bool = false, templateID: String? = nil) {
        self.id = id
        self.folderID = folderID
        self.name = name
        self.isEnabled = isEnabled
        self.match = match
        self.conditions = conditions
        self.actions = actions
        self.includeSubfolders = includeSubfolders
        self.runWithoutAsking = runWithoutAsking
        self.templateID = templateID
    }

    public enum CodingKeys: String, CodingKey {
        case id, folderID, name, isEnabled, match, conditions, actions, includeSubfolders, runWithoutAsking, templateID, recognizesScans
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        folderID = try c.decode(UUID.self, forKey: .folderID)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Rule"
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        match = (try? c.decodeIfPresent(FolderRuleMatch.self, forKey: .match)) ?? .all
        let conditionList = (try? c.decodeIfPresent(LossyArray<FolderRuleCondition>.self, forKey: .conditions)) ?? LossyArray()
        let actionList = (try? c.decodeIfPresent(LossyArray<FolderRuleAction>.self, forKey: .actions)) ?? LossyArray()
        conditions = conditionList.elements
        actions = actionList.elements
        includeSubfolders = try c.decodeIfPresent(Bool.self, forKey: .includeSubfolders) ?? false
        runWithoutAsking = try c.decodeIfPresent(Bool.self, forKey: .runWithoutAsking) ?? false
        templateID = try c.decodeIfPresent(String.self, forKey: .templateID)
        recognizesScans = try c.decodeIfPresent(Bool.self, forKey: .recognizesScans) ?? false
        if conditionList.dropped + actionList.dropped > 0 {
            isDamaged = true
            isEnabled = false
        }
    }

    /// What changes whether an item matches. Hazel re-checks items a rule
    /// already handled when its conditions change; the memory keys on this.
    /// 9.2 (re-review 10-45): 16 bytes of its SHA-256. The memory kept the
    /// conditions themselves, whole, beside each item.
    public var conditionSignature: String { Self.signature(ofConditions: conditionText) }

    static func signature(ofConditions text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(16).hex
    }

    /// Whether `text` is such a signature, not the conditions of before 9.2.
    static func isSignature(_ text: String) -> Bool {
        text.utf8.count == 32 && text.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    var conditionText: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let parts = conditions.map { condition -> String in
            var plain = condition
            plain.id = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
            return (try? encoder.encode(plain)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        }
        return "\(match.rawValue)|\(includeSubfolders)|" + (recognizesScans ? "ocr|" : "") + parts.joined(separator: ";")
    }

    /// Whether a change inside a subfolder can matter to the rule: it takes
    /// items from there, or asks how large a folder is.
    var looksIntoSubfolders: Bool { includeSubfolders || conditions.contains { $0.attribute == .size } }

    /// Whether an item can come to match while nothing happens to it: it gets older.
    var changesWithTime: Bool {
        conditions.contains { [.dateAdded, .dateCreated, .dateModified, .dateLastOpened].contains($0.attribute) }
    }

    /// 7.12 (NEW-2): the rule reads a PDF's first page — a PDF Text condition,
    /// or {after:…} / {pdfdate} in a Rename. Only then is any PDF opened.
    public var readsPDFText: Bool {
        conditions.contains { $0.attribute == .pdfText }
            || actions.contains { $0.kind == .rename && FolderRulePatterns.usesPDFTokens($0.pattern) }
    }

    /// What the rule asks of a PDF's text: its conditions (`signature`) and
    /// what a Rename takes from the page.
    func pdfQuestion(_ signature: String) -> String {
        ([signature] + actions.filter { $0.kind == .rename }.map(\.pattern)).joined(separator: "|")
    }

    /// The actions that change or remove the item, which ask first unless
    /// the rule runs without asking.
    /// 7.53.6: whether `other` does the same thing to the same items — the
    /// name, on/off and ask-first switches aside. An approval given for one
    /// is not an approval for a rule that was edited since.
    public func sameBehaviour(as other: FolderRule) -> Bool {
        id == other.id && folderID == other.folderID && match == other.match && conditions == other.conditions
            && actions == other.actions && includeSubfolders == other.includeSubfolders
            && recognizesScans == other.recognizesScans
    }

    /// 7.53.6: every step, in order, as the approval card lists them
    /// ("Optimize Image (original to the Trash) → Move to Trash").
    public var stepsSummary: String {
        actions.map(\.stepTitle).joined(separator: " → ")
    }

    public var actionsNeedingApproval: [FolderRuleAction] { actions.filter(\.needsApproval) }
    public var needsApproval: Bool { !runWithoutAsking && !actionsNeedingApproval.isEmpty }

    /// Why the rule can't run yet, in the editor's words. Empty when it can.
    public var problems: [String] {
        var found: [String] = []
        if conditions.isEmpty { found.append("Add at least one condition.") }
        if actions.isEmpty { found.append("Add at least one action.") }
        for condition in conditions { if let problem = condition.problem { found.append(problem) } }
        for action in actions { if let problem = action.problem { found.append(problem) } }
        if let trash = actions.firstIndex(where: { $0.kind.endsChain }), trash < actions.count - 1 {
            found.append("“\(actions[trash].kind.title)” must be the last action: the item is gone after it.")
        }
        return found
    }

    /// 9.3 (U4): what puts `problems` right without asking for anything. What
    /// needs a word of yours is in its own row, under the notice.
    public enum Repair: Hashable, Sendable {
        case addCondition, addAction, lastActionLast, removeUnfinished

        public var title: String {
            switch self {
            case .addCondition: return "Add Condition"
            case .addAction: return "Add Action"
            case .lastActionLast: return "Move It to the End"
            case .removeUnfinished: return "Remove Unfinished"
            }
        }
    }

    public var repairs: [Repair] {
        var found: [Repair] = []
        if conditions.isEmpty { found.append(.addCondition) }
        if actions.isEmpty { found.append(.addAction) }
        if actions.filter({ $0.kind.endsChain }).count == 1, actions.last?.kind.endsChain == false { found.append(.lastActionLast) }
        // Not when nothing would be left of them.
        if conditions.contains(where: { $0.problem != nil }) || actions.contains(where: { $0.problem != nil }),
           conditions.contains(where: { $0.problem == nil }), actions.contains(where: { $0.problem == nil }) {
            found.append(.removeUnfinished)
        }
        return found
    }

    public mutating func apply(_ repair: Repair) {
        switch repair {
        case .addCondition: conditions.append(FolderRuleCondition(attribute: .name, values: []))
        case .addAction: actions.append(FolderRuleAction(kind: .addTags, tags: []))
        case .lastActionLast:
            guard let index = actions.firstIndex(where: { $0.kind.endsChain }) else { return }
            actions.append(actions.remove(at: index))
        case .removeUnfinished:
            conditions.removeAll { $0.problem != nil }
            actions.removeAll { $0.problem != nil }
        }
    }
}

// MARK: - Conditions

public enum FolderRuleAttribute: String, Codable, CaseIterable, Identifiable, Sendable {
    case name
    case fileExtension = "extension"
    case kind, dateAdded, dateCreated, dateModified, dateLastOpened, size, downloadedFrom, tags
    /// 7.12 (Codex NEW-2, Hazel's "Contents contain"): the first page of a PDF.
    case pdfText

    public var title: String {
        switch self {
        case .name: return "Name"
        case .fileExtension: return "Extension"
        case .kind: return "Kind"
        case .dateAdded: return "Date Added"
        case .dateCreated: return "Date Created"
        case .dateModified: return "Date Modified"
        case .dateLastOpened: return "Date Last Opened"
        case .size: return "Size"
        case .downloadedFrom: return "Downloaded From"
        case .tags: return "Tags"
        case .pdfText: return "PDF or HWP Text (first page)"
        }
    }

    public var isDate: Bool { [.dateAdded, .dateCreated, .dateModified, .dateLastOpened].contains(self) }

    /// The operators the attribute offers, the first being its default.
    public var comparisons: [FolderRuleComparison] {
        switch self {
        case .name: return [.contains, .doesNotContain, .is, .isNot, .startsWith, .endsWith, .matchesRegex]
        case .fileExtension, .kind: return [.is, .isNot]
        case .dateAdded, .dateCreated, .dateModified, .dateLastOpened: return [.olderThan, .newerThan]
        case .size: return [.greaterThan, .lessThan]
        case .downloadedFrom: return [.contains, .doesNotContain]
        case .tags: return [.has, .hasNot]
        case .pdfText: return [.contains, .doesNotContain]
        }
    }
}

public enum FolderRuleComparison: String, Codable, CaseIterable, Identifiable, Sendable {
    case contains, doesNotContain, startsWith, endsWith, matchesRegex
    case `is`, isNot
    case olderThan, newerThan
    case greaterThan, lessThan
    case has, hasNot

    public var title: String {
        switch self {
        case .contains: return "contains"
        case .doesNotContain: return "does not contain"
        case .startsWith: return "starts with"
        case .endsWith: return "ends with"
        case .matchesRegex: return "matches pattern"
        case .is: return "is"
        case .isNot: return "is not"
        case .olderThan: return "is more than"
        case .newerThan: return "is within the last"
        case .greaterThan: return "is greater than"
        case .lessThan: return "is less than"
        case .has: return "include"
        case .hasNot: return "do not include"
        }
    }

    /// A negative comparison matches when none of the values match.
    public var isNegative: Bool { [.doesNotContain, .isNot, .hasNot].contains(self) }
}

/// The kinds a rule can test, by UTType conformance (plus the screenshot flag
/// macOS writes, `kMDItemIsScreenCapture`).
public enum FolderRuleKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case image, screenshot, movie, audio, pdf, archive, diskImage, installerPackage, document, folder, application

    public var title: String { aomTitleMetadata.title }

    private var aomTitleMetadata: (title: String, folderName: String) {
        switch self {
        case .image: return ("Image", "Images")
        case .screenshot: return ("Screenshot", "Screenshots")
        case .movie: return ("Movie", "Movies")
        case .audio: return ("Audio", "Audio")
        case .pdf: return ("PDF", "PDFs")
        case .archive: return ("Archive", "Archives")
        case .diskImage: return ("Disk Image", "Disk Images")
        case .installerPackage: return ("Installer Package", "Installers")
        case .document: return ("Document", "Documents")
        case .folder: return ("Folder", "Folders")
        case .application: return ("Application", "Applications")
        }
    }

    /// What `{kind}` expands to in folder patterns ("Images", "PDFs").
    public var folderName: String { aomTitleMetadata.folderName }
}

public enum FolderRuleTimeUnit: String, Codable, CaseIterable, Identifiable, Sendable {
    case minutes, hours, days
    public var seconds: Double {
        switch self {
        case .minutes: return 60
        case .hours: return 3600
        case .days: return 86_400
        }
    }
    public func title(_ amount: Double) -> String {
        let one = amount == 1
        switch self {
        case .minutes: return one ? "minute" : "minutes"
        case .hours: return one ? "hour" : "hours"
        case .days: return one ? "day" : "days"
        }
    }
}

/// Sizes in Finder's decimal units (1 MB = 1,000,000 bytes).
public enum FolderRuleSizeUnit: String, Codable, CaseIterable, Identifiable, Sendable {
    case kilobytes = "KB", megabytes = "MB", gigabytes = "GB"
    public var bytes: Double {
        switch self {
        case .kilobytes: return 1_000
        case .megabytes: return 1_000_000
        case .gigabytes: return 1_000_000_000
        }
    }
}

public struct FolderRuleCondition: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var attribute: FolderRuleAttribute
    public var comparison: FolderRuleComparison
    /// Names, extensions, hosts or tags. A positive comparison matches when
    /// any value matches; a negative one when none does.
    public var values: [String]
    /// The regular expression for "matches pattern".
    public var pattern: String
    public var kind: FolderRuleKind
    public var amount: Double
    public var timeUnit: FolderRuleTimeUnit
    public var sizeUnit: FolderRuleSizeUnit

    public init(id: UUID = UUID(), attribute: FolderRuleAttribute, comparison: FolderRuleComparison? = nil,
         values: [String] = [], pattern: String = "", kind: FolderRuleKind = .image,
         amount: Double = 1, timeUnit: FolderRuleTimeUnit = .days, sizeUnit: FolderRuleSizeUnit = .megabytes) {
        self.id = id
        self.attribute = attribute
        let allowed = attribute.comparisons
        self.comparison = comparison.flatMap { allowed.contains($0) ? $0 : nil } ?? allowed[0]
        self.values = values
        self.pattern = pattern
        self.kind = kind
        self.amount = amount
        self.timeUnit = timeUnit
        self.sizeUnit = sizeUnit
    }

    public static func name(_ comparison: FolderRuleComparison, _ values: [String]) -> FolderRuleCondition {
        FolderRuleCondition(attribute: .name, comparison: comparison, values: values)
    }
    public static func fileExtension(_ comparison: FolderRuleComparison = .is, _ values: [String]) -> FolderRuleCondition {
        FolderRuleCondition(attribute: .fileExtension, comparison: comparison, values: values)
    }
    public static func kind(_ kind: FolderRuleKind, is positive: Bool = true) -> FolderRuleCondition {
        FolderRuleCondition(attribute: .kind, comparison: positive ? .is : .isNot, kind: kind)
    }
    public static func date(_ attribute: FolderRuleAttribute, _ comparison: FolderRuleComparison, _ amount: Double,
                     _ unit: FolderRuleTimeUnit) -> FolderRuleCondition {
        FolderRuleCondition(attribute: attribute, comparison: comparison, amount: amount, timeUnit: unit)
    }

    /// Values without blanks; extensions without the dot and lower-cased.
    public var cleanValues: [String] {
        values.compactMap { raw in
            var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if attribute == .fileExtension {
                while value.hasPrefix(".") { value.removeFirst() }
                value = value.lowercased()
            }
            return value.isEmpty ? nil : value
        }
    }

    public var problem: String? {
        switch attribute {
        case .name where comparison == .matchesRegex:
            if pattern.isEmpty { return "Name: enter a pattern." }
            // 9.2 (re-review 11-28): compiled once, as the rule matches with it.
            // The editor and the rule's row ask for every letter typed.
            let written = FolderRuleMatcher.normalized(pattern)
            if AOMRegexCache.regex(written, options: [.caseInsensitive]) == nil { return "Name: “\(pattern)” isn't a valid pattern." }
            if written.count > AOMRegexCache.longestUserPattern { return "Name: the pattern is longer than \(AOMRegexCache.longestUserPattern) characters." }
            if AOMRegexCache.isRisky(written) { return "Name: “\(pattern)” repeats a repeat and could take forever." }
            return nil
        case .name, .fileExtension, .downloadedFrom, .tags, .pdfText:
            return cleanValues.isEmpty ? "\(attribute.title): add a value." : nil
        case .dateAdded, .dateCreated, .dateModified, .dateLastOpened, .size:
            return amount.isFinite && amount >= 0 ? nil : "\(attribute.title): enter a number."
        case .kind:
            return nil
        }
    }

    public enum CodingKeys: String, CodingKey { case id, attribute, comparison, values, pattern, kind, amount, timeUnit, sizeUnit }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let attribute = try c.decode(FolderRuleAttribute.self, forKey: .attribute)
        self.init(id: try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
                  attribute: attribute,
                  comparison: try? c.decodeIfPresent(FolderRuleComparison.self, forKey: .comparison),
                  values: (try? c.decodeIfPresent([String].self, forKey: .values)) ?? [],
                  pattern: try c.decodeIfPresent(String.self, forKey: .pattern) ?? "",
                  kind: (try? c.decodeIfPresent(FolderRuleKind.self, forKey: .kind)) ?? .image,
                  amount: try c.decodeIfPresent(Double.self, forKey: .amount) ?? 1,
                  timeUnit: (try? c.decodeIfPresent(FolderRuleTimeUnit.self, forKey: .timeUnit)) ?? .days,
                  sizeUnit: (try? c.decodeIfPresent(FolderRuleSizeUnit.self, forKey: .sizeUnit)) ?? .megabytes)
    }
}

// MARK: - Actions

public enum FolderRuleActionKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case move, copy, rename, addTags, setColorLabel, moveToTrash, compress, extract, optimizeImage, installApp
    case openWith, notify, runAutomation, runShortcut

    public var title: String { aomTitleMetadata.title }

    private var aomTitleMetadata: (title: String, symbol: String) {
        switch self {
        case .move: return ("Move to Folder", "folder")
        case .copy: return ("Copy to Folder", "doc.on.doc")
        case .rename: return ("Rename", "character.cursor.ibeam")
        case .addTags: return ("Add Tags", "tag")
        case .setColorLabel: return ("Set Color Label", "circle.fill")
        case .moveToTrash: return ("Move to Trash", "trash")
        case .compress: return ("Compress to ZIP", "doc.zipper")
        case .extract: return ("Extract ZIP", "arrow.up.bin")
        case .optimizeImage: return ("Optimize Image", "photo.badge.checkmark")
        case .installApp: return ("Install App", "externaldrive.badge.plus")
        case .openWith: return ("Open", "arrow.up.forward.app")
        case .notify: return ("Show Notification", "bell")
        case .runAutomation: return ("Run Automation", "bolt")
        case .runShortcut: return ("Run Shortcut", "square.2.layers.3d")
        }
    }

    public var symbol: String { aomTitleMetadata.symbol }

    /// After this action the item is no longer there to act on.
    public var endsChain: Bool { self == .moveToTrash }
}

/// Finder's colour labels, in `URLResourceValues.labelNumber` order
/// (NSWorkspace.fileLabels: None, Gray, Green, Purple, Blue, Yellow, Red, Orange).
public enum FolderRuleColorLabel: Int, Codable, CaseIterable, Identifiable, Sendable {
    case none = 0, gray, green, purple, blue, yellow, red, orange
    public var title: String {
        switch self {
        case .none: return "None"
        case .gray: return "Gray"
        case .green: return "Green"
        case .purple: return "Purple"
        case .blue: return "Blue"
        case .yellow: return "Yellow"
        case .red: return "Red"
        case .orange: return "Orange"
        }
    }
}

/// Optimize Image (Clop-style): resize above a maximum side, re-encode JPEG
/// and HEIC at a quality, strip location, optionally turn PNG screenshots
/// into JPEG or HEIC.
public struct FolderRuleImageOptions: Codable, Equatable, Sendable {
    public enum Output: String, Codable, CaseIterable, Identifiable, Sendable {
        case keep, jpeg, heic
        public var title: String {
            switch self {
            case .keep: return "Keep PNG"
            case .jpeg: return "JPEG"
            case .heic: return "HEIC"
            }
        }
    }
    public enum Original: String, Codable, CaseIterable, Identifiable, Sendable {
        case trash, overwrite
        public var title: String { self == .trash ? "Keep in the Trash" : "Overwrite" }
    }

    /// The longest side in pixels; 0 never resizes.
    public var maxDimension = 2560
    /// JPEG and HEIC quality, 0.1–1.
    public var quality = 0.8
    public var stripLocation = true
    /// What PNG screenshots become.
    public var screenshotOutput: Output = .keep
    public var original: Original = .trash

    public init(maxDimension: Int = 2560, quality: Double = 0.8, stripLocation: Bool = true,
         screenshotOutput: Output = .keep, original: Original = .trash) {
        self.maxDimension = maxDimension
        self.quality = quality
        self.stripLocation = stripLocation
        self.screenshotOutput = screenshotOutput
        self.original = original
    }

    public enum CodingKeys: String, CodingKey { case maxDimension, quality, stripLocation, screenshotOutput, original }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        maxDimension = try c.decodeIfPresent(Int.self, forKey: .maxDimension) ?? 2560
        quality = try c.decodeIfPresent(Double.self, forKey: .quality) ?? 0.8
        stripLocation = try c.decodeIfPresent(Bool.self, forKey: .stripLocation) ?? true
        screenshotOutput = (try? c.decodeIfPresent(Output.self, forKey: .screenshotOutput)) ?? .keep
        original = (try? c.decodeIfPresent(Original.self, forKey: .original)) ?? .trash
    }

    public var clampedQuality: Double { min(1, max(0.1, quality.isFinite ? quality : 0.8)) }
}

/// Install App from Disk Image (Rapidmg-style).
public struct FolderRuleInstallOptions: Codable, Equatable, Sendable {
    public var trashDiskImage = true
    public var openAfterInstall = false

    public init(trashDiskImage: Bool = true, openAfterInstall: Bool = false) {
        self.trashDiskImage = trashDiskImage
        self.openAfterInstall = openAfterInstall
    }

    public enum CodingKeys: String, CodingKey { case trashDiskImage, openAfterInstall }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        trashDiskImage = try c.decodeIfPresent(Bool.self, forKey: .trashDiskImage) ?? true
        openAfterInstall = try c.decodeIfPresent(Bool.self, forKey: .openAfterInstall) ?? false
    }
}

public struct FolderRuleAction: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var kind: FolderRuleActionKind
    /// Move and Copy: the destination folder (absolute path).
    public var folderPath: String
    /// Move and Copy: subfolders to sort into ("{year}-{month}"); may be empty.
    public var subfolderPattern: String
    /// Rename: the new name ("{name} {date:yyyy-MM-dd}"). Without `{ext}`
    /// the original extension is kept.
    public var pattern: String
    public var tags: [String]
    public var colorLabel: FolderRuleColorLabel
    /// Compress and Extract: the original goes to the Trash afterwards
    /// (Hazel's Archive and Unarchive do the same).
    public var trashOriginal: Bool
    /// Open: the app's path; empty opens with the default app.
    public var appPath: String
    /// Show Notification: the text, with the same tokens as Rename.
    public var message: String
    public var automationID: UUID?
    public var automationName: String
    public var shortcutName: String
    public var image: FolderRuleImageOptions
    public var install: FolderRuleInstallOptions

    public init(id: UUID = UUID(), kind: FolderRuleActionKind, folderPath: String = "", subfolderPattern: String = "",
         pattern: String = "{name}", tags: [String] = [], colorLabel: FolderRuleColorLabel = .none,
         trashOriginal: Bool = true, appPath: String = "", message: String = "", automationID: UUID? = nil,
         automationName: String = "", shortcutName: String = "",
         image: FolderRuleImageOptions = FolderRuleImageOptions(), install: FolderRuleInstallOptions = FolderRuleInstallOptions()) {
        self.id = id
        self.kind = kind
        self.folderPath = folderPath
        self.subfolderPattern = subfolderPattern
        self.pattern = pattern
        self.tags = tags
        self.colorLabel = colorLabel
        self.trashOriginal = trashOriginal
        self.appPath = appPath
        self.message = message
        self.automationID = automationID
        self.automationName = automationName
        self.shortcutName = shortcutName
        self.image = image
        self.install = install
    }

    public static func move(to path: String, subfolders: String = "") -> FolderRuleAction {
        FolderRuleAction(kind: .move, folderPath: path, subfolderPattern: subfolders)
    }
    public static func addTags(_ tags: [String]) -> FolderRuleAction { FolderRuleAction(kind: .addTags, tags: tags) }
    public static var moveToTrash: FolderRuleAction { FolderRuleAction(kind: .moveToTrash) }

    /// 7.53.6: the step's title with what happens to the original, where
    /// that is the part that can't be taken back.
    public var stepTitle: String {
        switch kind {
        case .move, .copy:
            let folder = (folderPath as NSString).lastPathComponent
            return folder.isEmpty ? kind.title : "\(kind == .move ? "Move to" : "Copy to") “\(folder)”"
        case .compress, .extract:
            return trashOriginal ? "\(kind.title) (original to the Trash)" : kind.title
        case .optimizeImage:
            return image.original == .overwrite ? "\(kind.title) (overwrites the original)" : "\(kind.title) (original to the Trash)"
        case .installApp:
            return install.trashDiskImage ? "\(kind.title) (disk image to the Trash)" : kind.title
        case .runAutomation where !automationName.isEmpty:
            return "Run “\(automationName)”"
        case .runShortcut where !shortcutName.isEmpty:
            return "Run Shortcut “\(shortcutName)”"
        default:
            return kind.title
        }
    }

    /// Changes or removes the item, so it asks first (unless the rule runs
    /// without asking). Installs always count.
    public var needsApproval: Bool {
        switch kind {
        case .moveToTrash, .optimizeImage, .installApp: return true
        case .compress, .extract: return trashOriginal
        default: return false
        }
    }

    public var problem: String? {
        switch kind {
        case .move, .copy:
            let trimmed = folderPath.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { return "\(kind.title): choose a folder." }
            if !trimmed.hasPrefix("/") { return "\(kind.title): the folder must be a full path." }
            return FolderRulePatterns.unknownTokens(in: subfolderPattern, allowed: FolderRulePatterns.folderTokens)
                .first.map { "\(kind.title): {\($0)} isn't a folder token." }
        case .rename:
            if pattern.trimmingCharacters(in: .whitespaces).isEmpty { return "Rename: enter a name pattern." }
            return FolderRulePatterns.unknownTokens(in: pattern, allowed: FolderRulePatterns.nameTokens)
                .first.map { "Rename: {\($0)} isn't a name token." }
        case .addTags:
            return tags.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) ? nil : "Add Tags: add a tag."
        case .runAutomation:
            return automationID == nil ? "Run Automation: choose an automation." : nil
        case .runShortcut:
            let name = shortcutName.trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty { return "Run Shortcut: enter the shortcut's name." }
            return name.count > 256 || name.contains("\0") ? "Run Shortcut: the name is too long." : nil
        case .optimizeImage:
            return image.maxDimension < 0 ? "Optimize Image: the size can't be negative." : nil
        case .setColorLabel, .moveToTrash, .compress, .extract, .installApp, .openWith, .notify:
            return nil
        }
    }

    public enum CodingKeys: String, CodingKey {
        case id, kind, folderPath, subfolderPattern, pattern, tags, colorLabel, trashOriginal, appPath, message
        case automationID, automationName, shortcutName, image, install
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
                  kind: try c.decode(FolderRuleActionKind.self, forKey: .kind),
                  folderPath: try c.decodeIfPresent(String.self, forKey: .folderPath) ?? "",
                  subfolderPattern: try c.decodeIfPresent(String.self, forKey: .subfolderPattern) ?? "",
                  pattern: try c.decodeIfPresent(String.self, forKey: .pattern) ?? "{name}",
                  tags: (try? c.decodeIfPresent([String].self, forKey: .tags)) ?? [],
                  colorLabel: (try? c.decodeIfPresent(FolderRuleColorLabel.self, forKey: .colorLabel)) ?? .none,
                  trashOriginal: try c.decodeIfPresent(Bool.self, forKey: .trashOriginal) ?? true,
                  appPath: try c.decodeIfPresent(String.self, forKey: .appPath) ?? "",
                  message: try c.decodeIfPresent(String.self, forKey: .message) ?? "",
                  automationID: try c.decodeIfPresent(UUID.self, forKey: .automationID),
                  automationName: try c.decodeIfPresent(String.self, forKey: .automationName) ?? "",
                  shortcutName: try c.decodeIfPresent(String.self, forKey: .shortcutName) ?? "",
                  image: (try? c.decodeIfPresent(FolderRuleImageOptions.self, forKey: .image)) ?? FolderRuleImageOptions(),
                  install: (try? c.decodeIfPresent(FolderRuleInstallOptions.self, forKey: .install)) ?? FolderRuleInstallOptions())
    }
}

/// Decodes an array one element at a time: an element that fails is
/// skipped and counted, and its neighbours survive.
public struct LossyArray<Element: Decodable>: Decodable {
    public private(set) var elements: [Element] = []
    public private(set) var dropped = 0

    public init() {}

    public init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        while !container.isAtEnd {
            if let element = try? container.decode(Element.self) {
                elements.append(element)
            } else {
                // Step over the bad element; nothing in it is read.
                _ = try? container.decode(SkippedElement.self)
                dropped += 1
            }
        }
    }

    private struct SkippedElement: Decodable { init(from decoder: Decoder) throws {} }
}
