import Foundation

/// 9.5: one slider for the brightness of several displays, the way a group of
/// speakers has one volume: brighter goes toward full and darker toward
/// nothing, each by its share, so a monitor that is kept darker stays darker
/// on the way and none stops before the others. Pure, levels from 0 to 1.
public enum AllBrightness {
    public static func level(of levels: [Double]) -> Double {
        levels.isEmpty ? 0 : levels.reduce(0, +) / Double(levels.count)
    }

    public static func moved(_ levels: [Double], to level: Double) -> [Double] {
        let now = self.level(of: levels), level = min(1, max(0, level))
        return levels.map { one in
            if level >= now { return now >= 1 ? 1 : one + (1 - one) * (level - now) / (1 - now) }
            return one * level / now
        }
    }
}
