import Foundation

// 9.3 (U1; Cloudscape's feedback times, GNOME's progress bars, IntelliJ's
// progress text, GitHub's cancel and re-run, WinSCP's queue): work that takes a
// while is a job, whatever tool it belongs to. What its row says and offers is
// worked out here. Pure: nothing in this file has a clock.

/// What a job counts.
public enum AOMJobUnit: Equatable, Sendable {
    case files, items, bytes

    /// "1 file", "1,240 files", "1.2 GB".
    public func count(_ number: Int64) -> String {
        switch self {
        case .files: "\(number.formatted()) \(number == 1 ? "file" : "files")"
        case .items: "\(number.formatted()) \(number == 1 ? "item" : "items")"
        case .bytes: ByteCountFormatter.string(fromByteCount: number, countStyle: .file)
        }
    }

    /// For a title: "1 Item", "12 Items".
    public func titled(_ number: Int) -> String {
        let word = self == .files ? "File" : self == .items ? "Item" : "Byte"
        return "\(number.formatted()) \(word)\(number == 1 ? "" : "s")"
    }

    /// "13 of 19 files", "1.2 GB of 3 GB".
    public func share(_ done: Int64, of total: Int64) -> String {
        self == .bytes ? "\(count(done)) of \(count(total))" : "\(done.formatted()) of \(count(total))"
    }
}

/// How far a job is.
public struct AOMJobProgress: Equatable, Sendable {
    /// "Copying", "Checking". Empty: the numbers say it.
    public var verb: String
    public var done: Int64
    /// nil until it is known.
    public var total: Int64?
    public var unit: AOMJobUnit
    /// Of the whole job, where one count is a part of it: a backup copies and
    /// then checks, with one bar for both. nil: `done` of `total`.
    public var part: Double?
    /// What it is at: "Photos/IMG_2041.heic".
    public var detail: String

    public init(_ verb: String = "", done: Int64 = 0, total: Int64? = nil, unit: AOMJobUnit = .files,
                part: Double? = nil, detail: String = "") {
        self.verb = verb
        self.done = done
        self.total = total
        self.unit = unit
        self.part = part
        self.detail = detail
    }

    /// 0…1, or nil while nobody can say.
    public var fraction: Double? {
        if let part { return part.isFinite ? min(1, max(0, part)) : nil }
        guard let total, total > 0 else { return nil }
        return min(1, max(0, Double(done) / Double(total)))
    }

    /// "Copying 13 of 19 files", "Reading 1,204 items…", "Reading…".
    public var text: String {
        if let total, total > 0 {
            let share = unit.share(min(done, total), of: total)
            return verb.isEmpty ? share : "\(verb) \(share)"
        }
        let word = verb.isEmpty ? "Working" : verb
        return done > 0 ? "\(word) \(unit.count(done))…" : "\(word)…"
    }
}

/// One bar for a job of several items: the bytes done of the one it is at, and
/// each before it whole, however it was done — a clone writes nothing. An item
/// weighs a little beside its bytes, so a thousand empty files move the bar too.
public struct AOMJobTally: Sendable {
    static let item: Int64 = 64 << 10

    private let whole: Int64
    private var behind: Int64 = 0
    private var size: Int64 = 0
    private var inside: Int64 = 0

    public init(bytes: Int64, items: Int) { whole = max(1, bytes + Int64(items) * Self.item) }

    /// The next item; the one before it is whole.
    public mutating func next(_ bytes: Int64) { (behind, size, inside) = (behind + size, bytes + Self.item, 0) }

    /// Bytes done of it since this was last called.
    public mutating func add(_ bytes: Int64) { inside = min(size, inside + bytes) }

    /// How much of it is done, where that is all its work says.
    public mutating func reach(_ fraction: Double) {
        inside = max(inside, Int64(Double(size) * min(1, max(0, fraction.isFinite ? fraction : 0))))
    }

    /// What is left is less than was thought: the bar goes on from there.
    public mutating func leave(bytes: Int64, items: Int) {
        (behind, size, inside) = (max(behind + inside, whole - bytes - Int64(items) * Self.item), 0, 0)
    }

    public var part: Double { min(1, Double(behind + inside) / Double(whole)) }
}

/// How long is left, from how fast it went lately. The words move in steps and
/// go up only when the estimate is well over the step shown, so they don't
/// flicker between two of them.
public struct AOMJobPace: Equatable, Sendable {
    /// The estimate looks this far back.
    static let window: TimeInterval = 30
    /// Nothing is said before it has seen this much.
    static let least: TimeInterval = 5
    static let steps = [1, 2, 3, 5, 10, 15, 20, 30, 45, 60, 90]

    private struct Sample: Equatable { var time: TimeInterval, fraction: Double }
    private var samples: [Sample] = []
    private var step: Int?

    public init() {}

    public mutating func note(_ fraction: Double, at now: TimeInterval) {
        if let last = samples.last {
            // It began again (a second pass, a retry): what was seen says nothing.
            if fraction < last.fraction { self = AOMJobPace() } else if now - last.time < 1 { return }
        }
        samples.append(Sample(time: now, fraction: fraction))
        while samples.count > 2, now - samples[1].time >= Self.window { samples.removeFirst() }
        step = seconds(at: now).map { Self.step(for: $0, shown: step) }
    }

    /// The seconds left, or nil while it can't tell.
    public func seconds(at now: TimeInterval) -> TimeInterval? {
        guard let first = samples.first, let last = samples.last, last.time - first.time >= Self.least,
              last.fraction > first.fraction else { return nil }
        let rate = (last.fraction - first.fraction) / (last.time - first.time)
        return max(0, (1 - last.fraction) / rate - (now - last.time))
    }

    /// "About 5 minutes left".
    public var words: String? { step.map(Self.words) }

    /// In whole minutes, rounded up to a step; 0 is less than one.
    static func step(for seconds: TimeInterval, shown: Int?) -> Int {
        let minutes = seconds / 60
        let next: Int
        if seconds < 50 { next = 0 }
        else if let step = steps.first(where: { minutes <= Double($0) }) { next = step }
        else { next = Int(min(minutes / 60, 240).rounded(.up)) * 60 }
        guard let shown, next > shown else { return next }
        return minutes > max(1, Double(shown)) * 1.15 ? next : shown
    }

    static func words(_ minutes: Int) -> String {
        switch minutes {
        case 0: "Less than a minute left"
        case 1: "About 1 minute left"
        case 60: "About 1 hour left"
        case 90: "About 1.5 hours left"
        case let long where long > 90: "About \(long / 60) hours left"
        default: "About \(minutes) minutes left"
        }
    }
}

/// Something a job needs to be told before it goes on, asked in its row.
public struct AOMJobQuestion: Equatable, Sendable {
    public struct Choice: Identifiable, Equatable, Sendable {
        public var id: String
        public var title: String

        public init(_ id: String, _ title: String) {
            self.id = id
            self.title = title
        }
    }

    /// "“Report.pdf” is already in Desktop."
    public var text: String
    /// What a choice does: "Replace moves the old one to the Trash."
    public var detail: String
    public var choices: [Choice]
    public var conflictReview: FileConflictReview?

    public init(_ text: String, detail: String = "", choices: [Choice], conflictReview: FileConflictReview? = nil) {
        self.text = text
        self.detail = detail
        self.choices = choices
        self.conflictReview = conflictReview
    }
}

/// What didn't work in a job, and why.
public struct AOMJobFailure: Identifiable, Equatable, Sendable {
    public var id: String
    public var item: String
    public var reason: String

    public init(id: String = UUID().uuidString, _ item: String, _ reason: String) {
        self.id = id
        self.item = item
        self.reason = reason
    }
}

/// How a job ended.
public struct AOMJobEnd: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case done, stopped, failed }

    public var kind: Kind
    /// "19 files copied".
    public var summary: String
    public var failures: [AOMJobFailure]

    public init(_ kind: Kind, _ summary: String, failures: [AOMJobFailure] = []) {
        self.kind = kind
        self.summary = summary
        self.failures = failures
    }

    /// Of a job of several things: "12 files extracted", "10 of 12 files
    /// extracted", "Stopped after 3 files". `verb` is what was done to each;
    /// `skipped`: those of the total that were left out on purpose.
    public static func counted(_ done: Int, of total: Int, _ verb: String, unit: AOMJobUnit = .files, skipped: Int = 0,
                               isStopped: Bool = false, failures: [AOMJobFailure] = []) -> AOMJobEnd {
        let (some, all) = (Int64(done), Int64(total - skipped))
        if isStopped {
            return AOMJobEnd(.stopped, done == 0 ? "Stopped before anything was \(verb)" : "Stopped after \(unit.count(some))", failures: failures)
        }
        let left = skipped > 0 ? unit.count(Int64(skipped)) + " skipped" : ""
        if skipped > 0, all == 0 { return AOMJobEnd(.done, left) }
        let end = done == 0 && all > 0 ? AOMJobEnd(.failed, "Nothing was \(verb)", failures: failures)
            : AOMJobEnd(.done, "\(some < all ? unit.share(some, of: all) : unit.count(some)) \(verb)", failures: failures)
        return left.isEmpty ? end : AOMJobEnd(end.kind, "\(end.summary), \(left)", failures: failures)
    }

    /// Something for the person to look at.
    public var hasTrouble: Bool { kind == .failed || !failures.isEmpty }
}

/// One job as its row shows it.
public struct AOMJobState: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        /// Its turn hasn't come.
        case waiting
        case running
        case asking(AOMJobQuestion)
        case stopping
        case ended(AOMJobEnd)
    }

    /// Shorter work shows nothing.
    public static let showsAfter: TimeInterval = 1
    /// From here on it is in the list, so its window can go.
    public static let listedAfter: TimeInterval = 10
    /// A Stop nobody answers offers Force Stop.
    public static let forceAfter: TimeInterval = 10

    public internal(set) var phase: Phase
    public internal(set) var progress: AOMJobProgress
    /// "About 5 minutes left", once it can tell.
    public internal(set) var timeLeft: String?
    public internal(set) var startedAt: TimeInterval
    public internal(set) var stoppedAt: TimeInterval?
    /// Its window closed, or it never had one.
    public internal(set) var isOnItsOwn = false
    // What `look` found.
    public internal(set) var isShown = false
    public internal(set) var isListed = false
    public internal(set) var canForceStop = false

    public init(startedAt: TimeInterval, progress: AOMJobProgress = AOMJobProgress(), waits: Bool = false) {
        phase = waits ? .waiting : .running
        self.progress = progress
        self.startedAt = startedAt
    }

    public var end: AOMJobEnd? {
        if case .ended(let end) = phase { return end }
        return nil
    }

    public var question: AOMJobQuestion? {
        if case .asking(let question) = phase { return question }
        return nil
    }

    public var isEnded: Bool { end != nil }

    /// Brings what depends on the time up to `now`; the time to look again, or
    /// nil when only news changes it.
    mutating func look(at now: TimeInterval) -> TimeInterval? {
        var next: TimeInterval?
        func passed(_ time: TimeInterval) -> Bool {
            if now >= time { return true }
            next = min(next ?? time, time)
            return false
        }
        switch phase {
        case .ended(let end):
            // A success that was in the list stays until it was seen there; one
            // that was over sooner was seen where it was asked for.
            isListed = isListed || end.hasTrouble && isOnItsOwn
            isShown = isShown || isListed || end.hasTrouble
            canForceStop = false
        case .asking:
            isShown = true
            isListed = true
            canForceStop = false
        case .waiting, .running, .stopping:
            isShown = isShown || passed(startedAt + Self.showsAfter)
            isListed = isListed || isOnItsOwn && isShown || passed(startedAt + Self.listedAfter)
            canForceStop = phase == .stopping && passed((stoppedAt ?? now) + Self.forceAfter)
        }
        return next
    }

    /// The row's second line.
    public var text: String {
        switch phase {
        case .waiting: "Waiting"
        case .running: [progress.text, timeLeft].compactMap { $0 }.joined(separator: AOMMetaSeparator.value)
        case .asking(let question): question.text
        case .stopping: canForceStop ? "Not stopped yet" : "Stopping…"
        case .ended(let end): end.summary
        }
    }

    /// Under the pointer: the line whole, which a narrow list cuts off, and what
    /// it is at. 9.3.1: one that had ended named the last file it was at.
    public var hint: String {
        showsBar && !progress.detail.isEmpty ? text + "\n" + progress.detail : text
    }

    /// What Copy Details takes: the title, the line and what didn't work.
    public func details(of title: String) -> String {
        ([title, text] + (end?.failures ?? []).map { "\($0.item): \($0.reason)" }).joined(separator: "\n")
    }

    /// Whether the row has a bar: it doesn't while it asks, or once it ended.
    public var showsBar: Bool {
        switch phase {
        case .running, .stopping: true
        case .waiting, .asking, .ended: false
        }
    }

    /// The first button of a job that had trouble: "Retry 2 Failed".
    public static func retryTitle(_ end: AOMJobEnd) -> String {
        end.failures.isEmpty ? "Try Again" : "Retry \(end.failures.count.formatted()) Failed"
    }
}

/// The list at a glance, for the button that opens it.
public struct AOMJobsGlance: Equatable, Sendable {
    public var running = 0
    public var asking = 0
    public var troubled = 0
    public var finished = 0
    /// All that runs and can tell, together; nil when nothing can.
    public var fraction: Double?

    public init(_ states: [AOMJobState] = []) { self.init(reading: states) }

    init(reading states: some Sequence<AOMJobState>) {
        var sum = 0.0, count = 0
        for state in states {
            switch state.phase {
            case .waiting, .running, .stopping:
                running += 1
                if let fraction = state.progress.fraction { sum += fraction; count += 1 }
            case .asking: asking += 1
            case .ended(let end): if end.hasTrouble { troubled += 1 } else { finished += 1 }
            }
        }
        // In hundredths, so the button isn't drawn ten times a second.
        fraction = count == 0 ? nil : (sum / Double(count) * 100).rounded() / 100
    }

    public var isEmpty: Bool { running + asking + troubled + finished == 0 }

    /// "2 running, 1 needs an answer, 1 failed".
    public var text: String {
        var parts: [String] = []
        if asking > 0 { parts.append(asking == 1 ? "1 needs an answer" : "\(asking) need an answer") }
        if running > 0 { parts.append("\(running) running") }
        if troubled > 0 { parts.append("\(troubled) with problems") }
        if finished > 0 { parts.append("\(finished) finished") }
        return parts.joined(separator: ", ")
    }
}
