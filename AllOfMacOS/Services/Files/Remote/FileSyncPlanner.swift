import Foundation

/// 7.25: what a sync between a local folder and a remote folder would do,
/// worked out before anything moves (ForkLift's sync preview). Pure.
enum FileSyncPlanner {
    enum Direction: String, Codable, CaseIterable, Identifiable {
        case upload, download, twoWay
        var id: String { rawValue }
        var title: String {
            switch self {
            case .upload: return "Upload (remote mirrors local)"
            case .download: return "Download (local mirrors remote)"
            case .twoWay: return "Both ways"
            }
        }
    }
    enum ConflictPolicy: String, Codable, CaseIterable, Identifiable {
        case newer, local, remote, skip
        var id: String { rawValue }
        var title: String {
            switch self {
            case .newer: return "Newer wins"
            case .local: return "Local wins"
            case .remote: return "Remote wins"
            case .skip: return "Skip and list"
            }
        }
    }

    struct Entry: Codable, Equatable {
        var size: Int64
        var modified: Date?
    }

    /// What both sides looked like after the last sync, for two-way: tells a
    /// deletion on one side from a new file on the other.
    struct Baseline: Codable, Equatable {
        var local: Entry
        var remote: Entry
    }

    enum Operation: Equatable {
        case upload(String), download(String), deleteLocal(String), deleteRemote(String)
        var path: String {
            switch self {
            case .upload(let p), .download(let p), .deleteLocal(let p), .deleteRemote(let p): return p
            }
        }
    }

    struct Plan: Equatable {
        var operations: [Operation] = []
        var conflicts: [String] = []
        var unchanged = 0
        var uploads: Int { operations.filter { if case .upload = $0 { true } else { false } }.count }
        var downloads: Int { operations.filter { if case .download = $0 { true } else { false } }.count }
        var deletions: Int { operations.filter { if case .deleteLocal = $0 { true } else if case .deleteRemote = $0 { true } else { false } }.count }
        var isEmpty: Bool { operations.isEmpty && conflicts.isEmpty }
        var summary: String {
            "\(uploads) up · \(downloads) down · \(deletions) to delete · \(conflicts.count) conflicts · \(unchanged) same"
        }
    }

    /// Sizes equal and times within this are the same file (sftp lists minutes).
    static let tolerance: TimeInterval = 61

    static func same(_ a: Entry, _ b: Entry) -> Bool {
        guard a.size == b.size else { return false }
        guard let ma = a.modified, let mb = b.modified else { return true }
        return abs(ma.timeIntervalSince(mb)) <= tolerance
    }

    static func changed(_ now: Entry, since then: Entry?) -> Bool {
        guard let then else { return true }
        guard now.size == then.size else { return true }
        guard let a = now.modified, let b = then.modified else { return false }
        return abs(a.timeIntervalSince(b)) > 1
    }

    static func plan(local: [String: Entry], remote: [String: Entry], baseline: [String: Baseline] = [:],
                     direction: Direction, policy: ConflictPolicy) -> Plan {
        var plan = Plan()
        for path in Set(local.keys).union(remote.keys).sorted() {
            let l = local[path], r = remote[path], base = baseline[path]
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

    /// Seconds to wait before retry `attempt` (1, 2, 4 …).
    static func backoff(attempt: Int) -> TimeInterval { pow(2, Double(max(0, attempt - 1))) }
    static let attempts = 3
}
