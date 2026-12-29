import Foundation

extension TrackpadMonitor {
    /// 7.27: a pure check over any path and its own centre. `isTriangle`
    /// asked the instance version, which looked at the circle buffer.
    static func isPathCircular(_ points: [(x: Float, y: Float)], centerX: Float, centerY: Float) -> Bool {
        guard !points.isEmpty else { return false }
        let distances = points.map { p -> Float in
            let dx = p.x - centerX
            let dy = p.y - centerY
            return sqrt(dx * dx + dy * dy)
        }

        let meanDist = distances.reduce(0, +) / Float(distances.count)

        // Path must have a minimum radius (not just jitter in place)
        // but also a maximum — only small coin-sized circles should trigger
        guard meanDist > 0.02 && meanDist < 0.09 else { return false }
        // Check coefficient of variation (std dev / mean)
        // A circle has low variation, a line has high variation
        let variance = distances.map { ($0 - meanDist) * ($0 - meanDist) }.reduce(0, +) / Float(distances.count)
        let stdDev = sqrt(variance)
        let cv = stdDev / meanDist

        // A perfect circle has cv ≈ 0. Allow up to 0.45 for imperfect human circles.
        // Lines typically have cv > 0.5
        return cv < 0.45
    }

    static func isTriangle(_ pts: [(x: Float, y: Float)]) -> Bool {
        guard pts.count >= 12 else { return false }

        // Path must span a minimum area (not just jitter)
        let xs = pts.map(\.x), ys = pts.map(\.y)
        let minX = xs.min()!, maxX = xs.max()!, minY = ys.min()!, maxY = ys.max()!
        let span = max(maxX - minX, maxY - minY)
        guard span > 0.08 else { return false }

        if Self.isPathCircular(pts, centerX: (minX + maxX) / 2, centerY: (minY + maxY) / 2) { return false }

        // Check path is roughly closed (end near start)
        let startX = pts.first!.x, startY = pts.first!.y
        let endX = pts.last!.x, endY = pts.last!.y
        let closeDist = sqrt((endX - startX) * (endX - startX) + (endY - startY) * (endY - startY))
        guard closeDist < span * 0.4 else { return false }

        let simplified = rdpSimplify(pts, epsilon: span * 0.08)
        // A triangle simplifies to 3-5 points (3 corners + closure)
        // Remove last point if it's close to first (closure duplicate)
        var corners = simplified
        if corners.count >= 3 {
            let last = corners.last!, first = corners.first!
            let d = sqrt((last.x - first.x) * (last.x - first.x) + (last.y - first.y) * (last.y - first.y))
            if d < span * 0.15 {
                corners.removeLast()
            }
        }

        guard corners.count == 3 else { return false }

        // Verify angles at each corner are reasonable for a triangle (30°–150°)
        for i in 0..<3 {
            let a = corners[i]
            let b = corners[(i + 1) % 3]
            let c = corners[(i + 2) % 3]
            let angle = angleBetween(a: a, vertex: b, c: c)
            if angle < 0.5 || angle > 2.6 { return false } // ~30° to ~150°
        }

        return true
    }

    static func rdpSimplify(_ points: [(x: Float, y: Float)], epsilon: Float) -> [(x: Float, y: Float)] {
        guard points.count > 2 else { return points }

        let first = points.first!, last = points.last!
        var maxDist: Float = 0
        var maxIdx = 0
        for i in 1..<(points.count - 1) {
            let d = perpendicularDistance(point: points[i], lineStart: first, lineEnd: last)
            if d > maxDist {
                maxDist = d
                maxIdx = i
            }
        }

        if maxDist > epsilon {
            let left = rdpSimplify(Array(points[0...maxIdx]), epsilon: epsilon)
            let right = rdpSimplify(Array(points[maxIdx...]), epsilon: epsilon)
            return Array(left.dropLast()) + right
        } else {
            return [first, last]
        }
    }

    private static func perpendicularDistance(point: (x: Float, y: Float), lineStart: (x: Float, y: Float), lineEnd: (x: Float, y: Float)) -> Float {
        let dx = lineEnd.x - lineStart.x
        let dy = lineEnd.y - lineStart.y
        let len = sqrt(dx * dx + dy * dy)
        guard len > 0.0001 else {
            return sqrt((point.x - lineStart.x) * (point.x - lineStart.x) + (point.y - lineStart.y) * (point.y - lineStart.y))
        }
        return abs(dy * point.x - dx * point.y + lineEnd.x * lineStart.y - lineEnd.y * lineStart.x) / len
    }

    private static func angleBetween(a: (x: Float, y: Float), vertex: (x: Float, y: Float), c: (x: Float, y: Float)) -> Float {
        let v1x = a.x - vertex.x, v1y = a.y - vertex.y
        let v2x = c.x - vertex.x, v2y = c.y - vertex.y
        let dot = v1x * v2x + v1y * v2y
        let cross = v1x * v2y - v1y * v2x
        return abs(atan2(cross, dot))
    }
}
