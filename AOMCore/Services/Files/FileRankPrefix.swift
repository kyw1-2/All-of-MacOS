/// The first few rows of a stable sort. The root of the heap is the worst
/// winner so far. For equal keys the earlier input wins, including at the cut.
enum FileRankPrefix {
    static func indices(count: Int, limit: Int, before: (Int, Int) -> Bool) -> [Int] {
        guard count > 0, limit > 0 else { return [] }
        var result = Array(0..<min(count, limit))
        func sift(_ root: Int) {
            var i = root
            while i * 2 + 1 < result.count {
                var child = i * 2 + 1
                if child + 1 < result.count && before(result[child], result[child + 1]) { child += 1 }
                guard before(result[i], result[child]) else { break }
                result.swapAt(i, child)
                i = child
            }
        }
        if count > limit {
            for i in (0..<(limit / 2)).reversed() { sift(i) }
            for i in limit..<count where before(i, result[0]) {
                result[0] = i
                sift(0)
            }
        }
        return result.sorted(by: before)
    }

    // Keep the ordinary sort for small lists and large result sets.
    static func worthwhile(count: Int, limit: Int) -> Bool {
        count >= 256 && limit > 0 && limit <= min(2048, count / 4)
    }
}
