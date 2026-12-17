import Foundation

/// 8.10 (analysis report P0-1): waiting for work already queued on a serial
/// queue, with a deadline. Used when AOM quits, so audio teardown that runs
/// off main finishes before the process exits, without ever hanging a quit.
public enum AOMBoundedDrain {
    /// What quitting may spend waiting for audio teardown in all. Each direct
    /// stream's stop waits at most 30 ms for its fade, so this covers about
    /// a dozen streams; anything slower is left to the process exit.
    public static let terminationBudget: TimeInterval = 0.5

    /// True when every block queued on `queue` before this call has run
    /// within `timeout`. `queue` must be serial and must not be the caller's.
    public static func wait(on queue: DispatchQueue, timeout: TimeInterval) -> Bool {
        let group = DispatchGroup()
        group.enter()
        queue.async { group.leave() }
        return group.wait(timeout: .now() + max(0, timeout)) == .success
    }
}

/// 8.10 (analysis report P0-2): a muted app's tap on the AirPlay direct path
/// has no stream, so nothing notices when coreaudiod drops it (a restart from
/// outside AOM): the app plays while AOM still says Muted. Each sweep reads
/// the system's tap list; a mute-only tap missing from two reads in a row is
/// rebuilt. One missing read is not enough (a list read during a HAL reset).
public enum AudioMuteOnlyTapCheck {
    public static let strikesToRebuild = 2

    /// The session's new strike count. `checked`: the sweep asked about this
    /// tap (it existed when the sweep began) and the system's tap list was
    /// read; a failed read or a tap made after the sweep began says nothing.
    public static func strikes(previous: Int, checked: Bool, missing: Bool) -> Int {
        guard checked else { return previous }
        return missing ? previous + 1 : 0
    }

    public static func shouldRebuild(strikes: Int) -> Bool { strikes >= strikesToRebuild }
}
