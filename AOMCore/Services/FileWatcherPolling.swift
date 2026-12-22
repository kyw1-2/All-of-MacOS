import Foundation

public enum FileWatcherPolling {
    /// Kernel events remain immediate; polling catches what they miss.
    ///
    /// 8.19 perf: a missing file whose folder is watched needs no 1 s poll —
    /// the folder's write event fires when the file appears — and a missing
    /// folder (an unmounted volume, a path not created yet) backs off from
    /// 1 s to 30 s instead of waking the main thread every second forever.
    /// `missedChecks` counts consecutive polls that found nothing to arm.
    public static func interval(fileArmed: Bool, parentArmed: Bool, missedChecks: Int = 0) -> TimeInterval {
        if parentArmed { return 30 }
        let exponent = min(max(missedChecks, 0), 5)
        return min(30, pow(2, Double(exponent)))
    }
}
