import AOMCore
import Combine
import SwiftUI
import AppKit
import CoreAudio
import UniformTypeIdentifiers

/// Device controls are searched independently of applications. Match every
/// word in the same group; never load a plug-in list just to search its name.
enum AudioDeviceGroup: CaseIterable, Hashable {
    case output, input, alerts, mic, headphones, effects, quiet

    private var keywords: String {
        switch self {
        case .output: "output tone equalizer eq balance airplay homepod magic boost preset processing effects 출력 음질 이퀄라이저 밸런스 에어플레이 홈팟 부스트 효과"
        case .input: "input device microphone mic volume level 입력 장치 마이크 음량 볼륨"
        case .alerts: "sound effects alerts system volume 소리 효과음 알림 시스템 음량"
        case .mic: "input microphone mute mic meetings shortcut push to talk auto mute hud menu bar 입력 마이크 음소거 단축키 회의 메뉴 막대"
        case .headphones: "output headphone eq equalizer curve autoeq preset import parametric file 헤드폰 이어폰 이퀄라이저 출력 프리셋 가져오기"
        case .effects: "output audio unit effects au plugin plug-in master chain 출력 오디오 유닛 효과 플러그인"
        case .quiet: "volume limit loud wake headphones unplug music app duck lower pause 음량 제한 큰 소리 뮤직 음악 줄이기"
        }
    }

    static func matching(_ query: String) -> [Self] {
        guard query.contains(where: { !$0.isWhitespace }) else { return allCases }
        return HangulLayoutConverter.found(query) { query in
            let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
            return allCases.filter { group in
                let names = group.keywords
                return terms.allSatisfy { names.localizedStandardContains($0) }
            }
        }
    }
}

/// A device task has its own place; global device search deliberately
/// ignores the chosen task, so a setting is never concealed by navigation.
enum AudioDeviceArea: String, CaseIterable, Identifiable {
    case system, sound, microphone, advanced
    var id: Self { self }
    var title: String {
        switch self {
        case .system: "Input & Alerts"
        case .sound: "Output Effects"
        case .microphone: "Mic & Listening Safety"
        case .advanced: "Headphone & Plug-ins"
        }
    }
    var symbol: String {
        switch self {
        case .system: "mic"
        case .sound: "slider.vertical.3"
        case .microphone: "speaker.slash"
        case .advanced: "headphones"
        }
    }
    var groups: [AudioDeviceGroup] {
        switch self {
        case .system: [.input, .alerts]
        case .sound: [.output]
        case .microphone: [.mic, .quiet]
        case .advanced: [.headphones, .effects]
        }
    }

    func visibleGroups(matching query: String) -> [AudioDeviceGroup] {
        query.contains(where: { !$0.isWhitespace }) ? AudioDeviceGroup.matching(query) : groups
    }
}

/// Keep microphone states that can affect a call visible outside the
/// dedicated setup page, without starting another hardware reader.
private struct AudioMicNotice: View {
    @ObservedObject private var mic = MicMuteController.shared
    @ObservedObject private var switches = AOMModuleSwitches.shared
    @State private var accessibilityTrusted = AOMPermissionCache.accessibilityTrusted
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            if mic.deviceName != nil && mic.canMute && mic.isMuted {
                AOMNotice(.warning, "Microphone is muted", detail: "Check the current microphone before joining or speaking in a call.") {
                    Button("Microphone controls", action: open)
                }
            }
            if switches.isOn(.micMute) && mic.pushToTalkEnabled && !accessibilityTrusted {
                AOMNotice(.warning, "Push to talk needs Accessibility", detail: "The setting is enabled, but it cannot work until macOS permits it.") {
                    Button("Microphone settings", action: open)
                }
            }
        }
        .aomPageLifecycle(minimumInterval: 5, onActivate: {
            if !PresetManager.isUIPreview { accessibilityTrusted = AXIsProcessTrusted() }
        })
    }
}

/// Select just the real alerts row in an isolated UI journey. The service
/// supplies a failed read there, without running a script or writing defaults.
private let previewAlertFailure: Bool = {
#if DEBUG || AOM_INTERNAL_PREVIEWS
    let args = ProcessInfo.processInfo.arguments
    return PresetManager.isUIPreview && args.contains("--aom-preview-journey") &&
        args.contains("--aom-preview-alert-unavailable")
#else
    return false
#endif
}()

/// The master is always the Mac's default output. The mixer and the device
/// settings share that instrument, not a single long scroll position.
struct AudioWorkspaceView: View {
    @StateObject private var updates = AudioMixerSurface(.shared, visible: false)
    private var service: AppAudioMixerService { updates.service }
    @Environment(\.aomReduceMotion) private var reduceMotion
    @State private var searchText = ""
    @State private var deviceSearch = previewAlertFailure ? "alerts" : ""
    @State private var deviceArea: AudioDeviceArea = .system
    @State private var masterEffectConfigured = false
    @State private var pageVisible = false
    @State private var metering = false
    @State private var expiry: TimeInterval = 0
    /// Reuse the existing preference; each pane retains its own filter.
    @AppStorage("AOMAudioDevicesShown") private var devicesShown = previewAlertFailure
    /// Confirmations for the page and its rows (design-3.4.0 b.5).
    @StateObject private var toast = AOMToastModel()
    @StateObject private var outputs = AudioWorkspaceOutputs()
    /// When the apps were last re-read on selecting the page.
    @State private var refreshClock = AOMRefreshClock()
    private static let refreshInterval: TimeInterval = 5
    /// D17/D18: the mixer on the left, the selected app's effects in a
    /// trailing inspector when the page has room for both.
    @AppStorage("AOMAudioInspector") private var showsInspector = true
    @State private var inspectorFits = false
    @State private var selectedBundleID: String?
    /// 7.66 (redesign P0): the apps as a table by default — app, output,
    /// volume, options in columns; Channels (7.34, SoundSource's strips) stays
    /// a saved choice, and falls back to the table when fewer than three fit.
    @AppStorage("AOMAudioChannels") private var prefersChannels = false
    /// 9.4 (U15): sound lines, the list or the channels. Empty until one is
    /// chosen. A saved layout takes priority over the default for the mixer.
    @AppStorage("AOMAudioLayout") private var savedLayout = ""
    @State private var availableWidth: CGFloat = 0

    @State private var findRequest = false

    private static let previewFlags: Set<String> = {
#if DEBUG || AOM_INTERNAL_PREVIEWS
        PresetManager.isUIPreview ? Set(ProcessInfo.processInfo.arguments) : []
#else
        []
#endif
    }()

    private var layout: AudioMixerLayout {
        if Self.previewFlags.contains("--aom-preview-audio-channels") { return .channels }
        if !Self.previewFlags.isDisjoint(with: ["--aom-preview-compact-audio", "--aom-preview-audio-effects"]) { return .rows }
        // Preserve the existing explicit sound-line CI journey.
        if Self.previewFlags.contains("--aom-preview-mix-on") { return .lines }
        return AudioMixerLayout.initial(saved: savedLayout, prefersChannels: prefersChannels)
    }

    private var layoutSelection: Binding<AudioMixerLayout> {
        Binding(get: { layout }, set: { choice in
            savedLayout = choice.rawValue
            prefersChannels = choice == .channels
        })
    }

    var body: some View {
        // One immutable listing feeds all three presentations. No application
        // filtering or sorting while working on device settings.
        let now = max(expiry, ProcessInfo.processInfo.systemUptime)
        let listing = devicesShown ? AudioMixerListing() : service.listedApps(matching: searchText, keeping: selectedBundleID, at: now)
        let visible = listing.all
        let ids = visible.map(\.bundleID)
        let needsLevels = service.soundEnabled && service.isSupported && visible.contains {
            $0.tapped && outputs.presentation(for: $0, enabled: true, airPlayEffects: service.airPlayProcessingEnabled).showsMeter
        }
        let selected = selectedBundleID.flatMap { id in visible.first { $0.bundleID == id } }
        let previewDetail = Self.previewFlags.contains("--aom-preview-audio-effects")
        let inspectorWidth = AOMSize.inspectorIdeal + AOMWorkbenchPolicy.dividerAllowance
        let whole = max(0, availableWidth - 2 * AOMSpace.pageMargin)
        // The lines need their width: the inspector gives way to them.
        let hasLines = layout == .lines && !devicesShown && service.isSupported && listing.count > 0
            && (availableWidth == 0 || whole >= AudioSoundLines.minimumWidth)
        let inspecting = !previewDetail && showsInspector && inspectorFits && service.isSupported && selected != nil
            && (!hasLines || whole - inspectorWidth >= AudioSoundLines.minimumWidth)
        let width = inspecting ? max(0, whole - inspectorWidth) : whole
        let compactRows = Self.previewFlags.contains("--aom-preview-compact-audio") || width < AudioRowMetrics.tableMinimum
        HStack(spacing: 0) {
            AOMPage(spacing: AOMSpace.x3) {
                header(switchAtEnd: hasLines)
                // With the lines, the output's card holds the volume.
                if !hasLines { mixAndOutput(width: width) }
                notices
                deskBar(count: listing.count)
                if devicesShown {
                    devicesContent
                } else if hasLines {
                    AudioSoundLines(apps: visible, selected: $selectedBundleID, inspectorShown: inspecting, showsMeters: showsMeters,
                                    showList: { layoutSelection.wrappedValue = .rows })
                } else {
                    applicationsContent(listing, visible: visible, inspecting: inspecting, width: width,
                                        compact: compactRows, previewDetail: previewDetail)
                }
            }
            if inspecting, let selected {
                audioInspector(selected)
                    .frame(maxHeight: .infinity)
                    .frame(width: AOMSize.inspectorIdeal)
                    .aomPaneLine()
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Inspector")
            }
        }
        .aomPageGround()
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { updateInspectorFits(proxy.size.width) }
                    .onChange(of: proxy.size.width) { _, width in updateInspectorFits(width) }
            }
        }
        .onChange(of: ids, initial: true) { _, ids in
            if !devicesShown { reconcileSelection(ids) }
        }
        .onChange(of: devicesShown) { _, shown in
            if !shown { reconcileSelection(ids) }
            else if pageVisible { masterEffectConfigured = SharedOutputRenderer.shared.masterEffect != nil }
        }
        .onChange(of: needsLevels) { _, needed in updateMeter(pageVisible && needed) }
        .onReceive(NotificationCenter.default.publisher(for: SharedOutputRenderer.masterEffectDidChange)
            .receive(on: DispatchQueue.main)) { _ in
                if pageVisible && devicesShown { masterEffectConfigured = SharedOutputRenderer.shared.masterEffect != nil }
            }
        .modifier(AudioRecentExpiry(deadline: pageVisible && !devicesShown && searchText.isEmpty
                                    ? service.nextRecentExpiry(at: now) : nil) { expiry = $0 })
        .aomPage("Audio")
        .aomPageFocusedSceneValue(\.pageFind, AOMPageFind { findRequest = true })
        .aomKeepsPage(.audio, searching: searchText + deviceSearch)
        .aomPageToolbar {
            toolbarContent
            AOMToolbarSearchItem(text: devicesShown ? $deviceSearch : $searchText,
                                 prompt: devicesShown ? "Find Audio Settings" : "Filter Apps", focusRequest: $findRequest)
        }
        .environmentObject(toast)
        .environmentObject(updates)
        .environmentObject(outputs)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .onChange(of: visible, initial: true) { _, apps in reportMix(apps, compact: compactRows, previewDetail: previewDetail) }
        .onChange(of: outputs.directory) { _, _ in reportMix(visible, compact: compactRows, previewDetail: previewDetail) }
        .onChange(of: service.soundEnabled) { _, _ in reportMix(visible, compact: compactRows, previewDetail: previewDetail) }
        .onChange(of: compactRows) { _, value in reportMix(visible, compact: value, previewDetail: previewDetail) }
#endif
        .aomToast(toast)
        .aomOnPageVisibilityChange { visible in
            updates.setVisible(visible)
            pageVisible = visible
            updateMeter(visible && needsLevels)
            guard visible else { return }
            if devicesShown { masterEffectConfigured = SharedOutputRenderer.shared.masterEffect != nil }
            if refreshClock.remaining(of: Self.refreshInterval) == 0 {
                refreshClock.mark()
                service.refresh()
            }
        }
        .onDisappear {
            updates.setVisible(false)
            pageVisible = false
            updateMeter(false)
        }
    }

#if DEBUG || AOM_INTERNAL_PREVIEWS
    private func reportMix(_ apps: [AppAudioState], compact: Bool, previewDetail: Bool) {
        guard PresetManager.isUIPreview, !devicesShown else { return }
        let enabled = service.soundEnabled
        let rows = apps.map { outputs.presentation(for: $0, enabled: enabled) }
        let expanded = previewDetail ? apps.firstIndex { $0.bundleID == "com.apple.Music" }.map { rows[$0].effectMode.rawValue } : nil
        AOMPreviewLayoutReport.note("Audio Mixing", [
            "enabled": enabled, "savedPreview": !rows.isEmpty && rows.allSatisfy { $0.status == .off && !$0.canEdit },
            "rows": rows.count, "liveMeters": rows.filter(\.showsMeter).count,
            "appliedRows": rows.filter { $0.status == .applied }.count, "compactRows": compact,
            "effectsDetail": expanded ?? "Collapsed"
        ])
    }
#endif

    /// The floating mixer owns its own lease. Release only the page's one
    /// when there are no channel meters on screen.
    private func updateMeter(_ needed: Bool) {
        guard needed != metering else { return }
        metering = needed
        if needed { service.beginMetering() } else { service.endMetering() }
    }

    // The panel may still own a meter lease while this desk is covered.
    // Drop the desk’s per-reading subscriptions too, not just its timer lease.
    private var showsMeters: Bool { pageVisible || PresetManager.isUIPreview }

    // MARK: Inspector (D18)

    /// The mixer keeps at least this much beside the inspector.
    private static let mixerMinimum: CGFloat = 600

    private func updateInspectorFits(_ width: CGFloat) {
        availableWidth = width
        let fits = AOMWorkbenchPolicy.sideBySide(
            available: width, minimum: Self.mixerMinimum + AOMSize.inspectorIdeal + AOMWorkbenchPolicy.dividerAllowance,
            current: inspectorFits)
        if fits != inspectorFits { inspectorFits = fits }
    }

    /// The selected app stays while it is listed; the filter never moves it
    /// to another app (D05). Without a filter the first listed app is shown.
    private func reconcileSelection(_ ids: [String]) {
        let next = AOMStableSelection.reconcile(selectedBundleID, visible: ids.filter { !$0.isEmpty },
                                                autoSelectFirst: searchText.trimmingCharacters(in: .whitespaces).isEmpty)
        if next != selectedBundleID { selectedBundleID = next }
    }

    private func audioInspector(_ app: AppAudioState) -> some View {
        let mix = outputs.presentation(for: app, enabled: service.soundEnabled,
                                       airPlayEffects: service.airPlayProcessingEnabled)
        let until = mix.activeMuteEnd(muted: app.muted, deadline: service.timedMuteEnds[app.bundleID])
        let gain = Double(min(max(app.gain, 0), 1)) * Double(app.overdrive)
        return ScrollViewReader { proxy in AOMInspector {
            AOMInspectorSection(app.name, showsDivider: false) {
                if mix.status != .off {
                    AOMInspectorRow("App mix", text: mix.rowStatus(muted: app.muted, timed: until != nil))
                }
                AOMInspectorRow(mix.status == .off ? "Saved Level" : "Volume", text: "\(AOMVolumeScale.percent(gain))%, \(AOMVolumeScale.decibels(gain))")
                if mix.canEdit {
                    AOMInspectorRow(mix.status == .applied ? "Output" : "Saved Output") {
                        AudioAppRouteMenu(app: app, compact: true)
                    }
                } else {
                    let route = outputs.route(for: app)
                    AOMInspectorRow(mix.status == .applied ? "Output" : "Saved Output", text: route.label).help(route.detail)
                }
                if let until {
                    AOMInspectorRow("Muted until", text: until.aomTime)
                } else if app.muted && mix.effectMode != .applied && mix.canInspect {
                    AOMInspectorRow("Mute", text: "On when applied")
                }
            }
            // 8.16 (N04): what the sound passes through, in order, read only.
            AOMInspectorSection("Signal Path") {
                AudioSignalStripView(input: signalInput(app, mix: mix), level: mix.showsMeter ? service.meters.reading(for: app) : nil,
                                     reveal: mix.canEdit ? { id in
                    withAnimation(AOMMotion.standard) { proxy.scrollTo(id, anchor: .center) }
                } : nil)
                .aomCoachAnchor("audio.signal")
            }
            // 9.15: only with its controls. While mixing is off this repeated
            // the strip above it, row for row.
            if mix.canEdit {
                AOMInspectorSection("Effects") {
                    ApplicationAudioEffects(app: app, stacked: true, showsRoute: false)
                        .id(app.bundleID)
                }
            }
        } }
    }

    private func signalInput(_ app: AppAudioState, mix: AudioMixPresentation) -> AudioSignalStrip.Input {
        AudioSignalStrip.Input(
            appName: app.name, mode: mix.effectMode, canInspect: mix.canInspect,
            volumePercent: AOMVolumeScale.percent(Double(min(max(app.gain, 0), 1))), muted: app.muted,
            overdrivePercent: Int((app.overdrive * 100).rounded()), magicBoost: app.magicBoost,
            balanceLabel: AudioBalance.percent(app.balance) == 0 ? "Center" : AudioBalance.shortLabel(app.balance),
            balanceCentered: AudioBalance.percent(app.balance) == 0,
            equalizer: service.appEQEnabled(app.bundleID) ? service.appEQPreset(app.bundleID) : nil,
            outputEffect: SharedOutputRenderer.shared.masterEffect.map { $0.name.isEmpty ? "Audio Unit" : $0.name },
            outputName: outputs.route(for: app).label,
            outputEffectHeard: !(AirPlayDirectStream.isEnabled() && outputs.playsToAirPlay(app)))
    }

    // MARK: Header (d.9)

    /// The page's one status: what App Audio is doing, one line of context and
    /// its master switch. Off is a state, not a warning (e.6).
    private func header(switchAtEnd: Bool) -> some View {
        AOMPageHeader("Audio", subtitle: subtitle, status: mixerStatus,
                      help: "System Output always controls your Mac. App mixing applies individual volumes, outputs and effects. Turn it off to keep those settings and play directly through macOS.") {
            if service.isSupported, switchAtEnd { mixSwitch.frame(width: AOMSize.moduleHeader) }
        }
    }

    /// 9.10: the mixer's switch and the Mac's own output side by side, each a
    /// large capsule; one over the other in a narrow window.
    @ViewBuilder private func mixAndOutput(width: CGFloat) -> some View {
        if !service.isSupported {
            AudioMasterLine()
        } else if width == 0 || width >= AOMSize.moduleHeader + AOMSize.audioOutput {
            HStack(spacing: AOMSpace.x2 + AOMSpace.x0_5) {
                mixSwitch.frame(width: AOMSize.moduleHeader)
                AudioMasterLine()
            }
            .fixedSize(horizontal: false, vertical: true)
        } else {
            mixSwitch
            AudioMasterLine()
        }
    }

    private var mixSwitch: some View {
        AOMModuleToggle(title: "App mixing", symbol: "slider.vertical.3", isOn: updates.binding(\.soundEnabled))
            .accessibilityLabel("Enable app mixing")
            .help(service.soundEnabled ? "Turn off app audio processing" : "Apply saved app levels, outputs and effects")
            .aomCoachAnchor("audio.mixing")
    }

    private var mixerStatus: AOMStatus? {
        guard service.isSupported else { return AOMStatus("Unavailable", tone: .warning) }
        guard service.soundEnabled else { return AOMStatus("Mixing off", tone: .neutral) }
        // This is a preference, not a claim about where sound actually plays.
        return AOMStatus("Mixing enabled", tone: .neutral)
    }

    /// One line: the state in words, then what it is doing.
    private var subtitle: String {
        guard service.isSupported else { return "Requires macOS 14.2 or newer" }
        guard service.soundEnabled else { return "App mixing is off. Turn it on to use the levels below." }
        let playing = service.apps.lazy.filter(\.isPlaying).count
        let applied = service.apps.reduce(into: 0) { count, app in
            if outputs.status(for: app, enabled: true) == .applied { count += 1 }
        }
        return playing == 0 ? "No apps are playing · \(applied) with a confirmed mix"
            : "\(playing) playing · \(applied) with settings applied"
    }

    private var namesTools: Bool { availableWidth >= 1040 }

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .automatic) {
            Button {
                service.showPanel()
            } label: {
                // 9.14: named where there is room; a small window keeps its search field instead.
                Label("Floating Mixer", systemImage: "slider.vertical.3").aomToolbarName(namesTools)
            }
            .help("Open the floating per-app audio mixer panel")
            if !devicesShown {
                Button {
                    withAnimation(AOMMotion.rowChange(AOMMotion.panelCurve, reduceMotion: reduceMotion)) {
                        showsInspector.toggle()
                    }
                } label: {
                    Label(showsInspector ? "Hide Inspector" : "Show Inspector", systemImage: "sidebar.trailing")
                }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .help(showsInspector ? "Hide the selected app's effects (⌥⌘I)"
                                     : "Show the selected app's effects beside the mixer when the window has room (⌥⌘I)")
            }
            SoundRecordMenu(isSupported: service.isSupported, named: namesTools)
            Menu {
                Button("Reconnect Audio", systemImage: "arrow.clockwise") {
                    service.reconnectAll()
                    toast.show("Reconnecting audio", tone: .info)
                }
                .disabled(!service.isSupported || !service.soundEnabled)
                Button("Screen & System Audio Recording…", systemImage: "lock.shield") {
                    NSWorkspace.shared.open(AudioPermissionRecovery.privacyURL)
                }
                Button("Relaunch AOM", systemImage: "arrow.triangle.2.circlepath") { AOMRelaunch.relaunch() }
            } label: {
                Label("Audio Options", systemImage: "slider.horizontal.3")
            }
            .help("Recovery and permissions")
        }
    }

    // MARK: Notices

    /// Only what needs a decision; App Audio being off is the header's status.
    @ViewBuilder private var notices: some View {
        if service.competingMixer != nil && service.soundEnabled {
            AOMNotice(.warning, "SoundSource is also running", detail: "Two mixers can compete for the same audio.") {
                Button("Quit SoundSource & Reconnect") { service.quitCompetingMixer() }
            }
        }
        // 8.9 (R-191): macOS 27.3 asks separately for AirPlay and for system
        // audio. A refusal gets a way to retry, the setting, and a relaunch
        // for a permission macOS applies only to a new process.
        if service.soundEnabled, AudioPermissionRecovery.isRefusal(service.lastError) {
            AOMNotice(.warning, "macOS refused audio capture",
                      detail: "Allow AOM in Screen & System Audio Recording (AirPlay is asked for separately on macOS 27.3), then try again. If it is already allowed, relaunch AOM.") {
                Button("Try Again") { service.reconnectAll() }
                Button("Open Privacy Settings") { NSWorkspace.shared.open(AudioPermissionRecovery.privacyURL) }
                Button("Relaunch AOM") { AOMRelaunch.relaunch() }
            }
        }
    }

    // MARK: Work areas

    private func deskBar(count: Int) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            workTabs
            if !devicesShown && service.isSupported {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: AOMSpace.x3) {
                        appCount(count)
                        Spacer(minLength: AOMSpace.x2)
                        layoutPicker
                        appScopeAndAdd
                    }
                    VStack(alignment: .leading, spacing: AOMSpace.x2) {
                        HStack(spacing: AOMSpace.x2) {
                            appCount(count)
                            Spacer(minLength: AOMSpace.x2)
                            layoutPicker
                        }
                        appScopeAndAdd
                    }
                }
            }
        }
    }

    private var workTabs: some View {
        AOMWorkTabs("Audio controls", selection: $devicesShown,
                    [(false, "App Mixer", "slider.horizontal.3"), (true, "Devices & Settings", "hifispeaker")])
            .help("App Mixer changes individual apps. Devices & Settings controls input, output effects and listening safety.")
    }

    private func appCount(_ count: Int) -> some View {
        Text(count == 1 ? "1 app" : "\(count) apps")
            .aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
            .lineLimit(1)
            .accessibilityLabel(count == 1 ? "One listed app" : "\(count) listed apps")
    }

    private var layoutPicker: some View {
        AOMSegmented("Mixer layout", selection: layoutSelection) {
            ForEach(AudioMixerLayout.allCases) { Text($0.short).tag($0).accessibilityLabel($0.title) }
        }
        .labelsHidden()
        .fixedSize()
        .help("List, sound lines or channel strips. Narrow windows always show the list.")
    }

    private var appScopeAndAdd: some View {
        HStack(spacing: AOMSpace.x2) {
            AudioMixerScopePicker(scope: updates.binding(\.appScope))
            Button { pickAndAddApplication() } label: { Label("Add App…", systemImage: "plus") }
                .help("Add an application to Favorites")
                .accessibilityLabel("Add application to Favorites")
        }
    }

    private var settingsNavigation: some View {
        let filtered = deviceSearch.contains(where: { !$0.isWhitespace })
        return AOMScopeBar(items: AudioDeviceArea.allCases.map {
            AOMScopeItem(id: $0.rawValue, title: $0.title, symbol: $0.symbol)
        }, selection: Binding(get: { filtered ? "" : deviceArea.rawValue }, set: { chosen in
            guard let area = AudioDeviceArea(rawValue: chosen) else { return }
            deviceArea = area
            deviceSearch = ""
        }), accessibilityLabel: "Device settings category", wrapsLabels: true)
    }

    /// Enabled output controls still report their real reach when their
    /// editing section isn't selected. This never enumerates plug-ins.
    @ViewBuilder private func effectSummary(excluding matches: [AudioDeviceGroup], filtered: Bool) -> some View {
        let sound = AudioEffectReach.Sound(service, outputs: outputs)
        let effects: [(title: String, effect: AudioEffectReach.Effect, enabled: Bool)] = [
            ("Magic Boost", .magicBoost, service.allAppsBoostEnabled),
            ("Output equalizer", .equalizer, service.eqEnabled),
            ("Audio Unit", .audioUnit, masterEffectConfigured)
        ]
        let enabled = effects.filter { item in
            guard item.enabled else { return false }
            let group: AudioDeviceGroup = item.effect == .audioUnit ? .effects : .output
            guard !matches.contains(group) else { return false }
            // During a search keep only problems from other tasks, not
            // unrelated working settings that would obscure the results.
            return !filtered || AudioEffectReach.state(item.effect, isOn: true, sound: sound).kind == .failed
        }
        if !enabled.isEmpty {
            AOMSection("Enabled output effects", detail: "What reaches the current sound") {
                ForEach(enabled.indices, id: \.self) { index in
                    let effect = enabled[index]
                    VStack(alignment: .leading, spacing: AOMSpace.x1) {
                        Text(effect.title).aomText(AOMFont.body.weight(.medium), AOMColor.text)
                        AOMStateLine(state: AudioEffectReach.state(effect.effect, isOn: effect.enabled, sound: sound))
                    }
                    .padding(.horizontal, AOMSpace.rowInset)
                    .padding(.vertical, AOMSpace.x2)
                    if index < enabled.count - 1 { AOMRowDivider(inset: AOMSpace.rowInset) }
                }
            }
        }
    }

    /// Device task navigation is always visible. Searching looks across every
    /// task; a plug-in list only loads in its own task or a matching search.
    @ViewBuilder private var devicesContent: some View {
        let filtered = deviceSearch.contains(where: { !$0.isWhitespace })
        let matches = deviceArea.visibleGroups(matching: deviceSearch)
        settingsNavigation
        effectSummary(excluding: matches, filtered: filtered)
        if !matches.contains(.mic) {
            AudioMicNotice { deviceArea = .microphone; deviceSearch = "" }
        }
        if matches.isEmpty {
            AOMInlineEmpty(symbol: "magnifyingglass", message: "No audio setting matches “\(deviceSearch)”.",
                           actionTitle: "Clear Filter") { deviceSearch = "" }
        } else {
            // Inputs and alerts are the everyday macOS sound settings. Put
            // them before saved processing, which may not affect this output.
            if matches.contains(.input) || matches.contains(.alerts) {
                AOMSection("System Devices") {
                    if matches.contains(.input) { InputDeviceRow() }
                    if matches.contains(.input) && matches.contains(.alerts) {
                        AOMRowDivider(inset: AOMSpace.rowSymbolInset)
                    }
                    if matches.contains(.alerts) { SoundEffectsRow() }
                }
            }
            if matches.contains(.output) {
                AOMSection(service.soundEnabled ? "Output Effects" : "Saved Effects · System balance stays live") {
                    OutputBoostRow()
                    OutputEffectsPanel()
                }
            }
            if matches.contains(.mic) { MicMuteSection() }
            if matches.contains(.quiet) { AudioQuietSections() }
            if matches.contains(.headphones) { HeadphoneEQCard(mainPlayback: service.apps, mainMixing: service.soundEnabled).disabled(!service.soundEnabled) }
            if matches.contains(.effects) {
                if service.soundEnabled {
                    AudioUnitEffectCard()
                } else {
                    AOMSection("Audio Unit Effect", footer: "Settings are kept. Enable App Mixing to edit or hear a selected effect.") {
                        if masterEffectConfigured {
                            AudioEffectReachLine(effect: .audioUnit, isOn: true)
                                .padding(AOMSpace.rowInset)
                        } else {
                            Text("No effect selected").aomText(AOMFont.callout, AOMColor.textGuide)
                                .padding(AOMSpace.rowInset)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func applicationsContent(_ lists: AudioMixerListing, visible: [AppAudioState],
                                     inspecting: Bool, width: CGFloat, compact: Bool, previewDetail: Bool) -> some View {
        let channelsFit = width == 0 || width >= AudioChannelLayout.minimumBankWidth
        if !service.isSupported {
            AOMInlineEmpty(symbol: "exclamationmark.triangle",
                           message: "Per-app volume and effects need macOS 14.2 or newer. The system devices above work on this Mac.",
                           actionTitle: "Software Update…") { AOMSystemSettings.open(.softwareUpdate) }
        } else if lists.count == 0 {
            if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                AOMInlineEmpty(symbol: "magnifyingglass", message: "No application matches “\(searchText)”.",
                               actionTitle: "Clear Filter") { searchText = "" }
            } else if service.showAllApps {
                AOMInlineEmpty(symbol: "waveform", message: "No running apps to mix. Add an app to set it up before it plays.",
                               actionTitle: "Add App…") { pickAndAddApplication() }
            } else {
                AOMInlineEmpty(symbol: "waveform",
                               message: "No app is playing audio. Apps appear here while they play and for a minute afterwards.",
                               actionTitle: "Show All Running Apps") { service.appScope = .all }
            }
        } else if layout == .channels && channelsFit && !previewDetail && !Self.previewFlags.contains("--aom-preview-compact-audio") {
            channelBank(visible, inspecting: inspecting, available: width)
        } else {
            VStack(spacing: 0) {
                // 7.19 (D17): the mixer reads as a table — every column
                // is titled once, above rows that share its widths.
                if !compact {
                    AudioMixerHeader()
                    AOMRowDivider()
                }
                section("Favorites", lists.favorites, inspecting: inspecting, compact: compact, previewDetail: previewDetail)
                section(lists.favorites.isEmpty ? nil : service.appScope.title, lists.active,
                        inspecting: inspecting, compact: compact, previewDetail: previewDetail)
                section("Other Running Apps", lists.other, inspecting: inspecting, compact: compact, previewDetail: previewDetail)
                section("Hidden", lists.hidden, inspecting: inspecting, compact: compact, previewDetail: previewDetail)
            }
            // The first and last rows' plates stay clear of the card's corners.
            .padding(.vertical, AOMSpace.x1 + AOMSpace.x0_5)
            .aomCardBackground()
        }
    }

    /// The channel bank: one strip per app, side by side, scrolling sideways
    /// when there are more than fit. Only the strips on screen exist, so only
    /// their meters update.
    private func channelBank(_ visible: [AppAudioState], inspecting: Bool, available: CGFloat) -> some View {
        let width = AudioChannelLayout.stripWidth(available: available, count: visible.count)
        return ScrollView(.horizontal) {
            // 7.46: each app is an object of its own, so the strips sit apart
            // with room for the selection ring around their edges.
            LazyHStack(alignment: .top, spacing: AudioChannelLayout.gutter) {
                ForEach(visible) { app in
                    AudioChannelStrip(app: app, isSelected: selectedBundleID == app.bundleID,
                                      inspectorShown: inspecting, showsMeters: showsMeters, width: width,
                                      onSelect: { selectedBundleID = app.bundleID })
                        .id(app.id + ":" + app.bundleID)
#if DEBUG || AOM_INTERNAL_PREVIEWS
                        .aomPreviewSection(app.id == visible.last?.id ? "audio.lastChannel" : "",
                                           ["isLast": app.id == visible.last?.id, "total": visible.count])
#endif
                }
            }
            .padding(AudioChannelLayout.gutter)
        }
        .scrollIndicators(.automatic)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .onAppear {
            if PresetManager.isUIPreview {
                AOMPreviewLayoutReport.note("Audio Mixing", ["channelStrips": visible.count])
            }
        }
#endif
    }

    @ViewBuilder
    private func section(_ title: String?, _ rows: [AppAudioState], inspecting: Bool, compact: Bool, previewDetail: Bool) -> some View {
        if !rows.isEmpty {
            if let title {
                Text(title)
                    .aomSectionCaps()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, AOMSpace.rowInset)
                    .padding(.top, AOMSpace.x3)
                    .padding(.bottom, AOMSpace.x1)
                    .accessibilityAddTraits(.isHeader)
            }
            ForEach(rows) { app in
                ApplicationAudioRow(app: app, isSelected: selectedBundleID == app.bundleID, inspectorShown: inspecting,
                                    compact: compact, showsMeters: showsMeters,
                                    initiallyExpanded: previewDetail && app.bundleID == "com.apple.Music",
                                    onSelect: { selectedBundleID = app.bundleID })
                    .id(app.id + ":" + app.bundleID)
                if app.id != rows.last?.id { AOMRowDivider(inset: AOMSpace.rowSymbolInset) }
            }
        }
    }

    private func pickAndAddApplication() {
        let panel = AOMFilePicker.open(files: true, folders: false, multiple: false, types: [UTType.application],
                                       directory: URL(fileURLWithPath: "/Applications"))
        guard AOMOverlayActivation.runModal(panel) == .OK, let url = panel.url else { return }
        guard let bundleID = Bundle(url: url)?.bundleIdentifier else {
            toast.show("Couldn't add “\(url.deletingPathExtension().lastPathComponent)” because it has no bundle identifier",
                       tone: .danger)
            return
        }
        service.addCustomApp(url: url)
        if !service.isFavorite(bundleID) { service.toggleFavorite(bundleID) }
        toast.show("Added \(url.deletingPathExtension().lastPathComponent) to Favorites")
    }
}

/// How the mixer is drawn.
enum AudioMixerLayout: String, CaseIterable, Identifiable {
    case lines, rows, channels
    var id: String { rawValue }

    /// A fresh desk is a list. Every explicit stored choice, including the
    /// legacy Channels preference, still wins and is never silently written.
    static func initial(saved: String, prefersChannels: Bool) -> Self {
        if let chosen = Self(rawValue: saved) { return chosen }
        return prefersChannels ? .channels : .rows
    }

    var title: String {
        switch self {
        case .lines: "Sound Lines"
        case .rows: "List"
        case .channels: "Channels"
        }
    }

    /// 9.14: three pictures didn't say what they would show.
    var short: String { self == .lines ? "Lines" : title }

    var symbol: String {
        switch self {
        case .lines: "point.topleft.down.to.point.bottomright.curvepath"
        case .rows: "list.bullet"
        case .channels: "slider.vertical.3"
        }
    }
}

// MARK: - Row metrics

/// Sizes the device and application rows share, so every row's trailing
/// controls line up. No design token covers them.
/// 7.19 (D17): the titles of the app rows' columns, laid out with the same
/// fixed widths and spacing as `ApplicationAudioRow`, so each title sits over
/// its column (7.66: app · output · volume · options).
private struct AudioMixerHeader: View {
    var body: some View {
        HStack(spacing: AOMSpace.x3) {
            title("Application")
                .frame(minWidth: AudioRowMetrics.nameMinWidth + AOMIcon.row + AOMSpace.x2,
                       maxWidth: .infinity, alignment: .leading)
            title("Output").frame(width: AudioRowMetrics.routeWidth, alignment: .leading)
            title("Volume").fixedSize()
                .frame(width: AudioRowMetrics.buttonWidth, alignment: .leading)
            Color.clear.frame(minWidth: AudioRowMetrics.sliderMinWidth,
                              maxWidth: AudioRowMetrics.sliderMaxWidth, maxHeight: 1)
            Color.clear.frame(width: AOMRowControlMetrics.valueWidth, height: 1)
            // 9.14: each of the two buttons has its own word over it.
            title("Boost").fixedSize().frame(width: AudioRowMetrics.optionWidth)
            title("Effects").fixedSize().frame(width: AudioRowMetrics.optionWidth)
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x1 + AOMSpace.x0_5)
        .accessibilityHidden(true)
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .aomText(AOMFont.caption.weight(.medium), AOMColor.textGuide)
            .lineLimit(1)
    }
}
