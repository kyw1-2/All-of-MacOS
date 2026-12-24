import CoreGraphics
import Foundation

/// 9.4 (Copy Table): cells worked out from where the text stands, for a Mac
/// whose Vision has no table reader (macOS 14 and 15) and for a table that
/// reader doesn't see. The cells may be wrong, and the window says so.
public enum TableLayout {
    private struct Cell {
        var column: Int
        var lines: [TextLayoutLine]
        var minY: CGFloat { lines.map(\.box.minY).min() ?? 0 }
        var maxY: CGFloat { lines.map(\.box.maxY).max() ?? 0 }
        var midY: CGFloat { (minY + maxY) / 2 }
        var text: String { lines.map(\.text).joined(separator: "\n") }
    }

    public static func rows(_ segments: [TextLayoutLine]) -> [[String]] {
        let usable = segments.filter {
            !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.box.width > 0 && $0.box.height > 0
        }
        guard !usable.isEmpty else { return [] }
        let columns = columns(usable)
        guard columns.count > 1 else {
            return TextLayoutAssembler.visualLines(usable).map { [$0.map(\.text).joined(separator: " ")] }
        }
        let bands = bands(cells(usable, columns: columns))
        return bands.map { band in
            columns.indices.map { column in
                band.filter { $0.column == column }.sorted { $0.minY < $1.minY }.map(\.text).joined(separator: "\n")
            }
        }
    }

    // MARK: Columns

    /// Where the text of the rows leaves room from top to bottom. A cell that
    /// spans columns (a title, a merged header) would close that room, so what
    /// lies over two cells of another row isn't counted.
    static func columns(_ segments: [TextLayoutLine]) -> [ClosedRange<CGFloat>] {
        let lines = TextLayoutAssembler.visualLines(segments)
        let height = TextLayoutAssembler.median(segments.map(\.box.height))
        func spans(_ box: CGRect, in own: Int) -> Bool {
            lines.enumerated().contains { index, line in
                index != own && line.filter { box.minX < $0.box.midX && $0.box.midX < box.maxX }.count > 1
            }
        }
        let shared = lines.enumerated().map { index, line in line.filter { !spans($0.box, in: index) } }
        var columns: [ClosedRange<CGFloat>] = []
        for box in shared.filter({ $0.count > 1 }).joined().map(\.box).sorted(by: { $0.minX < $1.minX }) {
            if let last = columns.last, box.minX < last.upperBound + height * 0.25 {
                columns[columns.count - 1] = last.lowerBound...max(last.upperBound, box.maxX)
            } else {
                columns.append(box.minX...box.maxX)
            }
        }
        // A column whose cells always stand alone in their line.
        for box in shared.filter({ $0.count == 1 }).joined().map(\.box)
        where !columns.isEmpty && !columns.contains(where: { overlap($0, box) > 0 }) {
            columns.append(box.minX...box.maxX)
            columns.sort { $0.lowerBound < $1.lowerBound }
        }
        return columns
    }

    private static func overlap(_ column: ClosedRange<CGFloat>, _ box: CGRect) -> CGFloat {
        min(column.upperBound, box.maxX) - max(column.lowerBound, box.minX)
    }

    /// The column a piece of text belongs to: the first it lies over when it
    /// spans several, as a merged cell keeps its text in its first cell.
    private static func column(of box: CGRect, in columns: [ClosedRange<CGFloat>]) -> Int {
        let over = columns.indices.filter { overlap(columns[$0], box) > min(box.width, columns[$0].upperBound - columns[$0].lowerBound) * 0.5 }
        if let first = over.first { return first }
        return columns.indices.max { overlap(columns[$0], box) < overlap(columns[$1], box) } ?? 0
    }

    // MARK: Rows

    /// The lines of one cell stand closer together than the rows do.
    private static func cells(_ segments: [TextLayoutLine], columns: [ClosedRange<CGFloat>]) -> [Cell] {
        let height = TextLayoutAssembler.median(segments.map(\.box.height))
        let full = TextLayoutAssembler.visualLines(segments).filter { $0.count > 1 }
            .map { line in (top: line.map(\.box.minY).min() ?? 0, bottom: line.map(\.box.maxY).max() ?? 0) }
        let gaps = zip(full, full.dropFirst()).map { $1.top - $0.bottom }.filter { $0 > 0 }
        let close = min(height * 0.6, (gaps.isEmpty ? height : TextLayoutAssembler.median(gaps)) * 0.6)
        var cells: [Cell] = []
        for column in columns.indices {
            let own = segments.filter { Self.column(of: $0.box, in: columns) == column }
            for line in TextLayoutAssembler.visualLines(own) {
                let box = line.dropFirst().reduce(line[0].box) { $0.union($1.box) }
                let text = line.map { $0.text.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
                let joined = TextLayoutLine(text: text, box: box)
                if let last = cells.last, last.column == column, box.minY - last.maxY < close {
                    cells[cells.count - 1].lines.append(joined)
                } else {
                    cells.append(Cell(column: column, lines: [joined]))
                }
            }
        }
        return cells
    }

    /// The cells that lie beside each other. The tallest go first: a cell of
    /// two lines has the one-line cells of its row at its middle.
    private static func bands(_ cells: [Cell]) -> [[Cell]] {
        var bands: [(range: ClosedRange<CGFloat>, cells: [Cell])] = []
        for cell in cells.sorted(by: { ($0.maxY - $0.minY, -$0.minY) > ($1.maxY - $1.minY, -$1.minY) }) {
            if let index = bands.firstIndex(where: { band in
                band.range.contains(cell.midY) && !band.cells.contains { $0.column == cell.column }
            }) {
                bands[index].cells.append(cell)
            } else {
                bands.append((cell.minY...cell.maxY, [cell]))
            }
        }
        bands.sort { $0.range.lowerBound < $1.range.lowerBound }
        // A cell merged down over two rows stands between them: it goes with
        // the upper one, which has nothing in that column.
        let middles = bands.map { ($0.range.lowerBound + $0.range.upperBound) / 2 }
        let steps = zip(middles, middles.dropFirst()).map { $1 - $0 }
        let step = steps.max() ?? 0
        var result: [[Cell]] = []
        for (index, band) in bands.enumerated() {
            if index > 0, index < bands.count - 1, steps[index - 1] < step * 0.7, steps[index] < step * 0.7,
               let above = result.last, band.cells.allSatisfy({ cell in !above.contains { $0.column == cell.column } }) {
                result[result.count - 1] += band.cells
            } else {
                result.append(band.cells)
            }
        }
        return result
    }
}
