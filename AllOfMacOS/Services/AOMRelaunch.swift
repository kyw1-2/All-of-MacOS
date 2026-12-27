import AOMCore
import AppKit
import Foundation

/// 8.9 (R-191): some permission changes (macOS 27.3 splits AirPlay from
/// system audio capture) take effect only in a fresh process. Relaunch
/// waits for this process to end, then opens the same app bundle again.
enum AOMRelaunch {
    /// The shell line run after quitting: wait for `pid`, then reopen `path`.
    /// 8.10 (analysis report P2-2): the one relaunch line, AppRelaunch's
    /// (30 s at most, `--` before the path), instead of a second copy without
    /// either.
    nonisolated static func arguments(pid: Int32, bundlePath: String) -> [String] {
        AppRelaunch.arguments(pid: pid, bundlePath: bundlePath)
    }

    @MainActor
    static func relaunch() {
        guard AOMQuitQuestion.mayRestart() else { return }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = arguments(pid: ProcessInfo.processInfo.processIdentifier,
                                   bundlePath: Bundle.main.bundlePath)
        do { try task.run() } catch {
            AOMQuitQuestion.restartFailed()
            // As the menu's Restart says it; the button did nothing (9.3.1).
            GestureHUD.shared.show(title: "Restart Didn't Start", detail: "AOM stays open. Quit and open it again.")
            return
        }
        NSApp.terminate(nil)
    }
}

/// 8.9 (R-191): telling a refused capture apart from other audio failures,
/// so the Audio page can offer Try Again, the privacy pane and Relaunch.
enum AudioPermissionRecovery {
    nonisolated static let privacyURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!

    nonisolated static func isRefusal(_ message: String?) -> Bool {
        guard let message else { return false }
        return message.localizedCaseInsensitiveContains("permission")
            || message.localizedCaseInsensitiveContains("refused")
    }
}
