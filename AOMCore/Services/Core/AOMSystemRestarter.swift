import Foundation

/// 7.29 (audit §4.2): the one place AOM restarts system UI processes. System
/// Tools › Menu Bar Spacing and Menu Bar › Settings each ran their own
/// `killall` loop — and the System Tools one left out MenuBarAgent, which
/// hosts the system's items on macOS 27, so its spacing reached them only
/// after a logout. Blocking; call off the main thread.
public enum AOMSystemRestarter {
    /// The processes that draw the menu bar's system items.
    public static let menuBarHosts = ["ControlCenter", "SystemUIServer", "MenuBarAgent"]

    /// The hosts that were running and were restarted (`killall` exits 0;
    /// launchd starts them again).
    @discardableResult
    public static func restart(_ names: [String] = menuBarHosts, timeout: TimeInterval = 5) -> [String] {
        names.filter { AOMProcessRunner.run("/usr/bin/killall", [$0], timeout: timeout).succeeded }
    }

    /// Fire and forget, from any thread (Finder after a defaults change).
    public static func restartSoon(_ names: [String]) {
        DispatchQueue.global(qos: .utility).async { restart(names) }
    }
}
