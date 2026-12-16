import AOMCore
import AppKit

/// Everything Focus reads from or does to the rest of the Mac, behind one
/// seam. The app uses `FocusLiveSystem`; tests use a fake; isolated UI
/// previews use `FocusLiveSystem(isolated: true)`, which reads but never acts.
@MainActor
protocol FocusSystem: AnyObject {
    // Apps
    func runningApps() -> [FocusRunningApp]
    var frontmostBundleID: String? { get }
    func hide(pid: pid_t) -> Bool
    /// A normal quit (the app may ask to save). Never a force quit.
    func terminate(pid: pid_t) -> Bool
    func isRunning(pid: pid_t) -> Bool
    // Audio
    func audioActivity() -> FocusAudioActivity?
    // Memory
    func appFootprints(for pids: [pid_t], completion: @escaping ([pid_t: UInt64]) -> Void)
    func memoryPressure() -> FocusMemoryPressure
    // Feedback
    func showHUD(symbol: String, title: String, detail: String?, seconds: TimeInterval)
    // Pause AOM (the master switch, a timed or indefinite pause, per-app pauses)
    var isAOMPaused: Bool { get }
    func isPaused(forApp bundleID: String) -> Bool
    var pausedApps: Set<String> { get }
    // Input
    var secondsSinceLastInput: TimeInterval { get }
    /// A due reminder waits while this is true (a call, a presentation).
    var holdsReminders: Bool { get }
}

@MainActor
final class FocusLiveSystem: FocusSystem {
    /// Reads the system but never changes it (isolated previews).
    let isolated: Bool
    private let memoryQueue = DispatchQueue(label: "com.kyw.allofmacos.focus.memory", qos: .utility)

    init(isolated: Bool) { self.isolated = isolated }

    // MARK: Apps

    func runningApps() -> [FocusRunningApp] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, !app.isTerminated, let id = app.bundleIdentifier else { return nil }
            return FocusRunningApp(pid: app.processIdentifier, bundleID: id, name: app.localizedName ?? id,
                                   isHidden: app.isHidden, isActive: app.isActive, launchDate: app.launchDate)
        }
    }

    var frontmostBundleID: String? { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }

    func hide(pid: pid_t) -> Bool {
        guard !isolated, let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else { return false }
        return app.hide()
    }

    func terminate(pid: pid_t) -> Bool {
        guard !isolated, let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else { return false }
        return app.terminate()
    }

    func isRunning(pid: pid_t) -> Bool {
        NSRunningApplication(processIdentifier: pid).map { !$0.isTerminated } ?? false
    }

    // MARK: Audio

    func audioActivity() -> FocusAudioActivity? { FocusSystemProbes.audioActivity() }

    // MARK: Memory

    func appFootprints(for pids: [pid_t], completion: @escaping ([pid_t: UInt64]) -> Void) {
        guard !pids.isEmpty else { completion([:]); return }
        memoryQueue.async {
            let totals = FocusSystemProbes.appFootprints(for: pids)
            DispatchQueue.main.async { completion(totals) }
        }
    }

    func memoryPressure() -> FocusMemoryPressure { FocusSystemProbes.memoryPressure() }

    // MARK: Feedback

    func showHUD(symbol: String, title: String, detail: String?, seconds: TimeInterval) {
        guard !isolated else { return }
        FocusHUD.shared.show(symbol: symbol, title: title, detail: detail, seconds: seconds)
    }

    // MARK: Pause AOM

    var isAOMPaused: Bool { !AutomationGate.isOn || TriggerSuppression.shared.isPaused }
    func isPaused(forApp bundleID: String) -> Bool { TriggerSuppression.shared.isPaused(forApp: bundleID) }
    var pausedApps: Set<String> { TriggerSuppression.shared.pause.appBundleIDs }

    // MARK: Input

    var secondsSinceLastInput: TimeInterval { FocusSystemProbes.secondsSinceLastInput() }

    /// 8.3 (UI pass; LookAway's Smart Pause, Time Out's deferral): a
    /// presentation, a full-screen app in front or a microphone in use holds
    /// a due reminder, so it never covers a talk, a film or a call.
    var holdsReminders: Bool {
        guard let app = NSApp else { return false }
        let options = app.currentSystemPresentationOptions
        if options.contains(.fullScreen) || options.contains(.hideMenuBar) || options.contains(.disableProcessSwitching) {
            return true
        }
        return MicrophoneActivityWatcher.defaultInputDevice().map(MicrophoneActivityWatcher.isRunning) ?? false
    }
}
