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
        /// The part of a match that is one, or nil.
        let find: (String) -> NSRange?
    }

    private static func rule(_ category: SensitiveCategory, _ pattern: String, options: NSRegularExpression.Options = [],
                             validate: @escaping (String) -> Bool = { _ in true }) -> Rule? {
        ruleForPart(category, pattern, options: options) { value in
            validate(value) ? NSRange(location: 0, length: value.utf16.count) : nil
        }
    }

    private static func ruleForPart(_ category: SensitiveCategory, _ pattern: String, options: NSRegularExpression.Options = [],
                                    find: @escaping (String) -> NSRange?) -> Rule? {
        (try? NSRegularExpression(pattern: pattern, options: options)).map { Rule(category: category, regex: $0, find: find) }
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
        ruleForPart(.paymentCard, "(?<![0-9])(?:[0-9][ -]?){12,40}[0-9](?![0-9])", find: { cardNumber(in: $0) }),
        rule(.residentNumber, "(?<![0-9])[0-9]{6}[- ]?[1-8][0-9]{6}(?![0-9])") { value in
            residentNumberLooksReal(String(value.filter(\.isASCIIDigit)))
        },
        rule(.email, "[A-Z0-9._%+-]+@[A-Z0-9.-]+\\.[A-Z]{2,}", options: [.caseInsensitive]),
        rule(.phone, "(?<![0-9])(?:01[016789][-. ]?[0-9]{3,4}[-. ]?[0-9]{4}|0[2-7][0-9]?\\)?[-. ]?[0-9]{3,4}[-. ]?[0-9]{4}|\\+[0-9]{1,3}[-. ]?(?:\\([0-9]{1,4}\\)[-. ]?)?[0-9]{2,4}[-. ]?[0-9]{3,4}(?:[-. ]?[0-9]{2,4})?)(?![0-9])") { value in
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
                guard let part = rule.find(source.substring(with: match.range)) else { continue }
                let range = NSRange(location: match.range.location + part.location, length: part.length)
                guard !kept.contains(where: { NSIntersectionRange($0.range, range).length > 0 }) else { continue }
                kept.append(SensitiveFinding(category: rule.category, range: range))
            }
        }
        return kept.sorted { $0.range.location < $1.range.location }
    }

    /// The lines (by index) that hold anything private, with what they hold.
    /// A whole line is covered: Vision's line boxes don't say where each
    /// character sits, and a partly covered number is still readable.
    public static func privateLines(_ lines: [String]) -> [(index: Int, categories: [SensitiveCategory])] {
        let keys = keyLines(lines)
        return lines.enumerated().compactMap { index, line in
            let found = scan(line).map(\.category) + (keys.contains(index) ? [.privateKey] : [])
            guard !found.isEmpty else { return nil }
            var seen = Set<SensitiveCategory>()
            return (index, found.filter { seen.insert($0).inserted })
        }
    }

    /// 9.6.2: every line of a private key, not only its heading: the lines
    /// between BEGIN and END, and with one of them cut off by the edge of the
    /// picture those next to the other that look like a key's.
    static func keyLines(_ lines: [String]) -> Set<Int> {
        func marks(_ word: String, _ line: String) -> Bool {
            let plain = line.uppercased().filter { !$0.isWhitespace }
            return plain.contains(word) && plain.contains("PRIVATEKEY")
        }
        func isKeyText(_ line: String) -> Bool {
            let plain = line.filter { !$0.isWhitespace }
            if plain.hasPrefix("Proc-Type:") || plain.hasPrefix("DEK-Info:") { return true }
            return plain.count >= 8 && !line.trimmingCharacters(in: .whitespaces).contains(" ")
                && plain.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "+/=".contains($0)) }
        }
        var found = Set<Int>()
        var opened: Int?
        for (index, line) in lines.enumerated() {
            if marks("BEGIN", line) { opened = index; found.insert(index) }
            guard marks("END", line) else { continue }
            if let start = opened { found.formUnion(start...index) } else {
                found.insert(index)
                var before = index - 1
                while before >= 0, isKeyText(lines[before]) { found.insert(before); before -= 1 }
            }
            opened = nil
        }
        if let opened {
            var next = opened + 1
            while next < lines.count, isKeyText(lines[next]) { found.insert(next); next += 1 }
        }
        return found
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

    /// How the digits of a card are set in groups; a group of 13 to 19 is one too.
    private static let cardGroups: [[Int]] = [[4, 4, 4, 4], [4, 6, 5], [4, 6, 4], [4, 4, 4, 4, 3]]

    /// The card number in a run of digits, spaces and dashes. 9.3.1: a line often
    /// has the date the card is good to, or a figure, right beside it. Its digits
    /// were taken along, the check digit then failed, and Hide Private Info left
    /// the whole number readable.
    static func cardNumber(in run: String) -> NSRange? {
        let digits = run.filter(\.isASCIIDigit)
        if (13...19).contains(digits.count), luhn(digits) { return NSRange(location: 0, length: run.utf16.count) }
        // The run is ASCII alone, so a character is a UTF-16 unit.
        var groups: [(start: Int, digits: String)] = []
        for (offset, character) in run.enumerated() where character.isASCIIDigit {
            if let last = groups.last, last.start + last.digits.count == offset { groups[groups.count - 1].digits.append(character) }
            else { groups.append((offset, String(character))) }
        }
        for first in groups.indices {
            for last in groups.indices[first...] {
                let part = groups[first...last], sizes = part.map(\.digits.count), number = part.map(\.digits).joined()
                guard cardGroups.contains(sizes) || sizes.count == 1 && (13...19).contains(sizes[0]), luhn(number) else { continue }
                let start = groups[first].start
                return NSRange(location: start, length: groups[last].start + groups[last].digits.count - start)
            }
        }
        return nil
    }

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

extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
