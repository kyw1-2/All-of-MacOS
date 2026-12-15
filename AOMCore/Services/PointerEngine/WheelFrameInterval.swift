import Foundation

/// 8.0.2 (Ghidra, Mos 0001900 rows 83-98 drive smoothing from a CVDisplayLink):
/// the smoothing timer ticks at the display's own refresh rate instead of a
/// fixed 120 Hz, so a 60 Hz panel isn't woken twice per frame and a 144 Hz
/// panel isn't starved.
public enum WheelFrameInterval {
    public static let fallbackFramesPerSecond = 120

    public static func seconds(maximumFramesPerSecond fps: Int) -> TimeInterval {
        let rate = fps > 0 ? min(240, max(48, fps)) : fallbackFramesPerSecond
        return 1.0 / Double(rate)
    }
}
