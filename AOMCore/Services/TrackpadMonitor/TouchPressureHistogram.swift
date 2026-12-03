import Foundation
import AppKit

// 7.27: split out of TrackpadMonitor.swift (one type per file).

/// Diagnostics-only count of touch frames per tenth of pressure. Recording is
/// an array increment (no string or hashing per frame); the labelled form
/// ("0.0" … "0.9", then "1.0", "1.1" …) is built only for the diagnostics
/// snapshot. Readings outside the range land in the first or last bucket.
public struct TouchPressureHistogram: Equatable {
    /// Tenths 0.0 … 6.3; the last bucket also takes anything higher.
    public static let bucketCount = 64
    public private(set) var counts = [Int](repeating: 0, count: bucketCount)

    public static func bucket(for pressure: Float) -> Int {
        guard pressure.isFinite, pressure > 0 else { return 0 }
        let tenths = (pressure * 10).rounded(.down)
        return tenths >= Float(bucketCount - 1) ? bucketCount - 1 : Int(tenths)
    }

    public mutating func record(_ pressure: Float) {
        counts[Self.bucket(for: pressure)] += 1
    }

    /// The buckets seen so far, keyed by their lower bound.
    public var labelled: [String: Int] {
        var result: [String: Int] = [:]
        for (index, count) in counts.enumerated() where count > 0 {
            result["\(index / 10).\(index % 10)"] = count
        }
        return result
    }

    public init(counts: [Int] = [Int](repeating: 0, count: bucketCount)) { self.counts = counts }
}
