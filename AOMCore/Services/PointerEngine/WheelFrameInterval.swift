import Foundation

/// 8.0.2 (Ghidra, Mos 0001900 rows 83-98 drive smoothing from a CVDisplayLink):
/// A run-loop timer paced by the event display's nominal maximum refresh,
/// not a display link and not a measurement of variable refresh.
public enum WheelFrameInterval {
    public static let fallbackFramesPerSecond = 120

    public struct Display: Equatable {
        /// Display bounds in the same top-left-origin coordinates as a CGEvent.
        public let bounds: CGRect
        public let maximumFramesPerSecond: Int

        public init(bounds: CGRect, maximumFramesPerSecond: Int) {
            self.bounds = bounds
            self.maximumFramesPerSecond = maximumFramesPerSecond
        }
    }

    public static func display(at location: CGPoint, in displays: [Display]) -> Display? {
        guard location.x.isFinite, location.y.isFinite else { return nil }
        return displays.first { !$0.bounds.isEmpty && !$0.bounds.isInfinite && $0.bounds.contains(location) }
    }

    public static func seconds(maximumFramesPerSecond fps: Int) -> TimeInterval {
        let rate = fps > 0 ? min(240, max(48, fps)) : fallbackFramesPerSecond
        return 1.0 / Double(rate)
    }
}
