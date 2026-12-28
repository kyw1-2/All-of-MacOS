import CoreGraphics
import Foundation

/// 9.8 (Receipt Rows): what a printed receipt says, as one row of a spreadsheet.
public enum ReceiptField: String, CaseIterable, Sendable {
    case date, merchant, amount, currency

    public var title: String {
        switch self {
        case .date: "Date"
        case .merchant: "Merchant"
        case .amount: "Amount"
        case .currency: "Currency"
        }
    }
}

/// A line as it was read; the box is normalised, from the bottom left.
public struct ReceiptLine: Equatable, Sendable {
    public var text: String
    public var box: CGRect

    public init(_ text: String, box: CGRect = .zero) {
        self.text = text
        self.box = box
    }
}

public struct ReceiptCandidate: Equatable, Sendable {
    /// As the row holds it: "2026-12-28", "11000", "KRW".
    public var value: String
    /// The line it stands in.
    public var line: ReceiptLine

    public init(value: String, line: ReceiptLine) {
        self.value = value
        self.line = line
    }
}

public struct ReceiptRow: Identifiable, Equatable, Sendable {
    public enum Note: String, Sendable {
        /// Says refund or cancelled: the sign is the person's to set.
        case refund
        /// Looks like two receipts on one page.
        case several
        /// Nothing could be read.
        case unreadable
    }

    public var id: UUID
    /// From 0.
    public var page: Int
    public var values: [ReceiptField: String]
    /// Every value the page offers for a field, the likeliest first.
    public var candidates: [ReceiptField: [ReceiptCandidate]]
    /// Fields that need a look: missing, or more than one answer.
    public var doubts: Set<ReceiptField>
    public var notes: Set<Note>
    public var isLeftOut: Bool

    public init(id: UUID = UUID(), page: Int, values: [ReceiptField: String] = [:], candidates: [ReceiptField: [ReceiptCandidate]] = [:],
                doubts: Set<ReceiptField> = [], notes: Set<Note> = [], isLeftOut: Bool = false) {
        self.id = id
        self.page = page
        self.values = values
        self.candidates = candidates
        self.doubts = doubts
        self.notes = notes
        self.isLeftOut = isLeftOut
    }

    /// Nothing in doubt, every value valid, and not left out.
    public var isReady: Bool {
        !isLeftOut && doubts.isEmpty && ReceiptField.allCases.allSatisfy {
            ReceiptFields.problem($0, values[$0] ?? "") == nil
        }
    }
}

public enum ReceiptFields {
    private static let yearFirst = #"(?<![0-9])([12][0-9]{3})[-./년]\s*([0-9]{1,2})[-./월]\s*([0-9]{1,2})(?:일)?(?![0-9])"#
    private static let shortFirst = #"(?<![0-9])([0-9]{1,2})[./-]([0-9]{1,2})[./-]([12][0-9]{3})(?![0-9])"#
    private static let amountPattern = #"^-?(?:[0-9]{1,12}|[0-9]{1,3}(?:,[0-9]{3}){1,3})(?:\.[0-9]{1,2})?$"#
    private static let excluded = #"(?i)sub\s*total|tax|\bvat\b|change|balance|tendered|discount|tip\b|gratuity|points|card\s*(?:no|num|ending|#)|(?:visa|amex|mastercard)\s*\d{4}\b|\*{2,}|소계|세액|부가세|공급가|과세금액|면세금액|거스름|잔액|받은금액|할인|카드번호|승인번호|포인트"#
    private static let total = #"(?i)\b(?:grand\s+total|total(?:\s+(?:due|paid|amount))?|amount\s+(?:due|paid|charged)|net\s+paid|paid|refund)\b|합계|총액|총금액|총결제|결제금액|승인금액|청구금액|지불금액|환불금액|취소금액"#
    private static let payment = #"(?i)^(?:cash|credit|debit|visa|mastercard|현금|신용카드|체크카드)\s*[:：]?\s*[\d₩$€]"#
    private static let label = #"(?i)^(?:merchant(?:\s+name)?|store(?:\s+name)?|상호명?|가맹점명?|매장명)(?:\s*[:：]\s*|\s+)"#
    private static let currencies = Set(Locale.Currency.isoCurrencies.map(\.identifier))

    private static func matches(_ pattern: String, _ text: String) -> [[String]] {
        guard let expression = AOMRegexCache.regex(pattern) else { return [] }
        let source = text as NSString
        return expression.matches(in: text, range: NSRange(location: 0, length: source.length)).map { match in
            (0..<match.numberOfRanges).map { index in
                let range = match.range(at: index)
                return range.location == NSNotFound ? "" : source.substring(with: range)
            }
        }
    }

    private static func has(_ pattern: String, _ text: String) -> Bool {
        guard let regex = AOMRegexCache.regex(pattern) else { return false }
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    private static func date(_ y: Int, _ m: Int, _ d: Int) -> String? {
        guard (1000...2999).contains(y), (1...12).contains(m), (1...31).contains(d) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let parts = DateComponents(year: y, month: m, day: d)
        guard let date = calendar.date(from: parts), calendar.component(.day, from: date) == d else { return nil }
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    private static func amount(_ raw: String) -> String? {
        guard has(amountPattern, raw),
              let number = Decimal(string: raw.replacingOccurrences(of: ",", with: ""), locale: Locale(identifier: "en_US_POSIX"))
        else { return nil }
        return NSDecimalNumber(decimal: number).stringValue
    }

    private static func normalized(_ field: ReceiptField, _ input: String) -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        switch field {
        case .merchant: return safeMerchant(text).isEmpty ? nil : text
        case .amount: return amount(text)
        case .date:
            guard let hit = matches("^" + yearFirst + "$", text).first,
                  let y = Int(hit[1]), let m = Int(hit[2]), let d = Int(hit[3]) else { return nil }
            return date(y, m, d)
        case .currency:
            let code = text.uppercased()
            return currencies.contains(code) && code != "XXX" && code != "XTS" ? code : nil
        }
    }

    private static func safeMerchant(_ raw: String) -> String {
        let clean = raw.components(separatedBy: .controlCharacters.union(.newlines))
            .joined(separator: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let folded = clean.precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = folded.first else { return "" }
        return "=+-@−".contains(first) ? "'" + clean : clean
    }

    private static func moneyCodes(_ text: String) -> [String] {
        var found = matches(#"(?<![A-Z])([A-Z]{3})(?![A-Z])"#, text.uppercased()).map { $0[1] }
            .filter { currencies.contains($0) && $0 != "XXX" && $0 != "XTS" }
        if has(#"₩|￦|[0-9]\s*원(?:\s|$)|\bwon\b"#, text.lowercased()) { found.append("KRW") }
        if text.contains("€") { found.append("EUR") }
        if text.contains("£") { found.append("GBP") }
        if text.contains("US$") { found.append("USD") }
        if text.contains("CA$") { found.append("CAD") }
        if text.contains("AU$") { found.append("AUD") }
        return found
    }

    private static func values(in text: String) -> [String] {
        guard !has(#"\d{2}:\d{2}|\d[-/]\d|[0-9]{13,}|[0-9]{4}\s+[0-9]{4}\s+[0-9]{4}"#, text) else { return [] }
        return matches(#"(?<![\d,.])[-−]?\s*\d[\d,.]*(?![\d,.])"#, text).compactMap { match in
            amount(match[0].replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "−", with: "-"))
        }
    }

    public static func read(_ lines: [ReceiptLine], page: Int, id: UUID = UUID()) -> ReceiptRow {
        let lines = lines.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        var row = ReceiptRow(id: id, page: page)
        var choices: [ReceiptField: [ReceiptCandidate]] = [:]
        func offer(_ field: ReceiptField, _ value: String, _ line: ReceiptLine) {
            guard !value.isEmpty, choices[field]?.contains(where: { $0.value == value }) != true else { return }
            choices[field, default: []].append(ReceiptCandidate(value: value, line: line))
        }
        var headings: [ReceiptLine] = []
        var dated = 0, totals = 0, tender = 0, explicitNames = 0
        var dollar = false, uncertainAmount = false
        if lines.isEmpty { row.notes.insert(.unreadable) }
        for (i, line) in lines.enumerated() {
            let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let flat = text.replacingOccurrences(of: #"(?<=[가-힣])\s+(?=[가-힣])"#, with: "", options: .regularExpression)
            if has(#"(?i)\b(refund(?:ed)?|cancel(?:led|ed)?|void(?:ed)?|return)\b|환불|취소|반품"#, flat) {
                row.notes.insert(.refund)
            }

            let dates = matches(yearFirst, text)
            let reversed = matches(shortFirst, text)
            if !dates.isEmpty || !reversed.isEmpty { dated += 1 }
            for hit in dates {
                if let result = date(Int(hit[1]) ?? 0, Int(hit[2]) ?? 0, Int(hit[3]) ?? 0) { offer(.date, result, line) }
            }
            for hit in reversed {
                let y = Int(hit[3]) ?? 0, a = Int(hit[1]) ?? 0, b = Int(hit[2]) ?? 0
                if let first = date(y, a, b) { offer(.date, first, line) }
                if let other = date(y, b, a) { offer(.date, other, line) }
            }

            if has(label, text) {
                let name = text.replacingOccurrences(of: label, with: "", options: .regularExpression)
                if !name.isEmpty && !has(#"^\d+$"#, name) {
                    explicitNames += 1
                    offer(.merchant, name, line)
                }
            } else if i < 3, dates.isEmpty, reversed.isEmpty,
                      !has(#"(?i)receipt|invoice|thank|welcome|tel\b|[0-9]{4}|www\.|https?:|date|time|address|영수증|매출전표|사업자|거래|일시|전화|주소|대표|고객|카드"#, text),
                      !has(excluded, flat), !has(total, flat), !has(payment, flat),
                      text.rangeOfCharacter(from: .letters) != nil, !has(#"\d[.,]\d"#, text) {
                headings.append(line)
            }

            let codes = moneyCodes(text)
            let hasMoney = has(#"[0-9$€₩£]"#, text) || has(total, flat) || text.uppercased().contains("CURRENCY")
            if hasMoney || (text.count == 3 && !codes.isEmpty) {
                for code in codes { offer(.currency, code, line) }
            }
            dollar = dollar || text.contains("$")
            guard !has(excluded, flat) else { continue }
            if has(payment, flat) { tender += 1 }
            guard has(total, flat) else { continue }
            var origin = line
            var amounts = values(in: text)
            if amounts.isEmpty, !has("[0-9]", text), i + 1 < lines.count {
                let next = lines[i + 1]
                let rest = next.text.trimmingCharacters(in: .whitespacesAndNewlines)
                let gap = line.box.minY - next.box.maxY
                let adjacent = line.box.isEmpty || next.box.isEmpty ||
                    (gap <= 1.5 * max(line.box.height, next.box.height) && next.box.midY <= line.box.maxY)
                if adjacent, has(#"^(?:[A-Z]{3}\s*)?[-−$€₩￦£0-9][0-9.,\s원$€₩￦£-]*(?:[A-Z]{3})?$"#, rest),
                   !has(excluded, rest) {
                    amounts = values(in: rest)
                    origin = next
                }
            }
            guard !amounts.isEmpty else { continue }
            if amounts.count > 1 || has(#"(?:[-−]\s*[$€₩£]|\([^)]*[0-9][^)]*\))"#, origin.text) {
                uncertainAmount = true
            }
            totals += 1
            for value in amounts { offer(.amount, value, origin) }
        }

        if choices[.merchant] == nil {
            for heading in headings {
                offer(.merchant, heading.text.trimmingCharacters(in: .whitespacesAndNewlines), heading)
            }
        }
        if choices[.currency] == nil {
            if let sign = lines.first(where: { $0.text.contains("$") }) {
                // Whose dollar it is isn't said: the likeliest first, to press.
                for code in ["USD", "CAD", "AUD"] { offer(.currency, code, sign) }
            } else if let korean = choices[.amount]?.first, !korean.value.contains("."),
                      lines.contains(where: { has("[가-힣]", $0.text) }) {
                // A Korean receipt seldom prints its currency.
                offer(.currency, "KRW", korean.line)
            }
        }
        row.candidates = choices
        for field in ReceiptField.allCases {
            let candidates = choices[field] ?? []
            if let choice = candidates.first { row.values[field] = choice.value }
            if candidates.count != 1 { row.doubts.insert(field) }
        }
        if dollar && !["USD","AUD","CAD","NZD","HKD","SGD","MXN","TWD"].contains(row.values[.currency] ?? "") {
            row.doubts.insert(.currency)
        }
        if uncertainAmount || row.notes.contains(.refund) || tender > 1 { row.doubts.insert(.amount) }
        if explicitNames > 1 || (totals > 1 && dated > 1) {
            row.notes.insert(.several)
            row.doubts.formUnion(ReceiptField.allCases)
        }
        return row
    }

    public static func setting(_ field: ReceiptField, to text: String, in row: ReceiptRow) -> ReceiptRow {
        var next = row
        next.values[field] = text
        if problem(field, text) == nil { next.doubts.remove(field) }
        else { next.doubts.insert(field) }
        return next
    }

    public static func problem(_ field: ReceiptField, _ text: String) -> String? {
        if normalized(field, text) != nil { return nil }
        switch field {
        case .date: return "Use YYYY-MM-DD."
        case .merchant: return "Enter a merchant."
        case .amount: return "Enter a number."
        case .currency: return "Use a currency code."
        }
    }

    public static func table(_ rows: [ReceiptRow], header: Bool) -> RecognizedTable {
        var cells = header ? [ReceiptField.allCases.map(\.title)] : []
        for row in rows.sorted(by: { $0.page < $1.page }) where row.isReady {
            let values = ReceiptField.allCases.map { field -> String in
                let value = normalized(field, row.values[field] ?? "") ?? ""
                return field == .merchant ? safeMerchant(value) : value
            }
            cells.append(values)
        }
        return RecognizedTable(cells)
    }
}
