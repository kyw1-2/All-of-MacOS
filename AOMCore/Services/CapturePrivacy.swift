import Foundation

/// 8.13 (feature spec E31): what in a capture's recognised text looks private
/// — email addresses, phone numbers, payment cards, resident registration
/// numbers, API keys and private keys. The editor covers each line that holds
/// one with a Secure Blur the person can see, move or undo before sharing.
/// On-device and pure: it returns categories and ranges, never keeps the text.
public enum SensitiveCategory: String, CaseIterable, Sendable {
    case privateKey, apiKey, paymentCard, residentNumber, email, phone

    /// Plural nouns for the editor's status line ("2 email addresses").
    public func count(_ n: Int) -> String {
        let (one, many): (String, String)
        switch self {
        case .privateKey: (one, many) = ("private key", "private keys")
        case .apiKey: (one, many) = ("API key", "API keys")
        case .paymentCard: (one, many) = ("card number", "card numbers")
        case .residentNumber: (one, many) = ("resident registration number", "resident registration numbers")
        case .email: (one, many) = ("email address", "email addresses")
        case .phone: (one, many) = ("phone number", "phone numbers")
        }
        return "\(n) \(n == 1 ? one : many)"
    }
}

public struct SensitiveFinding: Equatable, Sendable {
    public let category: SensitiveCategory
    /// UTF-16 range in the scanned text.
    public let range: NSRange
}

public enum SensitiveTextScanner {
    private struct Rule {
        let category: SensitiveCategory
        let regex: NSRegularExpression
        let validate: (String) -> Bool
    }

    private static func rule(_ category: SensitiveCategory, _ pattern: String, options: NSRegularExpression.Options = [],
                             validate: @escaping (String) -> Bool = { _ in true }) -> Rule? {
        (try? NSRegularExpression(pattern: pattern, options: options)).map { Rule(category: category, regex: $0, validate: validate) }
    }

    /// Most specific first: where two findings overlap, the earlier rule wins
    /// (a card number isn't also a phone number).
    private static let rules: [Rule] = [
        rule(.privateKey, "-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----"),
        rule(.apiKey, "\\bsk-(?:proj-|live-|test-|ant-)?[A-Za-z0-9_-]{20,}"),
        rule(.apiKey, "\\b(?:sk|rk|pk)_live_[0-9A-Za-z]{16,}"),
        rule(.apiKey, "\\bgh[pousr]_[A-Za-z0-9]{30,}"),
        rule(.apiKey, "\\bgithub_pat_[A-Za-z0-9_]{30,}"),
        rule(.apiKey, "\\b(?:AKIA|ASIA)[0-9A-Z]{16}\\b"),
        rule(.apiKey, "\\bxox[abprs]-[A-Za-z0-9-]{10,}"),
        rule(.apiKey, "\\bAIza[0-9A-Za-z_-]{30,}"),
        rule(.apiKey, "\\bhf_[A-Za-z0-9]{20,}"),
        rule(.paymentCard, "(?<![0-9])(?:[0-9][ -]?){12,18}[0-9](?![0-9])") { value in
            let digits = value.filter(\.isASCIIDigit)
            return (13...19).contains(digits.count) && luhn(digits)
        },
        rule(.residentNumber, "(?<![0-9])[0-9]{6}[- ]?[1-8][0-9]{6}(?![0-9])") { value in
            residentNumberLooksReal(String(value.filter(\.isASCIIDigit)))
        },
        rule(.email, "[A-Z0-9._%+-]+@[A-Z0-9.-]+\\.[A-Z]{2,}", options: [.caseInsensitive]),
        rule(.phone, "(?<![0-9])(?:01[016789][-. ]?[0-9]{3,4}[-. ]?[0-9]{4}|0[2-7][0-9]?[-. ]?[0-9]{3,4}[-. ]?[0-9]{4}|\\+[0-9]{1,3}[-. ]?(?:\\([0-9]{1,4}\\)[-. ]?)?[0-9]{2,4}[-. ]?[0-9]{3,4}(?:[-. ]?[0-9]{2,4})?)(?![0-9])") { value in
            let digits = value.filter(\.isASCIIDigit).count
            return value.hasPrefix("+") ? (8...15).contains(digits) : (9...11).contains(digits)
        },
    ].compactMap { $0 }

    public static func scan(_ text: String, categories: Set<SensitiveCategory> = Set(SensitiveCategory.allCases)) -> [SensitiveFinding] {
        guard !text.isEmpty else { return [] }
        let source = text as NSString
        let whole = NSRange(location: 0, length: source.length)
        var kept: [SensitiveFinding] = []
        for rule in rules where categories.contains(rule.category) {
            for match in rule.regex.matches(in: text, range: whole) {
                guard rule.validate(source.substring(with: match.range)),
                      !kept.contains(where: { NSIntersectionRange($0.range, match.range).length > 0 }) else { continue }
                kept.append(SensitiveFinding(category: rule.category, range: match.range))
            }
        }
        return kept.sorted { $0.range.location < $1.range.location }
    }

    /// The lines (by index) that hold anything private, with what they hold.
    /// A whole line is covered: Vision's line boxes don't say where each
    /// character sits, and a partly covered number is still readable.
    public static func privateLines(_ lines: [String]) -> [(index: Int, categories: [SensitiveCategory])] {
        lines.enumerated().compactMap { index, line in
            let found = scan(line).map(\.category)
            guard !found.isEmpty else { return nil }
            var seen = Set<SensitiveCategory>()
            return (index, found.filter { seen.insert($0).inserted })
        }
    }

    /// "2 email addresses and 1 phone number", most specific first.
    public static func summary(_ categories: [SensitiveCategory]) -> String {
        let counts = Dictionary(categories.map { ($0, 1) }, uniquingKeysWith: +)
        let parts = SensitiveCategory.allCases.compactMap { category in counts[category].map { category.count($0) } }
        switch parts.count {
        case 0: return ""
        case 1: return parts[0]
        default: return parts.dropLast().joined(separator: ", ") + " and " + parts[parts.count - 1]
        }
    }

    // MARK: Checks

    static func luhn(_ digits: String) -> Bool {
        let numbers = digits.compactMap(\.wholeNumberValue)
        guard numbers.count >= 13 else { return false }
        var sum = 0
        for (offset, digit) in numbers.reversed().enumerated() {
            if offset % 2 == 1 {
                let doubled = digit * 2
                sum += doubled > 9 ? doubled - 9 : doubled
            } else {
                sum += digit
            }
        }
        return sum % 10 == 0
    }

    /// Thirteen digits whose first six are a real date (YYMMDD) and whose
    /// seventh is 1–8. Numbers issued since October 2020 no longer carry the
    /// old check digit, so it isn't required.
    static func residentNumberLooksReal(_ digits: String) -> Bool {
        let values = digits.compactMap(\.wholeNumberValue)
        guard values.count == 13, (1...8).contains(values[6]) else { return false }
        let month = values[2] * 10 + values[3]
        let day = values[4] * 10 + values[5]
        let days = [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        return (1...12).contains(month) && (1...days[month - 1]).contains(day)
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
