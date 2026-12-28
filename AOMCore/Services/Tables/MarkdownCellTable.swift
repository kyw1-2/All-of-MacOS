import Foundation

/// A pasted pipe table, not a Markdown document renderer. Keep the actual
/// values here; spreadsheet protection belongs to both outgoing formats.
public struct MarkdownCellTable: Equatable, Sendable {
    public let rows: [[String]]
    public init(rows: [[String]]) { self.rows = rows }

    public enum Failure: LocalizedError, Equatable {
        case noTable, unevenColumns, tooLarge

        public var errorDescription: String? {
            switch self {
            case .noTable: return "No Markdown table with a header and separator was found."
            case .unevenColumns: return "The rows of the table have different numbers of columns."
            case .tooLarge: return "The table is too large or complex to copy."
            }
        }
    }

    private static let maxColumns = 128

    public static func parse(_ text: String) throws -> MarkdownCellTable {
        guard text.utf8.count <= 1_000_000 else { throw Failure.tooLarge }
        let lines = text.split(maxSplits: 10_001, omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard lines.count <= 10_001 else { throw Failure.tooLarge }
        for index in lines.indices.dropFirst() {
            guard let width = separatorWidth(lines[index]), lines[index - 1].contains("|") else { continue }
            guard width <= maxColumns else { throw Failure.tooLarge }
            let header = try cells(lines[index - 1])
            guard !header.isEmpty else { continue }
            guard header.count == width else { throw Failure.unevenColumns }
            var result = [header]
            for i in lines.indices.dropFirst(index + 1) {
                guard lines[i].contains("|") else { break }
                // A second table can follow even without a blank line.
                if i + 1 < lines.count, separatorWidth(lines[i + 1]) != nil { break }
                let row = try cells(lines[i])
                guard !row.isEmpty else { break }
                guard row.count == width else { throw Failure.unevenColumns }
                guard result.count < 2_000, (result.count + 1) * width <= 50_000 else { throw Failure.tooLarge }
                result.append(row)
            }
            return MarkdownCellTable(rows: result)
        }
        throw Failure.noTable
    }

    /// Only a real alignment line starts a table. A shell pipeline followed
    /// by a horizontal rule, or a row of pipes alone, is not one.
    private static func separatorWidth(_ line: Substring) -> Int? {
        guard line.contains("|"), line.allSatisfy({ "|:-".contains($0) || $0.isWhitespace }) else { return nil }
        var fields = line.trimmingCharacters(in: .whitespaces)
            .split(separator: "|", maxSplits: maxColumns + 2, omittingEmptySubsequences: false)[...]
        if fields.first?.isEmpty == true { fields = fields.dropFirst() }
        if fields.last?.isEmpty == true { fields = fields.dropLast() }
        guard !fields.isEmpty else { return nil }
        if fields.count > maxColumns { return fields.count }
        for field in fields {
            var rule = field.trimmingCharacters(in: .whitespaces)[...]
            if rule.first == ":" { rule = rule.dropFirst() }
            if rule.last == ":" { rule = rule.dropLast() }
            guard !rule.isEmpty, rule.allSatisfy({ $0 == "-" }) else { return nil }
        }
        return fields.count
    }

    /// Delimiters are ASCII scalars. Mark paired formatting characters for
    /// omission rather than repeatedly moving the rest of a long string.
    private static func cells(_ line: Substring) throws -> [String] {
        guard line.utf8.count <= 65_536 else { throw Failure.tooLarge }
        let source = Array(line.trimmingCharacters(in: .whitespaces).unicodeScalars)
        let end = source.count
        var i = source.first == "|" ? 1 : 0
        var sawPipe = i == 1
        var row: [String] = []
        var value: [Unicode.Scalar?] = []
        var strong: [Unicode.Scalar: Int] = [:]
        var bracket: Int?
        // Unmatched code spans and link destinations may need lookahead.
        // Charge all scans to one linear budget, including unsuccessful ones.
        var budget = end * 4

        func finish() throws {
            guard row.count < maxColumns else { throw Failure.tooLarge }
            let text = String(String.UnicodeScalarView(value.compactMap { $0 }))
            row.append(text.trimmingCharacters(in: .whitespaces))
            value.removeAll(keepingCapacity: true)
            strong.removeAll(keepingCapacity: true)
            bracket = nil
        }

        while i < end {
            let c = source[i]
            if c == "|" {
                sawPipe = true
                try finish()
            } else if c == "\\", i + 1 < end, "\\|`*_[]".unicodeScalars.contains(source[i + 1]) {
                i += 1
                value.append(source[i])
            } else if c == "`" {
                let start = i
                while i < end, source[i] == "`" { i += 1 }
                let contentStart = i
                var j = i
                while j < end {
                    guard budget > 0 else { throw Failure.tooLarge }
                    budget -= 1
                    if source[j] != "`" { j += 1; continue }
                    let close = j
                    while j < end, source[j] == "`" { j += 1; budget -= 1 }
                    guard j - close == i - start else { continue }
                    while i < close {
                        if source[i] == "\\", i + 1 < close, source[i + 1] == "|" { i += 1 }
                        value.append(source[i]); i += 1
                    }
                    i = j
                    break
                }
                if i == contentStart {
                    for _ in start..<i { value.append("`") }
                }
                continue
            } else if (c == "*" || c == "_"), i + 1 < end, source[i + 1] == c {
                if let opening = strong.removeValue(forKey: c) {
                    value[opening] = nil; value[opening + 1] = nil
                } else {
                    strong[c] = value.count
                    value.append(c); value.append(c)
                }
                i += 1
            } else if c == "]", let opening = bracket, i + 1 < end, source[i + 1] == "(" {
                var depth = 1, j = i + 2
                while j < end, depth > 0 {
                    guard budget > 0 else { throw Failure.tooLarge }
                    budget -= 1
                    if source[j] == "\\", j + 1 < end { j += 1 }
                    else if source[j] == "(" { depth += 1 }
                    else if source[j] == ")" { depth -= 1 }
                    j += 1
                }
                if depth == 0 {
                    value[opening] = nil
                    bracket = nil
                    i = j
                    continue
                }
                value.append(c)
            } else if c == "<", let count = lineBreakLength(source[i...]) {
                value.append("\n")
                i += count
                continue
            } else {
                if c == "[" { bracket = value.count }
                value.append(c)
            }
            i += 1
        }
        if !value.isEmpty { try finish() }
        return sawPipe ? row : []
    }

    private static func lineBreakLength(_ source: ArraySlice<Unicode.Scalar>) -> Int? {
        let prefix = String(String.UnicodeScalarView(source.prefix(6))).lowercased()
        return ["<br>", "<br/>", "<br />"].first(where: { prefix.hasPrefix($0) })?.count
    }

    // MARK: Spreadsheet representations

    // An actual signed decimal is safe. Parsing just its numeric prefix
    // would also admit expressions such as "-5+1".
    private static let signedNumber = try? NSRegularExpression(pattern: #"^[+-](?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?\z"#)

    private static func protected(_ cell: String) -> String {
        let effective = cell.unicodeScalars.drop {
            $0.properties.isWhitespace || $0.properties.isDefaultIgnorableCodePoint || $0.properties.generalCategory == .control
        }
        guard let first = effective.first, "=+-@".unicodeScalars.contains(first) else { return cell }
        if first == "+" || first == "-" {
            let number = String(effective).trimmingCharacters(in: .whitespacesAndNewlines)
            if signedNumber?.firstMatch(in: number, range: NSRange(number.startIndex..., in: number)) != nil {
                return cell
            }
        }
        return "'" + cell
    }

    public var tsv: String {
        rows.map { row in
            row.map { raw in
                let cell = Self.protected(raw)
                guard cell.unicodeScalars.contains(where: { $0 == "\t" || $0 == "\"" || CharacterSet.newlines.contains($0) }) else { return cell }
                return "\"" + cell.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }.joined(separator: "\t")
        }.joined(separator: "\n")
    }

    public var html: String {
        var table = "<table>"
        for (index, row) in rows.enumerated() {
            let tag = index == 0 ? "th" : "td"
            table += "<tr>"
            for cell in row {
                table += "<\(tag)>"
                for scalar in Self.protected(cell).unicodeScalars {
                    switch scalar {
                    case "&": table += "&amp;"
                    case "<": table += "&lt;"
                    case ">": table += "&gt;"
                    case "\"": table += "&quot;"
                    case "'": table += "&#39;"
                    case "\n", "\r": table += "<br>"
                    default: table.unicodeScalars.append(scalar)
                    }
                }
                table += "</\(tag)>"
            }
            table += "</tr>"
        }
        return table + "</table>"
    }

    public func representations() -> (tsv: String, html: String) { (tsv, html) }
}
