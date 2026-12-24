import Foundation

// 8.15 (feature spec C02, Pastebot's Smart Pastebins): rules that pin a new
// copy to a pinboard. The engine is pure: it reads a copy's kind, text and
// source, never stores or changes them, and never files a copy its caller
// marks as secret. Rewritten from the spec's reference engine with tighter
// limits on patterns (length and text size) so a rule cannot stall copying.

/// One test a copy must pass. A flat value so an editor can bind to it.
public struct SmartPinboardCondition: Codable, Equatable, Hashable, Identifiable, Sendable {
    public enum Field: String, Codable, CaseIterable, Identifiable, Sendable {
        case kind, app, textContains, pattern, linkHost, minLength, maxLength
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .kind: return "Kind Is"
            case .app: return "Copied From"
            case .textContains: return "Text Contains"
            case .pattern: return "Text Matches Pattern"
            case .linkHost: return "Link Goes To"
            case .minLength: return "At Least (Characters)"
            case .maxLength: return "At Most (Characters)"
            }
        }
    }

    public var id: UUID
    public var field: Field
    /// The kind's raw value, an app name or bundle ID, text, a pattern, hosts
    /// or a number — several apps or hosts are separated by commas.
    public var value: String
    /// Pattern: ignore case. Link: include subdomains.
    public var option: Bool

    public init(_ field: Field, _ value: String = "", option: Bool = true, id: UUID = UUID()) {
        self.id = id
        self.field = field
        self.value = value
        self.option = option
    }
}

public struct SmartPinboardRule: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var boardID: UUID
    public var isEnabled: Bool
    /// `true`: every condition must pass. `false`: one is enough.
    public var matchAll: Bool
    public var conditions: [SmartPinboardCondition]

    public init(id: UUID = UUID(), name: String, boardID: UUID, isEnabled: Bool = true,
                matchAll: Bool = true, conditions: [SmartPinboardCondition]) {
        self.id = id
        self.name = name
        self.boardID = boardID
        self.isEnabled = isEnabled
        self.matchAll = matchAll
        self.conditions = conditions
    }
}

/// What the engine reads of a copy.
public struct SmartPinboardCandidate: Equatable, Sendable {
    public var kind: ClipboardEntry.Kind
    public var text: String?
    public var sourceName: String?
    public var sourceBundleID: String?
    public var isSecret: Bool

    public init(kind: ClipboardEntry.Kind, text: String?, sourceName: String?, sourceBundleID: String?,
                isSecret: Bool) {
        self.kind = kind
        self.text = text
        self.sourceName = sourceName
        self.sourceBundleID = sourceBundleID
        self.isSecret = isSecret
    }
}

public enum SmartPinboardVerdict: Equatable, Sendable {
    case matched, noMatch, off, secret, invalidPattern, riskyPattern, tooLarge, empty

    /// A short reason for the rule editor. Never contains the copy's text.
    public var reason: String {
        switch self {
        case .matched: return "Matches"
        case .noMatch: return "Doesn’t match"
        case .off: return "Rule is off"
        case .secret: return "Secret copies are never filed"
        case .invalidPattern: return "The pattern isn’t valid"
        case .riskyPattern: return "The pattern repeats a repeat and could take forever"
        case .tooLarge: return "Too long to check against a pattern"
        case .empty: return "Add a condition"
        }
    }
}

public enum SmartPinboardEngine {
    /// Patterns longer than this are refused as invalid.
    public static let maximumPatternLength = 256
    /// Text longer than this (UTF-8 bytes) is not run through a pattern.
    public static let maximumPatternTextBytes = 20_000

    /// The boards a copy goes to, in rule order. With `firstMatchOnly` (one
    /// pinboard per item) only the first matching rule counts.
    public static func boards(for candidate: SmartPinboardCandidate, rules: [SmartPinboardRule],
                              firstMatchOnly: Bool) -> [UUID] {
        guard !candidate.isSecret else { return [] }
        var boards: [UUID] = []
        for rule in rules where verdict(rule, candidate) == .matched && !boards.contains(rule.boardID) {
            boards.append(rule.boardID)
            if firstMatchOnly { break }
        }
        return boards
    }

    public static func verdict(_ rule: SmartPinboardRule, _ candidate: SmartPinboardCandidate) -> SmartPinboardVerdict {
        guard rule.isEnabled else { return .off }
        guard !candidate.isSecret else { return .secret }
        guard !rule.conditions.isEmpty else { return .empty }
        var anyMatched = false
        for condition in rule.conditions {
            switch check(condition, candidate) {
            case .matched:
                anyMatched = true
                if !rule.matchAll { return .matched }
            case .noMatch:
                if rule.matchAll { return .noMatch }
            case let failure:
                return failure
            }
        }
        return rule.matchAll || anyMatched ? .matched : .noMatch
    }

    /// What keeps a rule from working, for its editor: no condition, or a
    /// pattern that is empty, too long or not a valid regular expression, or
    /// (9.2) one that could take forever: rules run on every copy.
    public static func problem(in rule: SmartPinboardRule) -> String? {
        if rule.conditions.isEmpty { return SmartPinboardVerdict.empty.reason }
        for condition in rule.conditions where condition.field == .pattern {
            let pattern = condition.value.trimmingCharacters(in: .whitespacesAndNewlines)
            if pattern.isEmpty || pattern.count > maximumPatternLength || AOMRegexCache.regex(pattern) == nil {
                return SmartPinboardVerdict.invalidPattern.reason
            }
            if AOMRegexCache.isRisky(pattern) { return SmartPinboardVerdict.riskyPattern.reason }
        }
        return nil
    }

    /// 9.3.1: a condition that nothing can match because its value is missing
    /// or isn't a number. A rule made from “Copies from an App” filed nothing
    /// and didn't say that the app was still to be named.
    public static func gap(in rule: SmartPinboardRule) -> String? {
        for condition in rule.conditions {
            let value = condition.value.trimmingCharacters(in: .whitespacesAndNewlines)
            switch condition.field {
            case .app, .linkHost:
                if list(value).isEmpty { return "“\(condition.field.title)” is empty" }
            case .textContains:
                if value.isEmpty { return "“\(condition.field.title)” is empty" }
            case .minLength, .maxLength:
                if Int(value) == nil { return "“\(condition.field.title)” needs a whole number" }
            case .kind, .pattern:
                continue
            }
        }
        return nil
    }

    static func check(_ condition: SmartPinboardCondition, _ candidate: SmartPinboardCandidate) -> SmartPinboardVerdict {
        let value = condition.value.trimmingCharacters(in: .whitespacesAndNewlines)
        func result(_ hit: Bool) -> SmartPinboardVerdict { hit ? .matched : .noMatch }
        switch condition.field {
        case .kind:
            return result(candidate.kind.rawValue == value.lowercased())
        case .app:
            let names = list(value)
            let source = [candidate.sourceName, candidate.sourceBundleID].compactMap { $0?.lowercased() }
            return result(!names.isEmpty && names.contains { source.contains($0) })
        case .textContains:
            guard let text = candidate.text, !value.isEmpty else { return .noMatch }
            return result(text.range(of: value, options: [.caseInsensitive, .diacriticInsensitive]) != nil)
        case .pattern:
            guard !value.isEmpty, value.count <= maximumPatternLength,
                  let regex = AOMRegexCache.regex(value, options: condition.option ? [.caseInsensitive] : [])
            else { return .invalidPattern }
            guard !AOMRegexCache.isRisky(value) else { return .riskyPattern }
            guard let text = candidate.text else { return .noMatch }
            guard text.utf8.count <= maximumPatternTextBytes else { return .tooLarge }
            return result(regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil)
        case .linkHost:
            guard let host = firstHost(in: candidate.text) else { return .noMatch }
            let current = canonical(host)
            let hosts = list(value).map(canonical).filter { !$0.isEmpty }
            return result(hosts.contains { current == $0 || (condition.option && current.hasSuffix("." + $0)) })
        case .minLength:
            guard let count = Int(value) else { return .noMatch }
            return result(count <= 0 || candidate.text?.isLonger(than: count - 1) == true)
        case .maxLength:
            guard let count = Int(value) else { return .noMatch }
            return result(candidate.text?.isLonger(than: max(0, count)) != true)
        }
    }

    private static func list(_ value: String) -> [String] {
        value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
    }

    private static func canonical(_ host: String) -> String {
        let lower = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.hasPrefix("www.") ? String(lower.dropFirst(4)) : lower
    }

    /// The host of the first http(s) link in the text ("evilgithub.com" is
    /// not "github.com": hosts compare whole labels). 9.3.1: the word "http"
    /// before it isn't a link, and ended the search; a hundred of them do now.
    static func firstHost(in text: String?) -> String? {
        guard let text else { return nil }
        var rest = text.startIndex..<text.endIndex
        for _ in 0..<100 {
            guard let start = text.range(of: "http", options: .caseInsensitive, range: rest) else { return nil }
            let tail = text[start.lowerBound...].prefix(4_096).prefix { !$0.isWhitespace && !"<>\"'".contains($0) }
            if let url = URLComponents(string: String(tail)), let scheme = url.scheme?.lowercased(),
               scheme == "http" || scheme == "https", let host = url.host, !host.isEmpty { return host }
            rest = start.upperBound..<text.endIndex
        }
        return nil
    }
}
