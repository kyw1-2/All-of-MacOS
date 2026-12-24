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

    /// The fullest line says where the columns are and the others only widen
    /// them. A piece that spans columns (a title, a merged head) is left out:
    /// it lies over two cells of another row.
    static func columns(_ segments: [TextLayoutLine]) -> [ClosedRange<CGFloat>] {
        let lines = TextLayoutAssembler.visualLines(segments)
        func spans(_ box: CGRect, in own: Int) -> Bool {
            lines.enumerated().contains { index, line in
                index != own && line.filter { box.minX < $0.box.midX && $0.box.midX < box.maxX }.count > 1
            }
        }
        let shared = lines.enumerated().map { index, line in line.map(\.box).filter { !spans($0, in: index) } }
        let order = shared.indices.sorted { (-shared[$0].count, $0) < (-shared[$1].count, $1) }
        guard let first = order.first, shared[first].count > 1 else { return [] }
        var columns = shared[first].map { $0.minX...$0.maxX }
        var left: [CGRect] = []
        for box in order.dropFirst().flatMap({ shared[$0] }) {
            let over = columns.indices.filter { overlap(columns[$0], box) > 0 }
            if over.count == 1 {
                columns[over[0]] = union(columns[over[0]], box.minX...box.maxX)
            } else if over.isEmpty {
                left.append(box)
            }
        }
        // A column the fullest line has nothing in: two others agree on it.
        var others: [(range: ClosedRange<CGFloat>, count: Int)] = []
        for box in left.filter({ box in !columns.contains { overlap($0, box) > 0 } }).sorted(by: { $0.minX < $1.minX }) {
            if let last = others.last, box.minX < last.range.upperBound {
                others[others.count - 1] = (union(last.range, box.minX...box.maxX), last.count + 1)
            } else {
                others.append((box.minX...box.maxX, 1))
            }
        }
        let found = (columns.map { (range: $0, isFull: true) } + others.filter { $0.count > 1 }.map { (range: $0.range, isFull: false) })
            .sorted { $0.range.lowerBound < $1.range.lowerBound }
        return joined(found, lines: shared)
    }

    /// The head at the left of a column and its numbers at the right look like
    /// two columns. Neighbours no line has both of are one: as many of them as
    /// can be, then the nearest.
    private static func joined(_ columns: [(range: ClosedRange<CGFloat>, isFull: Bool)], lines: [[CGRect]]) -> [ClosedRange<CGFloat>] {
        let uses = columns.map { column in
            Set(lines.indices.filter { lines[$0].contains { overlap(column.range, $0) > 0 } })
        }
        let count = columns.count
        var best = Array(repeating: (pairs: 0, distance: CGFloat(0), joins: false), count: count + 2)
        for index in columns.indices.reversed() {
            best[index] = (best[index + 1].pairs, best[index + 1].distance, false)
            guard index + 1 < count, columns[index].isFull != columns[index + 1].isFull,
                  uses[index].isDisjoint(with: uses[index + 1]) else { continue }
            let pairs = best[index + 2].pairs + 1
            let distance = best[index + 2].distance + columns[index + 1].range.lowerBound - columns[index].range.upperBound
            if pairs > best[index].pairs || (pairs == best[index].pairs && distance < best[index].distance) {
                best[index] = (pairs, distance, true)
            }
        }
        var result: [ClosedRange<CGFloat>] = []
        var index = 0
        while index < count {
            if best[index].joins {
                result.append(union(columns[index].range, columns[index + 1].range))
                index += 2
            } else {
                result.append(columns[index].range)
                index += 1
            }
        }
        return result
    }

    private static func union(_ one: ClosedRange<CGFloat>, _ other: ClosedRange<CGFloat>) -> ClosedRange<CGFloat> {
        min(one.lowerBound, other.lowerBound)...max(one.upperBound, other.upperBound)
    }

    private static func overlap(_ column: ClosedRange<CGFloat>, _ box: CGRect) -> CGFloat {
        min(column.upperBound, box.maxX) - max(column.lowerBound, box.minX)
    }

    /// The column a piece of text belongs to: the first it lies over when it
    /// spans several, as a merged cell keeps its text in its first cell. What
    /// lies over none goes with the one before it.
    private static func column(of box: CGRect, in columns: [ClosedRange<CGFloat>]) -> Int {
        let over = columns.indices.filter { overlap(columns[$0], box) > min(box.width, columns[$0].upperBound - columns[$0].lowerBound) * 0.5 }
        if let first = over.first { return first }
        let touched = columns.indices.filter { overlap(columns[$0], box) > 0 }
        if let most = touched.max(by: { overlap(columns[$0], box) < overlap(columns[$1], box) }) { return most }
        return columns.indices.last { (columns[$0].lowerBound + columns[$0].upperBound) / 2 <= box.midX } ?? 0
    }

    // MARK: Rows

    /// The lines of one cell stand closer together than the rows do.
    private static func cells(_ segments: [TextLayoutLine], columns: [ClosedRange<CGFloat>]) -> [Cell] {
        let height = TextLayoutAssembler.median(segments.map(\.box.height))
        let lines = TextLayoutAssembler.visualLines(segments)
        // A title stands alone in its line, over several columns.
        let titles = lines.filter { line in
            line.count == 1 && columns.filter { overlap($0, line[0].box) > 0 }.count > 1
        }.map { $0[0].box }
        let full = lines.filter { $0.count > 1 }
            .map { line in (top: line.map(\.box.minY).min() ?? 0, bottom: line.map(\.box.maxY).max() ?? 0) }
        let gaps = zip(full, full.dropFirst()).map { $1.top - $0.bottom }.filter { $0 > 0 }
        let close = min(height * 0.6, (gaps.isEmpty ? height : TextLayoutAssembler.median(gaps)) * 0.6)
        var cells: [Cell] = []
        for column in columns.indices {
            let own = segments.filter { (titles.contains($0.box) ? 0 : Self.column(of: $0.box, in: columns)) == column }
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

    /// The cells that lie beside each other. Those of most lines go first: a
    /// cell of two lines has the one-line cells of its row at its middle.
    private static func bands(_ cells: [Cell]) -> [[Cell]] {
        var bands: [(range: ClosedRange<CGFloat>, cells: [Cell])] = []
        for cell in cells.sorted(by: { (-$0.lines.count, $0.minY) < (-$1.lines.count, $1.minY) }) {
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
