import Foundation

/// 7.25: what a sync between a local folder and a remote folder would do,
/// worked out before anything moves (ForkLift's sync preview). Pure.
public enum FileSyncPlanner {
    public enum Direction: String, Codable, CaseIterable, Identifiable {
        case upload, download, twoWay
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .upload: return "Upload (remote mirrors local)"
            case .download: return "Download (local mirrors remote)"
            case .twoWay: return "Both ways"
            }
        }
    }
    public enum ConflictPolicy: String, Codable, CaseIterable, Identifiable {
        case newer, local, remote, skip
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .newer: return "Newer wins"
            case .local: return "Local wins"
            case .remote: return "Remote wins"
            case .skip: return "Skip and list"
            }
        }
    }

    public struct Entry: Codable, Equatable {
        public var size: Int64
        public var modified: Date?

        public init(size: Int64, modified: Date? = nil) { self.size = size; self.modified = modified }
    }

    /// What both sides looked like after the last sync, for two-way: tells a
    /// deletion on one side from a new file on the other.
    public struct Baseline: Codable, Equatable {
        public var local: Entry
        public var remote: Entry
    }

    public enum Operation: Hashable {
        case upload(String), download(String), deleteLocal(String), deleteRemote(String)
        public var path: String {
            switch self {
            case .upload(let p), .download(let p), .deleteLocal(let p), .deleteRemote(let p): return p
            }
        }
    }

    public struct Plan: Equatable {
        public var operations: [Operation] = []
        public var conflicts: [String] = []
        public var unchanged = 0
        /// 7.35 (P0-01): paths left alone because the side they are missing
        /// from wasn't read in full (missing there may only mean unlisted).
        public var held: [String] = []
        public var uploads: Int { operations.filter { if case .upload = $0 { true } else { false } }.count }
        public var downloads: Int { operations.filter { if case .download = $0 { true } else { false } }.count }
        public var deletions: Int { operations.filter { if case .deleteLocal = $0 { true } else if case .deleteRemote = $0 { true } else { false } }.count }
        public var summary: String {
            "\(uploads) up · \(downloads) down · \(deletions) to delete · \(conflicts.count) conflicts · \(unchanged) same"
                + (held.isEmpty ? "" : " · \(held.count) held (a side wasn't read in full)")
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
        guard let then else { return true }
        guard now.size == then.size else { return true }
        guard let a = now.modified, let b = then.modified else { return false }
        return abs(a.timeIntervalSince(b)) > 1
    }

    /// 7.35 (P0-01): `localComplete` / `remoteComplete` say whether each side
    /// was read in full. A path missing from a side that wasn't is held — not
    /// deleted on the other side, not copied over what may be there.
    public static func plan(local: [String: Entry], remote: [String: Entry], baseline: [String: Baseline] = [:],
                     direction: Direction, policy: ConflictPolicy,
                     localComplete: Bool = true, remoteComplete: Bool = true) -> Plan {
        var plan = Plan()
        for path in Set(local.keys).union(remote.keys).sorted() {
            let l = local[path], r = remote[path], base = baseline[path]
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
                    if let r, same(l, r) { plan.unchanged += 1 } else { plan.operations.append(.upload(path)) }
                } else { plan.operations.append(.deleteRemote(path)) }
            case .download:
                if let r {
                    if let l, same(l, r) { plan.unchanged += 1 } else { plan.operations.append(.download(path)) }
                } else { plan.operations.append(.deleteLocal(path)) }
            case .twoWay:
                switch (l, r) {
                case let (l?, r?):
                    if same(l, r) { plan.unchanged += 1; continue }
                    let localChanged = changed(l, since: base?.local), remoteChanged = changed(r, since: base?.remote)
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
        return plan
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

    /// 7.35 (P0-01/02): the two-way baseline after a sync. A path whose
    /// operation failed keeps its old entry (the next preview offers it
    /// again); a side not read in full changes nothing.
    public static func nextBaseline(old: [String: Baseline], local: [String: Entry], remote: [String: Entry],
                             failed: Set<String>, complete: Bool) -> [String: Baseline] {
        guard complete else { return old }
        var next: [String: Baseline] = [:]
        for (path, entry) in local where !failed.contains(path) {
            if let other = remote[path] { next[path] = Baseline(local: entry, remote: other) }
        }
        for path in failed { if let previous = old[path] { next[path] = previous } }
        return next
    }

    /// Seconds to wait before retry `attempt` (1, 2, 4 …).
    public static func backoff(attempt: Int) -> TimeInterval { pow(2, Double(max(0, attempt - 1))) }
    public static let attempts = 3
}
