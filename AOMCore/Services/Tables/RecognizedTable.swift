import Foundation

/// 9.4 (Copy Table): the cells read from a picture of a table, every row as
/// long as the next, a blank cell kept as "" so nothing moves a column over.
public struct RecognizedTable: Equatable, Sendable {
    public private(set) var rows: [[String]]

    public var rowCount: Int { rows.count }
    public var columnCount: Int { rows.first?.count ?? 0 }
    public var isEmpty: Bool { rows.allSatisfy { $0.allSatisfy(\.isEmpty) } }

    /// Fills short rows up, trims the cells, and leaves out rows and columns
    /// with nothing in them (a picture of a table brings its margins along).
    public init(_ rows: [[String]]) {
        let width = rows.map(\.count).max() ?? 0
        let trimmed = rows.map { row in
            (0..<width).map { index in index < row.count ? Self.clean(row[index]) : "" }
        }.filter { $0.contains { !$0.isEmpty } }
        let used = (0..<width).filter { column in trimmed.contains { !$0[column].isEmpty } }
        self.rows = trimmed.map { row in used.map { row[$0] } }
    }

    /// Spaces and empty lines round a cell go; a line break inside it stays.
    static func clean(_ text: String) -> String {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    // MARK: Putting it right by hand

    public subscript(row: Int, column: Int) -> String {
        get { rows.indices.contains(row) && rows[row].indices.contains(column) ? rows[row][column] : "" }
        set {
            guard rows.indices.contains(row), rows[row].indices.contains(column) else { return }
            rows[row][column] = newValue
        }
    }

    /// The row joins the one over it, cell by cell: the second line of a cell
    /// that was read as a row of its own.
    public mutating func joinRowAbove(_ row: Int) {
        guard row > 0, rows.indices.contains(row) else { return }
        for column in rows[row].indices {
            rows[row - 1][column] = Self.clean(rows[row - 1][column] + "\n" + rows[row][column])
        }
        rows.remove(at: row)
    }

    public mutating func removeRow(_ row: Int) {
        guard rows.count > 1, rows.indices.contains(row) else { return }
        rows.remove(at: row)
    }

    public mutating func removeColumn(_ column: Int) {
        guard columnCount > 1, (0..<columnCount).contains(column) else { return }
        for row in rows.indices { rows[row].remove(at: column) }
    }

    // MARK: Copying

    public enum Format: String, CaseIterable, Sendable {
        case tsv, csv, markdown

        public var title: String {
            switch self {
            case .tsv: "Cells for a Spreadsheet"
            case .csv: "CSV"
            case .markdown: "Markdown"
            }
        }
    }

    public func text(as format: Format) -> String {
        switch format {
        case .tsv: tsv
        case .csv: csv
        case .markdown: markdown
        }
    }

    /// One row a line, a tab between cells. A spreadsheet starts a row at each
    /// line break and a cell at each tab, so neither may stand inside a cell.
    public var tsv: String {
        rows.map { row in
            row.map { cell in cell.map { $0 == "\t" || $0.isNewline ? " " : String($0) }.joined() }.joined(separator: "\t")
        }.joined(separator: "\n")
    }

    /// RFC 4180: a cell with a comma, a quote or a line break in quotes.
    public var csv: String {
        rows.map { row in
            row.map { cell in
                guard cell.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) else { return cell }
                return "\"" + cell.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }.joined(separator: ",")
        }.joined(separator: "\n")
    }

    /// The first row is the header, which Markdown needs.
    public var markdown: String {
        guard let header = rows.first, !header.isEmpty else { return "" }
        func line(_ cells: [String]) -> String {
            "| " + cells.map { cell in
                cell.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "|", with: "\\|")
                    .components(separatedBy: .newlines).joined(separator: "<br>")
            }.joined(separator: " | ") + " |"
        }
        let rule = "| " + header.map { _ in "---" }.joined(separator: " | ") + " |"
        return ([line(header), rule] + rows.dropFirst().map(line)).joined(separator: "\n")
    }
}
