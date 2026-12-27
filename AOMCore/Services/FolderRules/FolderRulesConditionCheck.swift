import Foundation

/// 8.11 (spec UX-06, R-90): why a rule matches one file or doesn't — one
/// line per condition with ✓ or ✗ and the value the file actually has
/// ("Name contains “invoice” — ✓ (2026-12-invoice)"). Pure and read-only:
/// it evaluates the same matcher the runner uses and never runs an action.
public struct FolderRuleConditionCheck: Equatable, Identifiable, Sendable {
    public enum Verdict: Equatable, Sendable {
        case pass, fail
        /// The file couldn't be checked (gone, unreadable PDF): no ✓ or ✗.
        case unknown(String)
    }

    public let id: UUID
    /// "Name contains “invoice”".
    public let condition: String
    public let verdict: Verdict
    /// What the file has ("2026-12-invoice", "PNG", "3 days ago").
    public let actual: String

    public init(id: UUID, condition: String, verdict: Verdict, actual: String) {
        self.id = id
        self.condition = condition
        self.verdict = verdict
        self.actual = actual
    }

    /// The whole rule's answer for this file, in the words the editor uses.
    public enum Overall: Equatable, Sendable { case matches, doesNotMatch, cannotCheck(String) }

    /// 9.3.1: one condition can settle it, whatever another can't tell: a picture
    /// that isn't there to be read as a PDF still has the name that is asked for.
    public static func overall(_ rule: FolderRule, _ checks: [FolderRuleConditionCheck]) -> Overall {
        let passed = checks.contains { $0.verdict == .pass }
        switch rule.match {
        case .all where checks.contains(where: { $0.verdict == .fail }): return .doesNotMatch
        case .none where passed: return .doesNotMatch
        case .any where passed && checks.allSatisfy({ $0.verdict == .pass || $0.verdict == .fail || $0.verdict == .unknown(notAPDF) }): return .matches
        default: break
        }
        if let reason = checks.lazy.compactMap({ if case .unknown(let why) = $0.verdict { return why } else { return nil } }).first {
            return .cannotCheck(reason)
        }
        let results = checks.map { $0.verdict == .pass }
        let hit: Bool
        switch rule.match {
        case .all: hit = !results.isEmpty && results.allSatisfy { $0 }
        case .any: hit = results.contains(true)
        case .none: hit = !results.isEmpty && !results.contains(true)
        }
        return hit ? .matches : .doesNotMatch
    }

    private static let notAPDF = "Not a PDF, or its text wasn't read"

    /// One check per condition, in order. A file that is gone is "can't
    /// check", never ✗, so a vanished download doesn't read as a mismatch.
    public static func checks(_ rule: FolderRule, _ info: FolderRuleFileInfo, now: Date,
                              exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> [FolderRuleConditionCheck] {
        let seen = info.seen(by: rule)
        let gone = !exists(info.url)
        let outsideDepth = !(rule.includeSubfolders || info.depth == 0)
        return rule.conditions.map { condition in
            let text = describe(condition)
            if gone {
                return .init(id: condition.id, condition: text, verdict: .unknown("The file is no longer there"), actual: "")
            }
            if condition.attribute == .pdfText, seen.pdf?.state != .read {
                return .init(id: condition.id, condition: text,
                             verdict: .unknown(seen.pdf == nil ? notAPDF : "Its text couldn't be read"),
                             actual: "")
            }
            let pass = !outsideDepth && FolderRuleMatcher.matches(condition, seen, now: now)
            return .init(id: condition.id, condition: text, verdict: pass ? .pass : .fail,
                         actual: actualValue(condition.attribute, seen, now: now))
        }
    }

    /// Pure: the condition as a phrase.
    public static func describe(_ condition: FolderRuleCondition) -> String {
        let subject = condition.attribute.title
        let verb = condition.comparison.title
        let value: String
        switch condition.attribute {
        case .name where condition.comparison == .matchesRegex:
            value = "“\(condition.pattern)”"
        case .name, .fileExtension, .downloadedFrom, .tags, .pdfText:
            let values = condition.cleanValues
            value = values.isEmpty ? "(nothing)" : values.map { "“\($0)”" }.joined(separator: " or ")
        case .kind:
            value = condition.kind.title
        case .dateAdded, .dateCreated, .dateModified, .dateLastOpened:
            value = "\(amountText(condition.amount)) \(condition.timeUnit.title(condition.amount))"
                + (condition.comparison == .olderThan ? " ago" : "")
        case .size:
            value = "\(amountText(condition.amount)) \(condition.sizeUnit.rawValue)"
        }
        return "\(subject) \(verb) \(value)"
    }

    /// Pure: the value the condition read from the file.
    public static func actualValue(_ attribute: FolderRuleAttribute, _ info: FolderRuleFileInfo, now: Date) -> String {
        switch attribute {
        case .name: return info.baseName
        case .fileExtension: return info.fileExtension.isEmpty ? "no extension" : info.fileExtension
        case .kind:
            let own = info.kinds
            let kinds = FolderRuleKind.allCases.filter(own.contains).map(\.title)
            return kinds.isEmpty ? "unknown kind" : kinds.joined(separator: ", ")
        case .dateAdded, .dateCreated, .dateModified, .dateLastOpened:
            guard let date = FolderRuleMatcher.date(of: attribute, info) else { return "no date" }
            return age(now.timeIntervalSince(date))
        case .size:
            let size = ByteCountFormatter.string(fromByteCount: info.size, countStyle: .file)
            return info.sizeIsWhole ? size : "at least \(size), not counted to the end"
        case .downloadedFrom:
            return info.downloadHosts.first ?? "no download source"
        case .tags:
            return info.tags.isEmpty ? "no tags" : info.tags.joined(separator: ", ")
        case .pdfText:
            guard let pdf = info.pdf, pdf.state == .read else { return "" }
            let line = pdf.text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            return line.count > 40 ? String(line.prefix(40)) + "…" : line
        }
    }

    /// Pure: "just now", "12 minutes ago", "5 hours ago", "3 days ago".
    public static func age(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "no date" }
        if seconds < 0 { return "in the future" }
        if seconds < 60 { return "just now" }
        let minutes = Int(seconds / 60)
        if minutes < 60 { return minutes == 1 ? "1 minute ago" : "\(minutes) minutes ago" }
        let hours = Int(seconds / 3_600)
        if hours < 24 { return hours == 1 ? "1 hour ago" : "\(hours) hours ago" }
        let days = Int(seconds / 86_400)
        return days == 1 ? "1 day ago" : "\(days) days ago"
    }

    private static func amountText(_ amount: Double) -> String {
        guard amount.isFinite else { return "?" }
        return amount == amount.rounded() ? String(Int(amount)) : String(format: "%.1f", amount)
    }
}
