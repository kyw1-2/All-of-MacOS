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
    /// 6.8: the panel's height changed (a session row came or went).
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
    private var updates = Set<AnyCancellable>()
    @Published var accessibilityTrusted = true
    let appState: AppState?

    init(appState: AppState?) {
        self.appState = appState
        refresh()
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests else { return }
        // No idle poll: update the live controls on transitions only, after
        // @Published has committed the new value. Coalesce a batch of changes.
        var sources: [AnyPublisher<Void, Never>] = [
            MicMuteController.shared.$isMuted.removeDuplicates().dropFirst().map { _ in () }.eraseToAnyPublisher(),
            ScreenRecordingService.shared.$isRecording.removeDuplicates().dropFirst().map { _ in () }.eraseToAnyPublisher(),
            ScreenRecordingService.shared.$isPaused.removeDuplicates().dropFirst().map { _ in () }.eraseToAnyPublisher(),
            KeepAwakeService.shared.$current.dropFirst().map { _ in () }.eraseToAnyPublisher()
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
        set(\.accessibilityTrusted, AXIsProcessTrusted())
        if #available(macOS 14.2, *) { set(\.appAudio, AppAudioEngine.shared.isEnabled) }
        let awake = KeepAwakeService.shared
        set(\.keepAwake, awake.isActive)
        set(\.keepAwakeRemaining, awake.isActive ? awake.remainingDescription : nil)
        set(\.keepAwakeMinutesLeft, awake.isActive ? awake.endsAt.map { max(1, Int(($0.timeIntervalSinceNow / 60).rounded(.up))) } : nil)
        set(\.micMuted, MicMuteController.shared.isMuted)
        set(\.recording, ScreenRecordingService.shared.isRecording)
        set(\.recordingElapsed, ScreenRecordingService.shared.elapsedSeconds)
        set(\.recordingPaused, ScreenRecordingService.shared.isPaused)
        set(\.triggersPaused, TriggerSuppression.shared.isPaused)
        set(\.shelfCount, FilesShelfStore.shared.items.count)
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
    func unmuteMic() { if MicMuteController.shared.isMuted { MicMuteModule.toggleMute() }; refresh() }
    func stopAwake() { KeepAwakeService.shared.stop(); refresh() }
}

struct AOMMenuBarPanel: View {
    @ObservedObject var model: AOMMenuBarPanelModel
    let actions: AOMMenuBarPanelActions
    /// 6.10: the battery line (AlDente's menu bar controls).
    @ObservedObject private var battery = HardwareCareModel.shared

    /// 7.8 (ME-02): the person's own quick commands and how many a row.
    @ObservedObject private var menuStore = AOMStatusMenuStore.shared
    /// 7.24: the recent copies strip.
    @ObservedObject private var clipboard = ClipboardStore.shared
    // Re-evaluate the lock label and search results immediately when privacy changes.
    @ObservedObject private var clipboardPreferences = ClipboardPreferences.shared
    @ObservedObject private var hotKeys = GlobalHotKeyManager.shared

    /// The same actions power the live panel, the editor and the read-only
    /// layout preview. No status is inferred from a pinned command's title.
    var body: some View {
        AOMMenuBarCraftPanel(
            isEngineRunning: model.engineOn,
            triggersPaused: model.triggersPaused,
            liveSessions: liveSessions,
            toggles: tiles,
            quickActions: menuStore.panelCommands(panel: model).map { command in
                AOMMenuBarCraftPanel.QuickAction(id: command.id, title: Self.shortTitle(command), symbol: command.symbol,
                                                  fullTitle: Self.actionDescription(command), isEnabled: command.isEnabled) {
                    closeThen(after: AOMMenuBarPanelStyle.captureDelay) { command.run() }
                }
            },
            // 7.24: four across by default (the spec's cross-tool four).
            quickPerRow: menuStore.layout.effectivePanelColumns,
            launcherShortcutText: hotKeys.registeredLauncher?.displayString,
            // 8.13: the shelf is a tile only while it holds something; an
            // "Empty" tile took a row to say nothing (Quick Actions has Shelf).
            shelf: model.shelfCount > 0 ? .init(count: model.shelfCount) {
                closeThen(after: AOMMenuBarPanelStyle.panelDelay) { FilesShelfPanelController.shared.show() }
            } : nil,
            recentClips: recentClips,
            idleChips: [
                .init(id: "awake", title: "Awake 1 h", symbol: "cup.and.saucer", run: model.keepAwakeHour),
            ],
            search: { AOMMenuBarPanelSearch.results(for: $0, close: actions.close) },
            onToggleMaster: model.toggleEngine,
            onOpenLauncher: { query in
                closeThen(after: AOMMenuBarPanelStyle.panelDelay) { actions.openLauncher(query) }
            },
            onOpenMainWindow: { actions.close(); actions.openWindow() },
            onOpenSettings: { actions.close(); actions.openSettings() },
            onShowClassicMenu: actions.showAllCommands,
            onEditMenu: { closeThen { AOMMenuEditorNavigation.open(target: .panel) } },
            onArrangeIcons: { closeThen { MenuBarNavigation.open(tab: .layout) } },
            onSetupStats: { closeThen { AOMSetupRoute.stats.open() } },
            status: AnyView(AOMPanelStatusCard(onOpenSystemTools: {
                closeThen { AppDelegate.current?.showMainWindow(on: .tools) }
            })),
            accessory: panelAccessory,
            onCommand: { command in
                // A capture or a window starts after the panel is gone.
                if command.closesPanel {
                    closeThen(after: AOMMenuBarPanelStyle.captureDelay) { command.run() }
                } else {
                    command.run()
                    model.refresh()
                }
            },
            onResize: actions.resized)
        .aomButtonDefaults()
        #if DEBUG || AOM_INTERNAL_PREVIEWS
        .allowsHitTesting(!AOMMenuBarPanelModel.livePreview)
        .onAppear {
            if AOMMenuBarPanelModel.livePreview {
                AOMPreviewLayoutReport.note("Menu Bar Live", [
                    "sessions": liveSessions.map(\.id), "shelfCount": model.shelfCount,
                    "clipboard": clipboardState.detail
                ])
            }
        }
        #endif
        // A new model already reads status synchronously on every open.
        // A second read here used to repeat output probes, AX and expiry work.
        .onAppear { battery.refreshBattery() }
        .onChange(of: model.hasActiveSessions) { _, _ in DispatchQueue.main.async { actions.resized() } }
        // 7.40: the paused line comes and goes with the master switch.
        .onChange(of: model.engineOn) { _, _ in DispatchQueue.main.async { actions.resized() } }
        .onChange(of: clipboard.revision) { _, _ in
            model.clipboardExpiring = clipboard.expiringSoonCount(within: 3_600)
        }
        .onChange(of: clipboard.entries.isEmpty) { _, _ in DispatchQueue.main.async { actions.resized() } }
        // 7.30: only while something counts down or records (the timer used
        // to wake every 5 s with the panel open, and was rebuilt per redraw).
        // 7.42.2: each second while recording, so the clock under Stop and Save reads true.
        .aomEvery(model.recording ? 1 : 5, while: model.hasActiveSessions) { model.refresh() }
    }

    /// The calendar card, when the person turned it on. 8.13: the battery row
    /// and the pinned stats readout became the status card on top (the
    /// battery meter opens the same charging choices).
    private var panelAccessory: AnyView? {
        guard PanelCalendar.isEnabled else { return nil }
        return AnyView(PanelCalendarCard(onOpenSchedule: {
            closeThen(after: AOMMenuBarPanelStyle.panelDelay) { AOMLauncherController.shared.show(route: .schedule) }
        }))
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

    /// 7.24 (Paste): the last three copies; a click pastes into the app in
    /// front, ⌥-click only copies. Secrets show as a lock.
    private var recentClips: [AOMMenuBarCraftPanel.ClipSlot] {
        guard !clipboard.paused, clipboard.settings.enabled else { return [] }
        let rows = AOMMenuBarPanelClips.rows(clipboard.visibleEntries(), in: .recent) { ClipboardSecretDisplay.conceals($0) }
        return rows.map { entry, clip in
            let concealed = clip.concealed
            let ago = Self.ago(entry.lastCopiedAt)
            return .init(id: entry.id, title: concealed ? ClipboardSecretDisplay.rowLabel : entry.title.replacingOccurrences(of: "\n", with: " "),
                         detail: ago, symbol: Self.symbol(entry.kind), concealed: concealed,
                         onPaste: {
                             let copyOnly = NSEvent.modifierFlags.contains(.option)
                             AOMMenuBarPanelClips.paste(clip, copyOnly: copyOnly, closingPanel: true)
                         },
                         onCopy: { AOMMenuBarPanelClips.paste(clip, copyOnly: true) })
        }
    }

    static func symbol(_ kind: ClipboardEntry.Kind) -> String {
        switch kind {
        case .text: return "text.alignleft"
        case .link: return "link"
        case .image: return "photo"
        case .file: return "doc"
        case .color: return "paintpalette"
        }
    }

    static func ago(_ date: Date, now: Date = Date()) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "now" }
        if seconds < 3_600 { return "\(Int(seconds / 60)) min" }
        if seconds < 86_400 { return "\(Int(seconds / 3_600)) h" }
        return "\(Int(seconds / 86_400)) d"
    }

    /// 7.42.2: in the menu bar's order — recording, a muted mic, Focus —
    /// then Keep Awake. The first one's way out leads (Stop and Save).
    private var liveSessions: [AOMMenuBarCraftPanel.LiveSession] {
        var sessions: [AOMMenuBarCraftPanel.LiveSession] = []
        if model.recording {
            let time = String(format: "%02d:%02d", model.recordingElapsed / 60, model.recordingElapsed % 60)
            sessions.append(.init(id: "rec", symbol: model.recordingPaused ? "pause.circle.fill" : "record.circle",
                                  title: model.recordingPaused ? "Recording paused" : "Recording the screen",
                                  detail: time, tint: AOMColor.recording, stopLabel: "Stop and Save", onStop: model.stopRecording))
        }
        if model.micMuted {
            sessions.append(.init(id: "mic", symbol: "mic.slash.fill", title: "Microphone muted", detail: "Every app hears silence",
                                  tint: AOMColor.recording, stopLabel: "Unmute", onStop: model.unmuteMic))
        }
        if model.keepAwake {
            sessions.append(.init(id: "awake", symbol: "cup.and.saucer.fill", title: "Keep Awake",
                                  detail: model.keepAwakeRemaining ?? "Until turned off", tint: AOMModule.focus.hue,
                                  stopLabel: "Turn Off", onStop: model.stopAwake))
        }
        return sessions
    }

    /// 8.13 (the owner: "still scattered, not features it needs"): the two
    /// switches people use every day. Warmth lives in Displays (All Commands)
    /// and the panel's search, On-Screen Feedback in All Commands and
    /// Settings; Capture's modes are quick actions; App Audio and the volume are on
    /// the Audio page and the menu bar's own Sound control (8.15); Keep Awake and a muted mic show as live sessions.
    private var tiles: [AOMMenuBarCraftPanel.ToggleTile] {
        [clipboardTile, snapTile]
    }

    private var snapTile: AOMMenuBarCraftPanel.ToggleTile {
        let available = model.engineOn && model.accessibilityTrusted
        let settings: AOMFeatureCommand?
        if model.accessibilityTrusted {
            settings = nil
        } else {
            settings = AOMFeatureCommand(id: "snap.permission", title: "Settings…", symbol: "gearshape", closesPanel: true) {
                _ = AOMPermission.accessibility.openSettings()
            }
        }
        let toggle: (() -> Void)?
        if available {
            toggle = { model.toggleSnapping() }
        } else {
            toggle = nil
        }
        let detail = AOMPanelTileState.snap(engineOn: model.engineOn, trusted: model.accessibilityTrusted, on: model.snapping,
                                            areas: model.snapAreas, listening: model.snapListening)
        return AOMMenuBarCraftPanel.ToggleTile(
            id: "snap", title: "Drag to Snap", subtitle: detail,
            symbol: "rectangle.split.2x2", tint: AOMModule.tiling.hue,
            isOn: available && model.snapping, onToggle: toggle, primary: settings)
    }

    private var clipboardState: AOMPanelClipboardState {
        #if DEBUG || AOM_INTERNAL_PREVIEWS
        if AOMMenuBarPanelModel.livePreview {
            return .init(status: .unreadable, enabled: true, loading: false, expiring: 0)
        }
        #endif
        let status = ClipboardSavingStatus.resolve(engineOn: model.engineOn, enabled: clipboard.settings.enabled,
                                                   paused: clipboard.paused,
            resumesSoon: clipboard.pauseRemainingSeconds > 0, loading: clipboard.isLoading, storage: clipboard.storageStatus)
        return .init(status: status, enabled: clipboard.settings.enabled,
                     loading: clipboard.isLoading, expiring: model.clipboardExpiring, saved: clipboard.entries.count)
    }

    private var clipboardTile: AOMMenuBarCraftPanel.ToggleTile {
        let state = clipboardState
        let primary: AOMFeatureCommand?
        switch state.control {
        case .retry:
            primary = .init(id: "clip.retry", title: "Retry", symbol: "arrow.clockwise") {
                Task { await ClipboardStore.shared.retrySavingNow() }
            }
        case .settings:
            primary = .init(id: "clip.settings", title: "Settings…", symbol: "gearshape", closesPanel: true) {
                AOMModuleSwitches.openSettings(.clipboard)
            }
        case .waiting, .pausedWithAOM, .toggle:
            primary = nil
        }
        // An unavailable archive can still be collecting in memory. Keep
        // Pause available there without presenting a misleading saving switch.
        let commands = AOMFeatureMenus.clipboard()
        let toggle: (() -> Void)?
        if state.control == .toggle {
            toggle = { model.setClipboardSaving(!state.isSaving) }
        } else {
            toggle = nil
        }
        return AOMMenuBarCraftPanel.ToggleTile(
            id: "clip", title: "Save Copies", subtitle: state.detail,
            symbol: "doc.on.clipboard", tint: AOMModule.clipboard.hue,
            isOn: state.isSaving, onToggle: toggle, menu: commands,
            primary: primary, pending: state.control == .waiting)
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
        return saved > 0 ? "\(saved.formatted()) saved" : "Nothing saved yet"
    }
}

/// The archive can be unavailable even when the module's pause is off.
/// A retry is an explicit user action, never a side effect of rendering.
struct AOMPanelClipboardState: Equatable {
    enum Control: Equatable { case toggle, retry, settings, waiting, pausedWithAOM }
    let isSaving: Bool
    let control: Control
    let detail: String

    init(status: ClipboardSavingStatus, enabled: Bool, loading: Bool, expiring: Int, saved: Int = 0) {
        isSaving = enabled && status.isSaving && !loading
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
