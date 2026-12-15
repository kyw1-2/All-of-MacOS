import Foundation

extension PaletteTextDiff {
    /// Hirschberg LCS after the table and small-distance trace budgets.
    /// Split the longer input. A split's two rows are released before the
    /// recursive calls, so scratch storage is linear in the shorter input.
    static func linearMatches(_ x: [Int32], _ y: [Int32],
                              shouldStop: () -> Bool) throws -> [(Int, Int)] {
        if y.count > x.count {
            return try linearMatches(y, x, shouldStop: shouldStop).map { ($0.1, $0.0) }
        }
        var matches: [(Int, Int)] = []

        func lengths(_ left: Range<Int>, _ right: Range<Int>, reverse: Bool) throws -> [Int32] {
            var scores = [Int32](repeating: 0, count: right.count + 1)
            for step in 0..<left.count {
                if step % 32 == 0 { try check(shouldStop) }
                let line = x[reverse ? left.upperBound - 1 - step : left.lowerBound + step]
                var diagonal: Int32 = 0
                for column in 0..<right.count {
                    let above = scores[column + 1]
                    let other = y[reverse ? right.upperBound - 1 - column : right.lowerBound + column]
                    scores[column + 1] = line == other ? diagonal + 1 : max(above, scores[column])
                    diagonal = above
                }
            }
            return scores
        }

        func crossing(_ left: Range<Int>, _ right: Range<Int>, at pivot: Int) throws -> Int {
            let front = try lengths(left.lowerBound..<pivot, right, reverse: false)
            let back = try lengths(pivot..<left.upperBound, right, reverse: true)
            var best: Int32 = -1, column = 0
            // Stable tie break: use the first crossing that maximizes the LCS.
            for i in 0...right.count {
                let score = front[i] + back[right.count - i]
                if score > best { best = score; column = i }
            }
            return right.lowerBound + column
        }

        func visit(_ left: Range<Int>, _ right: Range<Int>) throws {
            guard !left.isEmpty, !right.isEmpty else { return }
            try check(shouldStop)
            if left.count == 1 {
                if let j = right.first(where: { y[$0] == x[left.lowerBound] }) {
                    matches.append((left.lowerBound, j))
                }
            } else if right.count == 1 {
                if let i = left.first(where: { x[$0] == y[right.lowerBound] }) {
                    matches.append((i, right.lowerBound))
                }
            } else {
                let middle = left.lowerBound + left.count / 2
                let column = try crossing(left, right, at: middle)
                try visit(left.lowerBound..<middle, right.lowerBound..<column)
                try visit(middle..<left.upperBound, column..<right.upperBound)
            }
        }
        try visit(x.indices, y.indices)
        return matches
    }
}
