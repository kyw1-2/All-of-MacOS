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
    @Published var hudMode = HUDFeedbackMode.failuresOnly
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
    /// One immutable display source and a single publication per read, not
    /// five changes that can expose a new output with the previous level.
    struct Sound: Equatable {
        typealias Device = AOMMenuBarCraftPanel.SoundStrip.Device
        struct Stamp: Equatable {
            let device: AudioOutputDevice
            let generation: UInt64

            func accepts(_ live: AudioOutputTarget?, generation: UInt64) -> Bool {
                self.generation == generation && live?.matches(device) == true
            }
        }

        let choices: [Device]
        let stamp: Stamp?
        let reading: AudioOutputReadback
        var volume: Double?

        init(devices: [AudioOutputDevice] = [], current: AudioOutputDevice? = nil,
             generation: UInt64 = 0, reading: AudioOutputReadback = AudioOutputReadback()) {
            let byUID = Dictionary(grouping: devices, by: \.uid)
            choices = devices.compactMap { device in
                guard !device.uid.isEmpty, byUID[device.uid]?.count == 1 else { return nil }
                return Device(id: device.uid, name: device.name, handle: device.id)
            }
            if let current, !current.uid.isEmpty, byUID[current.uid] == [current] {
                stamp = Stamp(device: current, generation: generation)
                self.reading = reading
                volume = reading.adjustable ? reading.percent.map { $0 / 100 } : nil
            } else {
                stamp = nil
                self.reading = AudioOutputReadback()
            }
        }

        var needsRead: Bool { stamp == nil || reading.writable && reading.percent == nil }
        var levelNote: String {
            if stamp == nil { return "Output unavailable" }
            return needsRead ? "Level unavailable" : "Set volume on the device"
        }
    }

    @Published private(set) var sound = Sound()
    @Published private(set) var switching = false
    @Published private(set) var muting = false
    private var volumeDragTarget: Sound.Stamp?
    private var volumeRevision: UInt64 = 0
    @Published var volumeIssue: String?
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
            let demo = AudioOutputDevice(id: 1, uid: "fixture", name: "스튜디오 모니터용 오디오 인터페이스")
            set(\.sound, Sound(devices: [demo], current: demo,
                               reading: AudioOutputReadback(level: 0.62, mute: false, writable: true)))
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
        set(\.hudMode, HUDPreferences.read().mode)
        set(\.micMuted, MicMuteController.shared.isMuted)
        set(\.recording, ScreenRecordingService.shared.isRecording)
        set(\.recordingElapsed, ScreenRecordingService.shared.elapsedSeconds)
        set(\.recordingPaused, ScreenRecordingService.shared.isPaused)
        set(\.triggersPaused, TriggerSuppression.shared.isPaused)
        set(\.shelfCount, FilesShelfStore.shared.items.count)
        refreshSound()
    }

    #if DEBUG || AOM_INTERNAL_PREVIEWS
    static var livePreview: Bool {
        PresetManager.isUIPreview && ProcessInfo.processInfo.arguments.contains("--aom-preview-menu-live")
    }
    #endif

    func refreshSound() {
        let generation = AudioOutputService.outputRouteGeneration
        let devices = AudioOutputService.devices()
        let current = AudioOutputService.currentDeviceID()
        let candidate = devices.first { $0.id == current }
        let reading = candidate.flatMap(AudioOutputReadback.measured)
        let confirmed = generation == AudioOutputService.outputRouteGeneration && reading != nil
        var next = Sound(devices: devices, current: confirmed ? candidate : nil, generation: generation,
                         reading: reading ?? AudioOutputReadback())
        if let drag = volumeDragTarget, drag == next.stamp, next.reading.adjustable {
            next.volume = sound.volume
        }
        set(\.sound, next)
    }

    var outputName: String {
        guard let active = sound.choices.first(where: { $0.id == sound.stamp?.device.uid }) else { return "System Output" }
        return Self.outputLabel(active, among: sound.choices)
    }

    /// 7.53.8 (A32): the switch's own answer is used. While it runs the
    /// panel says so; if it doesn't take, it names the output still in use.
    @Published var outputNote: String?

    func selectOutput(_ device: Sound.Device, from displayed: Sound) {
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests, !switching, !muting,
              device.id != displayed.stamp?.device.uid else { return }
        guard let source = displayed.stamp, source == sound.stamp,
              source.accepts(AudioOutputTarget.current, generation: AudioOutputService.outputRouteGeneration),
              displayed.choices.contains(device), sound.choices.contains(device) else {
            refreshSound()
            outputNote = "Outputs changed. Choose again."
            return
        }
        let label = Self.outputLabel(device, among: displayed.choices)
        volumeRevision &+= 1
        switching = true
        volumeIssue = nil
        outputNote = "Switching to \(label)…"
        AudioOutputService.shared.select(name: device.name, uid: device.id) { [weak self] ok in
            DispatchQueue.main.async {
                guard let self else { return }
                self.refreshSound()
                self.switching = false
                if self.sound.stamp == nil {
                    self.outputNote = "Couldn’t confirm the current output. Read it again."
                } else {
                    self.outputNote = ok && self.sound.stamp?.device.uid == device.id ? nil
                        : Self.switchFailedNote(label, still: self.outputName)
                }
            }
        }
    }

    /// Pure: two outputs with one name are told apart by their place.
    static func outputLabel(_ device: AOMMenuBarCraftPanel.SoundStrip.Device,
                            among devices: [AOMMenuBarCraftPanel.SoundStrip.Device]) -> String {
        let label = device.name.isEmpty ? "Output" : device.name
        let twins = devices.filter { $0.name == device.name }
        guard twins.count > 1, twins.contains(device) else { return label }
        // Enumeration order can change while a menu is open.
        let number = twins.lazy.filter { $0.id < device.id }.count + 1
        return "\(label) (\(number))"
    }

    static func switchFailedNote(_ label: String, still current: String) -> String {
        "Couldn’t switch to \(label). Still on \(current); try again or open the Mixer."
    }

    /// The panel uses the same hardware, DDC or software fader it displays.
    /// The device in the original view and the drag must both still match.
    func beginVolumeDrag(_ source: Sound.Stamp?) {
        if volumeDragTarget == nil { volumeDragTarget = source }
    }

    func setVolume(_ level: Double, from source: Sound.Stamp?) {
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests, !muting, !switching,
              level.isFinite, (0...1).contains(level) else { return }
        guard let source, source == sound.stamp, sound.reading.adjustable,
              let live = AudioOutputTarget.current,
              source.accepts(live, generation: AudioOutputService.outputRouteGeneration),
              Self.volumeDrag(pinned: volumeDragTarget?.device.uid, current: live.uid) == .write(pin: live.uid),
              volumeDragTarget == nil || volumeDragTarget == source else {
            volumeIssue = "The output changed. Release the slider and try again."
            refreshSound()
            return
        }
        volumeRevision &+= 1
        let revision = volumeRevision
        if sound.volume != level { sound.volume = level }
        AudioOutputService.shared.setVolume(percent: level * 100, expected: source.device) { [weak self] ok in
            guard let self, self.volumeRevision == revision else { return }
            self.volumeIssue = ok ? nil : "Volume wasn’t confirmed. Check the selected output."
            if !ok || self.volumeDragTarget == nil { self.refreshSound() }
        }
    }

    func endVolumeDrag() {
        volumeDragTarget = nil
        refreshSound()
    }

    func cancelVolumeDrag() { volumeDragTarget = nil }

    enum VolumeDrag: Equatable { case write(pin: String), stop }

    /// Pure (A31): the first input pins the current output; later inputs
    /// write only while that same output is current.
    static func volumeDrag(pinned: String?, current: String?) -> VolumeDrag {
        guard let current, !current.isEmpty else { return .stop }
        guard let pinned else { return .write(pin: current) }
        return pinned == current ? .write(pin: pinned) : .stop
    }

    func toggleMute(from displayed: Sound) {
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests, !switching, !muting else { return }
        guard let source = displayed.stamp, source == sound.stamp,
              let shown = AudioMuteIntent(source.device, reading: displayed.reading),
              shown.accepts(sound.stamp?.device, reading: sound.reading, read: AudioOutputReadback.measured),
              source.accepts(AudioOutputTarget.current, generation: AudioOutputService.outputRouteGeneration) else {
            refreshSound()
            volumeIssue = "Output or mute changed. Check the updated status and try again."
            return
        }
        volumeRevision &+= 1
        muting = true
        AudioOutputService.shared.toggleOutputMute(expected: source.device) { [weak self] ok in
            guard let self else { return }
            self.muting = false
            self.volumeIssue = ok ? nil : "Mute wasn’t confirmed. Check the output or set a level."
            self.refreshSound()
        }
    }

    func retrySound() {
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests, !switching, !muting else { return }
        outputNote = nil
        volumeIssue = nil
        refreshSound()
    }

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
    func setAppAudio(_ enabled: Bool) {
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests else { return }
        if #available(macOS 14.2, *), AppAudioEngine.shared.isEnabled != enabled {
            AppAudioEngine.shared.isEnabled = enabled
        }
        refresh()
    }
    func toggleHUD() {
        let mode = HUDPreferences.toggleQuickMode()
        set(\.hudMode, mode)
        if mode == .off { GestureHUD.shared.dismiss() }
    }
    func unmuteMic() { if MicMuteController.shared.isMuted { MicMuteModule.toggleMute() }; refresh() }
    func stopAwake() { KeepAwakeService.shared.stop(); refresh() }
}

struct AOMMenuBarPanel: View {
    @ObservedObject var model: AOMMenuBarPanelModel
    let actions: AOMMenuBarPanelActions
    /// 6.10: the battery line (AlDente's menu bar controls).
    @ObservedObject private var battery = HardwareCareModel.shared

    /// 6.8 (6.7 report §5): the first three quick actions of the user's own
    /// Workspace order (Customize Workspace), labelled — not a fixed six.
    @ObservedObject private var layout = AOMWorkspaceLayout.shared
    /// 7.8 (ME-02): the person's own quick commands and how many a row.
    @ObservedObject private var menuStore = AOMStatusMenuStore.shared
    /// 7.24: the recent copies strip.
    @ObservedObject private var clipboard = ClipboardStore.shared
    // Re-evaluate the lock label and search results immediately when privacy changes.
    @ObservedObject private var clipboardPreferences = ClipboardPreferences.shared
    @ObservedObject private var hotKeys = GlobalHotKeyManager.shared
    @AppStorage(AOMMenuBarStatus.pinnedKey) private var statsPin = AOMMenuBarStatus.Pinned.none.rawValue
    @AppStorage(MenuBarWeather.combinedKey) private var weatherPinned = false
    /// 8.11 (U-02): Display Warmth as a tool row.
    @ObservedObject private var warmth = DisplayWarmthController.shared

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
                    actions.close()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { command.run() }
                }
            },
            // 7.24: four across by default (the spec's cross-tool four).
            quickPerRow: menuStore.layout.effectivePanelColumns,
            launcherShortcutText: hotKeys.registeredLauncher?.displayString,
            sound: soundStrip,
            // 7.42.2 (menu bar report): the shelf is the second pinned row.
            shelf: .init(count: model.shelfCount) {
                actions.close()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { FilesShelfPanelController.shared.show() }
            },
            recentClips: recentClips,
            idleChips: [
                .init(id: "awake", title: "Awake 1 h", symbol: "cup.and.saucer", run: model.keepAwakeHour),
            ],
            search: { AOMMenuBarPanelSearch.results(for: $0, close: actions.close) },
            onToggleMaster: model.toggleEngine,
            onOpenLauncher: { query in
                actions.close()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { actions.openLauncher(query) }
            },
            onOpenMainWindow: { actions.close(); actions.openWindow() },
            onOpenSettings: { actions.close(); actions.openSettings() },
            onShowClassicMenu: actions.showAllCommands,
            onEditMenu: {
                actions.close()
                DispatchQueue.main.async { AOMMenuEditorNavigation.open(target: .panel) }
            },
            onArrangeIcons: {
                actions.close()
                DispatchQueue.main.async { MenuBarNavigation.open(tab: .layout) }
            },
            onSetupStats: {
                actions.close()
                DispatchQueue.main.async { AOMSetupRoute.stats.open() }
            },
            accessory: panelAccessory,
            onCommand: { command in
                // A capture or a window starts after the panel is gone.
                if command.closesPanel {
                    actions.close()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { command.run() }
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

    /// Additional readings. The stats rows mirror the status item's
    /// existing sample when a reading was chosen; no panel-only monitor.
    private var panelAccessory: AnyView? {
        let showsBattery = battery.power?.percent != nil
        let showsCalendar = PanelCalendar.isEnabled
        let showsStats = !weatherPinned && AOMMenuBarStatus.Pinned(rawValue: statsPin)?.isStat == true
        guard showsStats || showsBattery || showsCalendar else { return nil }
        return AnyView(VStack(spacing: AOMSpace.x2) {
            if showsStats { AOMPanelStatsReadout() }
            if showsBattery { batteryRow }
            if showsCalendar {
                PanelCalendarCard(onOpenSchedule: {
                    actions.close()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { AOMLauncherController.shared.show(route: .schedule) }
                })
            }
        })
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

    private var soundStrip: AOMMenuBarCraftPanel.SoundStrip {
        var available = false
        var appAudioOn = false
        if #available(macOS 14.2, *) { available = true; appAudioOn = model.appAudio }
        let displayed = model.sound
        return .init(deviceName: model.outputName, devices: displayed.choices, currentDeviceID: displayed.stamp?.device.uid,
                     volume: displayed.volume, muted: displayed.reading.muted == true,
                     canMute: displayed.reading.muted != nil, levelNote: displayed.levelNote,
                     needsRead: displayed.needsRead, busy: model.switching || model.muting,
                     appAudioOn: appAudioOn, appAudioAvailable: available,
                     onSelectDevice: { model.selectOutput($0, from: displayed) },
                     onVolume: { model.setVolume($0, from: displayed.stamp) },
                     onToggleMute: { model.toggleMute(from: displayed) },
                     onToggleAppAudio: model.setAppAudio, onRead: model.retrySound,
                     onOpenMixer: {
                         actions.close()
                         DispatchQueue.main.async {
                             guard let app = AppDelegate.current?.appState else { return }
                             WorkspaceEntryPolicy.audioMixer(in: app)
                             AppDelegate.current?.showMainWindow()
                         }
                     },
                     onVolumeBegan: { model.beginVolumeDrag(displayed.stamp) },
                     onVolumeEnded: model.endVolumeDrag, onVolumeCancelled: model.cancelVolumeDrag,
                     volumeIssue: model.volumeIssue,
                     outputNote: model.outputNote)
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

    /// 7.67 (redesign P1): three switches. Capture's modes are quick
    /// actions and found by the search — a tile of their own showed Capture
    /// twice. App Audio lives in the sound strip and Keep Awake in the
    /// chips and live sessions (7.24); no Mute Mic tile (7.14, the user's
    /// request) — a mute started elsewhere shows as a live session.
    private var tiles: [AOMMenuBarCraftPanel.ToggleTile] {
        [clipboardTile, snapTile, warmthTile,
         .init(id: "hud", title: "On-screen feedback", subtitle: model.hudMode.title, symbol: "rectangle.on.rectangle",
               tint: AOMModule.automation.hue, isOn: model.hudMode != .off, onToggle: model.toggleHUD)]
    }

    /// 8.11 (spec U-02): the round button turns Night on or everything
    /// off; the name opens Off, Warm, Night and the night window.
    private var warmthTile: AOMMenuBarCraftPanel.ToggleTile {
        let controller = warmth
        let choices: [AOMFeatureCommand] = [
            .init(id: "warmth.off", title: "Off", symbol: "sun.max") { controller.choose(DisplayWarmth.neutralKelvin) },
            .init(id: "warmth.warm", title: "Warm (4500 K)", symbol: "sun.horizon") { controller.choose(DisplayWarmth.warmKelvin) },
            .init(id: "warmth.night", title: "Night (2700 K)", symbol: "moon") { controller.choose(DisplayWarmth.nightKelvin) },
            .init(id: "warmth.schedule",
                  title: controller.schedule.enabled ? "Turn Off Night Schedule" : "Night from 20:00 to 07:00",
                  symbol: "clock") { controller.setScheduleEnabled(!controller.schedule.enabled) },
        ]
        return AOMMenuBarCraftPanel.ToggleTile(
            id: "warmth", title: "Warmth", subtitle: controller.statusText(),
            symbol: controller.isActive ? "sun.horizon.fill" : "sun.horizon", tint: AOMColor.warning,
            isOn: controller.isActive,
            onToggle: { controller.toggleQuick() },
            menu: choices)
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

    private var batteryRow: some View {
        let power = battery.power
        return HStack(spacing: 10) {
            // 7.43.1: the panel's one mark shape.
            AOMMenuBarPanelMark(symbol: power?.isCharging == true ? "battery.100percent.bolt" : "battery.75percent",
                                glyph: battery.dischargeTarget != nil ? AOMColor.warning : AOMColor.success)
            VStack(alignment: .leading, spacing: 0) {
                Text(power?.percent.map { "Battery \($0)%" } ?? "Battery").font(AOMFont.body.weight(.medium))
                Text(BatteryCareSection.stateLine(power: power, limit: battery.nativeLimit, discharging: battery.dischargeTarget,
                                                  topUp: battery.topUpRestore != nil))
                    .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide).lineLimit(1)
            }
            Spacer(minLength: 0)
            Menu {
                // Below 80 % macOS can only charge to 80 %: say so (review 7.11).
                Button("Hold Here") { battery.holdHere { GestureHUD.shared.show(title: "Battery", detail: $0) } }
                Button("Top Up to 100%") { battery.topUp() }.disabled(!battery.canTopUp)
                Divider()
                ForEach(HardwareCareModel.limits, id: \.self) { limit in
                    Toggle("Limit \(limit)%", isOn: Binding(get: { battery.nativeLimit == limit },
                                                           set: { _ in battery.setLimit(limit) }))
                }
                Button("No Limit") { battery.setLimit(nil) }
                Divider()
                if battery.dischargeTarget != nil {
                    Button("Stop Discharge") { battery.stopDischarge() }
                } else {
                    ForEach([80, 60], id: \.self) { target in
                        Button("Discharge to \(target)%") { battery.discharge(to: target) }
                    }
                }
            } label: { Text(battery.nativeLimit.map { "\($0)%" } ?? "No limit").font(AOMFont.caption) }
            .menuStyle(.borderlessButton).fixedSize()
        }
        .padding(.horizontal, 10)
        .frame(height: 42)
        // 7.40: the same group surface as the panel's other groups (it was its own 60 % surface).
        .background(AOMMenuBarPanelStyle.groupFill, in: AOMMenuBarPanelStyle.group)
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
