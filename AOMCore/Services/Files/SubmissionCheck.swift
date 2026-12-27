import Foundation

/// 9.7: files that are handed in together. Pure: what was chosen, what was seen
/// of each and what the other side takes go in; one row for every file chosen
/// comes out. A file that is gone stays a row, so three chosen are never two.
public enum SubmissionCheck {
    /// More than these are refused as a whole; none is left out quietly.
    public static let most = 200

    // MARK: What goes in

    public struct Item: Identifiable, Equatable, Sendable {
        public let id: UUID
        public let url: URL
        public var name: String { url.lastPathComponent }

        public init(id: UUID, url: URL) {
            self.id = id
            self.url = url
        }
    }

    /// The choice as it was when the check was asked for, in its order.
    public struct Snapshot: Equatable, Sendable {
        public let shelfID: UUID?
        public let items: [Item]

        public init(shelfID: UUID?, items: [Item]) {
            self.shelfID = shelfID
            self.items = items
        }
    }

    /// Which file it was and how it stood.
    public struct Mark: Equatable, Sendable {
        public var volume: Int64
        public var file: UInt64
        public var bytes: Int64
        /// In nanoseconds, so that two saves within a second differ.
        public var changed: Int64

        public init(volume: Int64, file: UInt64, bytes: Int64, changed: Int64) {
            self.volume = volume
            self.file = file
            self.bytes = bytes
            self.changed = changed
        }

        public func isSameFile(as other: Mark) -> Bool { volume == other.volume && file == other.file }
    }

    /// Why nothing can be said about a file.
    public enum Obstacle: Equatable, Sendable {
        case missing
        case disconnected(String)
        case folder, package, link, special
        case onlineOnly, server, noAccess, unreadable
        /// The check was stopped before its turn.
        case notChecked
    }

    public enum Seen: Equatable, Sendable {
        case file(Mark)
        case obstacle(Obstacle)

        public var mark: Mark? { if case .file(let mark) = self { mark } else { nil } }
    }

    /// What the other side takes. Nil: not said, so not held against a file.
    public struct Rules: Equatable, Sendable {
        public var total: Int64?
        public var each: Int64?
        public var count: Int?
        public var kinds: [String]?

        public init(total: Int64? = nil, each: Int64? = nil, count: Int? = nil, kinds: [String]? = nil) {
            self.total = total
            self.each = each
            self.count = count
            self.kinds = kinds
        }

        public var isEmpty: Bool { self == Rules() }
    }

    // MARK: What comes out

    public enum Breach: Equatable, Sendable {
        case tooLarge(over: Int64)
        case wrongKind(String)
    }

    public enum Warning: Equatable, Sendable {
        /// Another file here has this name.
        case sameName
        /// Another file here gets this name on a Windows PC.
        case sameNameOnWindows(String)
        /// Not the file that had this name at the last check.
        case replaced
        /// The same file, saved since.
        case changed
    }

    public enum Group: Int, CaseIterable, Sendable { case unknown, breach, warning, fine }

    public struct Row: Identifiable, Equatable, Sendable {
        public let item: Item
        public let seen: Seen
        public var breaches: [Breach] = []
        public var warnings: [Warning] = []

        public var id: UUID { item.id }
        public var bytes: Int64? { seen.mark?.bytes }
        public var obstacle: Obstacle? { if case .obstacle(let obstacle) = seen { obstacle } else { nil } }
        public var group: Group {
            obstacle != nil ? .unknown : !breaches.isEmpty ? .breach : !warnings.isEmpty ? .warning : .fine
        }
    }

    public enum Verdict: Equatable, Sendable {
        /// Something couldn't be looked at, so nothing can be promised.
        case incomplete
        case breaks
        case meets
        /// All of them are there; no limit was typed.
        case noRules
    }

    public struct Result: Equatable, Sendable {
        /// By group, each in the order they were chosen in.
        public var rows: [Row] = []
        /// Of the files that could be looked at. Nil: more than can be counted.
        public var bytes: Int64? = 0
        public var unknown = 0
        public var overTotal: Int64?
        public var overCount: Int?
        public var verdict = Verdict.noRules

        public init() {}

        public var known: Int { rows.count - unknown }
        public var breaksARule: Bool { bytes == nil || overTotal != nil || overCount != nil || rows.contains { !$0.breaches.isEmpty } }
        public func rows(in group: Group) -> [Row] { rows.filter { $0.group == group } }
    }

    public static func evaluate(_ snapshot: Snapshot, seen: [UUID: Seen], before: [UUID: Seen] = [:], rules: Rules) -> Result {
        let items = snapshot.items
        let names = Dictionary(grouping: items) { folded($0.name) }.mapValues(\.count)
        let onWindows = Dictionary(grouping: items) { folded(WindowsNames.safe($0.name)) }.mapValues(\.count)
        var result = Result()
        let rows = items.map { item -> Row in
            let now = seen[item.id] ?? .obstacle(.notChecked)
            var row = Row(item: item, seen: now)
            guard let mark = now.mark else {
                result.unknown += 1
                return row
            }
            if let all = result.bytes {
                let (sum, tooMany) = all.addingReportingOverflow(mark.bytes)
                result.bytes = tooMany ? nil : sum
            }
            if let each = rules.each, mark.bytes > each { row.breaches.append(.tooLarge(over: mark.bytes - each)) }
            if let kinds = rules.kinds {
                let kind = item.url.pathExtension.lowercased()
                if !kinds.contains(kind) { row.breaches.append(.wrongKind(kind)) }
            }
            if let old = before[item.id]?.mark, old != mark { row.warnings.append(old.isSameFile(as: mark) ? .changed : .replaced) }
            if names[folded(item.name), default: 0] > 1 {
                row.warnings.append(.sameName)
            } else if onWindows[folded(WindowsNames.safe(item.name)), default: 0] > 1 {
                row.warnings.append(.sameNameOnWindows(WindowsNames.safe(item.name)))
            }
            return row
        }
        result.rows = Group.allCases.flatMap { group in rows.filter { $0.group == group } }
        if let total = rules.total, let bytes = result.bytes, bytes > total { result.overTotal = bytes - total }
        if let count = rules.count, items.count > count { result.overCount = items.count - count }
        result.verdict = result.unknown > 0 ? .incomplete : result.breaksARule ? .breaks : rules.isEmpty ? .noRules : .meets
        return result
    }

    /// Two names a site takes for one: "한" in one piece or three, PDF or pdf.
    static func folded(_ name: String) -> String { WindowsNames.whole(name).lowercased() }

    // MARK: What is typed

    public enum Typed<Value: Equatable & Sendable>: Equatable, Sendable {
        case none
        case value(Value)
        case wrong

        public var wanted: Value? { if case .value(let value) = self { value } else { nil } }
    }

    /// "25", "25 MB", "7,5 mb", "1,000 KB". A thousand is a thousand, as in
    /// Fit to a Size; what a converter can make is no limit here.
    public static func typedSize(_ text: String) -> Typed<Int64> {
        var typed = text.lowercased().filter { !$0.isWhitespace }
        guard !typed.isEmpty else { return .none }
        let units: [(String, Decimal)] = [("kb", 1_000), ("mb", 1_000_000), ("gb", 1_000_000_000), ("k", 1_000), ("m", 1_000_000), ("g", 1_000_000_000)]
        var factor = Decimal(1_000_000)
        if let unit = units.first(where: { typed.hasSuffix($0.0) }) {
            typed.removeLast(unit.0.count)
            factor = unit.1
        }
        // A comma before three digits parts the thousands; any other is a point.
        if typed.range(of: "^[1-9][0-9]{0,2}(,[0-9]{3})+(\\.[0-9]+)?$", options: .regularExpression) != nil {
            typed.removeAll { $0 == "," }
        } else {
            typed = typed.replacingOccurrences(of: ",", with: ".")
        }
        guard typed.count <= 16, typed.range(of: "^[0-9]+(\\.[0-9]+)?$", options: .regularExpression) != nil,
              let number = Decimal(string: typed, locale: Locale(identifier: "en_US_POSIX")) else { return .wrong }
        let bytes = number * factor
        guard bytes >= 1, bytes <= Decimal(1_000_000_000_000) else { return .wrong }
        return .value(NSDecimalNumber(decimal: bytes).int64Value)
    }

    public static func typedCount(_ text: String) -> Typed<Int> {
        let typed = text.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty else { return .none }
        guard typed.count <= 5, typed.allSatisfy({ $0.isASCII && $0.isNumber }), let count = Int(typed), count > 0 else { return .wrong }
        return .value(count)
    }

    /// "PDF, .jpg png": without the dots, in small letters, each once.
    public static func typedKinds(_ text: String) -> Typed<[String]> {
        let parts = text.lowercased().split { $0.isWhitespace || ",;/".contains($0) }.map { part -> String in
            // "*.pdf" is pdf, and "tar.gz" ends in gz as a file's name does.
            String(part.split(separator: ".").last ?? "")
        }
        guard !parts.isEmpty else { return .none }
        guard parts.allSatisfy({ !$0.isEmpty && $0.count <= 20 && $0.allSatisfy { $0.isLetter || $0.isNumber } }) else { return .wrong }
        var kinds: [String] = []
        for part in parts where !kinds.contains(part) { kinds.append(part) }
        return .value(kinds)
    }

    // MARK: Words

    /// "26 MB", "7.5 MB", "1 byte". What is over by a byte says so.
    public static func size(_ bytes: Int64) -> String {
        bytes < 1_000 ? (bytes == 1 ? "1 byte" : "\(bytes) bytes") : FitSizePlan.name(Int(bytes))
    }

    public static func files(_ count: Int) -> String { count == 1 ? "1 file" : "\(count.formatted()) files" }

    /// The first line: how many, how much, and by how much it is too much.
    public static func headline(_ result: Result) -> String {
        let bytes = result.bytes.map(size) ?? "Too large to add up"
        if result.unknown > 0 { return "\(result.known.formatted()) of \(files(result.rows.count)) checked" }
        var parts = [files(result.rows.count), bytes]
        if let over = result.overTotal { parts.append("\(size(over)) over") }
        return parts.joined(separator: " · ")
    }

    /// The second: what that means.
    public static func summary(_ result: Result) -> String {
        var over: [String] = []
        if let count = result.overCount { over.append("\(files(count)) too many") }
        let wrong = result.rows(in: .breach).count
        if wrong > 0 { over.append("\(files(wrong)) not accepted") }
        switch result.verdict {
        case .incomplete:
            var parts = [result.known > 0 ? "\(result.bytes.map(size) ?? "Too much to add up") in the files checked" : "None could be checked"]
            if let more = result.overTotal { parts.append("already \(size(more)) over") }
            return (parts + over).joined(separator: " · ")
        case .breaks:
            if result.overTotal != nil { over.insert("Too large together", at: 0) }
            if result.bytes == nil { over.insert("Too large together", at: 0) }
            return over.joined(separator: " · ")
        case .meets: return "Meets the limits you typed"
        case .noRules: return "All files are there · no limits typed"
        }
    }

    public static func words(_ obstacle: Obstacle) -> String {
        switch obstacle {
        case .missing: "Not where it was"
        case .disconnected(let disk): "“\(disk)” isn’t connected"
        case .folder: "A folder; make a ZIP of it first"
        case .package: "A package; make a ZIP of it first"
        case .link: "An alias; choose the file itself"
        case .special: "Not an ordinary file"
        case .onlineOnly: "Only online; download it first"
        case .server: "On a server; copy it to this Mac first"
        case .noAccess: "AOM isn’t allowed to read it"
        case .unreadable: "Its size can’t be read"
        case .notChecked: "Not checked"
        }
    }

    public static func words(_ breach: Breach) -> String {
        switch breach {
        case .tooLarge(let over): "\(size(over)) over the limit for one file"
        case .wrongKind(let kind): kind.isEmpty ? "Has no file extension" : "\(kind.uppercased()) isn’t accepted"
        }
    }

    public static func words(_ warning: Warning) -> String {
        switch warning {
        case .sameName: "Another file has the same name"
        case .sameNameOnWindows(let name): "Becomes “\(name)” on Windows, like another file"
        case .replaced: "Replaced since the last check"
        case .changed: "Changed since the last check"
        }
    }

    public static func title(_ group: Group, in result: Result) -> String {
        switch group {
        case .unknown: "Couldn’t Check"
        case .breach: "Not Accepted"
        case .warning: "Worth a Look"
        // Too much together, though none of them is too much.
        case .fine: result.overTotal != nil || result.overCount != nil || result.bytes == nil ? "Fine One by One" : "Fine"
        }
    }

    /// A row's line under its name.
    public static func detail(_ row: Row) -> String {
        if let obstacle = row.obstacle { return words(obstacle) }
        let size = row.bytes.map { size($0) } ?? ""
        return ([size] + row.breaches.map(words) + row.warnings.map(words)).joined(separator: " · ")
    }
}
