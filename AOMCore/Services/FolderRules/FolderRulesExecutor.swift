import AppKit
import Darwin
import Foundation
import UniformTypeIdentifiers

/// Why a step failed, in the words the activity log shows.
public struct FolderRuleFailure: Error, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }

    static func wrapping(_ error: Error, _ fallback: String) -> FolderRuleFailure {
        if let failure = error as? FolderRuleFailure { return failure }
        let text = (error as NSError).localizedDescription
        return FolderRuleFailure(text.isEmpty ? fallback : text)
    }

    /// The same, and where the original is when it could not be put back.
    static func wrapping(_ error: Error, _ fallback: String, leftInTrash item: String?) -> FolderRuleFailure {
        let failure = wrapping(error, fallback)
        return item.map { FolderRuleFailure("\(failure.message) “\($0)” is still in the Trash.") } ?? failure
    }
}

/// How to reverse one step. Moves, renames and the Trash keep where the item
/// went, and undo moves it back (the Trash too: Put Back is a move).
public enum FolderRuleUndo: Codable, Equatable, Sendable {
    /// The item is now at `current`; undo moves it back to `original`.
    /// `identity` (device and inode, 6.4.0) is the item's when the step
    /// finished: undo leaves a different file at that path alone (Codex
    /// audit F14). Older records have none and are checked by path only.
    case moveBack(current: String, original: String, identity: String? = nil)
    /// Optimize Image put the original in the Trash: undo moves the
    /// optimized file to the Trash and the original back.
    case restoreOriginal(trashed: String, original: String, replacement: String, identity: String? = nil,
                         trashedIdentity: String? = nil)

    /// Where the item was before the step.
    var original: String {
        switch self {
        case .moveBack(_, let original, _), .restoreOriginal(_, let original, _, _, _): return original
        }
    }

    /// This step left the item at `path`, and taking back the step after it
    /// brought it to `place`. 9.3.1: a file that comes back from another drive is
    /// a new one to macOS, and one whose name was taken meanwhile has a number,
    /// so "Rename, then Move" was taken back by half and never whole.
    func following(_ path: String, to place: URL) -> FolderRuleUndo {
        switch self {
        case .moveBack(path, let original, _):
            return .moveBack(current: place.path, original: original, identity: FolderRulesSafety.identity(place))
        case .restoreOriginal(let trashed, let original, path, _, let trashedIdentity):
            return .restoreOriginal(trashed: trashed, original: original, replacement: place.path,
                                    identity: FolderRulesSafety.identity(place), trashedIdentity: trashedIdentity)
        default: return self
        }
    }
}

/// One step of one rule run, as the activity log keeps it.
public struct FolderRuleStepRecord: Codable, Equatable, Sendable {
    public enum Result: String, Codable, Sendable { case done, skipped, failed }

    public var action: FolderRuleActionKind
    public var result: Result
    public var summary: String
    public var undo: FolderRuleUndo?
    public var undone = false
    private(set) var lostUndo = false

    public init(action: FolderRuleActionKind, result: Result, summary: String, undo: FolderRuleUndo? = nil) {
        self.action = action
        self.result = result
        self.summary = summary
        self.undo = undo
    }

    public enum CodingKeys: String, CodingKey { case action, result, summary, undo, undone }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        action = try c.decode(FolderRuleActionKind.self, forKey: .action)
        result = (try? c.decodeIfPresent(Result.self, forKey: .result)) ?? .done
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        do { undo = try c.decodeIfPresent(FolderRuleUndo.self, forKey: .undo) }
        catch { lostUndo = true }
        undone = try c.decodeIfPresent(Bool.self, forKey: .undone) ?? false
    }

    public var canUndo: Bool { undo != nil && !undone && result == .done }
}

/// What one rule did to one item.
public struct FolderRuleRunOutcome: Equatable {
    public var steps: [FolderRuleStepRecord] = []
    /// Where the item ended up; nil once it went to the Trash.
    var finalURL: URL?
    public var failed = false
    /// New items the run created (copies, archives, optimized images): the
    /// same rule never acts on them, which keeps a rule out of loops.
    public var produced: [URL] = []
    var usedCounter = false
    /// How far it came, when `failed` after some of its steps.
    var progress: FolderRuleMemory.Progress?
    /// Show Notification texts, posted once per pass and rule.
    public var notifications: [String] = []
    /// The step's failure, when `failed`.
    public var failure: String? { steps.last(where: { $0.result == .failed })?.summary }
}

public enum FolderRuleReplaceChoice: Equatable { case replace, keepBoth, cancel }

/// Everything a run touches outside the file system calls it makes itself,
/// so the tests swap in a temporary Trash and fake helpers and never touch
/// the real system.
// 7.55: handed to the rule queue as before the move to AOMCore, where a
// public type no longer has Sendable inferred (8 warnings).
public struct FolderRulesEnvironment: @unchecked Sendable {
    public var now: () -> Date = Date.init
    /// Moves an item to the Trash and returns where it went.
    public var trash: (URL) throws -> URL
    /// Runs ditto, hdiutil or shortcuts.
    public var run: (FolderRulesProcess.Request) -> FolderRulesProcess.Result
    var applicationsFolder = URL(fileURLWithPath: "/Applications", isDirectory: true)
    /// Opens a file, with an app or the default one.
    public var open: (_ file: URL, _ app: URL?) -> Bool
    public var runAutomation: (_ id: UUID, _ name: String, _ file: URL) -> Result<Void, FolderRuleFailure>
    var isAppRunning: (URL) -> Bool
    /// "Replace “X” in Applications?" Replace, Keep Both or Cancel.
    var confirmReplace: (_ appName: String) -> FolderRuleReplaceChoice
    /// Several apps in one disk image: the manual install asks which one;
    /// rules get nil (they never guess).
    public var chooseApp: ([URL]) -> URL?
    /// Copies into a folder the user can't write to, through the standard
    /// administrator prompt. Nil means success.
    var copyAsAdministrator: (_ source: URL, _ destination: URL) -> FolderRuleFailure?
    /// 7.23: asks iCloud or the file provider to bring a cloud-only file down.
    public var download: (URL) throws -> Void = { url in try FileManager.default.startDownloadingUbiquitousItem(at: url) }
}

extension FolderRulesEnvironment {
    /// The real system: the Finder Trash, real helpers, NSWorkspace, the
    /// Automation engine and alerts on the main thread.
    public static var live: FolderRulesEnvironment {
        FolderRulesEnvironment(
            trash: { url in
                // An isolated UI preview works on sample files: its "Trash"
                // is a folder inside the preview's data folder.
                if let root = FolderRulesLocations.sampleRoot {
                    let trash = root.appendingPathComponent("Trash", isDirectory: true)
                    try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
                    let place = FolderRulePatterns.uniqueURL(trash.appendingPathComponent(url.lastPathComponent)) {
                        FolderRulesSafety.exists($0.path)
                    }
                    try FileManager.default.moveItem(at: url, to: place)
                    return place
                }
                var resulting: NSURL?
                try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
                guard let place = resulting as URL? else { throw FolderRuleFailure("macOS didn't say where “\(url.lastPathComponent)” went in the Trash.") }
                return place
            },
            run: FolderRulesProcess.run,
            open: { file, app in FolderRulesLive.open(file, with: app) },
            runAutomation: { id, name, file in FolderRulesLive.runAutomation(id: id, name: name, file: file) },
            isAppRunning: { url in FolderRulesLive.isRunning(url) },
            confirmReplace: { name in FolderRulesLive.confirmReplace(name) },
            chooseApp: { _ in nil },
            copyAsAdministrator: { source, destination in FolderRulesLive.copyAsAdministrator(source, destination) })
    }
}

/// Runs a rule's actions on one item, in order. Blocking and synchronous:
/// the engine calls it on its own serial queue, the tests call it directly.
public struct FolderRuleExecutor {
    public var environment: FolderRulesEnvironment
    private let fileManager = FileManager.default

    public init(environment: FolderRulesEnvironment) { self.environment = environment }

    public struct Step {
        public var record: FolderRuleStepRecord
        /// The item the next action works on (a copy, an archive, the renamed file).
        public var next: URL?
        public var produced: URL?
        var usedCounter = false
        public var notification: String?
    }

    /// Runs every action until one fails (Hazel: later actions don't run,
    /// and the next pass tries again). `folder` is the watched folder: an
    /// item outside it is never touched.
    public func run(_ rule: FolderRule, on info: FolderRuleFileInfo, in folder: URL, counter: Int = 1,
                    interactive: Bool = false) -> FolderRuleRunOutcome {
        run(rule, on: info, in: folder, counter: counter, interactive: interactive, after: nil)
    }

    /// `before`: how far the run before this one came.
    func run(_ rule: FolderRule, on info: FolderRuleFileInfo, in folder: URL, counter: Int, interactive: Bool = false,
             after before: FolderRuleMemory.Progress?) -> FolderRuleRunOutcome {
        let info = info.seen(by: rule)
        var outcome = FolderRuleRunOutcome(finalURL: info.url)
        guard FolderRulesSafety.isInside(info.url, folder) else {
            outcome.failed = true
            outcome.steps.append(FolderRuleStepRecord(action: rule.actions.first?.kind ?? .move, result: .failed,
                                                      summary: "Skipped: “\(info.name)” isn't inside \(FolderRulesSafety.display(folder))."))
            return outcome
        }
        guard FolderRulesSafety.exists(info.url.path) else {
            outcome.failed = true
            outcome.steps.append(FolderRuleStepRecord(action: rule.actions.first?.kind ?? .move, result: .failed,
                                                      summary: "“\(info.name)” is no longer in \(FolderRulesSafety.display(folder))."))
            return outcome
        }
        // A folder's own date and size move with what is put into it.
        if !info.isDirectory, let reviewed = info.reviewedVersion, AOMFileSlot.stamp(info.url.path) != reviewed {
            outcome.failed = true
            outcome.steps.append(FolderRuleStepRecord(action: rule.actions.first?.kind ?? .move, result: .failed,
                                                      summary: "“\(info.name)” changed before the rule began. It was left alone."))
            return outcome
        }
        var current = info.url
        var currentInfo = info
        var steps = 0
        if let before, let item = before.item(from: info.url, rule.actions) {
            steps = before.steps
            if item != current {
                current = item
                currentInfo = Self.read(item, after: info)
                outcome.finalURL = item
            }
        }
        for action in rule.actions.dropFirst(steps) {
            do {
                let step = try perform(action, item: current, info: currentInfo, counter: counter, interactive: interactive)
                outcome.steps.append(step.record)
                if let produced = step.produced { outcome.produced.append(produced) }
                if step.usedCounter { outcome.usedCounter = true }
                if let note = step.notification { outcome.notifications.append(note) }
                guard let next = step.next else { outcome.finalURL = nil; break }
                if next != current {
                    // The runner records the identity at the end of the pass. Follow
                    // a generated file, but keep both outputs of successive copies.
                    if action.kind == .move || action.kind == .rename,
                       let index = outcome.produced.lastIndex(of: current) {
                        outcome.produced[index] = next
                    }
                    current = next
                    currentInfo = Self.read(next, after: currentInfo)
                }
                outcome.finalURL = current
                steps += 1
            } catch {
                let failure = FolderRuleFailure.wrapping(error, "\(action.kind.title) failed.")
                outcome.steps.append(FolderRuleStepRecord(action: action.kind, result: .failed, summary: failure.message))
                outcome.failed = true
                outcome.progress = FolderRuleMemory.Progress(steps, of: rule.actions, item: current)
                break
            }
        }
        return outcome
    }

    /// The item as a step left it.
    private static func read(_ item: URL, after info: FolderRuleFileInfo) -> FolderRuleFileInfo {
        var refreshed = FolderRuleFileReader.read(item, depth: info.depth) ?? info
        refreshed.url = item
        refreshed.name = item.lastPathComponent
        // 7.12 (NEW-2): a move keeps the text read for the rule's Rename.
        refreshed.pdf = info.pdf
        return refreshed
    }

    public func perform(_ action: FolderRuleAction, item: URL, info: FolderRuleFileInfo, counter: Int,
                        interactive: Bool) throws -> Step {
        let follows = action.kind == .move || action.kind == .rename || action.kind == .optimizeImage
        let identity = follows ? FolderRulesSafety.identity(item) : nil
        let step = try execute(action, item: item, info: info, counter: counter, interactive: interactive)
        if follows, step.record.result == .done, let next = step.next {
            FilesTransfer.Move.report(from: item, to: next, sourceIdentity: identity)
        }
        return step
    }

    private func execute(_ action: FolderRuleAction, item: URL, info: FolderRuleFileInfo, counter: Int,
                         interactive: Bool) throws -> Step {
        let context = FolderRulePatterns.Context(info: info, now: environment.now(), counter: counter)
        switch action.kind {
        case .move, .copy:
            return try transfer(item, action: action, context: context, copies: action.kind == .copy)
        case .rename:
            return try rename(item, action: action, context: context)
        case .addTags:
            return try addTags(item, action.tags)
        case .setColorLabel:
            try (item as NSURL).setResourceValue(NSNumber(value: action.colorLabel.rawValue), forKey: .labelNumberKey)
            let summary = action.colorLabel == .none ? "Removed the color label" : "Set the \(action.colorLabel.title.lowercased()) label"
            return Step(record: FolderRuleStepRecord(action: .setColorLabel, result: .done, summary: summary), next: item)
        case .moveToTrash:
            let place = try environment.trash(item)
            return Step(record: FolderRuleStepRecord(action: .moveToTrash, result: .done, summary: "Moved to the Trash",
                                                     undo: .moveBack(current: place.path, original: item.path,
                                                                     identity: FolderRulesSafety.identity(place))), next: nil)
        case .compress:
            return try compress(item, trashOriginal: action.trashOriginal)
        case .extract:
            return try extract(item, info: info, trashOriginal: action.trashOriginal)
        case .optimizeImage:
            // 9.3.1: each picture's pixels go before the next one's come.
            return try autoreleasepool {
                try FolderRulesImageOptimizer.optimize(item, info: info, options: action.image, environment: environment)
            }
        case .installApp:
            return try FolderRulesDiskImageInstaller.install(item, options: action.install, environment: environment,
                                                             interactive: interactive)
        case .openWith:
            let app = action.appPath.isEmpty ? nil : URL(fileURLWithPath: action.appPath)
            if let app, !FolderRulesSafety.exists(app.path) {
                throw FolderRuleFailure("“\(app.deletingPathExtension().lastPathComponent)” isn't installed anymore.")
            }
            guard environment.open(item, app) else { throw FolderRuleFailure("macOS couldn't open “\(item.lastPathComponent)”.") }
            let summary = app.map { "Opened with \($0.deletingPathExtension().lastPathComponent)" } ?? "Opened"
            return Step(record: FolderRuleStepRecord(action: .openWith, result: .done, summary: summary), next: item)
        case .notify:
            let message = action.message.trimmingCharacters(in: .whitespacesAndNewlines)
            let text = message.isEmpty ? item.lastPathComponent : FolderRulePatterns.expand(message, context)
            return Step(record: FolderRuleStepRecord(action: .notify, result: .done, summary: "Notified: \(text)"),
                        next: item, notification: text)
        case .runAutomation:
            guard let id = action.automationID else { throw FolderRuleFailure("Choose an automation to run.") }
            let name = action.automationName.isEmpty ? "the automation" : "“\(action.automationName)”"
            switch environment.runAutomation(id, action.automationName, item) {
            case .success:
                return Step(record: FolderRuleStepRecord(action: .runAutomation, result: .done, summary: "Ran \(name)"), next: item)
            case .failure(let failure):
                throw failure
            }
        case .runShortcut:
            let name = action.shortcutName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.count <= 256, !name.contains("\0") else { throw FolderRuleFailure("Enter the shortcut's name.") }
            let request = FolderRulesProcess.Request("/usr/bin/shortcuts", ["run", name, "--input-path", item.path], timeout: 120)
            let result = environment.run(request)
            guard result.succeeded else { throw FolderRuleFailure(result.failure(request)) }
            return Step(record: FolderRuleStepRecord(action: .runShortcut, result: .done, summary: "Ran the “\(name)” shortcut"),
                        next: item)
        }
    }

    // MARK: Move, copy, rename

    private func transfer(_ item: URL, action: FolderRuleAction, context: FolderRulePatterns.Context,
                          copies: Bool) throws -> Step {
        let kind: FolderRuleActionKind = copies ? .copy : .move
        let path = (action.folderPath.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath
        guard path.hasPrefix("/") else { throw FolderRuleFailure("Choose a folder to \(copies ? "copy" : "move") to.") }
        let root = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        var isDirectory: ObjCBool = false
        // The chosen folder must exist: creating it could put a folder named
        // after an unplugged drive on the startup disk. Only the pattern's
        // subfolders are created.
        guard fileManager.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw FolderRuleFailure("The folder “\(FolderRulesSafety.display(root))” doesn't exist. Is its drive connected?")
        }
        var destination = root
        for component in FolderRulePatterns.subfolderComponents(action.subfolderPattern, context) {
            destination.appendPathComponent(component, isDirectory: true)
        }
        let source = item.standardizedFileURL
        if destination.path == source.path || destination.path.hasPrefix(source.path + "/") {
            throw FolderRuleFailure("“\(item.lastPathComponent)” can't go into itself.")
        }
        if context.info.isDirectory, let identity = FolderRulesSafety.identity(source) {
            // A generated subfolder may not exist yet. Check its real ancestors
            // before creating anything or staging a copy inside the source.
            var ancestor = destination
            while ancestor.path != "/", !FolderRulesSafety.exists(ancestor.path) {
                ancestor.deleteLastPathComponent()
            }
            ancestor = ancestor.resolvingSymlinksInPath()
            while ancestor.path != "/" {
                if FolderRulesSafety.identity(ancestor) == identity {
                    throw FolderRuleFailure("“\(item.lastPathComponent)” can't go into itself.")
                }
                ancestor.deleteLastPathComponent()
            }
        }
        // 9.3.1: a link to the folder is that folder: the item is there, and was
        // given a number beside itself.
        let parent = source.deletingLastPathComponent()
        if !copies, destination.path == parent.path || destination.resolvingSymlinksInPath().path == parent.resolvingSymlinksInPath().path {
            return Step(record: FolderRuleStepRecord(action: kind, result: .skipped,
                                                     summary: "Already in \(FolderRulesSafety.display(destination))"), next: item)
        }
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        let target = FolderRulePatterns.uniqueURL(destination.appendingPathComponent(item.lastPathComponent)) {
            FolderRulesSafety.exists($0.path)
        }
        if copies {
            try publishNew(target) { try fileManager.copyItem(at: item, to: $0) }
        } else { try fileManager.moveItem(at: item, to: target) }
        let renamed = target.lastPathComponent == item.lastPathComponent ? "" : " as “\(target.lastPathComponent)”"
        let summary = "\(copies ? "Copied" : "Moved") to \(FolderRulesSafety.display(destination))\(renamed)"
        return Step(record: FolderRuleStepRecord(action: kind, result: .done, summary: summary,
                                                 undo: copies ? nil : .moveBack(current: target.path, original: item.path,
                                                                                     identity: FolderRulesSafety.identity(target))),
                    next: target, produced: copies ? target : nil)
    }

    /// 9.3.1: takes away the part of a copy that was cut off, by a full disk or
    /// a drive that was pulled out. It stayed under the file's own name, and each
    /// try left another.
    private func publishNew(_ target: URL, make: (URL) throws -> Void) throws {
        let directory = target.deletingLastPathComponent().appendingPathComponent(".aom-rule-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fileManager.removeItem(at: directory) }
        let staged = directory.appendingPathComponent(target.lastPathComponent)
        try make(staged)
        try AOMFileSlot.nameNew(staged.path, target.path)
    }

    private func rename(_ item: URL, action: FolderRuleAction, context: FolderRulePatterns.Context) throws -> Step {
        guard let newName = FolderRulePatterns.fileName(action.pattern, context) else {
            throw FolderRuleFailure("The pattern “\(action.pattern)” leaves no name.")
        }
        let usedCounter = FolderRulePatterns.usesCounter(action.pattern)
        if newName == item.lastPathComponent {
            return Step(record: FolderRuleStepRecord(action: .rename, result: .skipped, summary: "Already named “\(newName)”"),
                        next: item, usedCounter: false)
        }
        let desired = item.deletingLastPathComponent().appendingPathComponent(newName)
        let target = FolderRulePatterns.uniqueURL(desired) { candidate in
            FolderRulesSafety.exists(candidate.path) && !FolderRulesSafety.sameItem(candidate, item)
        }
        if FolderRulesSafety.sameItem(target, item) {
            // A change of case only: the volume sees the same name, so
            // FileManager refuses; rename(2) does it.
            guard Darwin.rename(item.path, target.path) == 0 else {
                throw FolderRuleFailure("Couldn't rename “\(item.lastPathComponent)”: \(String(cString: strerror(errno))).")
            }
        } else {
            try fileManager.moveItem(at: item, to: target)
        }
        return Step(record: FolderRuleStepRecord(action: .rename, result: .done, summary: "Renamed to “\(target.lastPathComponent)”",
                                                 undo: .moveBack(current: target.path, original: item.path,
                                                                 identity: FolderRulesSafety.identity(target))),
                    next: target, usedCounter: usedCounter)
    }

    private func addTags(_ item: URL, _ wanted: [String]) throws -> Step {
        // Tags that can't be read are not none: writing would take them away.
        let existing = try FinderTags.readNow(item)
        let lowered = Set(existing.map { $0.lowercased() })
        var added: [String] = []
        for raw in wanted {
            let tag = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tag.isEmpty, !lowered.contains(tag.lowercased()),
                  !added.contains(where: { $0.lowercased() == tag.lowercased() }) else { continue }
            added.append(tag)
        }
        guard !added.isEmpty else {
            return Step(record: FolderRuleStepRecord(action: .addTags, result: .skipped, summary: "Already tagged"), next: item)
        }
        try (item as NSURL).setResourceValue(existing + added, forKey: .tagNamesKey)
        return Step(record: FolderRuleStepRecord(action: .addTags, result: .done,
                                                 summary: "Tagged \(added.map { "“\($0)”" }.joined(separator: ", "))"), next: item)
    }

    // MARK: ZIP

    // An in-place edit leaves the containing folder's modification time alone.
    private func contentsForArchive(_ root: URL) throws -> [String: AOMFileSlot.Stamp] {
        var info = stat()
        guard lstat(root.path, &info) == 0 else { throw FolderRuleFailure("The original couldn't be read.") }
        guard info.st_mode & S_IFMT == S_IFDIR else { return [:] }
        let failure = FolderRuleFailure("The folder couldn't be checked in full. The original was kept.")
        var incomplete = false
        guard let walker = fileManager.enumerator(at: root, includingPropertiesForKeys: [], options: [],
            errorHandler: { _, _ in incomplete = true; return false }) else { throw failure }
        var entries: [String: AOMFileSlot.Stamp] = [:]
        for case let url as URL in walker {
            try autoreleasepool {
                let path = url.path
                guard let stamp = AOMFileSlot.stamp(path), entries.updateValue(stamp, forKey: path) == nil else { throw failure }
            }
        }
        guard !incomplete else { throw failure }
        return entries
    }

    private func compress(_ item: URL, trashOriginal: Bool) throws -> Step {
        let zip = FolderRulePatterns.uniqueURL(item.deletingLastPathComponent()
            .appendingPathComponent(item.lastPathComponent + ".zip")) { FolderRulesSafety.exists($0.path) }
        let original = AOMFileSlot(item)
        let contents = try contentsForArchive(item)
        try publishNew(zip) { staged in
            let request = FolderRulesProcess.Request("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", item.path, staged.path],
                                                     timeout: 900)
            let result = environment.run(request)
            guard result.succeeded, FolderRulesSafety.exists(staged.path) else { throw FolderRuleFailure(result.failure(request)) }
            guard try contentsForArchive(item) == contents else {
                throw FolderRuleFailure("The folder changed during compression. The original was kept.")
            }
            try FolderRulesSafety.requireUnchanged(original)
        }
        var undo: FolderRuleUndo?
        var summary = "Compressed to “\(zip.lastPathComponent)”"
        if trashOriginal {
            // 9.3.1: a server has no Trash. The step failed there after its work
            // was done, and each new try left another archive beside the file.
            // The output is already published: do not retry the compressor
            // and create another copy if the original changed. Keep it and
            // report the partial outcome explicitly.
            if (try? FolderRulesSafety.requireUnchanged(original)) == nil ||
                (try? contentsForArchive(item)) != contents {
                summary += "; the original changed and was kept"
            } else if let place = try? environment.trash(item) {
                undo = .moveBack(current: place.path, original: item.path, identity: FolderRulesSafety.identity(place))
                summary += " and moved the original to the Trash"
            } else {
                summary += "; the original couldn't go to the Trash"
            }
        }
        return Step(record: FolderRuleStepRecord(action: .compress, result: .done, summary: summary, undo: undo), next: zip, produced: zip)
    }

    private func extract(_ item: URL, info: FolderRuleFileInfo, trashOriginal: Bool) throws -> Step {
        let isZip = info.contentType.flatMap(UTType.init)?.conforms(to: .zip) == true || info.fileExtension.lowercased() == "zip"
        guard isZip, !info.isDirectory else { throw FolderRuleFailure("“\(item.lastPathComponent)” isn't a ZIP archive.") }
        let parent = item.deletingLastPathComponent()
        let original = AOMFileSlot(item)
        let staging = parent.appendingPathComponent(".aom-extract-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { if FolderRulesSafety.exists(staging.path) { try? fileManager.removeItem(at: staging) } }
        let request = FolderRulesProcess.Request("/usr/bin/ditto", ["-x", "-k", item.path, staging.path], timeout: 900)
        let result = environment.run(request)
        guard result.succeeded else { throw FolderRuleFailure(result.failure(request)) }
        try FolderRulesSafety.requireUnchanged(original)
        let contents = try fileManager.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent != "__MACOSX" && $0.lastPathComponent != ".DS_Store" }
        let extracted: URL
        if contents.count == 1, let only = contents.first {
            extracted = FolderRulePatterns.uniqueURL(parent.appendingPathComponent(only.lastPathComponent)) { FolderRulesSafety.exists($0.path) }
            try fileManager.moveItem(at: only, to: extracted)
        } else if contents.count > 1 {
            let name = FolderRulePatterns.sanitized(info.baseName).isEmpty ? "Archive" : FolderRulePatterns.sanitized(info.baseName)
            extracted = FolderRulePatterns.uniqueURL(parent.appendingPathComponent(name, isDirectory: true)) { FolderRulesSafety.exists($0.path) }
            for leftover in [staging.appendingPathComponent("__MACOSX"), staging.appendingPathComponent(".DS_Store")]
            where FolderRulesSafety.exists(leftover.path) {
                try? fileManager.removeItem(at: leftover)
            }
            try fileManager.moveItem(at: staging, to: extracted)
        } else {
            throw FolderRuleFailure("“\(item.lastPathComponent)” is empty.")
        }
        var undo: FolderRuleUndo?
        var summary = "Extracted “\(extracted.lastPathComponent)”"
        if trashOriginal {
            if (try? FolderRulesSafety.requireUnchanged(original)) == nil {
                summary += "; the archive changed and was kept"
            } else if let place = try? environment.trash(item) {
                undo = .moveBack(current: place.path, original: item.path, identity: FolderRulesSafety.identity(place))
                summary += " and moved the archive to the Trash"
            } else {
                summary += "; the archive couldn't go to the Trash"
            }
        }
        return Step(record: FolderRuleStepRecord(action: .extract, result: .done, summary: summary, undo: undo),
                    next: extracted, produced: extracted)
    }

    // MARK: Undo

    /// Reverses the undoable steps of a run, last first. Returns the records
    /// with `undone` set, and the first failure if a step couldn't be undone.
    public func undo(_ steps: [FolderRuleStepRecord]) -> (steps: [FolderRuleStepRecord], failure: String?) {
        let result = takeBack(steps)
        return (result.steps, result.failure)
    }

    /// The same, with where each step's item was put.
    func takeBack(_ steps: [FolderRuleStepRecord]) -> (steps: [FolderRuleStepRecord], failure: String?, places: [URL]) {
        var records = steps
        var places: [URL] = []
        for index in records.indices.reversed() where records[index].canUndo {
            guard let undo = records[index].undo else { continue }
            do {
                let source: URL?
                switch undo {
                case .moveBack(let path, _, _) where records[index].action == .move || records[index].action == .rename:
                    source = URL(fileURLWithPath: path)
                case .restoreOriginal(_, _, let path, _, _):
                    source = URL(fileURLWithPath: path)
                default: source = nil
                }
                let identity = source.flatMap(FolderRulesSafety.identity)
                let place = try reverse(undo)
                if let source, let identity {
                    FilesTransfer.Move.report(from: source, to: place, sourceIdentity: identity)
                }
                records[index].undone = true
                places.append(place)
                for earlier in 0..<index { records[earlier].undo = records[earlier].undo?.following(undo.original, to: place) }
            } catch {
                return (records, FolderRuleFailure.wrapping(error, "Couldn't undo.").message, places)
            }
        }
        return (records, nil, places)
    }

    /// Where the item is now.
    private func reverse(_ undo: FolderRuleUndo) throws -> URL {
        switch undo {
        case .moveBack(let current, let original, let identity):
            let currentURL = URL(fileURLWithPath: current)
            try checkIdentity(currentURL, identity)
            return try moveBack(currentURL, to: URL(fileURLWithPath: original))
        case .restoreOriginal(let trashed, let original, let replacement, let identity, let trashedIdentity):
            // Check everything the original's return needs before touching
            // the optimized file (Codex audit F01: it went to the Trash and
            // then the missing original failed the undo, losing both).
            let trashedURL = URL(fileURLWithPath: trashed), originalURL = URL(fileURLWithPath: original)
            let replacementURL = URL(fileURLWithPath: replacement)
            try checkCanMoveBack(trashedURL, to: originalURL)
            // A step from before 9.21 has no identity of the original. It is
            // undone by its place, as it always was.
            try checkIdentity(trashedURL, trashedIdentity)
            var parked: (url: URL, identity: String?)?
            if FolderRulesSafety.exists(replacement) {
                try checkIdentity(replacementURL, identity)
                let place = try environment.trash(replacementURL)
                parked = (place, FolderRulesSafety.identity(place))
            }
            do {
                // Trashing the replacement can take a while. A different
                // original could have occupied the old Trash name meanwhile.
                try checkIdentity(trashedURL, trashedIdentity)
                return try moveBack(trashedURL, to: originalURL)
            } catch {
                // Put the optimized file back where it was, only if the
                // parked file is still ours. On failure identify its recovery
                // location rather than silently leaving it in the Trash.
                if let parked {
                    do {
                        try checkIdentity(parked.url, parked.identity)
                        try fileManager.moveItem(at: parked.url, to: replacementURL)
                    } catch {
                        throw FolderRuleFailure("Couldn't restore the original or put the optimized file back. Check “\(parked.url.lastPathComponent)” in \(FolderRulesSafety.display(parked.url.deletingLastPathComponent())).")
                    }
                }
                throw error
            }
        }
    }

    /// A different file now at the recorded path is not the step's result.
    private func checkIdentity(_ url: URL, _ identity: String?) throws {
        guard let identity, FolderRulesSafety.exists(url.path), FolderRulesSafety.identity(url) != identity else { return }
        throw FolderRuleFailure("“\(url.lastPathComponent)” in \(FolderRulesSafety.display(url.deletingLastPathComponent())) is a different file now, so it was left alone.")
    }

    private func checkCanMoveBack(_ current: URL, to original: URL) throws {
        guard FolderRulesSafety.exists(current.path) else {
            throw FolderRuleFailure("“\(current.lastPathComponent)” is no longer at \(FolderRulesSafety.display(current.deletingLastPathComponent())).")
        }
        let folder = original.deletingLastPathComponent()
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw FolderRuleFailure("The folder “\(FolderRulesSafety.display(folder))” is gone, so “\(original.lastPathComponent)” can't go back.")
        }
    }

    private func moveBack(_ current: URL, to original: URL) throws -> URL {
        try checkCanMoveBack(current, to: original)
        let target = FolderRulePatterns.uniqueURL(original) { candidate in
            FolderRulesSafety.exists(candidate.path) && !FolderRulesSafety.sameItem(candidate, current)
        }
        if FolderRulesSafety.sameItem(target, current) {
            guard Darwin.rename(current.path, target.path) == 0 else {
                throw FolderRuleFailure("Couldn't rename “\(current.lastPathComponent)” back: \(String(cString: strerror(errno))).")
            }
        } else {
            try fileManager.moveItem(at: current, to: target)
        }
        return target
    }
}

/// Small file-system checks shared by the engine, the executor and the views.
public enum FolderRulesSafety {
    /// Device and inode: the same item across moves on its volume and into
    /// its Trash. nil when the path is gone.
    public static func identity(_ url: URL) -> String? {
        var status = stat()
        guard lstat(url.path, &status) == 0 else { return nil }
        return "\(status.st_dev):\(status.st_ino)"
    }

    static func requireUnchanged(_ original: AOMFileSlot) throws {
        guard original.stamp != nil, original == AOMFileSlot(original.url) else {
            throw FolderRuleFailure("“\(original.url.lastPathComponent)” changed while it was being read. Try again.")
        }
    }

    /// Exists without following a final symbolic link.
    public static func exists(_ path: String) -> Bool {
        var status = stat()
        return lstat(path, &status) == 0
    }

    /// Two paths name the same item (a case-only rename on a case-insensitive volume).
    static func sameItem(_ a: URL, _ b: URL) -> Bool {
        var first = stat(), second = stat()
        guard lstat(a.path, &first) == 0, lstat(b.path, &second) == 0 else { return false }
        guard first.st_dev == second.st_dev, first.st_ino == second.st_ino else { return false }
        // rename(2) succeeds without moving anything between two links to
        // one inode. Only aliases of a single directory entry are safe here.
        guard first.st_nlink > 1, (first.st_mode & S_IFMT) != S_IFDIR else { return true }
        let parent = a.deletingLastPathComponent()
        guard parent.standardizedFileURL.path == b.deletingLastPathComponent().standardizedFileURL.path,
              a.lastPathComponent.caseInsensitiveCompare(b.lastPathComponent) == .orderedSame else { return false }
        if a.lastPathComponent.utf8.elementsEqual(b.lastPathComponent.utf8) { return true }
        // A case-sensitive volume can contain both variants as distinct links.
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: parent.path) else { return false }
        return names.lazy.filter { $0.caseInsensitiveCompare(a.lastPathComponent) == .orderedSame }.prefix(2).count == 1
    }

    /// `item` lies inside `folder` (symbolic links in the folder's path resolved).
    public static func isInside(_ item: URL, _ folder: URL) -> Bool {
        let root = folder.resolvingSymlinksInPath().standardizedFileURL.path
        let parent = item.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
        let path = parent + "/" + item.lastPathComponent
        return path.hasPrefix(root.hasSuffix("/") ? root : root + "/")
    }

    /// "~/Pictures/Screenshots" for paths in the home folder. In an isolated
    /// UI preview the sample folders stand in for the home folder, so they
    /// show as "~/Downloads" too.
    public static func display(_ url: URL) -> String {
        let path = url.standardizedFileURL.path
        if let sample = FolderRulesLocations.sampleRoot?.standardizedFileURL.path {
            if path == sample { return "~" }
            if path.hasPrefix(sample + "/") { return "~" + path.dropFirst(sample.count) }
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }
}
