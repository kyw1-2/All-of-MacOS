import Foundation

public struct SelectionTotal: Equatable, Sendable {
    public static let maximumLength = 20_000
    public let total: Decimal
    public let count: Int
    public let average: Decimal
    public let formattedTotal: String
    public let formattedAverage: String

    public init(total: Decimal, count: Int, average: Decimal, formattedTotal: String, formattedAverage: String) {
        self.total = total
        self.count = count
        self.average = average
        self.formattedTotal = formattedTotal
        self.formattedAverage = formattedAverage
    }

    /// One amount per named line, or a table made up entirely of amounts.
    /// Never pick one number out of a row with a quantity, date or item number.
    public static func parse(_ text: String, locale: Locale = .current) -> SelectionTotal? {
        guard text.utf8.count <= maximumLength * 4, text.utf16.count <= maximumLength else { return nil }
        let decimalMark: Character = locale.decimalSeparator == "," ? "," : "."
        var total = Decimal.zero, count = 0
        var unit: Unit?
        func add(_ cell: Substring, named: Bool) -> Bool {
            guard let parsed = amount(cell, named: named, decimalMark: decimalMark) else { return false }
            if let mark = parsed.unit, let unit, unit.code != mark.code { return false }
            var value = parsed.value, sum = Decimal.zero
            guard NSDecimalAdd(&sum, &total, &value, .plain) == .noError else { return false }
            if unit == nil { unit = parsed.unit }
            total = sum
            count += 1
            return true
        }
        for line in text.split(whereSeparator: \.isNewline) {
            let row = line.trimmingCharacters(in: .whitespaces)
            if row.isEmpty { continue }
            if add(row[...], named: true) { continue }
            // A single space can belong to a label or a phone number. Only a
            // tab or at least two spaces can separate unlabelled columns.
            let fields = row.replacingOccurrences(of: "  ", with: "\t").split(separator: "\t")
            guard fields.count > 1 else { return nil }
            for field in fields where !field.allSatisfy(\.isWhitespace) {
                guard add(field, named: false) else { return nil }
            }
        }
        guard count >= 2 else { return nil }
        let average = total / Decimal(count)
        func display(_ value: Decimal, fractionLimit: Int) -> String {
            let places = unit?.places ?? 0
            let digits = abs(value).formatted(.number.locale(locale).precision(.fractionLength(places...fractionLimit)))
            let sign = value < 0 ? "-" : ""
            guard let unit else { return sign + digits }
            return sign + (unit.suffix ? digits + unit.mark : unit.mark + digits)
        }
        return SelectionTotal(total: total, count: count, average: average,
                              formattedTotal: display(total, fractionLimit: 38),
                              formattedAverage: display(average, fractionLimit: 6))
    }

    private struct Unit {
        let code: String
        let mark: String
        let suffix: Bool
        var places: Int { ["USD", "EUR", "GBP"].contains(code) ? 2 : 0 }
    }

    private static let codes = ["₩": "KRW", "￦": "KRW", "원": "KRW", "$": "USD", "달러": "USD",
                                "€": "EUR", "유로": "EUR", "£": "GBP", "¥": "JPY", "엔": "JPY",
                                "KRW": "KRW", "USD": "USD", "EUR": "EUR", "GBP": "GBP", "JPY": "JPY"]

    private static func amount(_ input: Substring, named: Bool, decimalMark: Character) -> (value: Decimal, unit: Unit?)? {
        var text = input.drop(while: \.isWhitespace)
        func take(_ token: Character) -> Bool {
            guard text.first == token else { return false }
            text = text.dropFirst().drop(while: \.isWhitespace)
            return true
        }
        // Read a leading name only. Digits, operators and punctuation are not
        // names: "1. coffee 20" and "2 × 20" must fail, not turn into 20.
        while let first = text.first, first.isLetter {
            let word = text.prefix(while: \.isLetter)
            if codes[word.uppercased()] != nil { break }
            guard named else { return nil }
            text = text.dropFirst(word.count)
            if take(":") || take("：") { break }
            guard text.first?.isWhitespace == true else { return nil }
            text = text.drop(while: \.isWhitespace)
        }
        let accounting = take("(")
        func sign() -> Int? {
            if take("-") || take("−") { return -1 }
            return take("+") ? 1 : nil
        }
        let leading = sign()
        var unit: Unit?
        if let first = text.first, !first.isNumber {
            let mark = first.isLetter ? String(text.prefix(while: \.isLetter)) : String(first)
            guard let code = codes[mark.uppercased()] else { return nil }
            unit = Unit(code: code, mark: mark.uppercased() == code ? code + " " : mark, suffix: false)
            text = text.dropFirst(mark.count).drop(while: \.isWhitespace)
        }
        let polarity = leading ?? sign()
        guard !accounting || polarity == nil else { return nil }
        let digits = text.prefix { $0.isASCII && ($0.isNumber || $0 == "," || $0 == ".") }
        guard let value = number(digits, decimalMark: decimalMark) else { return nil }
        text = text.dropFirst(digits.count).drop(while: \.isWhitespace)
        let closed = accounting && take(")")
        let suffix = text.prefix { $0 != ")" && !$0.isWhitespace }
        if !suffix.isEmpty {
            let mark = String(suffix)
            guard let code = codes[mark.uppercased()], unit == nil || unit?.code == code else { return nil }
            unit = Unit(code: code, mark: mark.uppercased() == code ? " " + code : mark, suffix: true)
            text = text.dropFirst(suffix.count).drop(while: \.isWhitespace)
        }
        guard (!accounting || closed || take(")")), text.isEmpty else { return nil }
        return (accounting || polarity == -1 ? -value : value, unit)
    }

    private static let posix = Locale(identifier: "en_US_POSIX")

    /// Validate the whole token before Decimal parses it (it also accepts a
    /// numeric prefix). Stay within its 38 guaranteed significant digits.
    private static func number(_ raw: Substring, decimalMark: Character) -> Decimal? {
        guard !raw.isEmpty, raw.utf8.count <= 51 else { return nil }
        let marks = raw.filter { $0 == "," || $0 == "." }
        // A domestic phone number or a long zero-padded identifier, not money.
        if marks.isEmpty, raw.first == "0", raw.utf8.count >= 9 { return nil }
        var whole = raw, fraction: Substring = ""
        if let last = marks.last, let index = raw.lastIndex(of: last) {
            let tail = raw[raw.index(after: index)...]
            let mixed = marks.contains { $0 != last }
            // 12,50 is decimal even in Korea. For a single ambiguous mark
            // (1,250), follow the locale; repeated marks must be groups.
            if mixed || (marks.count == 1 && (tail.count != 3 || last == decimalMark || raw[..<index] == "0")) {
                whole = raw[..<index]
                guard !tail.isEmpty, !whole.contains(last) else { return nil }
                fraction = tail
            }
        }
        let groups = whole.split(omittingEmptySubsequences: false) { $0 == "," || $0 == "." }
        guard let first = groups.first, !first.isEmpty,
              groups.count == 1 || (first.count <= 3 && groups.dropFirst().allSatisfy { $0.count == 3 }) else { return nil }
        let integer: String = groups.joined()
        guard integer.count + fraction.count <= 38 else { return nil }
        let plain = fraction.isEmpty ? integer : integer + "." + String(fraction)
        return Decimal(string: plain, locale: posix)
    }
}
