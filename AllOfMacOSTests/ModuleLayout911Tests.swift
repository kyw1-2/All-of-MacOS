import AOMCore
import SwiftUI
import XCTest
@testable import AllOfMacOS

@MainActor
final class ModuleLayout911Tests: XCTestCase {
    typealias Grid = AOMModuleGrid

    private func previous(_ grid: Grid, width: CGFloat, wide: [Bool],
                          measure: (Int, CGFloat) -> CGSize) -> (spots: [Grid.Spot], height: CGFloat) {
        let even = grid.even, minimum = grid.minimum, gap = grid.gap
        let columns = even ? Grid.evenColumns(width: width, count: wide.count, minimum: minimum, gap: gap)
            : Grid.columns(width: width, count: wide.filter { !$0 }.count, minimum: minimum, gap: gap)
        let one = (width - gap * CGFloat(columns - 1)) / CGFloat(columns)
        // What grows past two lines of words in one column, or whose control
        // would press its name together, takes two.
        let spans = wide.indices.map { index in
            if wide[index] { return columns }
            if even { return 1 }
            let size = measure(index, one)
            return size.height > AOMSize.module + AOMSpace.x3 || size.width > one + 1 ? 2 : 1
        }
        var spots: [Grid.Spot] = [], y: CGFloat = 0
        for line in Grid.lines(spans: spans, columns: columns) {
            let widths = Grid.widths(spans: line.map { min(columns, spans[$0]) }, width: width, gap: gap)
            let height = zip(line, widths).map { measure($0, $1).height }.max() ?? 0
            var x: CGFloat = 0
            for (index, wide) in zip(line, widths) {
                spots.append(Grid.Spot(index: index, x: x, y: y, width: wide, height: height))
                x += wide + gap
            }
            y += height + gap
        }
        return (spots, max(0, y - gap))
    }

    func testIdenticalRectanglesAndMeasurementCount() {
        var oldCalls = 0, newCalls = 0
        func size(_ i: Int, _ width: CGFloat) -> CGSize {
            let text = CGFloat(50 + (i * 67) % 275)
            return CGSize(width: i % 9 == 1 ? max(text, width) : width, height: text > width ? 92 : 64)
        }
        for even in [false, true] {
            let grid = Grid(minimum: 186, gap: 9, even: even)
            for n in 0...25 {
                let wide = (0..<n).map { $0 % 7 == 3 }
                for w: CGFloat in [1, 310, 642.5, 840, 1200] {
                    let a = previous(grid, width: w, wide: wide, measure: size)
                    let b = grid.plan(width: w, wide: wide, measure: size)
                    XCTAssertEqual(a.spots, b.spots)
                    XCTAssertEqual(a.height, b.height)
                }
            }
        }
        let grid = Grid(minimum: 210, gap: 10)
        let flags = Array(repeating: false, count: 24)
        _ = previous(grid, width: 980, wide: flags) { oldCalls += 1; return size($0, $1) }
        _ = grid.plan(width: 980, wide: flags) { newCalls += 1; return size($0, $1) }
        print("PROBE grid-measurements before=\(oldCalls) after=\(newCalls)")
        XCTAssertLessThan(newCalls, oldCalls)
        Speed99.compare("grid-24x100", before: {
            (0..<100).map { _ in self.previous(grid, width: 980, wide: flags, measure: size).spots }
        }, after: {
            (0..<100).map { _ in grid.plan(width: 980, wide: flags, measure: size).spots }
        })
    }
}
