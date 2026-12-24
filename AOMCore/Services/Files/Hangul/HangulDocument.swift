import Foundation

/// The words and tables of a Hangul document, .hwp (5.0) or .hwpx (9.4).
/// Nothing is changed in the file, and nothing of it is kept.
///
/// 본 제품은 한글과컴퓨터의 한글 문서 파일(.hwp) 공개 문서를 참고하여 개발하였습니다.
public struct HangulDocument: Equatable, Sendable {
    /// Hancom asks products made with its published format to say this, where
    /// people see it, in the manual, in the help and in the source.
    public static let notice = "본 제품은 한글과컴퓨터의 한글 문서 파일(.hwp) 공개 문서를 참고하여 개발하였습니다."

    public static let extensions: Set<String> = ["hwp", "hwpx"]
    public static func isOne(_ url: URL) -> Bool { extensions.contains(url.pathExtension.lowercased()) }

    public enum Block: Equatable, Sendable {
        /// A paragraph; "\n" is a line break in it.
        case text(String)
        case table(Table)
    }

    public struct Cell: Equatable, Sendable {
        public var row = 0, column = 0, rowSpan = 1, columnSpan = 1
        public var blocks: [Block] = []

        public init(row: Int = 0, column: Int = 0, rowSpan: Int = 1, columnSpan: Int = 1, blocks: [Block] = []) {
            (self.row, self.column, self.rowSpan, self.columnSpan, self.blocks) = (row, column, rowSpan, columnSpan, blocks)
        }
    }

    public struct Table: Equatable, Sendable {
        public var rows = 0, columns = 0
        public var cells: [Cell] = []
        public var caption: [Block] = []

        public init(rows: Int = 0, columns: Int = 0, cells: [Cell] = [], caption: [Block] = []) {
            (self.rows, self.columns, self.cells, self.caption) = (rows, columns, cells, caption)
        }
    }

    public var blocks: [Block] = []
    /// Footnotes and endnotes, in the order they are referred to.
    public var notes: [[Block]] = []
    /// What isn't taken out, counted.
    public var equations = 0, pictures = 0

    public init() {}

    public var tables: Int { Self.tables(in: blocks) }
    private static func tables(in blocks: [Block]) -> Int {
        blocks.reduce(0) { sum, block in
            guard case .table(let table) = block else { return sum }
            return sum + (table.isBox ? 0 : 1) + table.cells.reduce(0) { $0 + tables(in: $1.blocks) }
        }
    }

    // MARK: Reading

    public enum Failure: LocalizedError, Equatable {
        case notHangul, old, locked, forReading, tooLarge, damaged

        public var errorDescription: String? {
            switch self {
            case .notHangul: return "This isn't a Hangul document."
            case .old: return "This was saved by an old Hangul (3.0 or earlier). Save it again in Hangul to read it here."
            case .locked: return "The document has a password. Take it off in Hangul first."
            case .forReading: return "The document was locked for distribution, so its words can't be taken out."
            case .tooLarge: return "The document is too large to read here."
            case .damaged: return "The document is damaged or cut off."
            }
        }
    }

    /// The file may be this large, and this large when it is unpacked.
    public static let maxFile: Int64 = 50 << 20
    public static let maxUnpacked = 300 << 20
    /// Tables in tables in tables; no document of a person goes this deep.
    static let maxDepth = 24

    public static func read(_ url: URL) throws -> HangulDocument {
        switch try kind(of: url) {
        case .hwp(let data): return try HangulHWP(data).document()
        case .hwpx: return try HangulHWPX(url).document()
        }
    }

    /// The first page's words as Hangul put them beside the document, which is
    /// quick; the document's own where it didn't.
    public static func firstPage(of url: URL) throws -> String {
        let stored: String?
        switch try kind(of: url) {
        case .hwp(let data): stored = try HangulHWP(data).preview()
        case .hwpx: stored = try HangulHWPX(url).preview()
        }
        if let stored {
            let text = lines(ofPreview: stored)
            if !text.isEmpty { return text }
        }
        return String(try read(url).plainText.prefix(2_000))
    }

    /// Pure: a table's row is `<one><two>` in the preview, which put two cells
    /// into one line.
    static func lines(ofPreview text: String) -> String {
        text.components(separatedBy: .newlines).flatMap { line -> [String] in
            let line = line.trimmingCharacters(in: .whitespaces.union(.controlCharacters))
            guard line.hasPrefix("<"), line.hasSuffix(">"), line.count > 2 else { return [line] }
            return String(line.dropFirst().dropLast()).components(separatedBy: "><")
        }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private enum Kind { case hwp(Data), hwpx }

    private static func kind(of url: URL) throws -> Kind {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard Int64(try handle.seekToEnd()) <= maxFile else { throw Failure.tooLarge }
        try handle.seek(toOffset: 0)
        let head = try handle.read(upToCount: 32) ?? Data()
        if head.starts(with: [0x50, 0x4B, 0x03, 0x04]) { return .hwpx }
        if head.starts(with: Array("HWP Document File V".utf8)) { throw Failure.old }
        guard head.starts(with: HangulCompoundFile.signature) else { throw Failure.notHangul }
        return .hwp(try Data(contentsOf: url))
    }
}

// MARK: - As Markdown

extension HangulDocument.Table {
    /// One cell: a frame around words, as Hangul's writers make them.
    var isBox: Bool { cells.count == 1 && rows <= 1 && columns <= 1 }
    /// Cells side by side that Markdown can say.
    var isPlain: Bool {
        columns > 0 && rows > 0 && rows * columns <= 100_000 && cells.allSatisfy { cell in
            cell.rowSpan <= 1 && cell.columnSpan <= 1 && cell.row < rows && cell.column < columns
                && cell.blocks.allSatisfy { if case .table(let inner) = $0 { return inner.isBox }; return true }
        }
    }
}

extension HangulDocument {
    /// Plain tables as Markdown's, those with merged cells as HTML's: spread
    /// out, a merged number lands in the wrong column.
    public var markdown: String {
        var parts = Self.parts(blocks)
        for (index, note) in notes.enumerated() {
            parts.append("[^\(index + 1)]: " + Self.line(note, lineBreak: " ") { $0 })
        }
        if let leftOut { parts.append("*\(leftOut)*") }
        return parts.isEmpty ? "" : parts.joined(separator: "\n\n") + "\n"
    }

    /// "Left out: 3 equations, 1 picture".
    public var leftOut: String? {
        func counted(_ number: Int, _ word: String) -> String? { number == 0 ? nil : "\(number) \(word)\(number == 1 ? "" : "s")" }
        let left = [counted(equations, "equation"), counted(pictures, "picture")].compactMap { $0 }
        return left.isEmpty ? nil : "Left out: " + left.joined(separator: ", ")
    }

    /// Every word, for a search.
    public var plainText: String { (Self.words(blocks) + notes.flatMap(Self.words)).joined(separator: "\n") }

    private static func words(_ blocks: [Block]) -> [String] {
        blocks.flatMap { block -> [String] in
            switch block {
            case .text(let text): return [text]
            case .table(let table): return words(table.caption) + table.cells.flatMap { words($0.blocks) }
            }
        }
    }

    private static func parts(_ blocks: [Block]) -> [String] {
        blocks.flatMap { block -> [String] in
            switch block {
            case .text(let text): return [text.replacingOccurrences(of: "\n", with: "  \n")]
            case .table(let table):
                let caption = parts(table.caption)
                if table.isBox { return caption + parts(table.cells[0].blocks) }
                return caption + (table.cells.isEmpty ? [] : [table.isPlain ? plain(table) : html(table)])
            }
        }
    }

    private static func plain(_ table: Table) -> String {
        var grid = [[String]](repeating: [String](repeating: "", count: table.columns), count: table.rows)
        for cell in table.cells {
            grid[cell.row][cell.column] = line(cell.blocks, lineBreak: "<br>") { $0.replacingOccurrences(of: "|", with: "\\|") }
        }
        var rows = grid.map { "| " + $0.joined(separator: " | ") + " |" }
        rows.insert("|" + String(repeating: " --- |", count: table.columns), at: 1)
        return rows.joined(separator: "\n")
    }

    private static func html(_ table: Table) -> String {
        var rows: [Int: [Cell]] = [:]
        for cell in table.cells { rows[cell.row, default: []].append(cell) }
        let body = rows.keys.sorted().map { row in
            "<tr>" + rows[row, default: []].sorted { $0.column < $1.column }.map { cell in
                let spans = (cell.rowSpan > 1 ? " rowspan=\"\(cell.rowSpan)\"" : "") + (cell.columnSpan > 1 ? " colspan=\"\(cell.columnSpan)\"" : "")
                return "<td\(spans)>" + line(cell.blocks, lineBreak: "<br>", escaped) + "</td>"
            }.joined() + "</tr>"
        }
        return (["<table>"] + body + ["</table>"]).joined(separator: "\n")
    }

    /// Blocks in one line. A table among them is one of HTML.
    private static func line(_ blocks: [Block], lineBreak: String, _ word: (String) -> String) -> String {
        blocks.map { block -> String in
            switch block {
            case .text(let text): return word(text).replacingOccurrences(of: "\n", with: lineBreak)
            case .table(let table):
                let caption = table.caption.isEmpty ? [] : [line(table.caption, lineBreak: lineBreak, word)]
                let inside = table.isBox ? line(table.cells[0].blocks, lineBreak: lineBreak, word)
                    : html(table).replacingOccurrences(of: "\n", with: "")
                return (caption + [inside]).joined(separator: lineBreak)
            }
        }.joined(separator: lineBreak)
    }

    private static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
}

/// A paragraph as it is read: words, and what stands between them.
struct HangulParagraph {
    private(set) var blocks: [HangulDocument.Block] = []
    /// Boxes beside the paragraph come after it, not in the middle of a sentence.
    var after: [HangulDocument.Block] = []
    private var units: [UInt16] = []

    mutating func add(_ unit: UInt16) { units.append(unit) }
    mutating func add(_ text: String) { units.append(contentsOf: text.utf16) }

    mutating func add(_ table: HangulDocument.Table) {
        endText()
        blocks.append(.table(table))
    }

    private mutating func endText() {
        let text = String(decoding: units, as: UTF16.self).trimmingCharacters(in: .whitespacesAndNewlines)
        units.removeAll(keepingCapacity: true)
        if !text.isEmpty { blocks.append(.text(text)) }
    }

    mutating func finish() -> [HangulDocument.Block] {
        endText()
        return blocks + after
    }
}
