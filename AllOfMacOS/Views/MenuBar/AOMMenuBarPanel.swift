import AOMCore
import AppKit
import Combine
import SwiftUI

// AOM 6.0 menu bar panel. A click on AOM's menu bar icon used to open a
// long NSMenu (capture modes, a Clipboard header, toggles with checkmarks
// and a "More" submenu holding most of the app). 6.0 opens a small panel
// instead, the way Control Center, Bartender and iStat Menus do: the app's
// state and master switch on top, the switches people flip as tiles, the
// everyday actions as one row of buttons, and the window and Settings at
// the bottom. Every command of the old menu is still one click away —
// "All Commands" (and ⌥-click or right-click on the icon) opens it.

/// What the panel needs from the app delegate.
struct AOMMenuBarPanelActions {
    var openWindow: () -> Void
    var openSettings: () -> Void
    var showAllCommands: () -> Void
    var quit: () -> Void
    var close: () -> Void
    /// 6.5: the launcher bar at the top of the panel.
    /// 7.31: with the panel's search text, when there is one.
    var openLauncher: (String) -> Void = { query in MainActor.assumeIsolated { AOMLauncherController.shared.show(query: query) } }
    /// 6.8: the panel's height may have changed (a session row came or went).
    /// 9.18: say it as often as it happens, from a view's update too: the
    /// window is measured once for all of them, when they are done.
    var resized: () -> Void = {}
}

@MainActor
final class AOMMenuBarPanelModel: ObservableObject {
    @Published var engineOn = true
    @Published var snapping = false
    /// 7.53.7 (A02): enabled snap areas and whether the monitor listens.
    @Published var snapAreas = 1
    @Published var snapListening = true
    @Published var appAudio = false
    @Published var keepAwake = false
    @Published var micMuted = false
    /// 6.7: sessions that are running now, shown as rows with their control.
    @Published var recording = false
    /// 7.42.2: the recording's time ("04:32") and whether it is paused.
    @Published var recordingElapsed = 0
    @Published var recordingPaused = false
    /// 7.42.2 (N05): gestures and shortcuts paused while the engine runs.
    @Published var triggersPaused = false
    @Published var shelfCount = 0
    @Published var keepAwakeRemaining: String?
    /// 7.11: whole minutes left on a timed Keep Awake (nil: off or until turned off).
    @Published var keepAwakeMinutesLeft: Int?
    @Published var clipboardExpiring = 0
    @Published var clipboardIsEmpty = false
    private var updates = Set<AnyCancellable>()
    private var lastFullRead: TimeInterval = -.infinity
    @Published var accessibilityTrusted = true
    /// Asked once for each opening of the panel (9.4: Area and Record say why
    /// they would only ask for access).
    let screenAllowed = PresetManager.isUIPreview || PresetManager.isRunningTests || ScreenCaptureService.hasPermission
    @Published var hasMicrophone = true
    let appState: AppState?

    init(appState: AppState?) {
        self.appState = appState
        refresh()
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests else { return }
        // No idle poll: update the live controls on transitions only, after
        // @Published has committed the new value. Coalesce a batch of changes.
        var sources: [AnyPublisher<Void, Never>] = [
            MicMuteController.shared.$isMuted.removeDuplicates().dropFirst().map { _ in () }.eraseToAnyPublisher(),
            MicMuteController.shared.$canMute.removeDuplicates().dropFirst().map { _ in () }.eraseToAnyPublisher(),
            ScreenRecordingService.shared.$isRecording.removeDuplicates().dropFirst().map { _ in () }.eraseToAnyPublisher(),
            ScreenRecordingService.shared.$isPaused.removeDuplicates().dropFirst().map { _ in () }.eraseToAnyPublisher(),
            KeepAwakeService.shared.$current.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            ClipboardStore.shared.$entries.dropFirst().map { _ in () }.eraseToAnyPublisher()
        ]
        if let appState {
            sources.append(appState.$globalEnabled.removeDuplicates().dropFirst().map { _ in () }.eraseToAnyPublisher())
        }
        Publishers.MergeMany(sources)
            .debounce(for: .milliseconds(16), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &updates)
    }

    /// Only changed values are published; the clock runs during a session.
    func refresh() {
        lastFullRead = ProcessInfo.processInfo.systemUptime
        #if DEBUG || AOM_INTERNAL_PREVIEWS
        if Self.livePreview {
            set(\.recording, true)
            set(\.recordingElapsed, 272)
            set(\.micMuted, true)
            set(\.shelfCount, 8)
            return
        }
        #endif
        set(\.engineOn, appState?.globalEnabled ?? true)
        set(\.snapping, appState?.currentPreset.snappingEnabled ?? false)
        set(\.snapAreas, appState?.effectiveSnapZones.filter(\.isEnabled).count ?? 0)
        set(\.snapListening, appState?.snapMonitoring ?? false)
        // 7.23 (the 7.22 open item): items set to expire within the hour.
        set(\.clipboardExpiring, ClipboardStore.shared.expiringSoonCount(within: 3_600))
        set(\.clipboardIsEmpty, ClipboardStore.shared.entries.isEmpty)
        set(\.accessibilityTrusted, AXIsProcessTrusted())
        if #available(macOS 14.2, *) { set(\.appAudio, AppAudioEngine.shared.isEnabled) }
        let awake = KeepAwakeService.shared
        set(\.keepAwake, awake.isActive)
        set(\.keepAwakeRemaining, awake.isActive ? awake.remainingDescription : nil)
        set(\.keepAwakeMinutesLeft, awake.isActive ? awake.endsAt.map { max(1, Int(($0.timeIntervalSinceNow / 60).rounded(.up))) } : nil)
        set(\.micMuted, MicMuteController.shared.isMuted)
        set(\.hasMicrophone, PresetManager.isUIPreview || MicMuteController.shared.canMute)
        set(\.recording, ScreenRecordingService.shared.isRecording)
        set(\.recordingElapsed, ScreenRecordingService.shared.elapsedSeconds)
        set(\.recordingPaused, ScreenRecordingService.shared.isPaused)
        set(\.triggersPaused, TriggerSuppression.shared.isPaused)
        set(\.shelfCount, FilesShelfStore.shared.items.count)
    }

    /// One visible clock. Recording time changes every second, but expiry,
    /// shelf, AX and audio status use the five-second backstop. A genuine
    /// state change still triggers an immediate full read via the publishers.
    nonisolated static func needsFullRead(recording: Bool, last: TimeInterval, now: TimeInterval) -> Bool {
        !recording || now - last >= 5 || now < last
    }

    func tick() {
        if Self.needsFullRead(recording: recording, last: lastFullRead, now: ProcessInfo.processInfo.systemUptime) {
            refresh()
            return
        }
        #if DEBUG || AOM_INTERNAL_PREVIEWS
        if Self.livePreview { return }
        #endif
        set(\.recordingElapsed, ScreenRecordingService.shared.elapsedSeconds)
    }

    #if DEBUG || AOM_INTERNAL_PREVIEWS
    static var livePreview: Bool {
        PresetManager.isUIPreview && ProcessInfo.processInfo.arguments.contains("--aom-preview-menu-live")
    }
    #endif

    private func set<Value: Equatable>(_ key: ReferenceWritableKeyPath<AOMMenuBarPanelModel, Value>, _ value: Value) {
        if self[keyPath: key] != value { self[keyPath: key] = value }
    }

    func stopRecording() {
        Task { _ = try? await ScreenRecordingService.shared.stopRecording(); refresh() }
    }

    /// "Until 15:45", as a sentence of its own.
    var keepAwakeWords: String? { keepAwakeRemaining.map { $0.prefix(1).uppercased() + $0.dropFirst() } }

    /// Anything running that the panel lists on top.
    var hasActiveSessions: Bool { micMuted || recording || keepAwake }

    func keepAwakeHour() {
        let service = KeepAwakeService.shared
        if !service.isActive { _ = service.start(minutes: 60, keepDisplay: false) }
        refresh()
    }

    func toggleEngine() { appState?.toggleGlobalEnabled(); refresh() }
    func toggleSnapping() {
        if let appState { appState.setSnappingEnabled(!appState.currentPreset.snappingEnabled) }
        refresh()
    }
    func setClipboardSaving(_ enabled: Bool) {
        let id = enabled ? "clipboard.resume" : "clipboard.pause"
        guard appState?.globalEnabled == true,
              let change = AOMFeatureMenus.clipboard().first(where: { $0.id == id }) else { return }
        change.run()
        refresh()
    }
    func unmuteMic() { if MicMuteController.shared.isMuted { MicMuteController.shared.setMuted(false) }; refresh() }
    func stopAwake() { KeepAwakeService.shared.stop(); refresh() }
}

struct AOMMenuBarPanel: View {
    @ObservedObject var model: AOMMenuBarPanelModel
    let actions: AOMMenuBarPanelActions
    /// 9.0-c: the page the clicked icon opens (Now for AOM's own icon).
    var startPage: AOMPanelPage = .now
    /// Its own state and the timers; the pages follow what they show. 9.2
    /// (re-review 04-18): a battery reading or a copy built the whole panel
    /// again, with every quick command on any page.
    @ObservedObject private var timers = AOMTimers.shared

    /// The same actions power the live panel, the editor and the read-only
    /// layout preview. No status is inferred from a pinned command's title.
    var body: some View {
        AOMPanelPagesView(
            model: model, actions: actions, page: startPage, quickActions: quickActions, sessions: liveSessions)
        .aomButtonDefaults()
        // 9.2.1: its window is clear, and 9.0's three pages had left the
        // panel's own glass behind: words and tiles stood on what was under it.
        .aomFloatingSurface(.panel, radius: AOMRadius.panel, systemGlass: true)
        #if DEBUG || AOM_INTERNAL_PREVIEWS
        .allowsHitTesting(!AOMMenuBarPanelModel.livePreview)
        .onAppear {
            if AOMMenuBarPanelModel.livePreview {
                AOMPreviewLayoutReport.note("Menu Bar Live", [
                    "sessions": liveSessions.map(\.id), "shelfCount": model.shelfCount,
                    "clipboard": AOMPanelClipboardState.current(model, .shared).detail
                ])
            }
        }
        #endif
        // A new model already reads status synchronously on every open.
        // A second read here used to repeat output probes, AX and expiry work.
        .onAppear { HardwareCareModel.shared.refreshBattery() }
        // 9.3.1: each row that comes or goes, not only the first and the last:
        // muting the mic during Keep Awake pushed the page's foot out of sight.
        .onChange(of: liveSessions.map(\.id)) { _, _ in actions.resized() }
        // 7.40: the paused line comes and goes with the master switch.
        .onChange(of: model.engineOn) { _, _ in actions.resized() }
        .onChange(of: model.clipboardIsEmpty) { _, _ in actions.resized() }
        // 7.30: only while something counts down or records (the timer used
        // to wake every 5 s with the panel open, and was rebuilt per redraw).
        // 7.42.2: each second while recording, so the clock under Stop and Save reads true.
        .aomEvery(model.recording ? 1 : 5, while: model.hasActiveSessions) { model.tick() }
    }

    /// 7.8 (ME-02): the person's own quick commands.
    private func quickActions() -> [AOMPanelQuickAction] {
        AOMStatusMenuStore.shared.panelCommands(panel: model).map { command in
            AOMPanelQuickAction(id: command.id, title: Self.shortTitle(command), symbol: command.symbol,
                                fullTitle: Self.actionDescription(command), isEnabled: command.isEnabled) {
                closeThen(after: AOMMenuBarPanelStyle.captureDelay) { command.run() }
            }
        }
    }

    /// The panel goes first, then `work`: on the next turn of the run loop for
    /// a window, or after a delay for another floating panel, the launcher or
    /// a capture. 8.14: one helper for what eight places wrote out, with four
    /// different delays (none, 0.08, 0.1 and 0.15 s) for the same job.
    private func closeThen(after delay: TimeInterval? = nil, _ work: @escaping () -> Void) {
        actions.close()
        if let delay {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    /// One word or two under a quick action's symbol, so four fit.
    static func shortTitle(_ command: AOMMenuCommand) -> String {
        switch command.id {
        case "qa.captureArea": return "Area"
        case "qa.clipboardHistory": return "History"
        case "clip.pause": return command.compactTitle ?? "Collect Copies"
        case "qa.captureWindow": return "Window"
        case "qa.recordScreen": return command.title == "Stop Recording" ? "Stop & Save" : "Record"
        case "qa.muteMicrophone": return command.title == "Unmute Microphone" ? "Unmute" : "Mute Mic"
        case "focus.awake": return "Keep Awake"
        case "qa.dropShelf": return "Shelf"
        case "bar.revealAll": return command.title == "Set Up Icon Hiding" ? "Set Up Hiding" : "Show All"
        default: return command.title
        }
    }

    static func actionDescription(_ command: AOMMenuCommand) -> String {
        if command.id == "clip.pause" && !command.isEnabled {
            return "Collect Copies unavailable. Check Save Copies in the AOM panel."
        }
        if command.id == "bar.revealAll", shortTitle(command) == "Show All" {
            return "Show All, including Always Hidden icons"
        }
        return command.title
    }

    /// 7.42.2: in the menu bar's order — recording, a muted mic, Focus —
    /// then Keep Awake. The first one's way out leads (Stop and Save).
    private var liveSessions: [AOMPanelSession] {
        var sessions: [AOMPanelSession] = []
        if model.recording {
            let time = AOMIslandModel.clock(model.recordingElapsed)
            sessions.append(.init(id: "rec", symbol: model.recordingPaused ? "pause.circle.fill" : "record.circle",
                                  title: model.recordingPaused ? "Recording paused" : "Recording the screen",
                                  detail: time, tint: .red, stopLabel: "Stop and Save", onStop: model.stopRecording))
        }
        if model.micMuted {
            sessions.append(.init(id: "mic", symbol: "mic.slash.fill", title: "Microphone muted", detail: "Every app hears silence",
                                  tint: .red, stopLabel: "Unmute", onStop: model.unmuteMic))
        }
        for timer in timers.timers.prefix(3) {
            sessions.append(.init(id: "timer." + timer.id.uuidString, symbol: "timer", title: timer.title, detail: "",
                                  tint: .amber, stopLabel: "Cancel", onStop: { AOMTimers.shared.cancel(timer.id) },
                                  live: { AOMIslandModel.clock(Int(timer.remaining(at: $0).rounded(.up))) + (timer.isPaused ? ", paused" : " left") }))
        }
        if model.keepAwake {
            sessions.append(.init(id: "awake", symbol: "cup.and.saucer.fill", title: "Keep Awake",
                                  detail: model.keepAwakeWords ?? "Until turned off", tint: .green,
                                  stopLabel: "Turn Off", onStop: model.stopAwake))
        }
        return sessions
    }
}

/// 7.36 (docs/AOM-7.33-Redesign-Spec-KO.md §16): a panel tile says which of
/// three things holds it — getting ready, running, or waiting for a
/// permission — in different words, never one shared "Off".
enum AOMPanelTileState {
    static func snap(engineOn: Bool, trusted: Bool, on: Bool, areas: Int = 1, listening: Bool = true) -> String {
        if !trusted { return "Needs Accessibility" }
        if !engineOn { return "AOM paused" }
        guard on else { return "Off" }
        // 7.53.7 (A02): on, but nothing to snap to, or nobody listening.
        if areas == 0 { return "No area enabled" }
        return listening ? "On" : "Not listening"
    }

    static func clipboard(on: Bool, loading: Bool, locked: Bool, expiring: Int, engineOn: Bool = true, saved: Int = 0) -> String {
        // 7.40.2: AOM paused stops collecting, whatever Clipboard's own switch says.
        if !engineOn { return "Paused with AOM" }
        if locked { return "Locked, Try Again" }
        if loading { return "Getting ready" }
        if !on { return "Paused" }
        // 8.3 (UI pass; Paste and Maccy lead with the history itself): the
        // switch already says it saves; the line says what it holds.
        if expiring > 0 { return "\(expiring) expire in 1 h" }
        return saved > 0 ? "\(saved.formatted()) saved" : "No copies yet"
    }
}

/// The archive can be unavailable even when the module's pause is off.
/// A retry is an explicit user action, never a side effect of rendering.
struct AOMPanelClipboardState: Equatable {
    enum Control: Equatable { case toggle, retry, settings, waiting, pausedWithAOM }
    let isSaving: Bool
    let control: Control
    let detail: String
    /// The history is on and can't be saved: locked or unreadable. Off,
    /// paused or still opening is no problem.
    let hasProblem: Bool

    /// What the tile shows now: saving, paused, locked or unreadable.
    @MainActor static func current(_ model: AOMMenuBarPanelModel, _ clipboard: ClipboardStore) -> AOMPanelClipboardState {
        #if DEBUG || AOM_INTERNAL_PREVIEWS
        if AOMMenuBarPanelModel.livePreview {
            return .init(status: .unreadable, enabled: true, loading: false, expiring: 0)
        }
        #endif
        let status = ClipboardSavingStatus.resolve(engineOn: model.engineOn, enabled: clipboard.settings.enabled,
                                                   paused: clipboard.paused, resumesSoon: clipboard.pauseRemainingSeconds > 0,
                                                   loading: clipboard.isLoading, storage: clipboard.storageStatus)
        return .init(status: status, enabled: clipboard.settings.enabled,
                     loading: clipboard.isLoading, expiring: model.clipboardExpiring, saved: clipboard.entries.count)
    }

    init(status: ClipboardSavingStatus, enabled: Bool, loading: Bool, expiring: Int, saved: Int = 0) {
        isSaving = enabled && status.isSaving && !loading
        hasProblem = enabled && (status == .unreadable || (status == .locked && !loading))
        if !enabled {
            control = .settings
            detail = "History off"
            return
        }
        switch status {
        case .pausedWithAOM:
            control = .pausedWithAOM
            detail = status.tileStatus
        case .historyOff:
            control = .settings
            detail = "History off"
        case .unreadable:
            control = .settings
            detail = "History unreadable"
        case .locked where !loading:
            control = .retry
            detail = "History locked"
        case .locked, .loading:
            control = .waiting
            detail = "Unlocking history"
        case .paused:
            control = loading ? .waiting : .toggle
            detail = loading ? "Unlocking history" : status.tileStatus
        case .saving:
            control = loading ? .waiting : .toggle
            detail = AOMPanelTileState.clipboard(on: true, loading: loading, locked: false, expiring: expiring, saved: saved)
        }
    }
}
