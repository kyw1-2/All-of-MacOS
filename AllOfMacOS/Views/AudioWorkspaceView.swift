import AOMCore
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
        case .quiet: "volume limit loud wake headphones unplug music app itunes play key duck lower pause 음량 제한 큰 소리 뮤직 재생 키 음악 줄이기"
        }
    }

    static func matching(_ query: String) -> [Self] {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return allCases }
        return allCases.filter { group in
            let names = group.keywords
            return terms.allSatisfy { names.localizedStandardContains($0) }
        }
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
        if let choice = AudioMixerLayout(rawValue: savedLayout) { return choice }
        if prefersChannels { return .channels }
        return service.soundEnabled ? .lines : .rows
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
        }
        .onChange(of: needsLevels) { _, needed in updateMeter(pageVisible && needed) }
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
                    AOMInspectorRow("Muted until", text: until.formatted(date: .omitted, time: .shortened))
                } else if app.muted && mix.effectMode != .applied && mix.canInspect {
                    AOMInspectorRow("Mute", text: "On when applied")
                }
            }
            // 8.16 (N04): what the sound passes through, in order, read only.
            AOMInspectorSection("Signal Path") {
                AudioSignalStripView(input: signalInput(app, mix: mix), level: mix.showsMeter ? service.meters.reading(for: app) : nil) { id in
                    withAnimation(AOMMotion.standard) { proxy.scrollTo(id, anchor: .center) }
                }
                .aomCoachAnchor("audio.signal")
            }
            AOMInspectorSection(mix.canInspect && !mix.canEdit ? "Saved Effects" : "Effects") {
                ApplicationAudioEffects(app: app, stacked: true, showsRoute: false)
                    .id(app.bundleID)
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
            .help(service.soundEnabled ? "Turn off app audio processing" : "Apply saved app levels, outputs and effects")
            .aomCoachAnchor("audio.mixing")
    }

    private var mixerStatus: AOMStatus? {
        guard service.isSupported else { return AOMStatus("Unavailable", tone: .warning) }
        guard service.soundEnabled else { return nil }
        return AOMStatus("Mixing on", tone: .success)
    }

    /// One line: the state in words, then what it is doing.
    private var subtitle: String {
        guard service.isSupported else { return "Requires macOS 14.2 or newer" }
        guard service.soundEnabled else { return "macOS plays audio directly. Your mix is saved." }
        let playing = service.apps.lazy.filter(\.isPlaying).count
        let applied = service.apps.reduce(into: 0) { count, app in
            if outputs.status(for: app, enabled: true) == .applied { count += 1 }
        }
        return "\(playing) playing · \(applied) with settings applied"
    }

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .automatic) {
            Button {
                service.showPanel()
            } label: {
                Label("Floating Mixer", systemImage: "slider.vertical.3")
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
            SoundRecordMenu(isSupported: service.isSupported)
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
        ViewThatFits(in: .horizontal) {
            HStack(spacing: AOMSpace.x2) {
                workTabs
                Spacer(minLength: AOMSpace.x1)
                mixerOptions(count: count)
            }
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                workTabs
                HStack(spacing: AOMSpace.x2) { mixerOptions(count: count) }
            }
        }
    }

    private var workTabs: some View {
        AOMWorkTabs("Audio controls", selection: $devicesShown,
                    [(false, "Mixer", "slider.horizontal.3"), (true, "Devices & Effects", "hifispeaker")])
            .help("Switch between app volumes and your audio devices without losing either search")
    }

    @ViewBuilder private func mixerOptions(count: Int) -> some View {
            if !devicesShown && service.isSupported {
                if count > 0 {
                    Text(count == 1 ? "1 app" : "\(count) apps")
                        .aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
                        .lineLimit(1)
                }
                AOMSegmented("Mixer layout", selection: layoutSelection) {
                    ForEach(AudioMixerLayout.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                }
                .labelStyle(.iconOnly)
                .labelsHidden()
                .fixedSize()
                .help("Sound lines, a list or channel strips. Narrow windows always show the list.")
                AudioMixerScopePicker(scope: updates.binding(\.appScope))
                Button { pickAndAddApplication() } label: { Label("Add App…", systemImage: "plus") }
                    .labelStyle(.iconOnly)
                    .help("Add an application to Favorites")
            }
    }

    /// Advanced controls are only instantiated on demand. In particular,
    /// opening the mixer or looking up a mic shortcut never enumerates AUs.
    @ViewBuilder private var devicesContent: some View {
        let matches = AudioDeviceGroup.matching(deviceSearch)
        if matches.isEmpty {
            AOMInlineEmpty(symbol: "magnifyingglass", message: "No audio setting matches “\(deviceSearch)”.",
                           actionTitle: "Clear Filter") { deviceSearch = "" }
        } else {
            if matches.contains(.output) {
                AOMSection(service.soundEnabled ? "Output Effects" : "Saved Effects · System balance stays live") {
                    OutputBoostRow()
                        .disabled(!service.soundEnabled)
                    OutputEffectsPanel()
                }
            }
            if matches.contains(.input) || matches.contains(.alerts) {
                AOMSection("System Devices") {
                    if matches.contains(.input) { InputDeviceRow() }
                    if matches.contains(.input) && matches.contains(.alerts) {
                        AOMRowDivider(inset: AOMSpace.rowSymbolInset)
                    }
                    if matches.contains(.alerts) { SoundEffectsRow() }
                }
            }
            if matches.contains(.mic) { MicMuteSection() }
            if matches.contains(.headphones) { HeadphoneEQCard().disabled(!service.soundEnabled) }
            if matches.contains(.effects) {
                if service.soundEnabled {
                    AudioUnitEffectCard()
                } else {
                    Text("Enable mixing to edit Audio Unit effects.")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                }
            }
            if matches.contains(.quiet) { AudioQuietSections() }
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

    var title: String {
        switch self {
        case .lines: "Sound Lines"
        case .rows: "List"
        case .channels: "Channels"
        }
    }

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
            title("Options")
                .frame(width: AudioRowMetrics.buttonWidth * 2 + AOMSpace.x3, alignment: .leading)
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

private enum AudioRowMetrics {
    /// Name + icon, route, three buttons, fader, percent and their insets.
    /// Even the 520 pt floating panel keeps a named output, not a mystery glyph.
    static let tableMinimum: CGFloat = 700
    /// Mute, Magic Boost and disclosure buttons: the icon-button hit width
    /// and a small control's height, so rows stay one control tall.
    static let buttonWidth = AOMIcon.hitArea
    static let buttonHeight: CGFloat = 22
    /// A row's volume slider grows between these widths.
    static let sliderMinWidth: CGFloat = 140
    static let sliderMaxWidth: CGFloat = 260
    static let compactSliderMinWidth: CGFloat = 64
    static let compactIdentityMinWidth: CGFloat = 112
    /// Includes the menu chevron and a full device name like USB Headphones.
    static let compactRouteWidth: CGFloat = 116
    /// Output and Input share one title width, so their device pickers line up.
    static let deviceTitleWidth = AOMSpace.x12
    /// An app's name column never narrows below this.
    static let nameMinWidth: CGFloat = 150
    /// 7.66: an app row's saved-output menu.
    static let routeWidth: CGFloat = 132
    /// The label column of an expanded row's settings ("Volume Overdrive" fits).
    static let panelLabelWidth: CGFloat = 112
    /// Magic Boost, its preset and the disclosure on the output and app rows.
    /// The input and sound-effect rows leave this much empty, so all sliders
    /// end in one column.
    static let boostColumnsWidth = buttonWidth * 2 + AudioBoostPresetPicker.menuWidth + AOMSpace.x3 * 2
}

private extension View {
    /// One device or app row: row insets, 8 pt above and below, at least one
    /// standard row tall (3.3.5 had 4 pt).
    func audioRowPadding() -> some View {
        padding(.horizontal, AOMSpace.rowInset)
            .padding(.vertical, AOMSpace.x2)
            .frame(minHeight: AOMSize.rowStandard)
    }

    /// A row's volume slider.
    func audioRowSlider() -> some View {
        controlSize(.regular)
            .frame(minWidth: AudioRowMetrics.sliderMinWidth, maxWidth: AudioRowMetrics.sliderMaxWidth)
    }
}

// MARK: - Device rows

/// A row's leading symbol: 20 pt and monochrome, like every settings row.
private struct DeviceGlyph: View {
    let symbol: String
    var body: some View {
        Image(systemName: symbol)
            .font(AOMFont.body)
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(AOMColor.textSecondary)
            .frame(width: AOMIcon.row, height: AOMIcon.row)
            .accessibilityHidden(true)
    }
}

/// A device row's title, on the same line as its picker.
private struct DeviceTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .aomText(AOMFont.body, AOMColor.text)
            .fixedSize()
            .frame(minWidth: AudioRowMetrics.deviceTitleWidth, alignment: .leading)
    }
}

/// The value after a row slider ("100%", "40% L").
private struct RowValue: View {
    let text: String
    var tint: Color = AOMColor.textGuide
    var body: some View {
        Text(text)
            .aomText(AOMFont.caption.monospacedDigit(), tint)
            .lineLimit(1)
            .frame(width: AOMRowControlMetrics.valueWidth, alignment: .trailing)
    }
}

/// Keep the boost label and the unity detent outside the meter's paint area.
struct AudioVolumeValue: View {
    let label: String
    /// 9.4: the same in decibels.
    let decibels: String
    var compact = false

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            RowValue(text: label)
            if !compact { Text(decibels).aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide).lineLimit(1).fixedSize() }
        }
        .accessibilityHidden(true)
    }
}

/// On macOS Slider(step:) draws a tick for *every* stop. At 134 pt the
/// 201 balance positions become a single black/white rectangle. Quantize
/// before the write, retaining the native slider, focus and drag tracking.
enum AudioAdjustmentScale {
    case appBalance, outputBalance, overdrive

    var bounds: ClosedRange<Double> {
        self == .overdrive ? 1...Double(AudioVolumeOverdrive.maximum) : -1...1
    }
    private var percentStep: Int { self == .appBalance ? 1 : 5 }

    func clamped(_ raw: Double) -> Double {
        let value = raw.isFinite ? raw : (self == .overdrive ? 1 : 0)
        return min(bounds.upperBound, max(bounds.lowerBound, value))
    }

    func snapped(_ raw: Double) -> Double {
        let steps = (clamped(raw) * 100 / Double(percentStep)).rounded()
        return steps * Double(percentStep) / 100
    }

    func adjacent(_ raw: Double, up: Bool) -> Double {
        // HAL can report a value between marks. The first press then moves
        // to the adjacent mark, never backwards or past it.
        let index = clamped(raw) * 100 / Double(percentStep)
        let exact = abs(index.rounded() - index) < 0.0001 ? index.rounded() : index
        let step = up ? exact.rounded(.down) + 1 : exact.rounded(.up) - 1
        return clamped(step * Double(percentStep) / 100)
    }

    func change(_ raw: Double, from previous: Double) -> Double? {
        guard raw.isFinite else { return nil }
        let next = snapped(raw)
        return abs(next - previous) > 0.00001 ? next : nil
    }
}

private struct AudioAdjustmentSlider: View {
    @Environment(\.isEnabled) private var enabled
    let scale: AudioAdjustmentScale
    @Binding var value: Double
    var onEditingChanged: (Bool) -> Void = { _ in }

    var body: some View {
        Slider(value: Binding(get: { scale.clamped(value) }, set: apply),
               in: scale.bounds, onEditingChanged: onEditingChanged)
            .controlSize(.small)
            .onMoveCommand { direction in
                switch direction {
                case .left, .down: apply(scale.adjacent(value, up: false))
                case .right, .up: apply(scale.adjacent(value, up: true))
                default: break
                }
            }
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: apply(scale.adjacent(value, up: true))
                case .decrement: apply(scale.adjacent(value, up: false))
                @unknown default: break
                }
            }
    }

    private func apply(_ raw: Double) {
        if enabled, let next = scale.change(raw, from: value) { value = next }
    }
}

/// A row's mute button: the glyph turns red with a slash while muted.
struct MuteButton: View {
    let symbol: String
    let muted: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .foregroundStyle(muted ? AOMColor.danger : AOMColor.textSecondary)
                .frame(width: AudioRowMetrics.buttonWidth, height: AudioRowMetrics.buttonHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
    }
}

/// Keeps a row without Magic Boost aligned with the rows that have it.
private struct BoostColumnsPlaceholder: View {
    var body: some View {
        Color.clear
            .frame(width: AudioRowMetrics.boostColumnsWidth, height: 1)
            .accessibilityHidden(true)
    }
}

/// A route is a preference, not evidence that an app has an active tap or
/// that its sound reached a device. Never fall back to a same-name device.
struct AudioWorkspaceDirectory: Equatable {
    let devices: [AudioOutputDevice]
    let current: AudioOutputDevice?
    let airPlay: Set<String>
    let transports: [String: UInt32]

    init(devices: [AudioOutputDevice] = [], currentID: AudioDeviceID? = nil,
         airPlay: Set<String> = [], transports: [String: UInt32] = [:]) {
        self.devices = devices
        self.current = devices.first { $0.id == currentID && !$0.uid.isEmpty }
        self.airPlay = airPlay
        self.transports = transports
    }

    /// Whether an app's sound can go there now: the menu, a line's end and the
    /// keys ask the same (9.5.9). AirPlay needs AOM's HomePod effects.
    func canTake(_ device: AudioOutputDevice, airPlayEffects: Bool) -> Bool { airPlayEffects || !airPlay.contains(device.uid) }

    var currentIsAirPlay: Bool { current.map { airPlay.contains($0.uid) } ?? false }

    func name(_ device: AudioOutputDevice) -> String {
        let title = device.name.isEmpty ? "Output device" : device.name
        // Use the known connection first; stable ordinals are only for
        // otherwise indistinguishable peers. A label never identifies a route.
        let kind = Self.connection(transports[device.uid])
        var peers = 0, similar = 0, ordinal = 1, present = false
        for peer in devices where peer.name == device.name {
            peers += 1
            guard Self.connection(transports[peer.uid]) == kind else { continue }
            similar += 1
            if peer.uid == device.uid { present = true }
            else if peer.uid < device.uid { ordinal += 1 }
        }
        guard peers > 1, present else { return title }
        let label = kind.map { "\(title) (\($0))" } ?? title
        return similar > 1 ? "\(ordinal). \(label)" : label
    }

    private static func connection(_ kind: UInt32?) -> String? {
        switch kind ?? 0 {
        case kAudioDeviceTransportTypeBuiltIn: "Built-in"
        case kAudioDeviceTransportTypeHDMI: "HDMI"
        case kAudioDeviceTransportTypeDisplayPort: "DisplayPort"
        case kAudioDeviceTransportTypeUSB: "USB"
        case kAudioDeviceTransportTypeThunderbolt: "Thunderbolt"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: "Bluetooth"
        case kAudioDeviceTransportTypeAirPlay: "AirPlay"
        case kAudioDeviceTransportTypeVirtual: "Virtual"
        default: nil
        }
    }

    enum Choice: Equatable { case available, disconnected, needsEffects, unknownTransport }

    func choice(for device: AudioOutputDevice, observedUID: String,
                transport: UInt32, effectsEnabled: Bool) -> Choice {
        guard !device.uid.isEmpty, devices.contains(device), observedUID == device.uid else { return .disconnected }
        if !effectsEnabled {
            if transport == 0 { return .unknownTransport }
            if transport == kAudioDeviceTransportTypeAirPlay { return .needsEffects }
        }
        return .available
    }

    struct Route: Equatable {
        let uid: String?
        let label: String
        let detail: String
        let missing: Bool
        var hasDeviceName = true
        var displayName: String { hasDeviceName ? label : "Saved Output" }
    }

    func route(for uid: String?) -> Route {
        guard let uid, !uid.isEmpty else {
            return Route(uid: nil, label: "System", detail: "System Default", missing: false)
        }
        guard !devices.isEmpty else {
            return Route(uid: uid, label: "Unknown", detail: "Saved output unavailable", missing: true, hasDeviceName: false)
        }
        guard let saved = devices.first(where: { $0.uid == uid }) else {
            let fallback = current == nil ? "No default detected" : "System Default available, playback unconfirmed"
            return Route(uid: uid, label: "Missing", detail: "Saved output disconnected. \(fallback).", missing: true, hasDeviceName: false)
        }
        let title = name(saved)
        return Route(uid: uid, label: title, detail: "Saved: \(title)", missing: false)
    }
}

/// 7.69: one status in the same place on every app row and channel. A
/// fallback can render audio, but that does not apply a disconnected route.
enum AudioRouteState: String {
    case error = "Error", reconnecting = "Reconnecting", overloaded = "Overloaded"
    case applied = "Applied", connecting = "Connecting", off = "Off"
    case idle = "Idle", native = "Native"

    static func application(_ app: AppAudioState, enabled: Bool,
                            route: AudioWorkspaceDirectory.Route, currentUID: String?) -> Self {
        guard enabled, app.processing != .off else { return .off }
        if app.error != nil || app.processing == .error { return .error }
        guard !route.missing, let target = route.uid ?? currentUID, !target.isEmpty else { return .reconnecting }
        switch app.processing {
        case .reconnecting(let uid): return uid == target ? .reconnecting : .connecting
        case .overloaded(let uid): return uid == target ? .overloaded : .connecting
        case .applied(let uid): return uid == target ? .applied : .connecting
        case .connecting: return .connecting
        case .idle: return .idle
        case .native: return .native
        case .off: return .off
        case .error: return .error
        }
    }

    /// The system device is still active with mixing off. Only a recovery
    /// or load warning for that exact output belongs on its master line.
    static func system(uid: String?, issue: Bool, switching: Bool, apps: [AppAudioState]) -> Self {
        if issue { return .error }
        guard let uid, !uid.isEmpty else { return .reconnecting }
        if apps.contains(where: { $0.processing == .reconnecting(uid) }) { return .reconnecting }
        if apps.contains(where: { $0.processing == .overloaded(uid) }) { return .overloaded }
        if switching { return .connecting }
        // A macOS default device remains useful with no processor attached.
        // A saved destination or another output's fallback is not an application.
        return apps.contains {
            $0.error == nil && $0.processing == .applied(uid) &&
                ($0.outputDeviceUID == nil || $0.outputDeviceUID == "" || $0.outputDeviceUID == uid)
        } ? .applied : .native
    }

    func systemLabel(airPlay: Bool, muted: Bool) -> String {
        let route: String = switch self {
        case .native: airPlay ? "AirPlay by macOS" : "System Output"
        case .applied: "System Output · Mixing"
        default: "System Output · \(rawValue)"
        }
        return muted ? "\(route) · Muted" : route
    }

    var color: Color {
        switch self {
        case .error: return AOMColor.dangerText
        case .reconnecting, .overloaded: return AOMColor.warningText
        default: return AOMColor.textGuide
        }
    }
}

/// One decision for table rows, strip faders and the floating mixer. In
/// particular an old tap or the process playing natively cannot light a meter.
struct AudioMixPresentation: Equatable {
    enum EffectMode: String { case saved = "Saved", bypassed = "Bypassed", applied = "Applied" }
    let status: AudioRouteState
    let effectMode: EffectMode
    let canInspect: Bool
    let canEdit: Bool
    let showsMeter: Bool
    let showsPlayback: Bool

    init(app: AppAudioState, enabled: Bool, route: AudioWorkspaceDirectory.Route,
         currentUID: String?, simulatedSignal: Bool = false, airPlayBypass: Bool = false) {
        status = AudioRouteState.application(app, enabled: enabled, route: route, currentUID: currentUID)
        effectMode = status == .applied ? .applied : status == .native && airPlayBypass ? .bypassed : .saved
        canInspect = Self.hasPreferences(app)
        canEdit = Self.editable(app, enabled: enabled)
        showsPlayback = status == .applied && app.isPlaying && !app.muted
        showsMeter = showsPlayback && (app.tapped || simulatedSignal)
    }

    private static func hasPreferences(_ app: AppAudioState) -> Bool {
        !app.bundleID.isEmpty && !app.bundleID.hasPrefix("pid-")
    }

    static func editable(_ app: AppAudioState, enabled: Bool) -> Bool {
        enabled && app.processing != .off && hasPreferences(app)
    }

    /// A menu may outlive a disable/re-enable, a route change or a reused PID.
    /// Never reinterpret the earlier selection against the new source.
    static func canRoute(_ source: AppAudioState, live: AppAudioState, enabled: Bool) -> Bool {
        source.id == live.id && source.bundleID == live.bundleID &&
            source.outputDeviceUID == live.outputDeviceUID &&
            editable(source, enabled: enabled) && editable(live, enabled: enabled)
    }

    func volumeValue(_ percent: String) -> String {
        if effectMode == .bypassed { return "HomePod effects bypassed, saved value \(percent)" }
        switch status {
        case .off: return "Mixing off, saved value \(percent)"
        case .applied: return percent
        default: return "\(status.rawValue), saved value \(percent)"
        }
    }

    /// The timer entry survives while the audio engine changes routes.
    /// A time in the table or inspector is a claim about the live app, not
    /// evidence that a preference or a pending operation exists.
    func activeMuteEnd(muted: Bool, deadline: Date?, now: Date? = nil) -> Date? {
        guard effectMode == .applied, muted, let deadline, deadline > (now ?? .now) else { return nil }
        return deadline
    }

    func showsBoost(_ volume: Double) -> Bool {
        effectMode == .applied && volume > 1.0001
    }

    func rowSymbol(muted: Bool, timed: Bool = false) -> String {
        if effectMode == .bypassed { return "pause.circle" }
        switch status {
        case .error, .overloaded: return "exclamationmark.triangle"
        case .connecting, .reconnecting: return "arrow.triangle.2.circlepath"
        case .applied where muted: return timed ? "clock" : "speaker.slash"
        case .applied: return showsPlayback ? "waveform" : "checkmark.circle"
        case .native: return "speaker.wave.2"
        case .off, .idle: return "circle"
        }
    }

    func rowStatus(muted: Bool, timed: Bool = false) -> String {
        if status == .off { return "Saved" }
        if effectMode == .bypassed { return "Bypassed" }
        if status == .applied && muted { return timed ? "Timed Mute" : "Muted" }
        return status.rawValue
    }
}

struct AudioAppStatusLabel: View {
    @EnvironmentObject private var outputs: AudioWorkspaceOutputs
    let app: AppAudioState
    let mix: AudioMixPresentation
    var timedMute = false

    var body: some View {
        let state = mix.status
        let detail: String = switch state {
        case .off: outputs.directory.currentIsAirPlay ? "AirPlay by macOS. Mix saved." : "System output. Mix saved."
        case .error: app.error ?? app.processingStatus
        case .reconnecting: reconnectDetail
        case .connecting where app.processing != .connecting: "Waiting for the selected output."
        default: app.processingStatus
        }
        let title = mix.rowStatus(muted: app.muted, timed: timedMute)
        HStack(spacing: AOMSpace.x1) {
            Image(systemName: mix.rowSymbol(muted: app.muted, timed: timedMute))
                .accessibilityHidden(true)
            Text(title).lineLimit(1)
        }
        .aomText(AOMFont.caption, state.color)
        .help(detail)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text(detail))
    }

    private var reconnectDetail: String {
        let route = outputs.route(for: app)
        if route.missing { return route.detail }
        if route.uid == nil && outputs.directory.current == nil { return "Waiting for a system output." }
        return app.processingStatus
    }
}

/// One directory per Audio page, published only when the master line’s
/// existing refresh sees a change. Never poll a device from each app strip.
@MainActor
final class AudioWorkspaceOutputs: ObservableObject {
    @Published private(set) var directory = AudioWorkspaceDirectory()

    private var lastNames: [String: String] = [:]

    func update(_ next: AudioWorkspaceDirectory) {
        if next != directory {
            for device in next.devices where !device.uid.isEmpty { lastNames[device.uid] = next.name(device) }
            directory = next
        }
    }

    func status(for app: AppAudioState, enabled: Bool) -> AudioRouteState {
        AudioRouteState.application(app, enabled: enabled, route: route(for: app), currentUID: directory.current?.uid)
    }

    func presentation(for app: AppAudioState, enabled: Bool, airPlayEffects: Bool = true) -> AudioMixPresentation {
        AudioMixPresentation(app: app, enabled: enabled, route: route(for: app),
                             currentUID: directory.current?.uid,
                             simulatedSignal: app.pid == 0 && PresetManager.isUIPreview,
                             airPlayBypass: !airPlayEffects && playsToAirPlay(app))
    }

    /// Whether the app's output, its own or the system's, is an AirPlay receiver.
    func playsToAirPlay(_ app: AppAudioState) -> Bool {
        let route = route(for: app)
        return !route.missing && (route.uid ?? directory.current?.uid).map(directory.airPlay.contains) == true
    }

    func route(for app: AppAudioState) -> AudioWorkspaceDirectory.Route {
        let result = directory.route(for: app.outputDeviceUID)
        guard result.missing, let uid = result.uid, let last = lastNames[uid] else { return result }
        return .init(uid: uid, label: last, detail: "Saved output unavailable: " + last + ". Playback route unconfirmed.", missing: true)
    }
}

/// A nil read cannot become 0%, a mute indicator or a writable slider.
struct AudioOutputReadback: Equatable {
    let percent: Double?
    let muted: Bool?
    let writable: Bool

    init(level: Float? = nil, mute: Bool? = nil, writable: Bool = false) {
        let resolved = level.flatMap { $0.isFinite ? Double(min(1, max(0, $0))) * 100 : nil }
        percent = resolved
        muted = mute ?? resolved.map { $0 == 0 }
        self.writable = writable
    }

    static func measured(_ device: AudioOutputDevice) -> Self? {
        guard let value = AudioOutputService.readback(for: device) else { return nil }
        return Self(level: value.level, mute: value.mute, writable: value.writable)
    }

    var adjustable: Bool { writable && percent != nil }
    var label: String {
        if muted == true { return "Muted" }
        if let percent { return "\(Int(percent.rounded()))%" }
        return writable ? "Level unavailable" : "Device volume"
    }
}

/// A toggle is an instruction to do the action that was shown, not to
/// silently reverse a change made by a key or another app. Admit a click
/// only after one live read; a stale menu does not start polling the device.
struct AudioMuteIntent {
    let device: AudioOutputDevice
    let muted: Bool

    init?(_ device: AudioOutputDevice?, reading: AudioOutputReadback) {
        guard let device, !device.uid.isEmpty, let muted = reading.muted else { return nil }
        self.device = device
        self.muted = muted
    }

    func accepts(_ current: AudioOutputDevice?, reading: AudioOutputReadback,
                 read: (AudioOutputDevice) -> AudioOutputReadback?) -> Bool {
        device == current && muted == reading.muted && read(device)?.muted == muted
    }
}

/// Sliders cannot follow a change of hardware mid-drag, even when the
/// previous device comes back before mouse-up. A keyboard step has no origin.
struct AudioDeviceGesture {
    private var origin: AudioOutputDevice?
    private var interrupted = false
    var active: Bool { origin != nil }

    mutating func begin(_ device: AudioOutputDevice) {
        if origin == nil { origin = device }
    }

    func allows(_ device: AudioOutputDevice) -> Bool {
        !interrupted && !device.uid.isEmpty && (origin == nil || origin == device)
    }

    mutating func deviceChanged() {
        interrupted = active
    }

    mutating func end() {
        origin = nil
        interrupted = false
    }
}

/// Keep the latest master volume draft until the write settles and discard
/// callbacks from a previous device or an earlier point in the same gesture.
struct AudioVolumeInteraction {
    private var gesture = AudioDeviceGesture()
    private var latest: UUID?
    private(set) var draft: Double?
    var busy: Bool { latest != nil || gesture.active }

    mutating func beginDrag(_ device: AudioOutputDevice) { gesture.begin(device) }

    mutating func request(_ value: Double, on device: AudioOutputDevice) -> UUID? {
        guard gesture.allows(device), value.isFinite, (0...100).contains(value) else { return nil }
        let token = UUID()
        draft = value
        latest = token
        return token
    }

    mutating func endDrag() {
        gesture.end()
        if latest == nil { draft = nil }
    }

    mutating func deviceChanged() {
        gesture.deviceChanged()
        latest = nil
        draft = nil
    }

    mutating func finish(_ token: UUID) -> Bool {
        guard latest == token else { return false }
        latest = nil
        if !gesture.active { draft = nil }
        return true
    }
}

/// System output above the per-app mixer. Only the master changes macOS's
/// default output; the controls on application strips change saved routes.
struct AudioMasterLine: View {
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var outputs: AudioWorkspaceOutputs
    @EnvironmentObject private var updates: AudioMixerSurface
    private var service: AppAudioMixerService { updates.service }
    /// A nonactivating panel has no active SwiftUI Scene.
    var floating = false
    /// 9.4: as the output's card at the end of the sound lines.
    var card = false
    @State private var switching: AudioOutputDevice?
    @State private var muting = false
    @State private var level = AudioOutputReadback()
    @State private var interaction = AudioVolumeInteraction()
    @State private var issue: String?
    @State private var changedOutput: String?
    @State private var loaded = false

    private var directory: AudioWorkspaceDirectory { outputs.directory }
    private var isMuted: Bool { level.muted == true }
    private var volume: Double { interaction.draft ?? level.percent ?? 0 }
    private var canMute: Bool { directory.current != nil && level.muted != nil && switching == nil && !muting && !interaction.busy }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            if !loaded {
                ProgressView().controlSize(.small).accessibilityLabel("Reading outputs")
            } else if directory.devices.isEmpty {
                AOMInlineEmpty(symbol: "hifispeaker", message: "No output found. Connect a device, then refresh.",
                               actionTitle: "Refresh") { refresh() }
            } else {
                masterControls
            }
            if let issue {
                AOMNotice(.warning, "Check System Output", detail: issue) {
                    Button("Read Again") { self.issue = nil; refresh() }
                    Button("Sound Settings…") { AudioSystemSettings.openSound() }
                        .disabled(PresetManager.isUIPreview)
                }
            } else if service.soundEnabled, let error = service.lastError {
                AOMNotice(.warning, "Audio needs attention", detail: error) {
                    Button("Reconnect") { service.reconnectAll() }
                }
            } else if service.soundEnabled && service.airPlayRecovering {
                AOMNotice(info: "Reconnecting HomePod", detail: "Playback continues natively until the receiver answers again.")
            } else if let changedOutput {
                AOMNotice(.info, "System Output Changed", detail: changedOutput) {
                    Button("Dismiss") { self.changedOutput = nil }
                }
            }
        }
        .contextMenu {
            let shown = AudioMuteIntent(directory.current, reading: level)
            Button(shown?.muted == true ? "Unmute Output" : "Mute Output") { toggleMute(from: shown) }
                .disabled(!canMute || shown == nil)
            Divider()
            Button("Sound Settings…") { AudioSystemSettings.openSound() }
                .disabled(PresetManager.isUIPreview)
        }
        .aomVisibleTask(id: floating ? service.isShowing : scenePhase == .active) {
            if PresetManager.isUIPreview { refresh(); return }
            guard floating ? service.isShowing : scenePhase == .active else { return }
            // 9.2: when it changed; every output was read every two seconds.
            for await _ in AudioLevelListener.changes(of: .output) { refresh() }
        }
    }

    /// 7.66 (redesign P0): the default output on one line — the device as a
    /// menu, Mute, the volume and its figure (the Sound menu's order). The
    /// device cards, which cut long names in the middle, are gone.
    private var masterControls: some View {
        let shown = AudioMuteIntent(directory.current, reading: level)
        return Group {
            if card {
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    outputMenu
                    HStack(spacing: AOMSpace.x2) { levelControls(shown) }
                }
                .padding(AOMSpace.x3)
                .frame(maxWidth: .infinity, minHeight: AOMFeatureSize.outputCardHeight, alignment: .topLeading)
            } else {
                if floating {
                    HStack(spacing: AOMSpace.x3) {
                        outputMenu.frame(minWidth: 116, alignment: .leading)
                        levelControls(shown)
                    }
                    .padding(.horizontal, AOMSpace.x4)
                    .padding(.vertical, AOMSpace.x3)
                    .aomObjectCard()
                } else {
                    // The name whole on one line with the slider, or over it
                    // (Control Center's Sound), never broken beside it.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: AOMSpace.x3) {
                            outputMenu.fixedSize()
                            levelControls(shown).layoutPriority(1)
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            outputMenu
                            HStack(spacing: AOMSpace.x2) { levelControls(shown) }
                        }
                    }
                    .padding(.horizontal, AOMSpace.x5)
                    .padding(.vertical, AOMSpace.x2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .aomModuleGround()
                }
            }
        }
    }

    @ViewBuilder private func levelControls(_ shown: AudioMuteIntent?) -> some View {
            Button { toggleMute(from: shown) } label: {
                Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .foregroundStyle(isMuted ? AOMColor.dangerText : AOMColor.textSecondary)
                    .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(!canMute)
            .accessibilityLabel(isMuted ? "Unmute output" : "Mute output")
            .help(isMuted ? "Unmute output" : "Mute output")
            if let current = directory.current, level.adjustable {
                if floating { stepVolume(-5, device: current) }
                Slider(value: Binding(get: { volume }, set: { adjust($0, device: current) }),
                       in: 0...100, onEditingChanged: { editing in
                    if editing { interaction.beginDrag(current) }
                    else { interaction.endDrag(); refresh() }
                })
                .frame(minWidth: 96, maxWidth: .infinity)
                .tint(AOMColor.accent)
                .disabled(switching != nil || muting)
                .accessibilityLabel("Output volume for \(directory.name(current))")
                .accessibilityValue("\(Int(volume.rounded())) percent")
                .onDisappear { interaction.endDrag() }
                if floating { stepVolume(5, device: current) }
                Text("\(Int(volume.rounded()))%")
                    .aomText(card ? AOMFont.headline.monospacedDigit() : AOMFont.metricLarge, isMuted ? AOMColor.textGuide : AOMColor.text)
                    .contentTransition(.numericText())
                    .frame(minWidth: card ? 40 : 60, alignment: .trailing)
                    .accessibilityHidden(true)
            } else {
                Text(directory.current == nil ? "No current output" :
                        (level.writable ? "Level unavailable. Read again." : "Set volume on the device."))
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                if directory.current == nil || level.writable {
                    Button("Refresh") { refresh() }
                }
                Spacer(minLength: 0)
            }
    }

    private func stepVolume(_ step: Double, device: AudioOutputDevice) -> some View {
        Button {
            adjust(min(100, max(0, volume + step)), device: device)
        } label: {
            Image(systemName: step < 0 ? "speaker.minus" : "speaker.plus")
        }
        .buttonStyle(.plain)
        .disabled(switching != nil || muting || interaction.busy)
        .accessibilityLabel(step < 0 ? "Volume down 5%" : "Volume up 5%")
    }

    /// The current output, with the others to switch the Mac's default to.
    /// Apps with a saved output keep it.
    private var outputMenu: some View {
        let current = directory.current
        let status = AudioRouteState.system(uid: current?.uid, issue: issue != nil || (level.writable && level.percent == nil),
                                            switching: switching != nil, apps: service.soundEnabled ? service.apps : [])
        let state = status.systemLabel(airPlay: directory.currentIsAirPlay, muted: isMuted)
        let title = current.map(directory.name) ?? "No output"
        return Menu {
            ForEach(directory.devices) { device in
                Toggle(isOn: Binding(get: { device == directory.current }, set: { if $0 { choose(device) } })) {
                    Label(directory.name(device), systemImage: AudioOutputSymbol.symbol(for: device.name))
                }
            }
            Divider()
            Button("Sound Settings…") { AudioSystemSettings.openSound() }
                .disabled(PresetManager.isUIPreview)
        } label: {
            HStack(spacing: AOMSpace.x2) {
                AOMTitleMark(AudioOutputSymbol.symbol(for: current?.name ?? ""), font: .title.weight(.medium))
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: AOMSpace.x1) {
                        Text(title)
                            .aomText(AOMFont.section, AOMColor.text)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        Image(systemName: "chevron.down")
                            .aomText(AOMFont.badge, AOMColor.textSecondary)
                    }
                    Text(state)
                        .aomText(AOMFont.callout, status.color)
                        .lineLimit(2)
                }
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .disabled(switching != nil || muting || interaction.busy)
        .accessibilityLabel("System output")
        .accessibilityValue("\(title), \(state)")
        .help(switching.map { "Switching to \(directory.name($0))" }
              ?? "\(title). Apps with a saved output keep it.")
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .onAppear {
            guard PresetManager.isUIPreview else { return }
            AOMPreviewLayoutReport.note("Audio Mixing", [
                "master": status.rawValue, "masterAdjustable": level.adjustable && current != nil
            ])
        }
        .onChange(of: status) { _, value in
            AOMPreviewLayoutReport.note("Audio Mixing", ["master": value.rawValue])
        }
        .aomPreviewSection("audio.outputs", [
            "count": directory.devices.count,
            "sampleSpeakers": directory.current?.uid == "sample.speakers",
            "headphones": directory.devices.contains(where: { $0.uid == "sample.headphones" })
        ])
#endif
    }

    private func stillCurrent(_ device: AudioOutputDevice) -> Bool {
        AudioOutputService.currentDeviceID() == device.id &&
            AudioOutputService.deviceUID(device.id) == device.uid
    }

    private func adjust(_ newValue: Double, device: AudioOutputDevice) {
        guard !PresetManager.isUIPreview, switching == nil, !muting, level.adjustable else { return }
        guard device == directory.current, stillCurrent(device), let token = interaction.request(newValue, on: device) else {
            interaction.deviceChanged()
            refresh()
            issue = "The output changed. Release the slider and check the selected device."
            return
        }
        issue = nil
        AudioOutputService.shared.setVolume(percent: newValue, expected: device) { ok in
            guard interaction.finish(token) else { return }
            if !interaction.busy || !ok { refresh() }
            if !ok { issue = "Volume wasn’t confirmed. Check the level before trying again." }
        }
    }

    private func toggleMute(from shown: AudioMuteIntent?) {
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests, switching == nil,
              !muting, !interaction.busy else { return }
        guard let shown, shown.accepts(directory.current, reading: level, read: AudioOutputReadback.measured) else {
            refresh()
            issue = "Output or mute changed. Check the updated status and try again."
            return
        }
        issue = nil
        muting = true
        AudioOutputService.shared.toggleOutputMute(expected: shown.device) { ok in
            muting = false
            refresh()
            if !ok { issue = "Mute wasn’t confirmed. Check the selected output." }
        }
    }

    private func choose(_ device: AudioOutputDevice) {
        guard !PresetManager.isUIPreview, switching == nil, !muting, !interaction.busy,
              device != directory.current, !device.uid.isEmpty else { return }
        guard AudioOutputService.string(device.id, kAudioDevicePropertyDeviceUID) == device.uid else {
            refresh()
            issue = "The chosen output changed. Check the device list and try again."
            return
        }
        switching = device
        issue = nil
        AudioOutputService.shared.select(name: device.name, uid: device.uid) { ok in
            switching = nil
            refresh()
            if !ok || directory.current?.uid != device.uid {
                issue = "Couldn’t confirm \(directory.name(device)). Reconnect it or choose another output."
            }
        }
    }

    private func refresh() {
        if PresetManager.isUIPreview {
            let samples = [
                AudioOutputDevice(id: UInt32.max - 1, uid: "sample.speakers", name: "MacBook Speakers"),
                AudioOutputDevice(id: UInt32.max - 2, uid: "sample.headphones", name: "USB Headphones")
            ]
            outputs.update(AudioWorkspaceDirectory(devices: samples, currentID: samples[0].id))
            level = AudioOutputReadback(level: 0.58, mute: false, writable: true)
            loaded = true
            return
        }
        let devices = AudioOutputService.devices()
        let id = AudioOutputService.currentDeviceID()
        let current = devices.first { $0.id == id }
        // Query transport only on discovery, not in app rows or per tick.
        let transports: [String: UInt32]
        let airPlay: Set<String>
        if devices == directory.devices {
            transports = directory.transports
            airPlay = directory.airPlay
        } else {
            transports = devices.reduce(into: [:]) { table, device in
                table[device.uid] = AudioOutputRestore.transportType(of: device.id)
            }
            airPlay = Set(transports.compactMap { $0.value == kAudioDeviceTransportTypeAirPlay ? $0.key : nil })
        }
        let measured = current.flatMap(AudioOutputReadback.measured)
        let reading = measured ?? AudioOutputReadback()
        let stable = measured != nil
        let next = AudioWorkspaceDirectory(devices: devices, currentID: stable ? id : nil,
                                           airPlay: airPlay, transports: transports)
        if directory.current != next.current {
            interaction.deviceChanged()
            issue = nil
            changedOutput = nil
            if loaded, let current = next.current {
                changedOutput = "\(next.name(current)). Saved app outputs are unchanged."
            }
        }
        outputs.update(next)
        level = reading
        loaded = true
    }
}

/// The symbol an output wears, read from its name (AirPods, HomePod,
/// headphones, a display); a plain speaker otherwise.
enum AudioOutputSymbol {
    static func symbol(for name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("airpods") { return "airpods" }
        if lower.contains("homepod") { return "homepod" }
        if lower.contains("headphone") || lower.contains("headset") { return "headphones" }
        if lower.contains("macbook") { return "laptopcomputer" }
        if lower.contains("display") || lower.contains("monitor") || lower.contains("studio") { return "display" }
        return "hifispeaker"
    }
}

/// The first row under Devices: Magic Boost for everything the output plays
/// and its preset (the output's mute and volume are on the master line).
private struct OutputBoostRow: View {
    @EnvironmentObject private var updates: AudioMixerSurface
    private var service: AppAudioMixerService { updates.service }

    var body: some View {
        HStack(spacing: AOMSpace.x3) {
            HStack(spacing: AOMSpace.x2) {
                DeviceGlyph(symbol: "hifispeaker")
                DeviceTitle("Output")
            }
            // 9.3.1: the button lit while the HomePod that plays runs each
            // app's own boost and not this one.
            if service.airPlayProcessingActive, AirPlayDirectStream.isEnabled() {
                Text("Not for the HomePod playing now. There, turn on Magic Boost for each app.")
                    .aomText(AOMFont.caption, AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: AOMSpace.x2)
            MagicBoostButton(isOn: service.allAppsBoostEnabled, label: "Magic Boost for the output") {
                service.allAppsBoostEnabled.toggle()
            }
            .disabled(!service.isSupported)
            AudioBoostPresetPicker(bundleID: nil, style: .menu)
                .disabled(!service.isSupported || !service.allAppsBoostEnabled)
        }
        .audioRowPadding()
    }
}

/// The label column of an expanded row's settings. The controls carry their
/// own accessibility labels, so VoiceOver skips this one.
private struct PanelLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .aomText(AOMFont.caption, AOMColor.textGuide)
            .lineLimit(1)
            .frame(width: AudioRowMetrics.panelLabelWidth, alignment: .leading)
            .accessibilityHidden(true)
    }
}

/// "L" and "R" at the ends of a balance slider.
private struct BalanceEnd: View {
    let side: String
    init(_ side: String) { self.side = side }
    var body: some View {
        Text(side)
            .aomText(AOMFont.badge.weight(.semibold), AOMColor.textGuide)
            .accessibilityHidden(true)
    }
}

/// Expanded output controls: equalizer, balance and HomePod effects, in the
/// same label column as an app's effects.
private struct OutputEffectsPanel: View {
    @EnvironmentObject private var updates: AudioMixerSurface
    private var service: AppAudioMixerService { updates.service }
    @EnvironmentObject private var outputs: AudioWorkspaceOutputs
    @State private var gesture = AudioDeviceGesture()
    @State private var balance: Float = 0
    @State private var canAdjustBalance = false
    @State private var showEQ = false

    var body: some View {
        let output = outputs.directory.current
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack(spacing: AOMSpace.x3) {
                PanelLabel("Equalizer")
                Toggle("Equalizer", isOn: updates.binding(\.eqEnabled))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
                AOMPopUp("Output equalizer preset", selection: updates.binding(\.eqPreset)) {
                    ForEach(Array(AudioEQ.presets.keys.sorted()), id: \.self) { Text($0).tag($0) }
                    if service.eqPreset == "Custom" { Text("Custom").tag("Custom") }
                }
                .labelsHidden().fixedSize()
                .disabled(!service.eqEnabled)
                Button("Edit…") { showEQ = true }
                    .accessibilityLabel("Edit the output equalizer")
                Spacer(minLength: 0)
            }
            .disabled(!service.soundEnabled)
            HStack(spacing: AOMSpace.x3) {
                PanelLabel("System balance")
                HStack(spacing: AOMSpace.x1) {
                    BalanceEnd("L")
                    AudioAdjustmentSlider(scale: .outputBalance, value: Binding(get: { Double(balance) }, set: { newValue in
                        setBalance(Float(newValue), expected: output)
                    }), onEditingChanged: { editing in
                        if editing, let output { gesture.begin(output) }
                        else { gesture.end(); readBalance() }
                    })
                    .accessibilityLabel("Output balance")
                    .accessibilityValue(AudioBalance.spokenValue(balance))
                    BalanceEnd("R")
                }
                .frame(width: AOMRowControlMetrics.sliderWidth)
                .disabled(!canAdjustBalance)
                RowValue(text: canAdjustBalance ? AudioBalance.shortLabel(balance) : "—")
                    .accessibilityHidden(true)
                    .help(canAdjustBalance ? "" : "This output has one volume for both sides, as a HomePod does")
                Button("Center") { setBalance(0, expected: output) }
                    .disabled(!canAdjustBalance || gesture.active || balance == 0)
                Spacer(minLength: 0)
            }
            AirPlayProcessingControls(labelWidth: AudioRowMetrics.panelLabelWidth)
                .disabled(!service.soundEnabled)
        }
        .padding(.leading, AOMSpace.rowSymbolInset)
        .padding(.trailing, AOMSpace.rowInset)
        .padding(.bottom, AOMSpace.x3)
        .onChange(of: output, initial: true) { _, _ in
            gesture.deviceChanged()
            readBalance()
        }
        .onDisappear { gesture.end() }
        .aomSheet(isPresented: $showEQ) {
            EqualizerSheet(title: "Output Equalizer", subtitle: "Applies after each app’s own equalizer",
                           enabled: updates.binding(\.eqEnabled), preset: updates.binding(\.eqPreset),
                           gains: service.eqGains, onBands: { service.setBands($0) },
                           onDone: { showEQ = false })
        }
    }

    private func setBalance(_ value: Float, expected device: AudioOutputDevice?) {
        guard !PresetManager.isUIPreview, canAdjustBalance, let device, gesture.allows(device) else { return }
        guard device == outputs.directory.current, AudioOutputService.setBalance(value, expected: device) else {
            gesture.deviceChanged()
            readBalance()
            return
        }
        balance = value
    }

    private func readBalance() {
        guard !PresetManager.isUIPreview, let device = outputs.directory.current,
              AudioOutputService.canAdjustBalance(expected: device) else {
            canAdjustBalance = false
            balance = 0
            return
        }
        balance = AudioOutputService.currentBalance(expected: device)
        canAdjustBalance = true
    }
}

/// Keep the selection and its tags together. Core Audio may report a new
/// default while the list still contains the disconnected device.
struct AudioInputPickerSnapshot: Equatable {
    let devices: [AudioOutputDevice]
    let selectedUID: String

    init(devices: [AudioOutputDevice] = [], currentID: AudioOutputDevice.ID? = nil) {
        self.devices = devices
        selectedUID = currentID.flatMap { id in devices.first { $0.id == id }?.uid } ?? ""
    }

    var current: AudioOutputDevice? {
        guard !selectedUID.isEmpty else { return nil }
        return devices.first { $0.uid == selectedUID }
    }

    var unavailableLabel: String? {
        guard selectedUID.isEmpty else { return nil }
        return devices.isEmpty ? "No Input Device" : "Current Input Unavailable"
    }
}

private struct InputDeviceRow: View {
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var toast: AOMToastModel
    @State private var input = AudioInputPickerSnapshot()
    @State private var gesture = AudioDeviceGesture()
    @State private var volume: Double?
    @State private var isMuted = false
    @State private var canAdjustVolume = false
    @State private var canMute = false

    var body: some View {
        let device = input.current
        HStack(spacing: AOMSpace.x3) {
            HStack(spacing: AOMSpace.x2) {
                DeviceGlyph(symbol: "mic")
                DeviceTitle("Input")
                AOMPopUp("Input device", selection: Binding(
                    get: { input.selectedUID },
                    set: { uid in
                        guard !PresetManager.isUIPreview, !gesture.active,
                              !uid.isEmpty, uid != input.selectedUID,
                              input.devices.contains(where: { $0.uid == uid }) else { return }
                        if !AudioOutputService.selectInput(uid: uid) {
                            toast.show("macOS didn’t switch the input. Reconnect it and try again.", tone: .danger)
                        }
                        refresh()
                    })) {
                    if let message = input.unavailableLabel {
                        Text(message).tag("").disabled(true)
                    }
                    ForEach(input.devices) { Text($0.name).tag($0.uid) }
                }
                .disabled(input.devices.isEmpty || gesture.active)
                .labelsHidden().fixedSize()
            }
            Spacer(minLength: AOMSpace.x2)
            MuteButton(symbol: isMuted ? "mic.slash.fill" : "mic.fill", muted: isMuted) {
                toggleMute(expected: device)
            }
            .disabled(!canMute || gesture.active)
            .accessibilityLabel(!canMute ? "Microphone mute unavailable" : isMuted ? "Unmute microphone" : "Mute microphone")
            .help(canMute ? (isMuted ? "Unmute microphone" : "Mute microphone") : "This input has no mute control")
            Slider(value: Binding(get: { volume ?? 0 }, set: { newValue in
                guard !PresetManager.isUIPreview, canAdjustVolume, let device, gesture.allows(device) else { return }
                guard input.current == device, AudioOutputService.setInputVolume(percent: newValue, expected: device) else {
                    gesture.deviceChanged()
                    refresh()
                    return
                }
                volume = newValue
                if let muted = AudioOutputService.inputMuteState(device.id) {
                    isMuted = muted
                } else {
                    canMute = false
                }
            }), in: 0...100, onEditingChanged: { editing in
                if editing, let device { gesture.begin(device) }
                else { gesture.end(); refresh() }
            })
            .audioRowSlider()
            .disabled(!canAdjustVolume || volume == nil)
            .opacity(volume == nil ? 0 : 1)
            .accessibilityLabel("Microphone input volume")
            .accessibilityValue(volume.map { "\(Int($0.rounded())) percent" } ?? "Unavailable")
            RowValue(text: volume.map { "\(Int($0.rounded()))%" } ?? "—")
            BoostColumnsPlaceholder()
        }
        .audioRowPadding()
        .contentShape(Rectangle())
        .contextMenu {
            if canMute && !gesture.active {
                Button(isMuted ? "Unmute Microphone" : "Mute Microphone") {
                    toggleMute(expected: device)
                }
                Divider()
            }
            Button("Sound Settings…") { AudioSystemSettings.openSound() }
        }
        .onDisappear { gesture.end() }
        .aomVisibleTask(id: scenePhase) {
            guard !PresetManager.isUIPreview, scenePhase == .active else { return }
            for await _ in AudioLevelListener.changes(of: .input) { refresh() }
        }
    }

    private func toggleMute(expected device: AudioOutputDevice?) {
        guard !PresetManager.isUIPreview, canMute, !gesture.active, let device, device == input.current else { return }
        if AudioOutputService.toggleInputMute(expected: device) == nil {
            toast.show("Mute wasn’t confirmed by \(device.name). Check it before you speak.", tone: .danger)
        }
        refresh()
    }

    private func refresh() {
        guard !PresetManager.isUIPreview else { return }
        let devices = AudioOutputService.inputDevices()
        let snapshot = AudioInputPickerSnapshot(devices: devices, currentID: AudioOutputService.currentInputDeviceID())
        if snapshot.current != input.current { gesture.deviceChanged() }
        guard let device = snapshot.current, AudioOutputService.deviceUID(device.id) == device.uid else {
            markUnavailable(devices)
            return
        }
        let level = AudioOutputService.inputVolume(device.id)
        let muted = AudioOutputService.inputMuteState(device.id)
        let writable = AudioOutputService.canAdjustInputVolume()
        let hasMuteControl = muted != nil && AudioOutputService.canMuteInput()
        guard AudioOutputService.currentInputDeviceID() == device.id,
              AudioOutputService.deviceUID(device.id) == device.uid else {
            markUnavailable(devices)
            return
        }
        input = snapshot
        if !gesture.active || !gesture.allows(device) {
            volume = level.flatMap { $0.isFinite ? Double(min(1, max(0, $0))) * 100 : nil }
        }
        canAdjustVolume = writable && level != nil
        canMute = hasMuteControl
        isMuted = muted ?? false
    }

    private func markUnavailable(_ devices: [AudioOutputDevice]) {
        gesture.deviceChanged()
        input = AudioInputPickerSnapshot(devices: devices)
        volume = nil
        canAdjustVolume = false
        canMute = false
        isMuted = false
    }
}

private struct SoundEffectsRow: View {
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var alerts = AudioAlertVolume.shared
    @State private var refreshID = 0

    private var phase: AudioAlertVolume.State { alerts.state }
    private var isMuted: Bool { phase == .ready(0) }
    private var muteLabel: String { isMuted ? "Unmute system alerts" : "Mute system alerts" }

    var body: some View {
        let target = alerts.muteTarget
        HStack(spacing: AOMSpace.x3) {
            HStack(spacing: AOMSpace.x2) {
                DeviceGlyph(symbol: "bell")
                DeviceTitle("Sound effects")
            }
            .help("Alerts and notification sounds")
            Spacer(minLength: AOMSpace.x2)
            switch phase {
            case .reading:
                ProgressView().controlSize(.small).accessibilityLabel("Reading system alert volume")
            case .unavailable, .unconfirmed:
                HStack(spacing: AOMSpace.x2) {
                    Text(phase == .unavailable ? "Alert volume unavailable" : "Couldn’t confirm alert volume")
                        .aomText(AOMFont.callout, AOMColor.warningText)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Read Again") { refreshID &+= 1 }
                        .accessibilityLabel("Read system alert volume again")
                }
#if DEBUG || AOM_INTERNAL_PREVIEWS
                .aomPreviewSection("audio.alerts", [
                    "unavailable": phase == .unavailable, "muteAvailable": alerts.muteTarget != nil,
                    "applying": alerts.applying
                ])
#endif
            case .ready(let percent), .applying(let percent):
                let help = alerts.applying ? "Setting alert volume"
                    : isMuted && target == nil ? "Move the slider to unmute alerts" : muteLabel
                MuteButton(symbol: alerts.applying ? "ellipsis" : isMuted ? "bell.slash.fill" : "bell.fill",
                           muted: isMuted) { toggleMute(target) }
                    .accessibilityLabel(help)
                    .help(help)
                    .disabled(target == nil || PresetManager.isUIPreview)
                Slider(value: Binding(get: { Double(percent) }, set: { alerts.set($0) }), in: 0...100)
                    .audioRowSlider()
                    .disabled(PresetManager.isUIPreview)
                    .accessibilityLabel("System alert volume")
                    .accessibilityValue(alerts.applying ? "Setting \(percent) percent" : "\(percent) percent")
                RowValue(text: alerts.applying ? "Setting…" : "\(percent)%")
                    .accessibilityHidden(true)
                BoostColumnsPlaceholder()
            }
        }
        .audioRowPadding()
        .contentShape(Rectangle())
        .contextMenu {
            if let target {
                Button(target == 0 ? "Mute System Alerts" : "Unmute System Alerts") { toggleMute(target) }
                Divider()
            }
            Button("Sound Settings…") { AudioSystemSettings.openSound() }
                .disabled(PresetManager.isUIPreview)
        }
        .aomVisibleTask(id: scenePhase == .active ? refreshID : nil) {
            guard scenePhase == .active || PresetManager.isUIPreview else { return }
            await alerts.refresh()
        }
    }

    private func toggleMute(_ target: Int?) {
        guard !PresetManager.isUIPreview else { return }
        alerts.applyMuteTarget(target)
    }
}

/// Opens System Settings › Sound (the context-menu way to the system pane).
private enum AudioSystemSettings {
    static func openSound() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - Shared row controls

/// SoundSource's Magic Boost button: a waveform that lights when on.
struct MagicBoostButton: View {
    @Environment(\.isEnabled) private var isEnabled
    let isOn: Bool
    let label: String
    var savedOnly = false
    let action: () -> Void
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
        Button(action: action) {
            Image(systemName: "waveform.badge.plus")
                .aomText(AOMFont.callout.weight(.semibold), isOn && isEnabled && !savedOnly ? AOMColor.accent : AOMColor.textSecondary)
                .frame(width: AudioRowMetrics.buttonWidth, height: AudioRowMetrics.buttonHeight)
                .overlay {
                    if isOn {
                        shape.strokeBorder(isEnabled && !savedOnly ? AOMColor.accent : AOMColor.strongLine, lineWidth: 1)
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(isEnabled && !savedOnly ? (isOn ? "On" : "Off") : (isOn ? "Saved on" : "Saved off"))
        .help(!isEnabled || savedOnly ? "Saved Magic Boost setting" : isOn ? "Magic Boost on: lifts quiet passages" : "Magic Boost")
    }
}

/// The trailing disclosure, drawn like `AOMDisclosureRows`: a chevron that
/// turns down while the row's effects are open.
private struct DisclosureButton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var expanded: Bool
    let label: String
    let onToggle: () -> Void
    var body: some View {
        Button {
            onToggle()
            withAnimation(AOMCraftMotion.resolve(AOMCraftMotion.inlineFold, reduceMotion: reduceMotion)) { expanded.toggle() }
        } label: {
            Image(systemName: expanded ? "chevron.down" : "chevron.right")
                .font(AOMFont.caption.weight(.semibold))
                .foregroundStyle(AOMColor.textSecondary)
                .frame(width: AudioRowMetrics.buttonWidth, height: AudioRowMetrics.buttonHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
        .help(expanded ? "Hide \(sentenceLabel)" : "Show \(sentenceLabel)")
    }

    /// "Effects for Safari" → "effects for Safari": only the first letter is
    /// lowered, so app names keep their capitals.
    private var sentenceLabel: String { label.prefix(1).lowercased() + label.dropFirst() }
}

// MARK: - Application row

struct ApplicationAudioRow: View {
    @EnvironmentObject private var updates: AudioMixerSurface
    private var service: AppAudioMixerService { updates.service }
    @EnvironmentObject private var outputs: AudioWorkspaceOutputs
    private var presentation: AudioMixPresentation {
        outputs.presentation(for: app, enabled: service.soundEnabled, airPlayEffects: service.airPlayProcessingEnabled)
    }
    @EnvironmentObject private var toast: AOMToastModel
    @Environment(\.undoManager) private var undoManager
    let app: AppAudioState
    /// D18: the app shown in the page's inspector, and whether the inspector
    /// is on screen (then the chevron selects instead of expanding).
    let isSelected: Bool
    let inspectorShown: Bool
    let compact: Bool
    let showsMeters: Bool
    let onSelect: () -> Void
    @State private var volume: Double
    @State private var expanded: Bool

    init(app: AppAudioState, isSelected: Bool, inspectorShown: Bool, compact: Bool, showsMeters: Bool = true,
         initiallyExpanded: Bool = false, onSelect: @escaping () -> Void) {
        self.app = app
        self.isSelected = isSelected
        self.inspectorShown = inspectorShown
        self.showsMeters = showsMeters
        self.onSelect = onSelect
        self.compact = compact
        _volume = State(initialValue: Double(min(max(app.gain, 0), 1)) * Double(app.overdrive))
        _expanded = State(initialValue: initiallyExpanded)
    }

    var body: some View {
        let display = presentation
        VStack(alignment: .leading, spacing: 0) {
            row(display)
                .audioRowPadding()
                // Grey while mixing is off; the plate keeps the page's colour.
                .saturation(service.soundEnabled ? 1 : 0)
                .contentShape(Rectangle())
                .background { AOMRowPlate(selected: inspectorShown && isSelected, inset: AOMSpace.x1 + AOMSpace.x0_5) }
                .aomCalmHover(radius: AOMRadius.card)
                // Clicking a row (or a control on it) makes it the inspected app.
                .simultaneousGesture(TapGesture().onEnded { onSelect() })
                .contextMenu { AudioAppMenuItems(app: app, mix: display, service: service, toast: toast, undoManager: undoManager) }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(app.name)
                .accessibilityAddTraits(.aomSelected(inspectorShown && isSelected))
                .accessibilityActions {
                    if display.canInspect {
                        Button(expanded && !inspectorShown ? "Hide Effects" : "Show Effects") {
                            onSelect()
                            if !inspectorShown { expanded.toggle() }
                        }
                        Button(service.isFavorite(app.bundleID) ? "Remove from Favorites" : "Add to Favorites") {
                            service.toggleFavorite(app.bundleID)
                        }
                    }
                }

            if expanded && !inspectorShown {
                ApplicationAudioEffects(app: app, stacked: compact, showsRoute: false)
                    .padding(compact ? AOMSpace.x2 : 0)
                    .saturation(service.soundEnabled ? 1 : 0)
                    .transition(.opacity)
            }
        }
        .onChange(of: app.gain) { _, _ in volume = combined }
        .onChange(of: app.overdrive) { _, _ in volume = combined }
        .onChange(of: service.soundEnabled) { _, _ in volume = combined }
    }

    private func row(_ display: AudioMixPresentation) -> some View {
        let until = display.activeMuteEnd(muted: app.muted, deadline: service.timedMuteEnds[app.bundleID])
        return HStack(spacing: compact ? AOMSpace.x1 : AOMSpace.x3) {
            HStack(spacing: AOMSpace.x2) {
                AudioIdentityIcon(app: app, size: AOMIcon.launcherTile)
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    HStack(spacing: AOMSpace.x1) {
                        Text(app.name).font(AOMFont.headline).lineLimit(1).truncationMode(.middle)
                            .help(app.name)
                            .accessibilityValue(display.showsPlayback ? "Playing" : "")
                        if service.isFavorite(app.bundleID) {
                            Image(systemName: "star.fill").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                                .accessibilityLabel("Favorite")
                        }
                        if display.showsPlayback && service.hasEffects(app) {
                            Text("FX").aomText(AOMFont.badge, AOMColor.textGuide)
                                .accessibilityLabel("Effects applied")
                                .help("Audio effects are applied to \(app.name)")
                        }
                    }
                    if service.soundEnabled {
                        AudioAppStatusLabel(app: app, mix: display, timedMute: until != nil)
                    }
                }
            }
            .frame(minWidth: compact ? AudioRowMetrics.compactIdentityMinWidth
                   : AudioRowMetrics.nameMinWidth + AOMIcon.row + AOMSpace.x2,
                   maxWidth: .infinity, minHeight: AOMSize.rowDetail, alignment: .leading)
            AudioAppRouteMenu(app: app, compact: true)
                .frame(width: compact ? AudioRowMetrics.compactRouteWidth : AudioRowMetrics.routeWidth, alignment: .leading)
            volumeControls(display, until: until)
        }
    }

    @ViewBuilder private func volumeControls(_ display: AudioMixPresentation, until: Date?) -> some View {
        MuteButton(symbol: app.muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                   muted: app.muted && display.effectMode == .applied) {
            _ = service.toggleMute(bundleID: app.bundleID)
        }
        .accessibilityLabel(app.muted ? "Unmute \(app.name)" : "Mute \(app.name)")
        .accessibilityValue(display.effectMode == .applied ? (app.muted ? "Muted" : "Unmuted")
                            : (app.muted ? "Saved as muted" : "Saved as unmuted"))
        .disabled(!display.canEdit)
        .help(display.effectMode != .applied ? "Saved mute preference" : until.map { "Muted until \($0.formatted(date: .omitted, time: .standard))" }
              ?? (app.muted ? "Unmute" : "Mute"))
        // The single 0–400% track names the boost range instead of coloring it.
        AOMOverdriveSlider(value: Binding(get: { volume }, set: { setCombinedVolume($0) }),
                           isMuted: app.muted, isApplied: display.effectMode == .applied)
        // A separate signal line below the fixed gain track. The live
        // signal should never appear to be a moving volume control.
        .overlay {
            if showsMeters && display.showsMeter {
                AppAudioOnFaceMeter(reading: service.meters.reading(for: app), volume: volume,
                                    previewLevel: PresetManager.isUIPreview && app.isPlaying ? 0.62 : nil)
            }
        }
        .frame(height: AOMIcon.hitArea)
        .frame(minWidth: compact ? AudioRowMetrics.compactSliderMinWidth : AudioRowMetrics.sliderMinWidth,
               maxWidth: AudioRowMetrics.sliderMaxWidth)
        .disabled(!display.canEdit)
        .accessibilityLabel("Volume for \(app.name)")
        .accessibilityValue(display.volumeValue(volumeLabel))
        .accessibilityHint(volume > 1.0001 ? "Above 100 percent uses Volume Overdrive." : "")
        AudioVolumeValue(label: volumeLabel, decibels: AOMVolumeScale.decibels(volume), compact: compact)
            .help(display.effectMode != .applied ? "Stored volume, not currently applied"
                  : volume > 1.0001 ? "Volume Overdrive \(volumeLabel), \(AOMVolumeScale.decibels(volume))"
                  : "Volume, \(AOMVolumeScale.decibels(volume))")
        MagicBoostButton(isOn: app.magicBoost, label: "Magic Boost for \(app.name)", savedOnly: display.effectMode != .applied) {
            service.toggleMagicBoost(bundleID: app.bundleID)
        }
        .disabled(!display.canEdit)
        if inspectorShown {
            // D18: the effects are in the inspector; this shows them there.
            Button(action: onSelect) {
                Image(systemName: "sidebar.trailing")
                    .foregroundStyle(isSelected ? AOMColor.text : AOMColor.textSecondary)
                    .frame(width: AudioRowMetrics.buttonWidth, height: AudioRowMetrics.buttonHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Effects for \(app.name) in the inspector")
            .help("Show \(app.name)'s effects in the inspector")
        } else {
            DisclosureButton(expanded: $expanded, label: "Effects for \(app.name)", onToggle: onSelect)
                .disabled(!display.canInspect)
        }
    }

    private var combined: Double { Double(min(max(app.gain, 0), 1)) * Double(app.overdrive) }

    /// Keep the next arrow or VoiceOver action based on this gesture's
    /// saved value, even before the next engine snapshot arrives.
    private func setCombinedVolume(_ value: Double) {
        guard service.soundEnabled, presentation.canEdit else { return }
        onSelect()
        volume = AOMVolumeScale.stored(value)
        service.setVolume(value, bundleID: app.bundleID)
    }

    private var volumeLabel: String {
        "\(AOMVolumeScale.percent(volume))%"
    }

}

/// 9.5: what is played, into a file.
private struct SoundRecordMenu: View {
    let isSupported: Bool
    @ObservedObject private var recorder = SoundRecorder.shared

    var body: some View {
        Button { recorder.toggle(.mac) } label: {
            Label(recorder.source == nil ? "Record the Mac’s Sound" : "Stop Recording Sound", systemImage: recorder.source == nil ? "record.circle" : "stop.circle.fill")
        }
        .disabled(!isSupported)
        .help(recorder.source.map { "Stop recording the sound of \($0.name)" }
              ?? "Record everything the Mac plays to a file, without the microphone. For one app, use Record Its Sound in the app’s menu.")
    }
}

/// An app's menu, the same on its row and on its line.
struct AudioAppMenuItems: View {
    let app: AppAudioState
    let mix: AudioMixPresentation
    let service: AppAudioMixerService
    let toast: AOMToastModel
    let undoManager: UndoManager?

    var body: some View {
        Button(app.muted ? "Unmute" : "Mute") { _ = service.toggleMute(bundleID: app.bundleID) }
            .disabled(!mix.canEdit)
        Button(service.isFavorite(app.bundleID) ? "Remove from Favorites" : "Add to Favorites",
               systemImage: service.isFavorite(app.bundleID) ? "star.slash" : "star") {
            service.toggleFavorite(app.bundleID)
        }
        Button(service.isHidden(app.bundleID) ? "Show in List" : "Hide from List",
               systemImage: service.isHidden(app.bundleID) ? "eye" : "eye.slash") {
            service.toggleHidden(app.bundleID)
            toast.show(service.isHidden(app.bundleID) ? "\(app.name) hidden; Show All lists it under Hidden" : "\(app.name) shown", tone: .info)
        }
        Menu("Timed Mute") { AudioTimedMuteItems(service: service, bundleID: app.bundleID) }
            .disabled(!service.soundEnabled || app.bundleID.isEmpty)
        Divider()
        if SoundRecorder.shared.isRecording(app.bundleID) {
            Button("Stop Recording Its Sound") { SoundRecorder.shared.stop() }
        } else {
            Button("Record Its Sound") { SoundRecorder.shared.start(.app(bundleID: app.bundleID, name: app.name)) }
                .disabled(SoundRecorder.shared.source != nil || !service.isSupported || app.bundleID.isEmpty)
        }
        Divider()
        Button("Reset Effects") {
            ApplicationAudioEffects.reset(app, service: service, undoManager: undoManager, toast: toast)
        }
        .disabled(!mix.canEdit)
        if app.pid > 0 && service.soundEnabled {
            Button("Reconnect") { reconnect() }
        }
    }

    private func reconnect() {
        guard service.matches(app) else {
            toast.show("The app changed. Choose its current row to reconnect.", tone: .info)
            return
        }
        service.reconnect(pid: app.pid)
        toast.show("Reconnecting \(app.name)", tone: .info)
    }
}

/// 8.14: the Timed Mute choices, written once for the app row's menu and its
/// effects pane (the same eight lines stood in both).
struct AudioTimedMuteItems: View {
    private struct Choice { let seconds: TimeInterval; let title: String }
    private static let choices = [Choice(seconds: 30, title: "30 Seconds"), Choice(seconds: 60, title: "1 Minute"),
                                  Choice(seconds: 120, title: "2 Minutes"), Choice(seconds: 300, title: "5 Minutes")]
    let service: AppAudioMixerService
    let bundleID: String

    var body: some View {
        ForEach(Self.choices, id: \.seconds) { choice in
            Button(choice.title) { service.timedMute(bundleID: bundleID, seconds: choice.seconds) }
        }
        if service.timedMuteEnds[bundleID] != nil {
            Divider()
            Button("End Timed Mute") { service.cancelTimedMute(bundleID: bundleID) }
        }
    }
}

/// Rows and channels agree even when no native process icon is available.
/// A cache miss is remembered; a PID is never looked up as an app identity.
struct AudioIdentityIcon: View {
    let app: AppAudioState
    let size: CGFloat

    private var icon: NSImage? {
        app.bundlePath.map { AppMetadataCache.shared.fileIcon(for: URL(fileURLWithPath: $0)) }
            ?? (app.bundleID.hasPrefix("pid-") ? nil : AppMetadataCache.shared.icon(for: app.bundleID))
    }

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon).resizable().aspectRatio(contentMode: .fit)
            } else if let initial = app.name.first(where: { $0.isLetter || $0.isNumber }) {
                // Use the actual app name, including Hangul, rather than
                // identical dashed placeholders for every missing icon.
                Text(String(initial.uppercased().prefix(1)))
                    .aomText(AOMFont.callout.weight(.semibold), AOMColor.textGuide)
                    .frame(width: size, height: size)
                    .background(AOMColor.groupPressed, in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
            } else {
                Image(systemName: "app").aomText(AOMFont.headline, AOMColor.textGuide)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - On-face meter

/// A separate signal rail aligned with the slider's filled length. Only
/// this view follows its own 10 Hz samples, never the whole row.
struct AppAudioOnFaceMeter: View {
    @ObservedObject var reading: AppAudioMeters.Reading
    /// 0…4, as the slider shows it.
    let volume: Double
    /// UI previews: a fixed level for a playing sample app.
    var previewLevel: Double?

    var body: some View {
        let level = previewLevel ?? Double(reading.level)
        GeometryReader { geometry in
            let filled = geometry.size.width * AOMVolumeScale.position(for: volume)
            let width = AppAudioOnFaceMeter.barWidth(filled: filled, level: level)
            ZStack(alignment: .leading) {
                if width > 0.5 {
                    Capsule()
                        .fill(level >= 0.92 ? AOMColor.warning : AOMColor.accent)
                        .frame(width: width, height: 2)
                        .opacity(0.9)
                }
                AudioPeakMarker(level: level, length: filled, vertical: false)
                    .id(ObjectIdentifier(reading))
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Pure: the bar's length — the filled track scaled by the level (0…1).
    static func barWidth(filled: CGFloat, level: Double) -> CGFloat {
        max(0, filled * CGFloat(min(max(level, 0), 1)))
    }
}

/// Both the channel and the inspector use the same saved-output menu.
/// Choosing an output here never changes the Mac's default device.
struct AudioAppRouteMenu: View {
    @EnvironmentObject private var outputs: AudioWorkspaceOutputs
    @EnvironmentObject private var toast: AOMToastModel
    @EnvironmentObject private var updates: AudioMixerSurface
    private var service: AppAudioMixerService { updates.service }
    let app: AppAudioState
    let compact: Bool

    private var directory: AudioWorkspaceDirectory { outputs.directory }
    private var route: AudioWorkspaceDirectory.Route { outputs.route(for: app) }
    private var routeDescription: String {
        if route.missing { return route.detail }
        if !service.soundEnabled { return "Mixing off. Saved output: \(route.label)" }
        if hidden { return "Hidden. \(route.detail)" }
        return "\(routeState) · \(route.label). Changes only \(app.name), not System Output."
    }

    private var routeState: String {
        if route.missing { return "Unavailable" }
        switch outputs.status(for: app, enabled: service.soundEnabled) {
        case .applied: return "Applied"
        case .connecting, .reconnecting: return "Checking…"
        case .error: return "Unconfirmed"
        default: return "Saved"
        }
    }
    private var hidden: Bool { service.isHidden(app.bundleID) }

    var body: some View {
        Group {
            if AudioMixPresentation.editable(app, enabled: service.soundEnabled) {
                picker
            } else {
                // A disabled native Menu can keep its blue title, a misleading
                // affordance when the row is only displaying saved values.
                routeLabel(editable: false)
                    .accessibilityElement(children: .ignore)
            }
        }
        .accessibilityLabel("Output preference for \(app.name)")
        .accessibilityValue(routeDescription)
        .help(routeDescription)
    }

    private var picker: some View {
        Menu {
            Text("Output for \(app.name)")
            Text(route.detail)
            Toggle("System Default", isOn: choice(nil))
            Divider()
            ForEach(directory.devices) { device in
                Toggle(directory.name(device), isOn: choice(device))
                    .disabled(!directory.canTake(device, airPlayEffects: service.airPlayProcessingEnabled))
            }
            if !directory.airPlay.isEmpty && !service.airPlayProcessingEnabled {
                Text("AirPlay needs HomePod effects in Devices & Effects.")
            }
            if hidden {
                Divider()
                Button("Show in List") {
                    guard !PresetManager.isUIPreview, service.isHidden(app.bundleID) else { return }
                    service.toggleHidden(app.bundleID)
                }
            }
        } label: {
            routeLabel(editable: true)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .tint(route.missing ? AOMColor.warningText : AOMColor.text)
    }

    private func routeLabel(editable: Bool) -> some View {
        HStack(spacing: AOMSpace.x1) {
            if hidden { Image(systemName: "eye.slash") }
            else if route.missing { Image(systemName: "exclamationmark.triangle") }
            VStack(alignment: .leading, spacing: 0) {
                Text(route.displayName)
                    .lineLimit(1).truncationMode(.middle)
                if routeState != "Applied" && (route.uid != nil || routeState != "Saved") {
                    Text(routeState).aomText(AOMFont.caption, route.missing ? AOMColor.warningText : AOMColor.textGuide)
                }
            }
            if editable { Image(systemName: "chevron.down") }
        }
        .aomText(compact ? AOMFont.caption : AOMFont.callout,
                 route.missing ? AOMColor.warningText : (editable ? AOMColor.text : AOMColor.textGuide))
        .padding(.horizontal, AOMSpace.x1)
        .frame(minHeight: AOMIcon.hitArea)
        .contentShape(Rectangle())
    }

    private func choice(_ device: AudioOutputDevice?) -> Binding<Bool> {
        Binding(get: { route.uid == device?.uid }, set: { selected in
            if selected { AudioAppRouting.set(device, for: app, service: service, directory: directory, toast: toast) }
        })
    }
}

/// One app's output, from its menu or from its line: judged once more against
/// what is there now, then saved.
@MainActor
enum AudioAppRouting {
    static func set(_ device: AudioOutputDevice?, for app: AppAudioState, service: AppAudioMixerService,
                    directory: AudioWorkspaceDirectory, toast: AOMToastModel) {
            guard service.soundEnabled, !PresetManager.isUIPreview, device?.uid != directory.route(for: app.outputDeviceUID).uid else { return }
            guard service.apps.contains(where: {
                AudioMixPresentation.canRoute(app, live: $0, enabled: service.soundEnabled)
            }) else {
                toast.show("The app changed. Open its output menu again.", tone: .info)
                return
            }
            if let device {
                switch directory.choice(for: device,
                                        observedUID: AudioOutputService.string(device.id, kAudioDevicePropertyDeviceUID),
                                        transport: AudioOutputRestore.transportType(of: device.id),
                                        effectsEnabled: service.airPlayProcessingEnabled) {
                case .available: break
                case .disconnected:
                    toast.show("Output disconnected. Reconnect it or choose System Default.", tone: .info)
                    return
                case .needsEffects:
                    toast.show("Turn on HomePod effects in Devices & Effects first.", tone: .info)
                    return
                case .unknownTransport:
                    toast.show("Couldn’t identify this output. Reconnect it and try again.", tone: .info)
                    return
                }
            }
            service.setOutputRoute(uid: device?.uid, bundleID: app.bundleID)
            toast.show("Saved output for \(app.name): \(device.map(directory.name) ?? "System Default")", tone: .info)
    }
}

// MARK: - Application effects (inline and in the inspector)

/// One app's effects: Volume Overdrive, balance, equalizer, output, timed
/// mute, favorite and reset. Drawn under the app's row (label column beside
/// the controls) or in the page's inspector (D18: labels above, controls the
/// inspector's width). The audio engine and its lifecycle are unchanged.
struct ApplicationAudioEffects: View {
    @EnvironmentObject private var updates: AudioMixerSurface
    private var service: AppAudioMixerService { updates.service }
    @EnvironmentObject private var outputs: AudioWorkspaceOutputs
    @EnvironmentObject private var toast: AOMToastModel
    @Environment(\.undoManager) private var undoManager
    let app: AppAudioState
    var stacked = false
    var showsRoute = true
    @State private var balance: Float
    @State private var overdrive: Float
    @State private var showEQ = false

    init(app: AppAudioState, stacked: Bool = false, showsRoute: Bool = true) {
        self.app = app
        self.stacked = stacked
        self.showsRoute = showsRoute
        _balance = State(initialValue: AudioBalance.clamp(app.balance))
        _overdrive = State(initialValue: AudioVolumeOverdrive.clamp(app.overdrive))
    }

    private var mix: AudioMixPresentation {
        outputs.presentation(for: app, enabled: service.soundEnabled, airPlayEffects: service.airPlayProcessingEnabled)
    }

    var body: some View {
        if mix.canEdit {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                if mix.effectMode != .applied {
                    Text(mix.effectMode == .bypassed
                         ? "HomePod effects are bypassed. Changes are saved."
                         : "Effects are saved until this app is processed.")
                        .aomText(AOMFont.caption, AOMColor.textGuide)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, stacked ? 0 : AOMSpace.rowSymbolInset)
                }
                effectControls
            }
        } else {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                if !mix.canInspect {
                    Text("This process has no saved app effects.")
                        .aomText(AOMFont.caption.weight(.medium), AOMColor.textGuide)
                } else {
                    if stacked {
                        // 8.3 (UI pass; SoundSource's per-app options): in an
                        // inspector the saved effects are rows like Volume and
                        // Output, not a sentence that ran into "EQ off".
                        AOMInspectorRow("Overdrive", text: "\(Int((app.overdrive * 100).rounded()))%")
                        AOMInspectorRow("Balance", text: AudioBalance.spokenValue(app.balance))
                        AOMInspectorRow("Magic Boost", text: app.magicBoost ? "On" : "Off")
                        AOMInspectorRow("Equalizer", text: service.appEQEnabled(app.bundleID) ? service.appEQPreset(app.bundleID) : "Off")
                    } else {
                        Text(AOMMeta.phrase([
                            "Overdrive \(Int((app.overdrive * 100).rounded()))%",
                            AudioBalance.percent(app.balance) == 0 ? "balance centered" : "balance \(AudioBalance.spokenValue(app.balance))",
                            app.magicBoost ? "Magic Boost on" : "Magic Boost off",
                            service.appEQEnabled(app.bundleID) ? "EQ \(service.appEQPreset(app.bundleID))" : "EQ off"
                        ]))
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    if showsRoute {
                        Text(outputs.route(for: app).detail)
                            .aomText(AOMFont.caption, AOMColor.textGuide)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.leading, stacked ? 0 : AOMSpace.rowSymbolInset)
            .padding(.bottom, stacked ? 0 : AOMSpace.x3)
        }
    }

    private var effectControls: some View {
        VStack(alignment: .leading, spacing: stacked ? AOMSpace.x3 : AOMSpace.x2) {
            row("Volume Overdrive") {
                AudioAdjustmentSlider(scale: .overdrive, value: Binding(get: { Double(overdrive) }, set: { newValue in
                    guard mix.canEdit else { return }
                    overdrive = Float(newValue)
                    service.setOverdrive(overdrive, bundleID: app.bundleID)
                }))
                .frame(width: sliderWidth)
                .frame(maxWidth: stacked ? .infinity : nil)
                .accessibilityLabel("Volume Overdrive for \(app.name)")
                .accessibilityValue("\(Int((overdrive * 100).rounded())) percent")
                .help("Amplify up to 400%. A limiter protects against peaks.")
                RowValue(text: "\(Int((overdrive * 100).rounded()))%")
                if !stacked { Spacer(minLength: 0) }
            }
            row("Balance") {
                HStack(spacing: AOMSpace.x1) {
                    BalanceEnd("L")
                    AudioAdjustmentSlider(scale: .appBalance, value: Binding(get: { Double(balance) }, set: { newValue in
                        guard mix.canEdit else { return }
                        balance = AudioBalance.stepped(Float(newValue))
                        service.setBalance(balance, bundleID: app.bundleID)
                    }))
                    .accessibilityLabel("Balance for \(app.name)")
                    .accessibilityValue(AudioBalance.spokenValue(balance))
                    .accessibilityAction(named: "Center") { centerBalance() }
                    BalanceEnd("R")
                }
                .frame(width: sliderWidth)
                .frame(maxWidth: stacked ? .infinity : nil)
                RowValue(text: AudioBalance.shortLabel(balance))
                    .accessibilityHidden(true)
                Button("Center") { centerBalance() }
                    .controlSize(.small)
                    .disabled(balance == 0)
                    .accessibilityLabel("Center balance for \(app.name)")
                    .help("Equal left and right")
                if !stacked { Spacer(minLength: 0) }
            }
            row("Magic Boost") {
                Toggle("Magic Boost for \(app.name)", isOn: Binding(get: { app.magicBoost }, set: { on in
                    if on != app.magicBoost { service.toggleMagicBoost(bundleID: app.bundleID) }
                }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
                    .disabled(app.bundleID.isEmpty)
                // 7.66: the app's preset, moved here from the row.
                AudioBoostPresetPicker(bundleID: app.bundleID, style: .menu)
                    .disabled(!app.magicBoost || app.bundleID.isEmpty)
                Spacer(minLength: 0)
            }
            row("Equalizer") {
                Toggle("Equalizer for \(app.name)", isOn: Binding(get: { service.appEQEnabled(app.bundleID) },
                                                                    set: { service.setAppEQEnabled($0, bundleID: app.bundleID) }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
                AOMPopUp("Equalizer preset for \(app.name)", selection: Binding(
                    get: { service.appEQPreset(app.bundleID) },
                    set: { service.setAppEQPreset($0, bundleID: app.bundleID) })) {
                    ForEach(Array(AudioEQ.presets.keys.sorted()), id: \.self) { Text($0).tag($0) }
                    if service.appEQPreset(app.bundleID) == "Custom" { Text("Custom").tag("Custom") }
                }
                .labelsHidden().controlSize(.small).fixedSize()
                Button("Edit…") { showEQ = true }.controlSize(.small)
                    .accessibilityLabel("Edit the equalizer for \(app.name)")
                Spacer(minLength: 0)
            }
            if showsRoute {
                row("Output") {
                    AudioAppRouteMenu(app: app, compact: false)
                        .fixedSize(horizontal: !stacked, vertical: false)
                    Spacer(minLength: AOMSpace.x2)
                    if !stacked { commands }
                }
            }
            if stacked || !showsRoute {
                HStack(spacing: AOMSpace.x2) { commands; Spacer(minLength: 0) }
            }
            if mix.status == .error {
                Text(app.error ?? app.processingStatus)
                    .aomText(AOMFont.callout, AOMColor.warningText)
                    .fixedSize(horizontal: false, vertical: true)
                if app.pid > 0 {
                    Button("Reconnect") {
                        guard service.matches(app) else {
                            toast.show("The app changed. Choose its current row to reconnect.", tone: .info)
                            return
                        }
                        service.reconnect(pid: app.pid)
                        toast.show("Reconnecting \(app.name)", tone: .info)
                    }
                    .controlSize(.small)
                    .accessibilityLabel("Reconnect \(app.name)")
                }
            }
        }
        .padding(.leading, stacked ? 0 : AOMSpace.rowSymbolInset)
        .padding(.trailing, stacked ? 0 : AOMSpace.rowInset)
        .padding(.bottom, stacked ? 0 : AOMSpace.x3)
        .aomSheet(isPresented: $showEQ) {
            EqualizerSheet(title: "Equalizer", subtitle: app.name,
                           enabled: Binding(get: { service.appEQEnabled(app.bundleID) },
                                            set: { service.setAppEQEnabled($0, bundleID: app.bundleID) }),
                           preset: Binding(get: { service.appEQPreset(app.bundleID) },
                                           set: { service.setAppEQPreset($0, bundleID: app.bundleID) }),
                           gains: service.appEQGains(app.bundleID),
                           onBands: { service.setAppBands($0, bundleID: app.bundleID) },
                           onDone: { showEQ = false })
        }
        .onChange(of: app.balance, initial: true) { _, value in balance = AudioBalance.clamp(value) }
        .onChange(of: app.overdrive, initial: true) { _, value in overdrive = AudioVolumeOverdrive.clamp(value) }
    }

    private var sliderWidth: CGFloat? { stacked ? nil : AOMRowControlMetrics.sliderWidth }

    /// A label and its controls: beside each other under a row, the label
    /// above them in the inspector.
    @ViewBuilder private func row<Controls: View>(_ label: String, @ViewBuilder _ controls: () -> Controls) -> some View {
        let built = controls()
        if stacked {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                Text(label).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide).accessibilityHidden(true)
                HStack(spacing: AOMSpace.x2) { built }
            }
            // 8.16 (N04): the signal strip's blocks scroll to their control.
            .id("signal.\(label)")
        } else {
            HStack(spacing: AOMSpace.x3) {
                PanelLabel(label)
                built
            }
        }
    }

    @ViewBuilder private var commands: some View {
        Menu("Timed Mute") {
            AudioTimedMuteItems(service: service, bundleID: app.bundleID)
        }
        .controlSize(.small).fixedSize()
        .disabled(!service.soundEnabled || app.bundleID.isEmpty)
        Button(service.isFavorite(app.bundleID) ? "Unfavorite" : "Favorite",
               systemImage: service.isFavorite(app.bundleID) ? "star.fill" : "star") {
            service.toggleFavorite(app.bundleID)
        }
        .controlSize(.small)
        Button("Reset") { Self.reset(app, service: service, undoManager: undoManager, toast: toast) }
            .controlSize(.small)
            .help("Volume 100%, balance centered, no overdrive, boost or equalizer")
    }

    private func centerBalance() {
        balance = 0
        service.setBalance(0, bundleID: app.bundleID)
    }

    /// Reset is one undoable step (design-3.4.0 b.4): the toast offers Undo
    /// and Edit › Undo Reset Effects brings every value back. The values to
    /// restore come from the app's stored state, so the row, its context
    /// menu and the inspector share one implementation.
    @MainActor
    static func reset(_ app: AppAudioState, service: AppAudioMixerService, undoManager: UndoManager?, toast: AOMToastModel) {
        let bundleID = app.bundleID
        let before = (gain: min(max(app.gain, 0), 1), overdrive: app.overdrive, balance: AudioBalance.clamp(app.balance),
                      boost: app.magicBoost, eq: service.appEQEnabled(bundleID))
        let apply: @MainActor () -> Void = {
            service.setGain(1, bundleID: bundleID)
            service.setOverdrive(1, bundleID: bundleID)
            service.setBalance(0, bundleID: bundleID)
            if service.apps.first(where: { $0.bundleID == bundleID })?.magicBoost == true {
                service.toggleMagicBoost(bundleID: bundleID)
            }
            service.setAppEQEnabled(false, bundleID: bundleID)
        }
        let revert: @MainActor () -> Void = {
            service.setGain(before.gain, bundleID: bundleID)
            service.setOverdrive(before.overdrive, bundleID: bundleID)
            service.setBalance(before.balance, bundleID: bundleID)
            if (service.apps.first(where: { $0.bundleID == bundleID })?.magicBoost ?? false) != before.boost {
                service.toggleMagicBoost(bundleID: bundleID)
            }
            service.setAppEQEnabled(before.eq, bundleID: bundleID)
        }
        // This reset, whatever was changed since (9.3.1): it took back the
        // window's last change.
        let change = AOMUndo.change("Reset Effects", undoManager: undoManager, perform: apply, revert: revert)
        toast.show("Reset effects for \(app.name)", action: { change.undo() })
    }
}

// MARK: - Equalizer sheet

/// The 10-band equalizer in a focused sheet (SoundSource's EQ popover).
private struct EqualizerSheet: View {
    /// Wide enough for the header controls; the ten bands need less.
    private static let width: CGFloat = 640

    let title: String
    let subtitle: String
    @Binding var enabled: Bool
    @Binding var preset: String
    let gains: [Float]
    let onBands: ([Float]) -> Void
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x2) {
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    Text(title).font(AOMFont.pageStatus)
                    Text(subtitle).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                }
                Spacer(minLength: AOMSpace.x3)
                Toggle("Enabled", isOn: $enabled).toggleStyle(.switch).controlSize(.small)
                AOMPopUp("Preset", selection: $preset) {
                    ForEach(Array(AudioEQ.presets.keys.sorted()), id: \.self) { Text($0).tag($0) }
                    if preset == "Custom" { Text("Custom").tag("Custom") }
                }
                .controlSize(.small).fixedSize()
                Button("Flat") { preset = "Flat" }.controlSize(.small)
                    .help("Set every band to 0 dB")
                Button("Done", action: onDone).keyboardShortcut(.defaultAction).aomPrimaryButton()
            }
            AudioEqualizerControls(gains: gains, enabled: enabled, onChange: onBands)
            AOMFootnote("Boosts lower the level first to stay clean", detail: "Boosted bands lower the overall level first so loud passages stay clean; Magic Boost restores loudness.")
                .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
        }
        .padding(AOMSpace.x4)
        .frame(minWidth: Self.width, idealWidth: Self.width)
    }
}

// MARK: - Channel strips (7.34)

/// Reserve the same space for the outer selection rings as for the gaps.
/// At 980 pt with the inspector, a 124 pt × 5 bank would cut off the
/// last channel. Beyond five, scroll instead of squeezing the controls.
enum AudioChannelLayout {
    static let gutter = AOMSpace.x2
    static let minimum: CGFloat = 116
    static let preferred: CGFloat = 124
    static let minimumBankWidth = 3 * minimum + 4 * gutter

    static func stripWidth(available: CGFloat, count: Int) -> CGFloat {
        guard available > 0, available.isFinite, count > 0 else { return preferred }
        let columns = CGFloat(min(count, 5))
        let fit = ((available - (columns + 1) * gutter) / columns).rounded(.down)
        return min(preferred, max(minimum, fit))
    }
}

/// One app as a mixer channel: its name and where its sound goes, a vertical
/// fader on AOM's volume scale (the lower 60 % up to 100 %, the rest
/// Overdrive to 400 %, with the 100 % line at the same height on every
/// strip), its live peak beside the track, the figure, and Mute.
struct AudioChannelStrip: View {
    let width: CGFloat
    /// 7.34 (review): short enough that the strips' Mute buttons show at the
    /// window's smallest size without scrolling.
    static let faderHeight: CGFloat = 120

    @EnvironmentObject private var updates: AudioMixerSurface
    private var service: AppAudioMixerService { updates.service }
    @EnvironmentObject private var outputs: AudioWorkspaceOutputs
    private var presentation: AudioMixPresentation {
        outputs.presentation(for: app, enabled: service.soundEnabled, airPlayEffects: service.airPlayProcessingEnabled)
    }
    let app: AppAudioState
    let isSelected: Bool
    let inspectorShown: Bool
    let showsMeters: Bool
    @State private var showsEffects = false
    let onSelect: () -> Void
    @State private var volume: Double

    init(app: AppAudioState, isSelected: Bool, inspectorShown: Bool, showsMeters: Bool, width: CGFloat,
         onSelect: @escaping () -> Void) {
        self.width = width
        self.app = app
        self.isSelected = isSelected
        self.inspectorShown = inspectorShown
        self.showsMeters = showsMeters
        self.onSelect = onSelect
        _volume = State(initialValue: Double(min(max(app.gain, 0), 1)) * Double(app.overdrive))
    }

    private var combined: Double { Double(min(max(app.gain, 0), 1)) * Double(app.overdrive) }

    var body: some View {
        let display = presentation
        VStack(spacing: AOMSpace.x2) {
            VStack(spacing: AOMSpace.x1) {
                Button(action: onSelect) {
                    HStack(spacing: AOMSpace.x1) {
                        AudioIdentityIcon(app: app, size: AOMIcon.launcherTile)
                        Text(app.name)
                            .font(AOMFont.headline)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .frame(maxWidth: .infinity, minHeight: AOMIcon.hitArea)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Select \(app.name)")
                .accessibilityLabel("Select \(app.name)")
                .accessibilityAddTraits(.aomSelected(isSelected))
                AudioAppRouteMenu(app: app, compact: true)
                    .frame(maxWidth: .infinity)
                if service.soundEnabled {
                    AudioAppStatusLabel(app: app, mix: display,
                                        timedMute: display.activeMuteEnd(muted: app.muted, deadline: service.timedMuteEnds[app.bundleID]) != nil)
                }
            }
            AudioChannelFader(volume: Binding(get: { volume }, set: { newValue in
                                  guard service.soundEnabled, presentation.canEdit else { return }
                                  volume = AOMVolumeScale.stored(newValue)
                                  _ = service.setVolume(newValue, bundleID: app.bundleID)
                              }),
                              muted: app.muted, presentation: display,
                              reading: showsMeters && display.showsMeter ? service.meters.reading(for: app) : nil,
                              previewLevel: PresetManager.isUIPreview && app.isPlaying ? 0.62 : nil,
                              name: app.name)
                .frame(height: Self.faderHeight)
                .disabled(!display.canEdit)
            VStack(spacing: 0) {
                Text("\(AOMVolumeScale.percent(volume))%")
                    .font(AOMFont.metricLarge)
                    .foregroundStyle(display.effectMode != .applied || app.muted ? AOMColor.textGuide : AOMColor.text)
                    .contentTransition(.numericText())
                Text(display.showsBoost(volume) ? "Boost \(AOMVolumeScale.decibels(volume))" : AOMVolumeScale.decibels(volume))
                    .aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide)
            }
            .accessibilityElement(children: .combine)
            .help(display.effectMode == .applied ? "" : "Stored volume, not currently applied")
            HStack(spacing: AOMSpace.x1) {
                Button(app.muted ? "Unmute" : "Mute") { _ = service.toggleMute(bundleID: app.bundleID) }
                    .controlSize(.regular)
                    .disabled(!display.canEdit)
                    .accessibilityLabel(app.muted ? "Unmute \(app.name)" : "Mute \(app.name)")
                if !inspectorShown {
                    Button {
                        onSelect()
                        showsEffects = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .disabled(!display.canInspect)
                    .help("Effects for \(app.name)")
                    .accessibilityLabel("Effects for \(app.name)")
                    .aomPopover(isPresented: $showsEffects) {
                        VStack(alignment: .leading, spacing: AOMSpace.x2) {
                            Text(app.name).font(AOMFont.headline).lineLimit(1)
                            ApplicationAudioEffects(app: app, stacked: true)
                        }
                        .padding(AOMSpace.x3)
                        .frame(width: AOMSize.inspectorIdeal + AOMSpace.x3 * 2)
                    }
                }
            }
        }
        .padding(.vertical, AOMSpace.x3)
        .padding(.horizontal, AOMSpace.x1)
        .frame(width: width)
        .aomObjectCard(selected: isSelected)
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { onSelect() })
        .saturation(service.soundEnabled ? 1 : 0)
        .onChange(of: app.gain) { _, _ in volume = combined }
        .onChange(of: app.overdrive) { _, _ in volume = combined }
        .onChange(of: service.soundEnabled) { _, _ in volume = combined }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(app.name)
        .accessibilityAddTraits(.aomSelected(isSelected))
    }
}

/// A vertical fader that follows the pointer (drag anywhere on the strip's
/// track), with the 100 % line, a single accent fill,
/// and the same keyboard and VoiceOver steps as the table.
private struct AudioChannelFader: View {
    @FocusState private var faderFocused: Bool
    @State private var dragStart: Double?
    @Binding var volume: Double
    let muted: Bool
    let presentation: AudioMixPresentation
    let reading: AppAudioMeters.Reading?
    let previewLevel: Double?
    let name: String
    @Environment(\.isEnabled) private var isEnabled

    private var fill: Color {
        muted || !presentation.canEdit || presentation.effectMode != .applied ? AOMColor.textSecondary : AOMColor.accent
    }

    var body: some View {
        GeometryReader { proxy in
            let height = proxy.size.height
            let position = CGFloat(AOMVolumeScale.position(for: volume))
            ZStack(alignment: .top) {
                Capsule().fill(AOMColor.track).frame(width: 6, height: height)
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    Capsule().fill(fill).frame(width: 6, height: max(0, height * position))
                }
                .frame(height: height)
                // Calibrate the track with actual gain steps, including the
                // overdrive region. The meter beside it still shows signal.
                ForEach([0.0, 0.5, 1.0, 2.0, 4.0], id: \.self) { mark in
                    let y = height * CGFloat(1 - AOMVolumeScale.position(for: AOMVolumeScale.gain(shown: mark)))
                    HStack(spacing: AOMSpace.x1) {
                        Text("\(Int(mark * 100))")
                            .aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide)
                        Rectangle().fill(AOMColor.strongLine).frame(width: 5, height: 1)
                    }
                    .frame(width: 32, height: 14, alignment: .trailing)
                    .offset(x: -32, y: min(max(0, y - 7), height - 14))
                    .accessibilityHidden(true)
                }
                // 100 %: 60 % up the track, on every strip.
                Rectangle()
                    .fill(AOMColor.textSecondary.opacity(0.6))
                    .frame(width: 24, height: 1)
                    .offset(y: height * 0.4)
                if let reading {
                    AudioChannelMeter(reading: reading, previewLevel: previewLevel, height: height)
                        .offset(x: 24)
                }
                // The knob always shows, greyed where it can't be moved (N013).
                Capsule()
                    .fill(isEnabled ? Color.white : AOMColor.textTertiary)
                    .overlay(Capsule().strokeBorder(Color.black.opacity(0.2), lineWidth: 0.5))
                    .shadow(color: .black.opacity(isEnabled ? 0.2 : 0), radius: 1.5, y: 1)
                    .frame(width: 28, height: 12)
                    .offset(y: min(max(0, height * (1 - position) - 6), max(0, height - 12)))
            }
            .frame(width: proxy.size.width, height: height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                guard isEnabled, height > 0 else { return }
                let start = dragStart ?? volume
                dragStart = start
                volume = AOMVolumeScale.dragged(from: start, to: Double(1 - drag.location.y / height))
            }.onEnded { _ in dragStart = nil })
        }
        // 7.35 (review): the keyboard moves it too — Tab to the fader, then
        // ↑/↓ (as VoiceOver's increment), Home/End to 0 and 100 %. 7.69: the
        // steps are the table's — 1 % up to 100 %, then 5 %.
        .focusable(isEnabled)
        // 7.46: AOM's ring, keyboard-only — a click no longer draws the system ring.
        .focusEffectDisabled()
        .focused($faderFocused)
        .aomFocusRing(faderFocused, radius: AOMRadius.well)
        .onKeyPress(.upArrow) { step(up: true) }
        .onKeyPress(.downArrow) { step(up: false) }
        .onKeyPress(.home) { guard isEnabled else { return .ignored }; volume = 0; return .handled }
        .onKeyPress(.end) { guard isEnabled else { return .ignored }; volume = 1; return .handled }
        .accessibilityElement()
        .help(presentation.canEdit ? "↑ and ↓ change volume by 1% up to 100%, then by 5%. Home sets 0%, End sets 100%." :
              "Saved volume. Enable mixing to adjust it.")
        .accessibilityLabel("Volume for \(name)")
        .accessibilityValue(presentation.volumeValue("\(AOMVolumeScale.percent(volume))%, \(AOMVolumeScale.decibels(volume))"))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: _ = step(up: true)
            case .decrement: _ = step(up: false)
            @unknown default: break
            }
        }
    }

    private func step(up: Bool) -> KeyPress.Result {
        guard isEnabled else { return .ignored }
        volume = AOMVolumeScale.stepped(volume, up: up)
        return .handled
    }
}

/// A channel's live peak as a thin bar beside its fader track: the signal,
/// not the volume setting; accent for signal and warning near clipping.
private struct AudioChannelMeter: View {
    @ObservedObject var reading: AppAudioMeters.Reading
    let previewLevel: Double?
    let height: CGFloat

    var body: some View {
        let level = CGFloat(min(max(previewLevel ?? Double(reading.level), 0), 1))
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            Capsule()
                .fill(level >= 0.92 ? AOMColor.warning : AOMColor.accent)
                .frame(width: 5, height: height * level)
        }
        .frame(width: 5, height: height)
        .background(AOMColor.track, in: Capsule())
        .overlay(alignment: .bottom) {
            AudioPeakMarker(level: Double(level), length: height, vertical: true)
                .id(ObjectIdentifier(reading))
        }
        .opacity(0.9)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}


/// Both meter orientations hold the most recent peak for 1.2 seconds from
/// the first falling sample. A lower sample cannot move the deadline.
struct AudioPeakHold {
    static let duration: TimeInterval = 1.2
    private(set) var peak = 0.0
    private(set) var deadline: TimeInterval?
    private var latest = 0.0

    mutating func accept(_ sample: Double, at now: TimeInterval) {
        latest = sample.isFinite ? min(1, max(0, sample)) : 0
        if latest >= peak || (deadline.map { now >= $0 } ?? false) {
            peak = latest
            deadline = nil
        } else if deadline == nil {
            deadline = now + Self.duration
        }
    }

    mutating func release(_ ticket: TimeInterval) {
        guard deadline == ticket else { return }
        peak = latest
        deadline = nil
    }
}

/// A single cancellable delay per falling peak. No timer or extra audio
/// polling, including when the meter stays silent or the page is hidden.
private struct AudioPeakMarker: View {
    let level: Double
    let length: CGFloat
    let vertical: Bool
    @State private var hold = AudioPeakHold()

    var body: some View {
        let offset = max(0, (length - 2) * CGFloat(hold.peak))
        Rectangle()
            .fill(hold.peak >= 0.92 ? AOMColor.warning : AOMColor.accent)
            .frame(width: vertical ? 7 : 2, height: vertical ? 2 : 6)
            .opacity(hold.deadline != nil && length >= 2 ? 1 : 0)
            .offset(x: vertical ? 0 : offset, y: vertical ? -offset : 0)
            .onChange(of: level, initial: true) { _, sample in
                hold.accept(sample, at: ProcessInfo.processInfo.systemUptime)
            }
            .aomVisibleTask(id: hold.deadline) {
                guard let ticket = hold.deadline else { return }
                let seconds = max(0, ticket - ProcessInfo.processInfo.systemUptime)
                do {
                    try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                    try Task.checkCancellation()
                    hold.release(ticket)
                } catch { /* Another peak or a hidden meter superseded this marker. */ }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
