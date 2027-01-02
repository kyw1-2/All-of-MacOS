import Foundation

/// 7.25: what a sync between a local folder and a remote folder would do,
/// worked out before anything moves (ForkLift's sync preview). Pure.
public enum FileSyncPlanner {
    public enum Direction: String, Codable, CaseIterable, Identifiable, Sendable {
        case upload, download, twoWay
        public var title: String {
            switch self {
            case .upload: return "Upload (remote mirrors local)"
            case .download: return "Download (local mirrors remote)"
            case .twoWay: return "Both ways"
            }
        }
    }
    public enum ConflictPolicy: String, Codable, CaseIterable, Identifiable, Sendable {
        case newer, local, remote, skip
        public var title: String {
            switch self {
            case .newer: return "Newer wins"
            case .local: return "Local wins"
            case .remote: return "Remote wins"
            case .skip: return "Skip and list"
            }
        }
    }

    public struct Entry: Codable, Equatable, Sendable {
        public var size: Int64
        public var modified: Date?

        public init(size: Int64, modified: Date? = nil) { self.size = size; self.modified = modified }

        fileprivate var hasVersion: Bool {
            size >= 0 && modified?.timeIntervalSinceReferenceDate.isFinite == true
        }
    }

    /// What both sides looked like after the last sync, for two-way: tells a
    /// deletion on one side from a new file on the other.
    public struct Baseline: Codable, Equatable, Sendable {
        public var local: Entry
        public var remote: Entry

        public init(local: Entry, remote: Entry) { self.local = local; self.remote = remote }
    }

    public enum Operation: Hashable, Sendable {
        case upload(String), download(String), deleteLocal(String), deleteRemote(String)
        public var path: String {
            switch self {
            case .upload(let p), .download(let p), .deleteLocal(let p), .deleteRemote(let p): return p
            }
        }
    }

    public struct Plan: Equatable, Sendable {
        public var operations: [Operation] = []
        public var conflicts: [String] = []
        public var unchanged = 0
        /// Paths left alone because of name aliases, incomplete reads, or
        /// insufficient version metadata for an inferred two-way change.
        public var held: [String] = []
        public var unverifiedVersionCount = 0
        /// Distinct valid wire spellings which could address the same item
        /// on the chosen local volume. Included in skippedUnsafeCount.
        public var nameAliasCount = 0
        /// Untrusted coordinates were left alone. Only a count is exposed.
        public var skippedUnsafeCount = 0
        public var uploads: Int { operations.filter { if case .upload = $0 { true } else { false } }.count }
        public var downloads: Int { operations.filter { if case .download = $0 { true } else { false } }.count }
        public var deletions: Int { operations.filter { if case .deleteLocal = $0 { true } else if case .deleteRemote = $0 { true } else { false } }.count }
        public var summary: String {
            "\(uploads) up · \(downloads) down · \(deletions) to delete · \(conflicts.count) conflicts · \(unchanged) same"
                + (held.isEmpty ? "" : " · \(held.count) held (ambiguous or unread)")
                + (skippedUnsafeCount == 0 ? "" : " · \(skippedUnsafeCount) unsafe entries ignored")
        }
    }

    /// Sizes equal and times within this are the same file (sftp lists minutes).
    public static let tolerance: TimeInterval = 61

    public static func same(_ a: Entry, _ b: Entry) -> Bool {
        guard a.size == b.size else { return false }
        guard let ma = a.modified, let mb = b.modified else { return true }
        return abs(ma.timeIntervalSince(mb)) <= tolerance
    }

    public static func changed(_ now: Entry, since then: Entry?) -> Bool {
        // Compare one side with its own previous reading, not the other
        // server's clock. Even a subsecond edit must block inferred deletion.
        guard let then, now.hasVersion, then.hasVersion else { return true }
        return now != then
    }

    /// Neither side changed since they were the same file. 9.2: WebDAV and S3
    /// give a file the time it was uploaded, never the date it has here, so
    /// every sync took it across again, and a two-way one brought back what it
    /// had just uploaded.
    private static func stayed(_ l: Entry, _ r: Entry, since base: Baseline?) -> Bool {
        guard let base, l.size == r.size else { return false }
        return !changed(l, since: base.local) && !changed(r, since: base.remote)
    }

    /// The same file on both sides, as far as size and date can tell. 9.3.1: not
    /// when one of the two was edited since they were synced. A digit changed
    /// within a minute of the upload left size and minute as they were: it was
    /// never sent, and remembered as synced.
    private static func matches(_ l: Entry, _ r: Entry, since base: Baseline?) -> Bool {
        guard same(l, r) else { return stayed(l, r, since: base) }
        guard let base, [l, r, base.local, base.remote].allSatisfy(\.hasVersion) else { return true }
        if l == base.local { return r == base.remote }
        // If both changed, tolerance alone is not equality. A directional
        // mirror must copy from the selected source instead of recording
        // distinct edits made within a minute as already synchronized.
        return r != base.remote && l == r
    }

    /// 7.35 (P0-01): `localComplete` / `remoteComplete` say whether each side
    /// was read in full. A path missing from a side that wasn't is held — not
    /// deleted on the other side, not copied over what may be there.
    public static func plan(local: [String: Entry], remote: [String: Entry], baseline: [String: Baseline] = [:],
                     direction: Direction, policy: ConflictPolicy,
                     localComplete: Bool = true, remoteComplete: Bool = true, skippedUnsafeCount: Int = 0,
                     caseSensitiveLocalNames: Bool = false) -> Plan {
        var plan = Plan()
        // Inspect both spellings before forming a Swift String-keyed set:
        // its equality intentionally folds NFC and NFD together.
        var valid: [String] = []
        var invalid = Set<String>()
        for name in Array(local.keys) + Array(remote.keys) {
            if RemotePath.syncRelativePath(name) != nil { valid.append(name) }
            else { invalid.insert(name) }
        }
        let paths = Set(valid)
        let aliases = RemoteSyncLocalRoot.ambiguousNames(valid, caseSensitive: caseSensitiveLocalNames)
        var seenAliasSpellings = Set<Data>()
        plan.held = valid.filter { aliases.contains($0) && seenAliasSpellings.insert(Data($0.utf8)).inserted }
        plan.nameAliasCount = plan.held.count
        plan.skippedUnsafeCount = max(0, skippedUnsafeCount) + invalid.count + plan.nameAliasCount

        for candidate in paths.subtracting(aliases).sorted(by: wirePrecedes) {
            let localIndex = local.index(forKey: candidate)
            let remoteIndex = remote.index(forKey: candidate)
            let l = localIndex.map { local[$0].value }, r = remoteIndex.map { remote[$0].value }
            let path = localIndex.map { local[$0].key } ?? remoteIndex.map { remote[$0].key } ?? candidate
            let base = exact(path, in: baseline)
            if plan.skippedUnsafeCount > 0 && (l == nil || r == nil) {
                // Do not infer an absence or overwrite an ambiguous entry.
                plan.held.append(path)
                continue
            }
            if (l == nil && !localComplete) || (r == nil && !remoteComplete) {
                // A one-way sync still copies toward its mirror (the copy is
                // its intent either way); no removal and no two-way guess.
                switch direction {
                case .upload where l != nil: plan.operations.append(.upload(path))
                case .download where r != nil: plan.operations.append(.download(path))
                default: plan.held.append(path)
                }
                continue
            }
            switch direction {
            case .upload:
                if let l {
                    if let r, matches(l, r, since: base) { plan.unchanged += 1 } else { plan.operations.append(.upload(path)) }
                } else { plan.operations.append(.deleteRemote(path)) }
            case .download:
                if let r {
                    if let l, matches(l, r, since: base) { plan.unchanged += 1 } else { plan.operations.append(.download(path)) }
                } else { plan.operations.append(.deleteLocal(path)) }
            case .twoWay:
                // A new file on an otherwise empty side only needs copying.
                // All other guesses can remove or overwrite data. Missing
                // dates cannot demonstrate that a same-size file is unchanged.
                if (base != nil || (l != nil && r != nil)),
                   l?.hasVersion == false || r?.hasVersion == false ||
                   base?.local.hasVersion == false || base?.remote.hasVersion == false ||
                   base?.local.size != base?.remote.size {
                    plan.held.append(path)
                    plan.unverifiedVersionCount += 1
                    continue
                }
                switch (l, r) {
                case let (l?, r?):
                    let localChanged = changed(l, since: base?.local), remoteChanged = changed(r, since: base?.remote)
                    // Both edits fit the server's clock precision. Remembering
                    // them as equal could later authorize deleting either one.
                    if base != nil, localChanged, remoteChanged, l != r, same(l, r) {
                        if policy == .newer { plan.conflicts.append(path) }
                        else { resolve(path, l, r, policy: policy, into: &plan) }
                        continue
                    }
                    if matches(l, r, since: base) { plan.unchanged += 1; continue }
                    if localChanged && !remoteChanged { plan.operations.append(.upload(path)) }
                    else if remoteChanged && !localChanged { plan.operations.append(.download(path)) }
                    else { resolve(path, l, r, policy: policy, into: &plan) }
                case let (l?, nil):
                    // Gone remotely since the last sync, unless it changed here since.
                    if let base, !changed(l, since: base.local) { plan.operations.append(.deleteLocal(path)) }
                    else { plan.operations.append(.upload(path)) }
                case let (nil, r?):
                    if let base, !changed(r, since: base.remote) { plan.operations.append(.deleteRemote(path)) }
                    else { plan.operations.append(.download(path)) }
                case (nil, nil):
                    break
                }
            }
        }
        plan.held.sort(by: wirePrecedes)
        return plan
    }

    /// The value under exactly this spelling: a String's own equality takes two
    /// spellings of a letter for one.
    private static func exact<Value>(_ path: String, in map: [String: Value]) -> Value? {
        map.index(forKey: path).flatMap { map[$0].key.utf8.elementsEqual(path.utf8) ? map[$0].value : nil }
    }

    private static func wirePrecedes(_ left: String, _ right: String) -> Bool {
        left.utf8.lexicographicallyPrecedes(right.utf8)
    }

    private static func resolve(_ path: String, _ l: Entry, _ r: Entry, policy: ConflictPolicy, into plan: inout Plan) {
        switch policy {
        case .local: plan.operations.append(.upload(path))
        case .remote: plan.operations.append(.download(path))
        case .skip: plan.conflicts.append(path)
        case .newer:
            guard let lm = l.modified, let rm = r.modified, lm != rm else { plan.conflicts.append(path); return }
            plan.operations.append(lm > rm ? .upload(path) : .download(path))
        }
    }

    /// What is remembered after a sync: of each path the two versions that are
    /// the same file. 9.2: those that were compared or moved. It was what both
    /// sides held at the end, so a file edited while the others were synced
    /// passed for synced.
    ///
    /// `local`, `remote` and `complete` are what the plan was made from; `done`
    /// the paths whose operation was carried out, `landed` the versions the
    /// downloads left here, `after` the server's files once it was over. A path
    /// that failed or was left alone keeps its old entry, so the next preview
    /// offers it again (7.35, P0-01/02), and so does one a side read in part
    /// doesn't show.
    public static func nextBaseline(old: [String: Baseline], plan: Plan, local: [String: Entry], remote: [String: Entry], complete: Bool,
                                    done: Set<String>, landed: [String: Entry], after: [String: Entry]) -> [String: Baseline] {
        var next: [String: Baseline] = [:]
        for operation in plan.operations where done.contains(operation.path) {
            let path = operation.path
            switch operation {
            case .upload:
                // The server says when it got the file. At another size it is
                // somebody else's by now.
                if let sent = exact(path, in: local), let there = exact(path, in: after), there.size == sent.size {
                    next[path] = Baseline(local: sent, remote: there)
                }
            case .download:
                if let here = exact(path, in: landed), let sent = exact(path, in: remote), here.size == sent.size {
                    next[path] = Baseline(local: here, remote: sent)
                }
            case .deleteLocal, .deleteRemote:
                break
            }
        }
        let touched = Set(plan.operations.map(\.path)).union(plan.conflicts).union(plan.held)
        for (path, entry) in local where !touched.contains(path) && RemotePath.syncRelativePath(path) != nil {
            if let other = exact(path, in: remote) { next[path] = Baseline(local: entry, remote: other) }
        }
        let isWhole = complete && plan.skippedUnsafeCount == 0
        for (path, before) in old where next[path] == nil && (touched.contains(path) ? !done.contains(path) : !isWhole) {
            next[path] = before
        }
        return next
    }

    /// Seconds to wait before retry `attempt` (1, 2, 4 …).
    public static func backoff(attempt: Int) -> TimeInterval { pow(2, Double(max(0, attempt - 1))) }
    public static let attempts = 3
}
