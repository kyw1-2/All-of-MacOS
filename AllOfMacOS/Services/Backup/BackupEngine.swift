import AOMCore
import AppKit
import CryptoKit
import Darwin
import Foundation

/// 7.25 (DeepSeek 2026-11-28 §5.1, Carbon Copy Cloner): backup sets — a
/// folder copied to another folder or disk, only what changed, checked
/// afterwards, on a schedule.
///
/// - Incremental: new and changed files are copied; nothing at the
///   destination is deleted.
/// - Mirror: the destination is made to match the source; files that would
///   be deleted are moved to `.aom-safetynet/<date>/` at the destination and
///   kept for 7 days (CCC's SafetyNet) instead.
/// - Verify: every copied file is read back and compared by SHA-256, and a
///   10 % sample of the unchanged ones too.
/// Bootable clones (CCC's third mode) need Apple's ASR with the system
/// volume and are not offered.
struct BackupSet: Codable, Identifiable, Equatable {
    enum Mode: String, Codable, CaseIterable, Identifiable {
        case incremental, mirror
        var title: String { self == .incremental ? "Add and update" : "Mirror (SafetyNet)" }
    }
    enum Schedule: String, Codable, CaseIterable, Identifiable {
        case manual, daily, weekly, onConnect
        var title: String {
            switch self {
            case .manual: return "Manually"
            case .daily: return "Every day"
            case .weekly: return "Every week"
            case .onConnect: return "When the disk connects"
            }
        }
        /// How long after the last good run a scheduled set is due.
        var interval: TimeInterval? {
            switch self {
            case .daily: return 86_400
            case .weekly: return 7 * 86_400
            case .manual, .onConnect: return nil
            }
        }
    }

    var id = UUID()
    var name: String
    var source: String
    var destination: String
    var mode: Mode = .incremental
    var schedule: Schedule = .manual
    var safetyNetDays = 7
    var lastRun: Date?
    var lastSummary: String?
    var lastFailed = false
    /// 9.2: scheduled runs that ended without a backup, and how long the next
    /// one waits. Optional: sets saved before have neither.
    var failuresInARow: Int?
    var waitsUntil: Date?
    /// 9.6.2: copies that weren't the same as their originals. The next run
    /// makes them again whatever their size and date say.
    var suspects: [String]?

    /// Why the sets are looked at.
    enum Occasion: Equatable {
        case launch, timer
        /// This volume was connected.
        case mounted(String)
    }

    /// Pure: whether a scheduled set should run now. The disk is asked for
    /// only when the time has come. 9.2: one that runs when its disk connects
    /// is due when it connects, and once after AOM starts; the timer ran it
    /// again every hour for as long as the disk was there.
    func isDue(now: Date, because occasion: Occasion = .timer, destinationAvailable: @autoclosure () -> Bool) -> Bool {
        if let waitsUntil, now < waitsUntil { return false }
        switch schedule {
        case .manual: return false
        case .onConnect:
            switch occasion {
            case .timer: return false
            case .launch: break
            case .mounted(let volume): guard [source, destination].contains(where: { Self.isOn(volume, $0) }) else { return false }
            }
            // The same disk, pulled out and put back within the hour.
            guard lastRun.map({ now.timeIntervalSince($0) > 3600 }) ?? true else { return false }
        case .daily, .weekly:
            guard let interval = schedule.interval, lastRun.map({ now.timeIntervalSince($0) >= interval }) ?? true else { return false }
        }
        return destinationAvailable()
    }

    static func isOn(_ volume: String, _ path: String) -> Bool { path == volume || path.hasPrefix(volume + "/") }

    enum End { case finished, stopped, failed }

    /// How long after a failed run a scheduled set is tried again: an hour,
    /// then four, then once a day.
    static let retries: [TimeInterval] = [3_600, 4 * 3_600, 86_400]

    /// Notes how a run ended. 9.2: one that failed or was stopped stayed due,
    /// so it read both folders in full again every quarter of an hour. A
    /// stopped one waits for its next turn.
    mutating func ended(_ end: End, at now: Date) {
        switch end {
        case .finished:
            lastRun = now
            failuresInARow = nil
            waitsUntil = nil
        case .stopped:
            waitsUntil = schedule.interval.map(now.addingTimeInterval)
        case .failed:
            let failures = (failuresInARow ?? 0) + 1
            failuresInARow = failures
            // One that waits for its disk has no timer to be held back from.
            waitsUntil = schedule.interval == nil ? nil
                : now.addingTimeInterval(Self.retries[min(failures, Self.retries.count) - 1])
        }
    }
}

extension BackupSet {
    /// Scheduling and the result shown to the person must agree. A missing entry
    /// in a partial scan is not evidence that a previously suspect copy was repaired.
    mutating func record(_ result: BackupResult, at now: Date) {
        lastFailed = result.failed || result.partial
        // What couldn't be read is tried again once, an hour later. Something that
        // never can be must not make a weekly backup read everything every day.
        let waits = result.cancelled || (!result.failed && result.partial && (failuresInARow ?? 0) > 0)
        ended(waits ? .stopped : lastFailed ? .failed : .finished, at: now)
        let uncopied = Set(result.failures.map(\.item))
        let stillSuspect = (suspects ?? []).filter {
            !result.repairedSuspects.contains($0) && (result.cancelled || result.partial || uncopied.contains($0))
        }
        let next = Set(stillSuspect).union(result.verifyFailures).sorted()
        suspects = next.isEmpty ? nil : Array(next.prefix(2_000))
        lastSummary = result.summary
    }
}

/// One file in a scan, by path relative to the set's root.
struct BackupEntry: Equatable {
    var size: Int64
    var modified: Date
    var leaf: BackupEngine.CopyLeaf? = nil
    /// Links are backed up as links; the target text, not its destination, is the payload.
    var linkTarget: Data? = nil
}

struct BackupPlan: Equatable {
    var copies: [String] = []
    var deletions: [String] = []
    var unchanged: [String] = []
    var bytesToCopy: Int64 = 0
    /// 7.35 (P0-01): mirror removals not planned because a side wasn't read
    /// in full — a file missing from a partial list isn't a deleted file.
    var heldDeletions = 0
}

/// 7.35 (P0-01): a scan and what it couldn't read. A partial scan still
/// copies what it saw; it never decides that something is gone.
struct BackupScan: Equatable {
    var entries: [String: BackupEntry] = [:]
    /// Paths that couldn't be listed or read, each with its reason.
    var unreadable: [String] = []
    var skippedSymlinks = 0
    /// Cut short by Stop: `entries` is only a part of the folder.
    var stopped = false
    var complete: Bool { unreadable.isEmpty && !stopped }
}

/// Pure planning and safety checks.
enum BackupPlanner {
    /// Modification times closer than this are the same (FAT and SMB keep 2 s).
    static let timeTolerance: TimeInterval = 2

    static func plan(source: [String: BackupEntry], destination: [String: BackupEntry], mode: BackupSet.Mode) -> BackupPlan {
        var plan = BackupPlan()
        // Only the two path lists have an order. Classify before sorting so
        // no sort has to move the metadata or compare across the lists.
        for (path, entry) in source {
            if let existing = destination[path], existing.size == entry.size,
               existing.leaf?.kind == entry.leaf?.kind, existing.linkTarget == entry.linkTarget,
               abs(existing.modified.timeIntervalSince(entry.modified)) <= timeTolerance {
                plan.unchanged.append(path)
            } else {
                plan.copies.append(path)
                plan.bytesToCopy += entry.size
            }
        }
        plan.copies.sort()
        plan.unchanged.sort()
        if mode == .mirror {
            plan.deletions = destination.keys.filter { source[$0] == nil && !$0.hasPrefix(BackupEngine.safetyNetFolder) }.sorted()
        }
        return plan
    }

    /// 7.35 (P0-01): the plan from two scans; removals wait until both sides
    /// were read in full.
    static func plan(source: BackupScan, destination: BackupScan, mode: BackupSet.Mode) -> BackupPlan {
        var plan = plan(source: source.entries, destination: destination.entries, mode: mode)
        if !(source.complete && destination.complete) {
            plan.heldDeletions = plan.deletions.count
            plan.deletions = []
        }
        return plan
    }

    /// `problem` of each set that has one, away from the main thread (9.2,
    /// re-review 10-43): it follows links on the disk, and the sheet asked for
    /// every set each time the progress moved.
    static func problems(in sets: [BackupSet]) async -> [UUID: String] {
        var found: [UUID: String] = [:]
        for set in sets { found[set.id] = problem(source: set.source, destination: set.destination) }
        return found
    }

    /// Why a set may not run, or nil. Paths are standardized first.
    static func problem(source: String, destination: String) -> String? {
        if source.isEmpty || destination.isEmpty { return "Choose a source and a destination." }
        // Symlinks resolved, "..", "." and trailing slashes gone, so a link or
        // "/Users/me/" can't slip past the checks below.
        let src = canonical(source).precomposedStringWithCanonicalMapping
        let dst = canonical(destination).precomposedStringWithCanonicalMapping
        if dst == "/" { return "The destination can't be the startup disk itself." }
        // Folders that hold everything else: a mirror there would move all
        // of it into SafetyNet.
        let home = canonical(NSHomeDirectory())
        if dst == home || dst == "/Users" || dst == "/Volumes" || RemotePath.parent(dst) == "/Users" {
            return "Choose a folder for the backup, not \(dst == home || RemotePath.parent(dst) == "/Users" ? "a home folder" : dst) itself."
        }
        if src == "/" || src == "/Volumes" { return "Choose a folder to back up, not the whole disk." }
        for system in ["/System", "/Library", "/usr", "/bin", "/sbin", "/Applications"]
        where dst == system || dst.utf8.starts(with: (system + "/").utf8) {
            return "The destination can't be inside \(system)."
        }
        if src == dst { return "The source and the destination are the same folder." }
        if dst.utf8.starts(with: (src + "/").utf8) { return "The destination is inside the source: each backup would copy itself." }
        if src.utf8.starts(with: (dst + "/").utf8) { return "The source is inside the destination." }
        return nil
    }

    /// A path with symlinks resolved (for the part that exists) and
    /// standardized.
    static func canonical(_ path: String) -> String {
        // Resolve the deepest folder that exists (a new destination folder
        // doesn't yet), then put the rest back.
        var url = URL(fileURLWithPath: path).standardizedFileURL
        var tail: [String] = []
        while url.path != "/", !FileManager.default.fileExists(atPath: url.path) {
            tail.insert(url.lastPathComponent, at: 0)
            url.deleteLastPathComponent()
        }
        var resolved = url.resolvingSymlinksInPath()
        for component in tail { resolved.appendPathComponent(component) }
        return resolved.standardizedFileURL.path
    }

    /// 7.35 (P0-01): expiring old SafetyNet copies waits for a clean run.
    /// 7.60 (line audit W21): a copy or move that failed makes a run unclean
    /// too; the older copy may be the only good one left.
    static func mayPruneSafetyNet(after result: BackupResult) -> Bool {
        !result.cancelled && !result.failed && result.unreadable.isEmpty
    }

    /// Whether the disk a folder is on is there; the folder itself may be
    /// new. 9.2: asked of the mounted volumes. The folder above a disk's own
    /// top folder is /Volumes, which is always there, so a backup to a whole
    /// disk counted as possible with the disk unplugged.
    static func isConnected(_ folder: String, volumes: Set<String>? = mountedVolumes(),
                            exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> Bool {
        let path = canonical(folder)
        let parts = path.utf8.split(separator: 47, maxSplits: 2).map { String(decoding: $0, as: UTF8.self) }
        if let volumes, parts.count >= 2, parts[0] == "Volumes" {
            guard volumes.contains("/Volumes/\(parts[1])") else { return false }
            if parts.count == 2 { return true }
        }
        return exists(RemotePath.parent(path))
    }

    static func mountedVolumes() -> Set<String>? {
        FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil).map { Set($0.map(\.path)) }
    }

    /// Room for the copy with 20 % to spare.
    static func hasRoom(needed: Int64, available: Int64) -> Bool {
        Double(available) >= Double(needed) * 1.2
    }

    /// A deterministic 10 % sample (at least one, at most 200) of unchanged files.
    static func verifySample(_ unchanged: [String]) -> [String] {
        guard !unchanged.isEmpty else { return [] }
        let count = min(200, max(1, unchanged.count / 10))
        let step = max(1, unchanged.count / count)
        return stride(from: 0, to: unchanged.count, by: step).prefix(count).map { unchanged[$0] }
    }

    /// SafetyNet folders older than `days`, by their `yyyy-MM-dd HHmm` names.
    static func expiredSafetyNets(_ names: [String], now: Date, days: Int) -> [String] {
        let formatter = BackupEngine.safetyNetFormatter
        return names.filter { name in
            guard let date = formatter.date(from: name) else { return false }
            return now.timeIntervalSince(date) > Double(days) * 86_400
        }
    }
}

struct BackupResult: Equatable {
    var copied = 0
    var unchanged = 0
    var movedToSafetyNet = 0
    var verified = 0
    /// What wasn't copied or moved, and why.
    var failures: [AOMJobFailure] = []
    var verifyFailures: [String] = []
    var cancelled = false
    /// 7.35 (P0-01): what couldn't be read, and the removals held for it.
    var unreadable: [String] = []
    var heldDeletions = 0
    /// Only previously suspect names actually compared in full during this run.
    var repairedSuspects: Set<String> = []

    var summary: String {
        if cancelled, copied + movedToSafetyNet + verified == 0 { return "Stopped before anything was copied" }
        var parts = ["\(copied) copied", "\(unchanged) unchanged"]
        if movedToSafetyNet > 0 { parts.append("\(movedToSafetyNet) to SafetyNet") }
        parts.append("\(verified) verified")
        if !verifyFailures.isEmpty { parts.append("\(verifyFailures.count) failed verification") }
        if !failures.isEmpty { parts.append("\(failures.count) not copied") }
        if !unreadable.isEmpty { parts.append("\(unreadable.count) couldn't be read") }
        if heldDeletions > 0 { parts.append("\(heldDeletions) removals held") }
        if cancelled { parts.append("stopped") }
        return parts.joined(separator: " · ")
    }
    var failed: Bool { !failures.isEmpty || !verifyFailures.isEmpty }
    /// Copied what it could, but part of a side wasn't read.
    var partial: Bool { !unreadable.isEmpty }

    /// How its row ends. The next run copies what failed again.
    var end: AOMJobEnd {
        AOMJobEnd(cancelled ? .stopped : .done, summary,
                  failures: failures + verifyFailures.map { AOMJobFailure($0, "The copy isn't the same as the original") }
                      + unreadable.map { AOMJobFailure($0, "Couldn't be read") })
    }
}

/// The file work. Runs off the main thread.
enum BackupEngine {
    private static func components(_ path: String) -> [String] {
        path.utf8.split(separator: 47).map { String(decoding: $0, as: UTF8.self) }
    }

    static let safetyNetFolder = ".aom-safetynet"
    static let safetyNetFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HHmm"
        return formatter
    }()

    enum Failure: LocalizedError {
        case unsafe(String), missing(String), noRoom(needed: Int64, available: Int64)
        var errorDescription: String? {
            switch self {
            case .unsafe(let reason): return reason
            case .missing(let path): return "\(path) isn't available."
            case .noRoom(let needed, let available):
                return "Not enough room: \(ByteCountFormatter.string(fromByteCount: needed, countStyle: .file)) to copy, \(ByteCountFormatter.string(fromByteCount: available, countStyle: .file)) free."
            }
        }
    }

    /// 7.35 (P0-01): the scan with what it couldn't read — a folder the
    /// enumerator couldn't open, an item whose attributes failed — instead of
    /// quietly leaving them out.
    ///
    /// 9.2 (re-review 10-17): `isCancelled` is asked every 256 items, and `found`
    /// told how many there were; Stop waited until both sides were read. An
    /// item's folder is looked up once for all that are in it.
    static func scanReport(_ root: URL, skipping skip: String? = nil, rejectingSymlinks: Bool = false,
                           isCancelled: () -> Bool = { false }, found: (Int) -> Void = { _ in }) -> BackupScan {
        final class Problems { var paths: [String] = [] }
        let problems = Problems()
        var scan = BackupScan()
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys), options: [],
                                                              errorHandler: { url, error in
            problems.paths.append("\(url.path): \(error.localizedDescription)")
            return true
        }) else {
            scan.unreadable = ["\(root.path): can't be listed"]
            return scan
        }
        let base = root.standardizedFileURL.path
        let prefix = base.hasSuffix("/") ? base : base + "/"
        // The last item's folder and its path inside the root, nil outside of it.
        var folder: (url: URL, inside: String?)?
        var seen = 0, ended = false
        while !ended, !scan.stopped {
            autoreleasepool {
                for _ in 0..<256 {
                    guard let url = enumerator.nextObject() as? URL else { ended = true; return }
                    seen += 1
                    let parent = url.deletingLastPathComponent()
                    if folder?.url != parent {
                        let path = parent.standardizedFileURL.path
                        // The same Korean name may come back spelled in other bytes.
                        let inside: String? = path == base ? ""
                            : path.utf8.starts(with: prefix.utf8) ? String(decoding: path.utf8.dropFirst(prefix.utf8.count), as: UTF8.self) + "/"
                            : path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) + "/" : nil
                        folder = (parent, inside)
                    }
                    guard let inside = folder?.inside else {
                        problems.paths.append("An enumerated path wasn't inside the requested folder.")
                        continue
                    }
                    let path = inside + url.lastPathComponent
                    if let skip, path == skip || path.hasPrefix(skip + "/") { enumerator.skipDescendants(); continue }
                    let values: URLResourceValues
                    do { values = try url.resourceValues(forKeys: keys) } catch {
                        problems.paths.append("\(path): \(error.localizedDescription)")
                        continue
                    }
                    if rejectingSymlinks && values.isSymbolicLink == true {
                        enumerator.skipDescendants()
                        // Remote sync doesn't compare hidden files in the first place.
                        if !path.hasPrefix(".") && !path.contains("/.") { scan.skippedSymlinks += 1 }
                        continue
                    }
                    guard values.isRegularFile == true || values.isSymbolicLink == true else { continue }
                    var entry = BackupEntry(size: Int64(values.fileSize ?? 0), modified: values.contentModificationDate ?? .distantPast)
                    if !rejectingSymlinks {
                        do {
                            // Gone since it was listed: no longer part of this folder.
                            guard let leaf = try CopyLeaf(url) else { continue }
                            entry.leaf = leaf
                            if leaf.kind == S_IFLNK {
                                entry.linkTarget = Data(try FileManager.default.destinationOfSymbolicLink(atPath: url.path).utf8)
                            }
                        } catch {
                            problems.paths.append("\(path): could not verify this item")
                            continue
                        }
                    }
                    scan.entries[path] = entry
                }
            }
            scan.stopped = isCancelled()
            found(seen)
        }
        scan.unreadable = problems.paths
        return scan
    }

    /// 9.3 (U1): `report` hears how far it is, also inside a big file. One bar
    /// for the copies and their checks, by their bytes: ten photos and one film
    /// are not eleven equal steps.
    static func run(_ set: BackupSet, now: Date = Date(), isCancelled: () -> Bool = { false },
                    report: (AOMJobProgress) -> Void = { _ in }) throws -> BackupResult {
        if let problem = BackupPlanner.problem(source: set.source, destination: set.destination) { throw Failure.unsafe(problem) }
        let fm = FileManager.default
        let source = URL(fileURLWithPath: set.source, isDirectory: true)
        let destination = URL(fileURLWithPath: set.destination, isDirectory: true)
        guard fm.fileExists(atPath: source.path) else { throw Failure.missing(set.source) }
        // The destination's disk must be there; the folder itself may be new.
        guard BackupPlanner.isConnected(set.destination) else { throw Failure.missing(set.destination) }
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)

        func rootID(_ url: URL) throws -> (dev_t, ino_t) {
            var info = stat()
            guard stat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { throw Failure.missing(url.path) }
            return (info.st_dev, info.st_ino)
        }
        let fromID = try rootID(source), toID = try rootID(destination)
        func checkRoots() throws {
            guard try rootID(source) == fromID, try rootID(destination) == toID, fromID != toID else {
                throw Failure.unsafe("A backup folder changed. Check both folders and try again.")
            }
        }

        func reading(_ found: Int) { report(AOMJobProgress("Reading", done: Int64(found), unit: .items)) }
        let sourceScan = scanReport(source, isCancelled: isCancelled, found: reading)
        var destinationScan = scanReport(destination, skipping: safetyNetFolder, isCancelled: isCancelled) {
            reading(sourceScan.entries.count + $0)
        }
        // Part of a folder is no plan: a file that wasn't reached would count as removed.
        guard !sourceScan.stopped, !destinationScan.stopped else { return BackupResult(cancelled: true) }
        func tellsCaseApart(_ folder: URL) -> Bool? {
            try? folder.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames
        }
        // A disk that takes "Doc" and "doc" for one name can't hold both.
        if tellsCaseApart(source) != false {
            try checkSourceNames(sourceScan.entries.keys, caseSensitive: tellsCaseApart(destination))
        }
        try checkRoots()
        respell(&destinationScan.entries, like: sourceScan.entries, in: destination)
        // Taken for missing, so they are copied again and read back.
        let suspects = Set(set.suspects ?? [])
        for path in suspects where sourceScan.entries[path] != nil { destinationScan.entries[path]?.modified = .distantPast }
        let plan = BackupPlanner.plan(source: sourceScan, destination: destinationScan, mode: set.mode)
        let available = freeSpace(at: destination)
        guard BackupPlanner.hasRoom(needed: plan.bytesToCopy, available: available) else {
            throw Failure.noRoom(needed: plan.bytesToCopy, available: available)
        }

        var result = BackupResult(unchanged: plan.unchanged.count)
        result.unreadable = sourceScan.unreadable + destinationScan.unreadable
        result.heldDeletions = plan.heldDeletions
        // Every copy is read back, with a sample of what was there already.
        let sample = BackupPlanner.verifySample(plan.unchanged)
        func size(_ path: String) -> Int64 { sourceScan.entries[path]?.size ?? 0 }
        func size(_ paths: [String]) -> Int64 { paths.reduce(0) { $0 + size($1) } }
        var tally = AOMJobTally(bytes: 2 * size(plan.copies) + size(sample), items: 2 * plan.copies.count + plan.deletions.count + sample.count)
        func say(_ verb: String, _ number: Int, of total: Int, _ path: String) {
            report(AOMJobProgress(verb, done: Int64(number + 1), total: Int64(total), part: tally.part, detail: path))
        }
        var copied: [String] = []
        for (number, path) in plan.copies.enumerated() {
            if isCancelled() { result.cancelled = true; break }
            tally.next(size(path))
            say("Copying", number, of: plan.copies.count, path)
            let from = source.appendingPathComponent(path), to = destination.appendingPathComponent(path)
            do {
                if path.hasPrefix("."), let first = components(path).first,
                   first.lowercased() == safetyNetFolder,
                   first == safetyNetFolder || (try? destination.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames) != true {
                    throw Failure.unsafe("This name is reserved for SafetyNet. Rename the source folder or file and try again.")
                }
                try checkRoots()
                try checkParents(of: path, in: source)
                try checkParents(of: path, in: destination)
                try copy(from, to: to, reviewed: .some(destinationScan.entries[path]?.leaf), isCancelled: isCancelled) { bytes in
                    tally.add(bytes)
                    say("Copying", number, of: plan.copies.count, path)
                }
                copied.append(path)
                result.copied += 1
            } catch is CancellationError {
                result.cancelled = true
                break
            } catch {
                result.failures.append(AOMJobFailure(path, error.localizedDescription))
            }
        }
        if !result.cancelled, !plan.deletions.isEmpty, !result.failures.isEmpty {
            // A blocked file may have collided with a whole destination
            // folder. Its children are not orphans to move to SafetyNet.
            result.heldDeletions += plan.deletions.count
        } else if !result.cancelled, !plan.deletions.isEmpty {
            let net = destination.appendingPathComponent(safetyNetFolder).appendingPathComponent(safetyNetFormatter.string(from: now))
            for (number, path) in plan.deletions.enumerated() {
                if isCancelled() { result.cancelled = true; break }
                tally.next(0)
                say("Moving", number, of: plan.deletions.count, path)
                let item = destination.appendingPathComponent(path), kept = net.appendingPathComponent(path)
                do {
                    if isCancelled() { result.cancelled = true; break }
                    try checkRoots()
                    try checkParents(of: path, in: source)
                    try checkParents(of: path, in: destination)
                    try checkParents(of: safetyNetFolder + "/" + net.lastPathComponent + "/" + path, in: destination)
                    try fm.createDirectory(at: kept.deletingLastPathComponent(), withIntermediateDirectories: true)
                    guard let reviewed = destinationScan.entries[path]?.leaf, try CopyLeaf(item) == reviewed,
                          !hasItem(source.appendingPathComponent(path)) else {
                        throw Failure.unsafe("A mirror item changed after scanning. Check both folders and try again.")
                    }
                    try fm.moveItem(at: item, to: kept)
                    result.movedToSafetyNet += 1
                } catch {
                    result.failures.append(AOMJobFailure(path, error.localizedDescription))
                }
            }
        }
        // What failed isn't checked: the bar goes on from where the checks begin.
        let checks = copied + sample
        tally.leave(bytes: size(checks), items: checks.count)
        for (number, path) in checks.enumerated() {
            if result.cancelled || isCancelled() { result.cancelled = true; break }
            tally.next(size(path))
            say("Checking", number, of: checks.count, path)
            let isSame = sameContents(source.appendingPathComponent(path), destination.appendingPathComponent(path), isCancelled: isCancelled) { bytes in
                tally.add(bytes / 2) // both sides are read
                say("Checking", number, of: checks.count, path)
            }
            // A file read half-way says nothing.
            if isCancelled() { result.cancelled = true; break }
            if isSame {
                result.verified += 1
                if suspects.contains(path) { result.repairedSuspects.insert(path) }
            } else { result.verifyFailures.append(path) }
        }
        // 7.35 (P0-01): old SafetyNet copies expire only after a run that
        // finished, verified and read both sides in full.
        if BackupPlanner.mayPruneSafetyNet(after: result) {
            try checkRoots()
            pruneSafetyNet(destination, now: now, days: set.safetyNetDays)
        }
        return result
    }

    /// Free bytes on the destination's volume. "Important usage" is APFS
    /// only: exFAT and FAT report 0 there (found backing up to an exFAT
    /// image), so the plain figure and statfs are asked next.
    static func freeSpace(at url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        if let important = values?.volumeAvailableCapacityForImportantUsage, important > 0 { return important }
        if let plain = values?.volumeAvailableCapacity, plain > 0 { return Int64(plain) }
        var stats = statfs()
        if statfs(url.path, &stats) == 0 { return Int64(stats.f_bavail) * Int64(stats.f_bsize) }
        return Int64.max
    }

    /// A scan lists file and link leaves, not directories. A missing entry
    /// in that list is not proof that the destination name is free.
    private static func checkParents(of path: String, in root: URL) throws {
        var current = root
        for part in components(path).dropLast() {
            current.appendPathComponent(String(part), isDirectory: true)
            var item = stat()
            guard lstat(current.path, &item) == 0 else {
                if errno == ENOENT { return }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            guard item.st_mode & S_IFMT == S_IFDIR else {
                throw Failure.unsafe("A backup folder is a link or file. Check the destination and try again.")
            }
        }
    }

    /// Whether a file or link is there under this very name. A folder, or a
    /// name that only differs in case, is not the item that was backed up.
    static func hasItem(_ url: URL) -> Bool {
        guard let values = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.nameKey, .isDirectoryKey]) else { return false }
        return values.isDirectory != true && values.name == url.lastPathComponent
    }

    struct CopyLeaf: Equatable {
        let device: dev_t
        let inode: ino_t
        let kind: mode_t
        let size: Int64
        let changedSeconds: Int
        let changedNanos: Int

        init?(_ url: URL) throws {
            var item = stat()
            guard lstat(url.path, &item) == 0 else {
                if errno == ENOENT { return nil }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            let type = item.st_mode & S_IFMT
            guard type == S_IFREG || type == S_IFLNK else {
                throw Failure.unsafe("A folder or special item has the same name. Check both folders and try again.")
            }
            device = item.st_dev
            inode = item.st_ino
            kind = type
            size = item.st_size
            changedSeconds = item.st_ctimespec.tv_sec
            changedNanos = item.st_ctimespec.tv_nsec
        }
    }

    // Check parents as well as leaves before even a case-only rename at the destination.
    static func checkSourceNames(_ paths: some Sequence<String>, caseSensitive: Bool?) throws {
        guard caseSensitive != true else { return }
        var spelling: [String: String] = [:]
        for path in paths {
            var prefix = ""
            for part in components(path) {
                if !prefix.isEmpty { prefix += "/" }
                prefix += part
                let key = prefix.folding(options: .caseInsensitive, locale: nil)
                if let earlier = spelling[key] {
                    if earlier != prefix {
                        throw Failure.unsafe("“\(earlier)” and “\(prefix)” may have the same name on the backup disk. Rename one or choose a case-sensitive disk.")
                    }
                } else {
                    spelling[key] = prefix
                }
            }
        }
    }

    /// 9.3.1: most disks take "Docs" and "docs" for one name and keep the
    /// spelling they were first given. Once a folder's capitals had changed, a
    /// mirror copied its files over the old ones, took the old spelling for
    /// files that were gone and moved the copies it had just made to
    /// SafetyNet, at every run. The backup takes the source's spelling first.
    static func respell(_ entries: inout [String: BackupEntry], like source: [String: BackupEntry], in root: URL) {
        let strays = entries.keys.filter { source[$0] == nil }
        guard !strays.isEmpty else { return }
        var wanted: [String: String] = [:]
        for path in source.keys where entries[path] == nil { wanted[path.lowercased()] = path }
        for old in strays {
            // The same file by both names: a disk that tells them apart has two, or none.
            guard let new = wanted[old.lowercased()],
                  (try? checkParents(of: old, in: root)) != nil, (try? checkParents(of: new, in: root)) != nil,
                  let there = try? CopyLeaf(root.appendingPathComponent(old)),
                  there == (try? CopyLeaf(root.appendingPathComponent(new))) else { continue }
            var folder = root
            for (was, now) in zip(components(old), components(new)) {
                let to = folder.appendingPathComponent(String(now))
                // One that can't be renamed is still the same file.
                if was != now { _ = rename(folder.appendingPathComponent(String(was)).path, to.path) }
                folder = to
            }
            var entry = entries.removeValue(forKey: old)
            // A case-only rename can update ctime on the leaf itself.
            if entry?.leaf == there, let renamed = try? CopyLeaf(root.appendingPathComponent(new)),
               renamed.device == there.device, renamed.inode == there.inode, renamed.size == there.size {
                entry?.leaf = renamed
            }
            entries[new] = entry
        }
    }

    /// Stage beside the target. Replacing a file or the link itself with
    /// rename cannot replace a directory with a non-directory. If a volume
    /// refuses, report the failure; never move a tree aside or remove it.
    static func copy(_ from: URL, to: URL, isCancelled: () -> Bool = { false }, copied: (Int64) -> Void = { _ in }) throws {
        try copy(from, to: to, reviewed: nil, isCancelled: isCancelled, copied: copied)
    }

    private static func copy(_ from: URL, to: URL, reviewed: CopyLeaf??, isCancelled: () -> Bool,
                             copied: (Int64) -> Void) throws {
        let fm = FileManager.default
        guard let source = try CopyLeaf(from) else { throw Failure.missing(from.lastPathComponent) }
        let original = try CopyLeaf(to)
        // The source may have been saved again since the scan: what it holds now
        // is what belongs in the backup. Only the copy it replaces must be the one seen.
        if let reviewed, reviewed != original {
            throw Failure.unsafe("A backup item changed after scanning. Check both folders and try again.")
        }
        try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temporary = to.deletingLastPathComponent().appendingPathComponent(".aom-copy-\(UUID().uuidString)")
        do { try AOMFileCopy.item(at: from, to: temporary, isCancelled: isCancelled, copied: copied) } catch {
            // Half a copy is of no use to anyone. It was a file or a link: never a folder.
            _ = unlink(temporary.path)
            throw error
        }
        guard let staged = try CopyLeaf(temporary) else { throw Failure.missing(temporary.lastPathComponent) }
        var committed = false
        defer {
            if !committed, (try? CopyLeaf(temporary)) == staged { _ = unlink(temporary.path) }
        }
        if isCancelled() { throw CancellationError() }
        guard staged.kind == source.kind, try CopyLeaf(from) == source, try CopyLeaf(to) == original else {
            throw Failure.unsafe("A backup item changed during copying. Check both folders and try again.")
        }
        if original == nil {
            // FileManager.moveItem does not overwrite an existing item.
            try fm.moveItem(at: temporary, to: to)
        } else if rename(temporary.path, to.path) != 0 {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        committed = true
    }

    /// `read` hears the bytes of both files as they are read.
    static func sameContents(_ a: URL, _ b: URL, isCancelled: () -> Bool = { false }, read: (Int64) -> Void = { _ in }) -> Bool {
        guard !isCancelled(), let first = try? CopyLeaf(a), let second = try? CopyLeaf(b),
              first.kind == second.kind, first.size == second.size else { return false }
        let same: Bool
        if first.kind == S_IFLNK {
            guard let left = try? FileManager.default.destinationOfSymbolicLink(atPath: a.path),
                  let right = try? FileManager.default.destinationOfSymbolicLink(atPath: b.path) else { return false }
            same = left.utf8.elementsEqual(right.utf8)
        } else if FolderCompare.areClones(a, b) {
            same = true
        } else {
            guard let hashA = sha256(a, isCancelled: isCancelled, read: read),
                  let hashB = sha256(b, fromDisk: true, isCancelled: isCancelled, read: read) else { return false }
            same = hashA == hashB
        }
        // A replacement while checking must not be reported as verified.
        return same && !isCancelled() && (try? CopyLeaf(a)) == first && (try? CopyLeaf(b)) == second
    }

    /// `fromDisk`: what the copy left in memory is written and let go first.
    /// 9.2: a file just copied was read back from there, which says nothing
    /// about the disk. Neither way are the pages read kept in memory, where
    /// they pushed out what other apps had there.
    static func sha256(_ url: URL, fromDisk: Bool = false, isCancelled: () -> Bool = { false },
                       read: (Int64) -> Void = { _ in }) -> SHA256.Digest? {
        let file = open(url.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard file >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        if fromDisk, info.st_size > 0 {
            fsync(file)
            if let pages = mmap(nil, Int(info.st_size), PROT_READ, MAP_SHARED, file, 0), pages != MAP_FAILED {
                msync(pages, Int(info.st_size), MS_INVALIDATE)
                munmap(pages, Int(info.st_size))
            }
        }
        _ = fcntl(file, F_NOCACHE, 1)
        return sha256(reading: {
            if isCancelled() { throw CancellationError() }
            let chunk = try handle.read(upToCount: 1 << 20)
            read(Int64(chunk?.count ?? 0))
            return chunk
        })
    }

    /// 7.35 (P1-07): the hash of what `read` returns until it ends; a read
    /// that fails part-way is a failure (nil), not a shorter file.
    static func sha256(reading read: () throws -> Data?) -> SHA256.Digest? {
        var hasher = SHA256()
        var failed = false
        // 7.27: a pool per megabyte, so a multi-GB file's chunks are freed as
        // they are hashed instead of at the end.
        while autoreleasepool(invoking: { () -> Bool in
            let chunk: Data?
            do { chunk = try read() } catch { failed = true; return false }
            guard let chunk, !chunk.isEmpty else { return false }
            hasher.update(data: chunk)
            return true
        }) {}
        return failed ? nil : hasher.finalize()
    }

    static func pruneSafetyNet(_ destination: URL, now: Date, days: Int) {
        let net = destination.appendingPathComponent(safetyNetFolder)
        guard (try? checkParents(of: safetyNetFolder + "/entry", in: destination)) != nil,
              let names = try? FileManager.default.contentsOfDirectory(atPath: net.path) else { return }
        for name in BackupPlanner.expiredSafetyNets(names, now: now, days: days) {
            try? FileManager.default.removeItem(at: net.appendingPathComponent(name))
        }
    }
}

/// The sets, their schedule and runs.
@MainActor
final class BackupModel: ObservableObject {
    static let shared = BackupModel()
    static let key = "AOMBackupSets"

    @Published var isPresented = false
    @Published var sets: [BackupSet] = [] { didSet { save() } }
    /// 9.3 (U1): the sets that run, wait for their turn or had trouble, each
    /// with its row. One that ended well says so in its own line.
    @Published private(set) var jobs: [UUID: AOMJob] = [:]
    /// One at a time: two would only take the disk from each other.
    private var running: UUID?
    /// Each set's last run; the next one takes its place in the list.
    private var last: [UUID: AOMJob] = [:]
    /// Those that run because it is time for them.
    private var automatic = Set<UUID>()
    private var timer: Timer?
    private var mountObserver: NSObjectProtocol?

    private init() {
        if let saved = StoredPreference.read([BackupSet].self, key: Self.key, in: UserDefaults.standard) { sets = saved }
    }

    func present() { isPresented = true }

    /// Checks due sets every 15 minutes, for those with a time, and when a
    /// disk connects. Only runs when a set is scheduled.
    func startScheduler() {
        guard sets.contains(where: { $0.schedule != .manual }) else {
            // Nothing scheduled: no timer, no mount observer.
            timer?.invalidate(); timer = nil
            if let mountObserver { NSWorkspace.shared.notificationCenter.removeObserver(mountObserver) }
            mountObserver = nil
            return
        }
        if !sets.contains(where: { $0.schedule.interval != nil }) {
            timer?.invalidate(); timer = nil
        } else if timer == nil {
            let timer = Timer(timeInterval: 900, repeats: true) { _ in MainActor.assumeIsolated { BackupModel.shared.runDue(because: .timer) } }
            timer.tolerance = 60
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
        if mountObserver == nil {
            mountObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didMountNotification,
                                                                              object: nil, queue: .main) { note in
                guard let volume = (note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL)?.path else { return }
                // The volume needs a moment before its folders answer.
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                    MainActor.assumeIsolated { BackupModel.shared.runDue(because: .mounted(volume)) }
                }
            }
        }
        // After sleep or a restart: whatever fell due meanwhile. 7.27: once
        // per launch; every save() used to queue another check.
        guard !didScheduleInitialCheck else { return }
        didScheduleInitialCheck = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { MainActor.assumeIsolated { BackupModel.shared.runDue(because: .launch) } }
    }
    private var didScheduleInitialCheck = false

    /// Those whose turn hasn't come, the next one first. 9.2: every due set gets
    /// its turn. Only the first was run, and one that kept failing stayed the
    /// first, so those after it never ran.
    private var waiting: [UUID] = []

    func runDue(because occasion: BackupSet.Occasion, now: Date = Date()) {
        for id in Self.due(sets, because: occasion, now: now, isConnected: { BackupPlanner.isConnected($0.destination) }) {
            run(id, isOnItsOwn: true)
        }
    }

    /// Pure: the sets to run now, the one with the oldest backup first.
    nonisolated static func due(_ sets: [BackupSet], because occasion: BackupSet.Occasion, now: Date,
                                isConnected: (BackupSet) -> Bool) -> [UUID] {
        sets.filter { set in set.isDue(now: now, because: occasion, destinationAvailable: isConnected(set)) }
            .sorted { ($0.lastRun ?? .distantPast) < ($1.lastRun ?? .distantPast) }
            .map(\.id)
    }

    /// It runs or waits for its turn.
    func isBusy(_ id: UUID) -> Bool { jobs[id].map { !$0.state.isEnded } ?? false }

    /// `isOnItsOwn`: nobody asked for it now, so no window shows it.
    func run(_ id: UUID, isOnItsOwn: Bool = false) {
        guard !isBusy(id), let set = sets.first(where: { $0.id == id }) else { return }
        last[id]?.dismiss()
        if isOnItsOwn { automatic.insert(id) } else { automatic.remove(id) }
        let job = AOMJobs.shared.start(.backup, "Back Up \(set.name)", AOMJobProgress("Reading", unit: .items),
                                       waits: running != nil, isOnItsOwn: isOnItsOwn)
        job.onStop = { [weak self] in self?.stopWaiting(id) }
        job.onRetry = { [weak self] in self?.run(id) }
        job.onOpen = { AOMFileToolsLauncher.backups() }
        jobs[id] = job
        last[id] = job
        waiting.append(id)
        runNext()
    }

    /// Stop before its turn: nothing has to come to a halt.
    private func stopWaiting(_ id: UUID) {
        guard running != id, let job = jobs[id] else { return }
        waiting.removeAll { $0 == id }
        end(id, job, AOMJobEnd(.stopped, "Stopped before it began"))
    }

    private func end(_ id: UUID, _ job: AOMJob, _ end: AOMJobEnd) {
        job.end(end)
        jobs[id] = end.hasTrouble ? job : nil
    }

    /// The window closed: what went wrong was seen, and a set's own line says it from now on.
    func windowClosed() { jobs = jobs.filter { !$0.value.state.isEnded } }

    private func runNext() {
        while running == nil, !waiting.isEmpty {
            let id = waiting.removeFirst()
            guard let job = jobs[id] else { continue }
            // Its disk may be gone by the time it is its turn.
            guard let set = sets.first(where: { $0.id == id }), BackupPlanner.isConnected(set.destination) else {
                // One that was due waits for its disk without a word.
                end(id, job, AOMJobEnd(automatic.contains(id) ? .stopped : .failed, "Its disk isn't connected"))
                continue
            }
            start(set, job)
        }
    }

    /// A set from the editor: what failed before says nothing about a folder
    /// or a schedule that was changed.
    func store(_ edited: BackupSet) {
        var set = edited
        set.failuresInARow = nil
        set.waitsUntil = nil
        if let index = sets.firstIndex(where: { $0.id == set.id }) { sets[index] = set } else { sets.append(set) }
    }

    private func start(_ set: BackupSet, _ job: AOMJob) {
        let id = set.id, line = job.line
        running = id
        job.activeFileLocations = [URL(fileURLWithPath: set.source), URL(fileURLWithPath: set.destination)]
        job.begin()
        // Force Stop: a disk that doesn't answer keeps the others waiting no longer.
        job.onLetGo = { [weak self, weak job] in
            if let job { self?.finish(id, job, .success(BackupResult(cancelled: true))) }
        }
        DispatchQueue.global(qos: .utility).async {
            let outcome = Result { try BackupEngine.run(set, isCancelled: { line.isStopped }, report: { line.report($0) }) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { BackupModel.shared.finish(id, job, outcome) }
            }
        }
    }

    private func finish(_ id: UUID, _ job: AOMJob, _ outcome: Result<BackupResult, Error>) {
        // One that was let go comes back late: another may run by now, or this set again.
        guard running == id, last[id] === job else { return }
        running = nil
        defer { runNext() }
        guard let index = sets.firstIndex(where: { $0.id == id }) else {
            last[id] = nil
            end(id, job, AOMJobEnd(.stopped, "The backup was removed"))
            return
        }
        var set = sets[index]
        switch outcome {
        case .success(let result):
            // 7.35 (P0-01): a partial read is a problem to see, not a success.
            // 9.6.2: one that didn't copy or keep everything is no good backup
            // to count a week from; it is tried again like one that failed.
            set.record(result, at: Date())
            if !result.verifyFailures.isEmpty {
                GestureLog.shared.logFromAnyThread("Backup \(set.name): verification failed for \(result.verifyFailures.prefix(20).joined(separator: ", "))", level: .error)
            }
            sets[index] = set
            end(id, job, result.end)
        case .failure(let error):
            set.ended(.failed, at: Date())
            set.lastSummary = error.localizedDescription
            set.lastFailed = true
            sets[index] = set
            end(id, job, AOMJobEnd(.failed, error.localizedDescription))
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(sets) { UserDefaults.standard.set(data, forKey: Self.key) }
        startScheduler()
    }
}
