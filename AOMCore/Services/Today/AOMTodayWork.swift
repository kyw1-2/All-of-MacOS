import Foundation

// 9.4: Today said the weather and little else on a Mac without a calendar to
// read (the owner: "is this even a utility app?"). It opens on what AOM did
// instead: every automation, sorted file, capture and copy is kept somewhere
// already, and this puts them into one list and one sentence. Pure.

/// One kind of work AOM did, however often it did it.
public struct AOMWorkLine: Identifiable, Equatable, Sendable {
    public enum Kind: Int, Sendable { case automation, files, capture, clip }

    public let kind: Kind
    public let title: String
    public let count: Int
    /// When it last happened.
    public let last: Date
    /// How many of them didn't work.
    public let failed: Int
    public var id: String { "\(kind.rawValue).\(title)" }

    public init(kind: Kind, title: String, count: Int, last: Date, failed: Int = 0) {
        self.kind = kind
        self.title = title
        self.count = count
        self.last = last
        self.failed = failed
    }
}

/// How much of each there was.
public struct AOMWorkTally: Equatable, Sendable {
    public var runs = 0, files = 0, captures = 0, clips = 0

    public init(runs: Int = 0, files: Int = 0, captures: Int = 0, clips: Int = 0) {
        self.runs = runs
        self.files = files
        self.captures = captures
        self.clips = clips
    }

    /// "14 runs", "3 captures": only what there was, in one order.
    public var parts: [String] {
        [(runs, "run", "runs"), (files, "file sorted", "files sorted"), (captures, "capture", "captures"), (clips, "copy", "copies")]
            .filter { $0.0 > 0 }.map { "\($0.0) \($0.0 == 1 ? $0.1 : $0.2)" }
    }

    /// "14 runs, 3 captures and 26 copies"; nil with none.
    public var sentence: String? {
        let parts = parts
        guard let last = parts.last else { return nil }
        return parts.count == 1 ? last : parts.dropLast().joined(separator: ", ") + " and " + last
    }
}

public enum AOMTodayWork {
    /// One thing that happened: an automation by its name, a file by the rule
    /// that sorted it.
    public struct Entry: Equatable, Sendable {
        public let title: String
        public let date: Date
        public let failed: Bool

        public init(title: String, date: Date, failed: Bool = false) {
            self.title = title
            self.date = date
            self.failed = failed
        }
    }

    /// The same work is one line with how often, the latest first.
    public static func lines(_ entries: [AOMWorkLine.Kind: [Entry]], since start: Date) -> [AOMWorkLine] {
        entries.flatMap { kind, entries in
            Dictionary(grouping: entries.filter { $0.date >= start }, by: \.title).map { title, group in
                AOMWorkLine(kind: kind, title: title, count: group.count, last: group.map(\.date).max() ?? start,
                            failed: group.reduce(0) { $0 + ($1.failed ? 1 : 0) })
            }
        }
        .sorted { ($0.last, $1.id) > ($1.last, $0.id) }
    }

    public static func tally(_ entries: [AOMWorkLine.Kind: [Entry]], since start: Date) -> AOMWorkTally {
        func count(_ kind: AOMWorkLine.Kind) -> Int { entries[kind, default: []].reduce(0) { $0 + ($1.date >= start ? 1 : 0) } }
        return AOMWorkTally(runs: count(.automation), files: count(.files), captures: count(.capture), clips: count(.clip))
    }
}

/// The page's first line, in words: what matters most this minute. What stops
/// AOM, then who waits for the person, then what is being done, then what
/// begins within the hour, and else what the day has come to.
public enum AOMTodayHeadline {
    public struct Facts: Sendable {
        /// Why AOM isn't working: "AOM is paused" and its reason.
        public var blocker: (title: String, detail: String)?
        /// The names of what waits.
        public var waiting: [String] = []
        /// What is being done now: "Copy 12 Items to Desktop", "42%".
        public var doing: (title: String, progress: String)?
        /// The event that is on or begins within the hour.
        public var next: (title: String, when: String)?
        public var tally = AOMWorkTally()

        public init() {}
    }

    /// The headline, and the words that stand small beside the date; those are
    /// nil where the headline has said it all.
    public static func words(_ facts: Facts) -> (title: String, detail: String?) {
        let sofar = facts.tally.sentence.map { "\($0) today" }
        if let blocker = facts.blocker { return (blocker.title, blocker.detail) }
        if let first = facts.waiting.first {
            return facts.waiting.count == 1 ? (first, sofar) : ("\(facts.waiting.count) things need you", first)
        }
        if let doing = facts.doing { return ("\(doing.title), \(doing.progress)", sofar) }
        if let next = facts.next { return ("\(next.title) \(next.when)", sofar) }
        if let sofar { return (sofar, "AOM is on") }
        return ("AOM is on and ready", "What it does today is listed here as it happens")
    }
}
