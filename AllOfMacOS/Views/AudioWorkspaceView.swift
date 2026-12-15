import AOMCore
import SwiftUI
import AppKit
import CoreAudio
import UniformTypeIdentifiers

/// The Mac's default output, the per-app mixer, then optional device
/// effects. Both channel and row layouts can change an app's saved output
/// without changing the Mac's default. The inspector holds the full effects.
struct AudioWorkspaceView: View {
    @ObservedObject private var service = AppAudioMixerService.shared
    @State private var searchText = ""
    /// 7.34 (review): the devices' equalizer, balance and effects fold under
    /// the master line's Devices button; closed, the channels come next.
    @AppStorage("AOMAudioDevicesShown") private var devicesShown = false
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
    @State private var availableWidth: CGFloat = 0

    /// Measure the viewport, not a table already forced wider by its columns.
    private var mixerWidth: CGFloat {
        let inspector = inspectorShown ? AOMSize.inspectorIdeal + AOMWorkbenchPolicy.dividerAllowance : 0
        return max(0, availableWidth - inspector - 2 * AOMSpace.pageMargin)
    }

    private var compactRows: Bool { mixerWidth < AudioRowMetrics.tableMinimum }

    /// 7.40.2: Edit › Find… (⌘F) focuses the search through this.
    @State private var findRequest = false

    private var showsChannels: Bool {
        prefersChannels && (mixerWidth == 0 || mixerWidth >= AudioChannelStrip.minimumBankWidth)
    }

    /// 7.40.2: folds while no app is selected (as Files does since 7.38):
    /// empty, it only repeated the list's "No app is playing audio".
    private var inspectorShown: Bool { showsInspector && inspectorFits && service.isSupported && selectedApp != nil }

    /// Every app the list shows, in its order (favorites, active, other, hidden).
    private var listedApps: [AppAudioState] {
        let lists = service.listedApps(matching: searchText)
        return lists.favorites + lists.active + lists.other + service.hiddenListed(matching: searchText)
    }

    private var selectedApp: AppAudioState? {
        guard let id = selectedBundleID else { return nil }
        return listedApps.first { $0.bundleID == id }
    }

    var body: some View {
        HStack(spacing: 0) {
            ScrollViewReader { scroller in
                AOMPage {
                    header
                    // 7.34 (DESIGN.md, instrument pages; review): the master
                    // line is the output's control and the apps' channels
                    // follow at once, so a window opened at its smallest
                    // still shows every fader and Mute button.
                    AudioMasterLine(service: service, devicesShown: $devicesShown)
                    notices
                    // 7.41 (UI/UX review A1): the apps come before the device
                    // cards even with Devices open. Open, the apps' title
                    // started 1101 pt down a 652 pt window.
                    applicationsCard
                    if devicesShown {
                        devicesCard
                            .id(Self.devicesAnchor)
                        // The microphone mute section sits under the input
                        // device it mutes (drawn by its module).
                        MicMuteSection()
                        HeadphoneEQCard()
                        AudioUnitEffectCard()
                    }
                }
                // Devices opens below the apps, so the page goes to it.
                .onChange(of: devicesShown) { _, shown in
                    guard shown else { return }
                    DispatchQueue.main.async {
                        withAnimation(AOMMotion.panel) { scroller.scrollTo(Self.devicesAnchor, anchor: .top) }
                    }
                }
            }
            if inspectorShown {
                AOMDivider(axis: .vertical)
                audioInspector
                    .frame(width: AOMSize.inspectorIdeal)
                    .frame(maxHeight: .infinity)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Inspector")
            }
        }
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { updateInspectorFits(proxy.size.width) }
                    .onChange(of: proxy.size.width) { _, width in updateInspectorFits(width) }
            }
        }
        .onChange(of: listedApps.map(\.bundleID)) { _, ids in reconcileSelection(ids) }
        .onAppear { reconcileSelection(listedApps.map(\.bundleID)) }
        .aomPage("Audio")
        .aomPageFocusedSceneValue(\.pageFind, AOMPageFind { findRequest = true })
        .aomPageToolbar {
            toolbarContent
            AOMToolbarSearchItem(text: $searchText, prompt: "Filter Apps", focusRequest: $findRequest)
        }
        .environmentObject(toast)
        .environmentObject(outputs)
        .aomToast(toast)
        // Levels are metered while Audio is the selected page and on screen.
        // The apps are re-read too, unless that happened in the last few seconds.
        .aomOnPageVisibilityChange { visible in
            guard visible else { service.endMetering(); return }
            service.beginMetering()
            if refreshClock.remaining(of: Self.refreshInterval) == 0 {
                refreshClock.mark()
                service.refresh()
            }
        }
    }

    /// Where Devices scrolls the page when it opens (7.41).
    private static let devicesAnchor = "audio.devices"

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

    private var audioInspector: some View {
        AOMInspector {
            if let app = selectedApp {
                AOMInspectorSection(app.name, showsDivider: false) {
                    AOMInspectorRow("Status", text: outputs.status(for: app, enabled: service.soundEnabled).rawValue)
                    AOMInspectorRow("Volume", text: "\(Int((min(max(app.gain, 0), 1) * app.overdrive * 100).rounded()))%")
                    AOMInspectorRow("Magic Boost", text: app.magicBoost ? "On" : "Off")
                    AOMInspectorRow("Output preference", text: outputs.route(for: app).detail)
                    if let ends = service.timedMuteEnds[app.bundleID] {
                        AOMInspectorRow("Muted until", text: ends.formatted(date: .omitted, time: .shortened))
                    }
                }
                AOMInspectorSection("Effects") {
                    ApplicationAudioEffects(app: app, stacked: true)
                        .id(app.bundleID)
                }
            } else {
                AOMInspectorSection("Effects", showsDivider: false) {
                    Text(listedApps.isEmpty ? "Apps appear here while they play."
                                            : "Select an app to adjust its effects and output.")
                        .aomText(AOMFont.callout, AOMColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: Header (d.9)

    /// The page's one status: what App Audio is doing, one line of context and
    /// its master switch. Off is a state, not a warning (e.6).
    private var header: some View {
        AOMPageHeader(headerTitle, subtitle: subtitle, status: mixerStatus,
                      help: "App Audio sends each app through AOM, so every app gets its own volume, Magic Boost and equalizer. Turned off, audio plays directly and every setting is kept.",
                      active: service.isSupported && service.soundEnabled) {
            if service.isSupported {
                Toggle("Enable mixing", isOn: $service.soundEnabled)
                    .toggleStyle(.switch)
                    .help(service.soundEnabled ? "Turn off app audio processing" : "Turn on app audio processing")
                    .accessibilityLabel("App audio processing")
            }
        }
    }

    private var mixerStatus: AOMStatus {
        guard service.isSupported else { return AOMStatus("Unavailable", tone: .warning) }
        guard service.soundEnabled else { return AOMStatus("Saved mix only", tone: .neutral) }
        let playing = service.apps.filter(\.isPlaying).count
        return AOMStatus(playing == 1 ? "1 app playing" : "\(playing) apps playing", tone: .success)
    }

    /// 7.46: a noun, as the page is named; the state is the first word of the line.
    private var headerTitle: String { "App Audio" }

    /// One line: the state in words, then what it is doing.
    private var subtitle: String {
        guard service.isSupported else { return "Unavailable, needs macOS 14.2 or newer" }
        guard service.soundEnabled else { return "Off, apps play directly with your settings kept" }
        var parts: [String] = ["On"]
        let playing = service.apps.filter(\.isPlaying).count
        parts.append(playing == 1 ? "1 app playing" : "\(playing) apps playing")
        var effects: [String] = []
        if service.allAppsBoostEnabled { effects.append("Magic Boost") }
        if service.eqEnabled { effects.append("EQ \(service.eqPreset)") }
        if service.airPlayProcessingActive { effects.append("HomePod effects") }
        if let first = effects.first { parts.append(first) }
        return AOMMeta.phrase(parts)
    }

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .automatic) {
            Button {
                service.showPanel()
            } label: {
                Label("Floating Mixer", systemImage: "slider.vertical.3")
            }
            .help("Open the floating per-app audio mixer panel")
            Button {
                withAnimation(AOMMotion.panel) { showsInspector.toggle() }
            } label: {
                Label(showsInspector ? "Hide Inspector" : "Show Inspector", systemImage: "sidebar.trailing")
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
            .help(showsInspector ? "Hide the selected app's effects (⌥⌘I)"
                                 : "Show the selected app's effects beside the mixer when the window has room (⌥⌘I)")
            Menu {
                Button("Add Application…", systemImage: "plus") { pickAndAddApplication() }
                Toggle("Show All Running Apps", isOn: $service.showAllApps)
                Divider()
                Button("Reconnect Audio", systemImage: "arrow.clockwise") {
                    service.reconnectAll()
                    toast.show("Reconnecting audio", tone: .info)
                }
                Button("Screen & System Audio Recording…", systemImage: "lock.shield") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Divider()
                Button("Open Mixer Panel", systemImage: "slider.vertical.3") { service.showPanel() }
            } label: {
                Label("Audio Options", systemImage: "slider.horizontal.3")
            }
            .help("Applications, recovery and permissions")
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
    }

    // MARK: System devices

    /// The output's device, mute and volume live on the master line; this
    /// card keeps what tunes it (Magic Boost, equalizer, balance, HomePod
    /// effects), then the input and the system's sound effects.
    private var devicesCard: some View {
        AOMSection("Devices") {
            VStack(spacing: 0) {
                OutputBoostRow(service: service)
                OutputEffectsPanel(service: service)
                AOMRowDivider(inset: AOMSpace.rowSymbolInset)
                InputDeviceRow()
                AOMRowDivider(inset: AOMSpace.rowSymbolInset)
                SoundEffectsRow()
            }
        }
    }

    // MARK: Applications

    /// 7.46: the applications sit on the canvas, not in a card of their own:
    /// a title line with its controls, then each app as an object (a strip,
    /// or a row in the table on its soft group).
    private var applicationsCard: some View {
        let lists = service.listedApps(matching: searchText)
        let total = lists.favorites.count + lists.active.count + lists.other.count + service.hiddenListed(matching: searchText).count
        return VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack(spacing: AOMSpace.x2) {
                Text("Applications")
                    .font(AOMFont.section)
                    .accessibilityAddTraits(.isHeader)
                if total > 0 {
                    Text("\(total)")
                        .aomText(AOMFont.caption.monospacedDigit(), AOMColor.textSecondary)
                }
                Spacer(minLength: AOMSpace.x2)
                Picker("Mixer", selection: $prefersChannels) {
                    Text("Rows").tag(false)
                    Text("Channels").tag(true)
                }
                .aomSegmented()
                .labelsHidden()
                .fixedSize()
                .help("Rows: a table. Channels: a strip per app")
                Toggle("Show All Apps", isOn: $service.showAllApps)
                    .toggleStyle(.checkbox)
                    .font(AOMFont.callout)
                    .help("Show all running applications even when silent")
                Button { pickAndAddApplication() } label: { Label("Add…", systemImage: "plus") }
                    .help("Choose an application to add to your favorites")
            }
            applicationsContent(total: total)
        }
    }

    /// In-card empty states became inline ones (7.46): one sentence, one action.
    @ViewBuilder
    private func applicationsContent(total: Int) -> some View {
        let lists = service.listedApps(matching: searchText)
        if !service.isSupported {
            AOMInlineEmpty(symbol: "exclamationmark.triangle",
                           message: "Per-app volume and effects need macOS 14.2 or newer. The system devices above work on this Mac.")
        } else if total == 0 {
            if !searchText.trimmingCharacters(in: .whitespaces).isEmpty {
                AOMInlineEmpty(symbol: "magnifyingglass", message: "No application matches “\(searchText)”.",
                               actionTitle: "Clear Filter") { searchText = "" }
            } else {
                AOMInlineEmpty(symbol: "waveform",
                               message: "No app is playing audio. Apps appear here while they play and for a minute afterwards.",
                               actionTitle: "Show All Running Apps") { service.showAllApps = true }
            }
        } else if showsChannels {
            channelBank(lists.favorites + lists.active + lists.other)
        } else {
            VStack(spacing: 0) {
                // 7.19 (D17): the mixer reads as a table — every column
                // is titled once, above rows that share its widths.
                if !compactRows {
                    AudioMixerHeader()
                    AOMRowDivider()
                }
                section("Favorites", lists.favorites)
                section(lists.favorites.isEmpty ? nil : "Playing & adjusted", lists.active)
                section("Other running apps", lists.other)
                section("Hidden", service.hiddenListed(matching: searchText))
            }
            .background {
                RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous).fill(AOMColor.group)
            }
        }
    }

    /// The channel bank: one strip per app, side by side, scrolling sideways
    /// when there are more than fit. Only the strips on screen exist, so only
    /// their meters update.
    private func channelBank(_ apps: [AppAudioState]) -> some View {
        // Show All includes a separate hidden pool. Search already merges
        // hidden matches into the main list, so none is shown twice.
        let visible = apps + service.hiddenListed(matching: searchText)
        let inspecting = inspectorShown
        return ScrollView(.horizontal) {
            // 7.46: each app is an object of its own, so the strips sit apart
            // with room for the selection ring around their edges.
            LazyHStack(alignment: .top, spacing: AOMSpace.x2) {
                ForEach(visible) { app in
                    AudioChannelStrip(app: app, isSelected: selectedBundleID == app.bundleID,
                                      inspectorShown: inspecting,
                                      onSelect: { selectedBundleID = app.bundleID })
                        .id(app.id + ":" + app.bundleID)
                }
            }
            .padding(AOMSpace.x2)
        }
        .scrollIndicators(.automatic)
    }

    @ViewBuilder
    private func section(_ title: String?, _ rows: [AppAudioState]) -> some View {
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
            let inspecting = inspectorShown
            let compact = compactRows
            ForEach(rows) { app in
                ApplicationAudioRow(app: app, isSelected: selectedBundleID == app.bundleID, inspectorShown: inspecting,
                                    compact: compact, onSelect: { selectedBundleID = app.bundleID })
                    .id(app.id + ":" + app.bundleID)
                if app.id != rows.last?.id { AOMRowDivider(inset: AOMSpace.rowSymbolInset) }
            }
        }
    }

    private func pickAndAddApplication() {
        let panel = AOMFilePicker.open(files: true, folders: false, multiple: false, types: [UTType.application],
                                       directory: URL(fileURLWithPath: "/Applications"))
        guard panel.runModal() == .OK, let url = panel.url else { return }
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
                .frame(minWidth: AudioRowMetrics.nameMinWidth + AOMIcon.row + AOMSpace.x2, alignment: .leading)
            Spacer(minLength: AOMSpace.x2)
            title("Output").frame(width: AudioRowMetrics.routeWidth, alignment: .leading)
            title("Volume")
                .frame(minWidth: AudioRowMetrics.buttonWidth + AOMSpace.x3 + AudioRowMetrics.sliderMinWidth,
                       maxWidth: AudioRowMetrics.buttonWidth + AOMSpace.x3 + AudioRowMetrics.sliderMaxWidth, alignment: .leading)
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
            .aomText(AOMFont.caption.weight(.medium), AOMColor.textTertiary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }
}

private enum AudioRowMetrics {
    /// Name + icon, route, three buttons, fader, percent and their insets.
    /// Below this, move the volume controls together to a second line.
    static let tableMinimum: CGFloat = 700
    /// Mute, Magic Boost and disclosure buttons: the icon-button hit width
    /// and a small control's height, so rows stay one control tall.
    static let buttonWidth = AOMIcon.hitArea
    static let buttonHeight: CGFloat = 22
    /// A row's volume slider grows between these widths.
    static let sliderMinWidth: CGFloat = 140
    static let sliderMaxWidth: CGFloat = 260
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
    var tint: Color = AOMColor.textSecondary
    var body: some View {
        Text(text)
            .aomText(AOMFont.caption.monospacedDigit(), tint)
            .lineLimit(1)
            .frame(width: AOMRowControlMetrics.valueWidth, alignment: .trailing)
    }
}

/// A row's mute button: the glyph turns red with a slash while muted.
private struct MuteButton: View {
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

    init(devices: [AudioOutputDevice] = [], currentID: AudioDeviceID? = nil, airPlay: Set<String> = []) {
        self.devices = devices
        self.current = devices.first { $0.id == currentID && !$0.uid.isEmpty }
        self.airPlay = airPlay
    }

    var currentIsAirPlay: Bool { current.map { airPlay.contains($0.uid) } ?? false }

    func name(_ device: AudioOutputDevice) -> String {
        let title = device.name.isEmpty ? "Output device" : device.name
        let matches = devices.filter { $0.name == device.name }.map(\.uid).sorted()
        guard matches.count > 1, let index = matches.firstIndex(of: device.uid) else { return title }
        return "\(index + 1). \(title)"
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
    }

    func route(for uid: String?) -> Route {
        guard let uid, !uid.isEmpty else {
            return Route(uid: nil, label: "System", detail: "System Default", missing: false)
        }
        guard !devices.isEmpty else {
            return Route(uid: uid, label: "Unknown", detail: "Saved output unavailable", missing: true)
        }
        guard let saved = devices.first(where: { $0.uid == uid }) else {
            let fallback = current == nil ? "No default detected" : "Falls back to System Default"
            return Route(uid: uid, label: "Missing", detail: "Saved output disconnected. \(fallback).", missing: true)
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
        return switching ? .connecting : .applied
    }

    var color: Color {
        switch self {
        case .error: return AOMColor.dangerText
        case .reconnecting, .overloaded: return AOMColor.warningText
        default: return AOMColor.textGuide
        }
    }
}

private struct AudioAppStatusLabel: View {
    @EnvironmentObject private var outputs: AudioWorkspaceOutputs
    let app: AppAudioState
    let enabled: Bool

    var body: some View {
        let route = outputs.route(for: app)
        let state = AudioRouteState.application(app, enabled: enabled, route: route, currentUID: outputs.directory.current?.uid)
        let detail: String = switch state {
        case .off: outputs.directory.currentIsAirPlay ? "AirPlay by macOS. Mix saved." : "System output. Mix saved."
        case .error: app.error ?? app.processingStatus
        case .reconnecting where route.missing: route.detail
        case .reconnecting where route.uid == nil && outputs.directory.current == nil: "Waiting for a system output."
        case .connecting where app.processing != .connecting: "Waiting for the selected output."
        default: app.processingStatus
        }
        Text(state.rawValue)
            .aomText(AOMFont.caption, state.color)
            .lineLimit(1)
            .help(detail)
            .accessibilityHint(Text(detail))
    }
}

/// One directory per Audio page, published only when the master line’s
/// existing refresh sees a change. Never poll a device from each app strip.
@MainActor
private final class AudioWorkspaceOutputs: ObservableObject {
    @Published private(set) var directory = AudioWorkspaceDirectory()

    func update(_ next: AudioWorkspaceDirectory) {
        if next != directory { directory = next }
    }

    func status(for app: AppAudioState, enabled: Bool) -> AudioRouteState {
        AudioRouteState.application(app, enabled: enabled, route: route(for: app), currentUID: directory.current?.uid)
    }

    func route(for app: AppAudioState) -> AudioWorkspaceDirectory.Route {
        if PresetManager.isUIPreview, app.pid == 0 {
            if app.bundleID == "com.apple.Safari" { return directory.route(for: "sample.headphones") }
            if app.bundleID == "com.kakao.KakaoTalkMac" { return directory.route(for: "sample.missing") }
        }
        return directory.route(for: app.outputDeviceUID)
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

    var adjustable: Bool { writable && percent != nil }
    var label: String {
        if muted == true { return "Muted" }
        if let percent { return "\(Int(percent.rounded()))%" }
        return writable ? "Level unavailable" : "Device volume"
    }
}

/// The slider follows the pointer until its most recent request settles.
/// A device change invalidates the whole drag, including queued callbacks.
struct AudioVolumeInteraction {
    private var origin: AudioOutputDevice?
    private var interrupted = false
    private var latest: UUID?
    private(set) var draft: Double?
    var busy: Bool { latest != nil || origin != nil }

    mutating func beginDrag(_ device: AudioOutputDevice) {
        if origin == nil { origin = device }
    }

    mutating func request(_ value: Double, on device: AudioOutputDevice) -> UUID? {
        guard !interrupted, origin == nil || origin == device, value.isFinite,
              (0...100).contains(value) else { return nil }
        let token = UUID()
        draft = value
        latest = token
        return token
    }

    mutating func endDrag() {
        origin = nil
        interrupted = false
        if latest == nil { draft = nil }
    }

    mutating func deviceChanged() {
        // Keep origin until mouse-up: subsequent events cannot move the new device.
        interrupted = origin != nil
        latest = nil
        draft = nil
    }

    mutating func finish(_ token: UUID) -> Bool {
        guard latest == token else { return false }
        latest = nil
        if origin == nil { draft = nil }
        return true
    }
}

/// System output above the per-app mixer. Only the master changes macOS's
/// default output; the controls on application strips change saved routes.
private struct AudioMasterLine: View {
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var outputs: AudioWorkspaceOutputs
    @ObservedObject var service: AppAudioMixerService
    @Binding var devicesShown: Bool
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
            AOMSectionTitle("System Output", help: "Apps with no saved output follow this device.") {
                Button {
                    withAnimation(AOMMotion.panel) { devicesShown.toggle() }
                } label: {
                    Label("Devices", systemImage: "slider.horizontal.3")
                }
                .help(devicesShown ? "Hide the equalizer, balance, effects and input" : "Show the equalizer, balance, effects and input under the apps")
                .accessibilityValue(devicesShown ? "Expanded" : "Collapsed")
            }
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
                AOMNotice(.info, "Reconnecting HomePod", detail: "Playback continues natively until the receiver answers again.")
            } else if let changedOutput {
                AOMNotice(.info, "System Output Changed", detail: changedOutput) {
                    Button("Dismiss") { self.changedOutput = nil }
                }
            }
        }
        .contextMenu {
            Button(isMuted ? "Unmute Output" : "Mute Output", action: toggleMute)
                .disabled(!canMute)
            Divider()
            Button("Sound Settings…") { AudioSystemSettings.openSound() }
                .disabled(PresetManager.isUIPreview)
        }
        .aomVisibleTask(id: scenePhase) {
            if PresetManager.isUIPreview { refresh(); return }
            guard scenePhase == .active else { return }
            refresh()
            do {
                while !Task.isCancelled {
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                    try Task.checkCancellation()
                    refresh()
                }
            } catch { /* Hidden or inactive audio controls stop polling hardware. */ }
        }
    }

    /// 7.66 (redesign P0): the default output on one line — the device as a
    /// menu, Mute, the volume and its figure (the Sound menu's order). The
    /// device cards, which cut long names in the middle, are gone.
    private var masterControls: some View {
        HStack(spacing: AOMSpace.x3) {
            outputMenu
                .frame(minWidth: 116, alignment: .leading)
            Button(action: toggleMute) {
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
                Slider(value: Binding(get: { volume }, set: { adjust($0, device: current) }),
                       in: 0...100, onEditingChanged: { editing in
                    if editing { interaction.beginDrag(current) }
                    else { interaction.endDrag(); refresh() }
                })
                .frame(minWidth: 96, maxWidth: .infinity)
                .disabled(switching != nil || muting)
                .accessibilityLabel("Output volume for \(directory.name(current))")
                .accessibilityValue("\(Int(volume.rounded())) percent")
                .onDisappear { interaction.endDrag() }
                Text("\(Int(volume.rounded()))%")
                    .aomText(AOMFont.headline.monospacedDigit(), isMuted ? AOMColor.textGuide : AOMColor.text)
                    .contentTransition(.numericText())
                    .frame(minWidth: AOMRowControlMetrics.valueWidth, alignment: .trailing)
                    .accessibilityHidden(true)
            } else {
                Text(directory.current == nil ? "No current output" :
                        (level.writable ? "Level unavailable. Read again." : "Set volume on the device."))
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                if directory.current == nil || level.writable {
                    Button("Refresh") { refresh() }.controlSize(.small)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, AOMSpace.x3)
        .padding(.vertical, AOMSpace.x2)
        .background(AOMColor.group, in: RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous))
    }

    /// The current output, with the others to switch the Mac's default to.
    /// Apps with a saved output keep it.
    private var outputMenu: some View {
        let current = directory.current
        let status = AudioRouteState.system(uid: current?.uid, issue: issue != nil || (level.writable && level.percent == nil),
                                            switching: switching != nil, apps: service.soundEnabled ? service.apps : [])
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
                Image(systemName: AudioOutputSymbol.symbol(for: current?.name ?? ""))
                    .font(AOMFont.title)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(AOMColor.textSecondary)
                    .frame(width: AOMIcon.identityCard)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: AOMSpace.x1) {
                        Text(current.map(directory.name) ?? "No output")
                            .aomText(AOMFont.headline, AOMColor.text)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .aomText(AOMFont.badge, AOMColor.textSecondary)
                    }
                    Text(status.rawValue)
                        .aomText(AOMFont.caption, status.color)
                        .lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .disabled(switching != nil || muting || interaction.busy)
        .accessibilityLabel("System output")
        .accessibilityValue("\(current.map(directory.name) ?? "None"), \(status.rawValue)")
        .help(switching.map { "Switching to \(directory.name($0))" }
              ?? "The Mac's default output. Apps with a saved output keep it.")
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("audio.outputs", [
            "count": directory.devices.count,
            "sampleSpeakers": directory.current?.uid == "sample.speakers",
            "headphones": directory.devices.contains(where: { $0.uid == "sample.headphones" })
        ])
#endif
    }

    private func stillCurrent(_ device: AudioOutputDevice) -> Bool {
        AudioOutputService.currentDeviceID() == device.id &&
            AudioOutputService.string(device.id, kAudioDevicePropertyDeviceUID) == device.uid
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
        AudioOutputService.shared.setVolume(percent: newValue) { ok in
            guard interaction.finish(token) else { return }
            if !interaction.busy || !ok { refresh() }
            if !ok { issue = "Volume wasn’t confirmed. Check the level before trying again." }
        }
    }

    private func toggleMute() {
        guard !PresetManager.isUIPreview, canMute, let current = directory.current else { return }
        guard stillCurrent(current) else { refresh(); return }
        issue = nil
        muting = true
        AudioOutputService.shared.toggleOutputMute { ok in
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
        let airPlay = devices == directory.devices ? directory.airPlay :
            Set(devices.filter { AudioOutputRestore.transportType(of: $0.id) == kAudioDeviceTransportTypeAirPlay }.map(\.uid))
        let reading = AudioOutputReadback(level: AudioOutputService.currentVolume(),
                                           mute: current.flatMap { AudioOutputService.currentMuteState($0.id) },
                                           writable: AudioOutputService.canAdjustOutputVolume())
        let stable = current.map(stillCurrent) == true
        let next = AudioWorkspaceDirectory(devices: devices, currentID: stable ? id : nil, airPlay: airPlay)
        if directory.current != next.current {
            interaction.deviceChanged()
            issue = nil
            changedOutput = nil
            if loaded, let current = next.current {
                changedOutput = "\(next.name(current)). Saved app outputs are unchanged."
            }
        }
        outputs.update(next)
        level = stable ? reading : AudioOutputReadback()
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
    @ObservedObject var service: AppAudioMixerService

    var body: some View {
        HStack(spacing: AOMSpace.x3) {
            HStack(spacing: AOMSpace.x2) {
                DeviceGlyph(symbol: "hifispeaker")
                DeviceTitle("Output")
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
            .aomText(AOMFont.caption, AOMColor.textSecondary)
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
            .aomText(AOMFont.badge.weight(.semibold), AOMColor.textTertiary)
            .accessibilityHidden(true)
    }
}

/// Expanded output controls: equalizer, balance and HomePod effects, in the
/// same label column as an app's effects.
private struct OutputEffectsPanel: View {
    @ObservedObject var service: AppAudioMixerService
    @State private var balance: Float = 0
    @State private var canAdjustBalance = false
    @State private var showEQ = false

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack(spacing: AOMSpace.x3) {
                PanelLabel("Equalizer")
                Toggle("Equalizer", isOn: $service.eqEnabled)
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
                Picker("Output equalizer preset", selection: $service.eqPreset) {
                    ForEach(Array(AudioEQ.presets.keys.sorted()), id: \.self) { Text($0).tag($0) }
                    if service.eqPreset == "Custom" { Text("Custom").tag("Custom") }
                }
                .labelsHidden().controlSize(.small).fixedSize()
                .disabled(!service.eqEnabled)
                Button("Edit…") { showEQ = true }.controlSize(.small)
                    .accessibilityLabel("Edit the output equalizer")
                Spacer(minLength: 0)
            }
            HStack(spacing: AOMSpace.x3) {
                PanelLabel("Balance")
                HStack(spacing: AOMSpace.x1) {
                    BalanceEnd("L")
                    Slider(value: Binding(get: { Double(balance) }, set: { newValue in
                        balance = Float(newValue)
                        AudioOutputService.setBalance(balance)
                    }), in: -1...1, step: 0.05)
                    .controlSize(.small)
                    .accessibilityLabel("Output balance")
                    .accessibilityValue(balance == 0 ? "Center" : "\(Int(abs(balance) * 100)) percent \(balance < 0 ? "left" : "right")")
                    BalanceEnd("R")
                }
                .frame(width: AOMRowControlMetrics.sliderWidth)
                .disabled(!canAdjustBalance)
                RowValue(text: canAdjustBalance ? AudioBalance.shortLabel(balance) : "—")
                    .accessibilityHidden(true)
                    .help(canAdjustBalance ? "" : "This output has no left and right volume (HomePod and AirPlay have one)")
                Button("Center") { balance = 0; AudioOutputService.setBalance(0) }
                    .controlSize(.small).disabled(!canAdjustBalance || balance == 0)
                Spacer(minLength: 0)
            }
            AirPlayProcessingControls(service: service, labelWidth: AudioRowMetrics.panelLabelWidth)
        }
        .padding(.leading, AOMSpace.rowSymbolInset)
        .padding(.trailing, AOMSpace.rowInset)
        .padding(.bottom, AOMSpace.x3)
        .onAppear {
            canAdjustBalance = AudioOutputService.canAdjustBalance()
            balance = AudioOutputService.currentBalance()
        }
        .sheet(isPresented: $showEQ) {
            EqualizerSheet(title: "Output Equalizer", subtitle: "Applies after each app’s own equalizer",
                           enabled: $service.eqEnabled, preset: $service.eqPreset,
                           gains: service.eqGains, onBand: { service.setBand($0, gain: $1) },
                           onDone: { showEQ = false })
        }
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

    var unavailableLabel: String? {
        guard selectedUID.isEmpty else { return nil }
        return devices.isEmpty ? "No Input Device" : "Current Input Unavailable"
    }
}

private struct InputDeviceRow: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var input = AudioInputPickerSnapshot()
    @State private var volume: Double = 80
    @State private var isMuted = false
    @State private var canAdjustVolume = false
    @State private var canMute = false

    var body: some View {
        HStack(spacing: AOMSpace.x3) {
            HStack(spacing: AOMSpace.x2) {
                DeviceGlyph(symbol: "mic")
                DeviceTitle("Input")
                Picker("Input device", selection: Binding(
                    get: { input.selectedUID },
                    set: { uid in
                        guard !uid.isEmpty, uid != input.selectedUID else { return }
                        AudioOutputService.selectInput(uid: uid)
                        refresh()
                    })) {
                    if let message = input.unavailableLabel {
                        Text(message).tag("").disabled(true)
                    }
                    ForEach(input.devices) { Text($0.name).tag($0.uid) }
                }
                .disabled(input.devices.isEmpty)
                .labelsHidden().fixedSize()
            }
            Spacer(minLength: AOMSpace.x2)
            MuteButton(symbol: isMuted ? "mic.slash.fill" : "mic.fill", muted: isMuted) {
                if let next = AudioOutputService.toggleInputMute() { isMuted = next }
            }
            .disabled(!canMute)
            .accessibilityLabel(isMuted ? "Unmute microphone" : "Mute microphone")
            .help(canMute ? (isMuted ? "Unmute microphone" : "Mute microphone") : "This input has no mute control")
            Slider(value: Binding(get: { volume }, set: { newValue in
                volume = newValue
                if AudioOutputService.setInputVolume(percent: newValue) {
                    isMuted = AudioOutputService.isInputMuted()
                } else { refresh() }
            }), in: 0...100)
            .audioRowSlider()
            .disabled(!canAdjustVolume)
            .accessibilityLabel("Microphone input volume")
            .accessibilityValue("\(Int(volume.rounded())) percent")
            RowValue(text: canAdjustVolume ? "\(Int(volume.rounded()))%" : "—")
            BoostColumnsPlaceholder()
        }
        .audioRowPadding()
        .contentShape(Rectangle())
        .contextMenu {
            if canMute {
                Button(isMuted ? "Unmute Microphone" : "Mute Microphone") {
                    if let next = AudioOutputService.toggleInputMute() { isMuted = next }
                }
                Divider()
            }
            Button("Sound Settings…") { AudioSystemSettings.openSound() }
        }
        .aomVisibleTask(id: scenePhase) {
            guard scenePhase == .active else { return }
            refresh()
            do {
                while !Task.isCancelled {
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                    try Task.checkCancellation()
                    refresh()
                }
            } catch { /* Hidden or inactive audio controls stop polling hardware. */ }
        }
    }

    private func refresh() {
        input = AudioInputPickerSnapshot(devices: AudioOutputService.inputDevices(),
                                         currentID: AudioOutputService.currentInputDeviceID())
        volume = Double(AudioOutputService.currentInputVolume() ?? 0) * 100
        canAdjustVolume = !input.selectedUID.isEmpty && AudioOutputService.canAdjustInputVolume()
        canMute = !input.selectedUID.isEmpty && AudioOutputService.canMuteInput()
        isMuted = AudioOutputService.isInputMuted()
    }
}

private struct SoundEffectsRow: View {
    @State private var volume: Double = 65
    @State private var isMuted = false
    @State private var previousVolume: Double = 65
    /// Set once the person moves the slider or mutes, so a late read of the
    /// system value never jumps the slider back.
    @State private var adjusted = false
    /// False until the system value has been read: the controls are
    /// disabled and the slider and figure hidden (keeping their space), so
    /// the row never shows a guessed level.
    @State private var loaded = false

    var body: some View {
        HStack(spacing: AOMSpace.x3) {
            HStack(spacing: AOMSpace.x2) {
                DeviceGlyph(symbol: "bell")
                DeviceTitle("Sound effects")
            }
            .help("Alerts and notification sounds")
            Spacer(minLength: AOMSpace.x2)
            MuteButton(symbol: isMuted ? "bell.slash.fill" : "bell.fill", muted: isMuted) { toggleMute() }
            .accessibilityLabel(isMuted ? "Unmute system alerts" : "Mute system alerts")
            .help(isMuted ? "Unmute system alerts" : "Mute system alerts")
            .disabled(!loaded)
            Slider(value: Binding(get: { volume }, set: { newValue in
                adjusted = true
                volume = newValue
                isMuted = newValue == 0
                if newValue > 0 { previousVolume = newValue }
                AudioOutputService.setSystemAlertVolumeLater(percent: newValue)
            }), in: 0...100)
            .audioRowSlider()
            .disabled(!loaded)
            .opacity(loaded ? 1 : 0)
            .overlay { if !loaded { ProgressView().controlSize(.small) } }
            .accessibilityLabel("System alert volume")
            .accessibilityValue(loaded ? "\(Int(volume.rounded())) percent" : "Reading")
            RowValue(text: loaded ? "\(Int(volume.rounded()))%" : "")
            BoostColumnsPlaceholder()
        }
        .audioRowPadding()
        .contentShape(Rectangle())
        .contextMenu {
            Button(isMuted ? "Unmute System Alerts" : "Mute System Alerts") { toggleMute() }
                .disabled(!loaded)
            Divider()
            Button("Sound Settings…") { AudioSystemSettings.openSound() }
        }
        // Off the main thread: with no stored value the read is AppleScript.
        .task {
            adjusted = false
            let percent = await AudioOutputService.loadSystemAlertVolumePercent()
            defer { loaded = true }
            guard !adjusted else { return }
            // Nil (the script failed): the 65 % default, as before.
            volume = percent ?? 65
            isMuted = volume == 0
            if volume > 0 { previousVolume = volume }
        }
    }

    private func toggleMute() {
        adjusted = true
        if !isMuted, volume > 0 { previousVolume = volume }
        let target = isMuted ? previousVolume : 0
        AudioOutputService.setSystemAlertVolumeLater(percent: target)
        volume = target
        isMuted = target == 0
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

/// SoundSource's Magic Boost button: a sparkle that lights when on.
private struct MagicBoostButton: View {
    let isOn: Bool
    let label: String
    let action: () -> Void
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
        Button(action: action) {
            Image(systemName: "sparkles")
                .aomText(AOMFont.callout.weight(.semibold), isOn ? AOMColor.onAccent(AOMColor.indigo) : AOMColor.textSecondary)
                .frame(width: AudioRowMetrics.buttonWidth, height: AudioRowMetrics.buttonHeight)
                .background(isOn ? AOMColor.indigo : AOMColor.track, in: shape)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "On" : "Off")
        .help(isOn ? "Magic Boost on — quiet passages are raised without overdriving loud audio" : "Magic Boost")
    }
}

/// The trailing disclosure, drawn like `AOMDisclosureRows`: a chevron that
/// turns down while the row's effects are open.
private struct DisclosureButton: View {
    @Binding var expanded: Bool
    let label: String
    var body: some View {
        Button { withAnimation(AOMMotion.panel) { expanded.toggle() } } label: {
            Image(systemName: "chevron.right")
                .font(AOMFont.caption.weight(.semibold))
                .rotationEffect(.degrees(expanded ? 90 : 0))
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

private struct ApplicationAudioRow: View {
    @ObservedObject private var service = AppAudioMixerService.shared
    @EnvironmentObject private var toast: AOMToastModel
    @Environment(\.undoManager) private var undoManager
    let app: AppAudioState
    /// D18: the app shown in the page's inspector, and whether the inspector
    /// is on screen (then the chevron selects instead of expanding).
    let isSelected: Bool
    let inspectorShown: Bool
    let compact: Bool
    let onSelect: () -> Void
    @State private var volume: Double
    @State private var expanded = false

    init(app: AppAudioState, isSelected: Bool, inspectorShown: Bool, compact: Bool, onSelect: @escaping () -> Void) {
        self.app = app
        self.isSelected = isSelected
        self.inspectorShown = inspectorShown
        self.onSelect = onSelect
        self.compact = compact
        _volume = State(initialValue: Double(min(max(app.gain, 0), 1)) * Double(app.overdrive))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row
                .audioRowPadding()
                .contentShape(Rectangle())
                .background {
                    if inspectorShown && isSelected {
                        RoundedRectangle(cornerRadius: AOMCraftRadius.row, style: .continuous)
                            .fill(AOMColor.accent.opacity(0.10))
                    }
                }
                .aomCalmHover(radius: AOMCraftRadius.row)
                // Clicking a row (or a control on it) makes it the inspected app.
                .simultaneousGesture(TapGesture().onEnded { if inspectorShown { onSelect() } })
                .contextMenu { contextMenu }
                .accessibilityAddTraits(.aomSelected(inspectorShown && isSelected))

            if expanded && !inspectorShown {
                ApplicationAudioEffects(app: app, stacked: compact)
                    .padding(compact ? AOMSpace.x2 : 0)
            }
        }
        .onChange(of: app.gain) { _, _ in volume = combined }
        .onChange(of: app.overdrive) { _, _ in volume = combined }
    }

    @ViewBuilder private var row: some View {
        if compact {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                HStack(spacing: AOMSpace.x3) { identityAndRoute }
                HStack(spacing: AOMSpace.x3) { volumeControls }
            }
        } else {
            HStack(spacing: AOMSpace.x3) { identityAndRoute; volumeControls }
        }
    }

    @ViewBuilder private var identityAndRoute: some View {
        HStack(spacing: AOMSpace.x2) {
            appIcon
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                HStack(spacing: AOMSpace.x1) {
                    Text(app.name).font(AOMFont.headline).lineLimit(1)
                    if app.isPlaying {
                        Image(systemName: "waveform").font(AOMFont.badge).foregroundStyle(AOMColor.success)
                            .accessibilityLabel("Playing")
                    }
                }
                AudioAppStatusLabel(app: app, enabled: service.soundEnabled)
            }
            .frame(minWidth: AudioRowMetrics.nameMinWidth, alignment: .leading)
        }
        Spacer(minLength: AOMSpace.x2)
        // 7.66 (redesign P0): where the app's sound goes, in the row.
        AudioAppRouteMenu(app: app, compact: true)
            .frame(width: AudioRowMetrics.routeWidth, alignment: .leading)
    }

    @ViewBuilder private var volumeControls: some View {
        MuteButton(symbol: app.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", muted: app.muted) {
            _ = service.toggleMute(bundleID: app.bundleID)
        }
        .accessibilityLabel(app.muted ? "Unmute \(app.name)" : "Mute \(app.name)")
        .disabled(!service.soundEnabled || app.bundleID.isEmpty)
        .help(service.timedMuteEnds[app.bundleID].map { "Muted until \($0.formatted(date: .omitted, time: .standard))" }
              ?? (app.muted ? "Unmute" : "Mute"))
        // 7.0: SoundSource's single track — volume to the 100 % detent,
        // Volume Overdrive in amber up to 400 %.
        AOMOverdriveSlider(value: Binding(get: { volume }, set: { setCombinedVolume($0) }),
                           isMuted: app.muted)
        // 7.32 (Audio Hijack's on-face meters, SoundSource 6): the
        // app's live level runs inside its own volume track.
        .overlay {
            if (app.tapped || PresetManager.isUIPreview && app.isPlaying && service.soundEnabled) && !app.muted {
                AppAudioOnFaceMeter(pid: app.pid, volume: volume,
                                    previewLevel: PresetManager.isUIPreview && app.isPlaying ? 0.62 : nil)
            }
        }
        .frame(height: 18)
        .frame(minWidth: AudioRowMetrics.sliderMinWidth, maxWidth: compact ? .infinity : AudioRowMetrics.sliderMaxWidth)
        .disabled(app.bundleID.isEmpty)
        .accessibilityLabel("Volume for \(app.name)")
        .accessibilityValue(service.soundEnabled ? volumeLabel : "\(volumeLabel), saved")
        // 7.33: the figure is text, so the slider's amber becomes the 4.5:1 warning text.
        // 7.38 (review): with App Audio off the figure is saved, not heard.
        RowValue(text: volumeLabel,
                 tint: service.soundEnabled && app.overdrive > 1.0001 ? AOMColor.warningText : AOMColor.textSecondary)
            .help(!service.soundEnabled ? "Saved; applies when App Audio is on"
                  : app.overdrive > 1.0001 ? "Volume Overdrive \(Int((app.overdrive * 100).rounded()))%" : "Volume")
        MagicBoostButton(isOn: app.magicBoost, label: "Magic Boost for \(app.name)") {
            service.toggleMagicBoost(bundleID: app.bundleID)
        }
        if inspectorShown {
            // D18: the effects are in the inspector; this shows them there.
            Button(action: onSelect) {
                Image(systemName: "sidebar.trailing")
                    .foregroundStyle(isSelected ? AOMColor.accent : AOMColor.textSecondary)
                    .frame(width: AudioRowMetrics.buttonWidth, height: AudioRowMetrics.buttonHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Effects for \(app.name) in the inspector")
            .help("Show \(app.name)'s effects in the inspector")
        } else {
            DisclosureButton(expanded: $expanded, label: "Effects for \(app.name)")
        }
    }

    private var combined: Double { Double(min(max(app.gain, 0), 1)) * Double(app.overdrive) }

    /// Keep the next arrow or VoiceOver action based on this gesture's
    /// saved value, even before the next engine snapshot arrives.
    private func setCombinedVolume(_ value: Double) {
        volume = AOMVolumeScale.stored(value)
        service.setVolume(value, bundleID: app.bundleID)
    }

    private var volumeLabel: String {
        let percent = Int((volume * 100).rounded())
        return "\(percent)%"
    }

    @ViewBuilder private var contextMenu: some View {
        Button(service.isFavorite(app.bundleID) ? "Remove from Favorites" : "Add to Favorites",
               systemImage: service.isFavorite(app.bundleID) ? "star.slash" : "star") {
            service.toggleFavorite(app.bundleID)
        }
        Button(service.isHidden(app.bundleID) ? "Show in List" : "Hide from List",
               systemImage: service.isHidden(app.bundleID) ? "eye" : "eye.slash") {
            service.toggleHidden(app.bundleID)
            toast.show(service.isHidden(app.bundleID) ? "\(app.name) hidden; Show All lists it under Hidden" : "\(app.name) shown", tone: .info)
        }
        Menu("Timed Mute") { timedMuteItems }
            .disabled(!service.soundEnabled || app.bundleID.isEmpty)
        Divider()
        Button("Reset Effects") {
            ApplicationAudioEffects.reset(app, service: service, undoManager: undoManager, toast: toast)
        }
        if app.pid > 0 && service.soundEnabled {
            Button("Reconnect") { reconnect() }
        }
    }

    private func reconnect() {
        service.reconnect(pid: app.pid)
        toast.show("Reconnecting \(app.name)", tone: .info)
    }

    @ViewBuilder private var timedMuteItems: some View {
        Button("30 Seconds") { service.timedMute(bundleID: app.bundleID, seconds: 30) }
        Button("1 Minute") { service.timedMute(bundleID: app.bundleID, seconds: 60) }
        Button("2 Minutes") { service.timedMute(bundleID: app.bundleID, seconds: 120) }
        if service.timedMuteEnds[app.bundleID] != nil {
            Divider()
            Button("End Timed Mute") { service.cancelTimedMute(bundleID: app.bundleID) }
        }
    }

    /// The app's icon in the 20 pt row-symbol column, so app names start
    /// where the device titles do.
    @ViewBuilder private var appIcon: some View {
        if let icon = app.icon {
            Image(nsImage: icon).resizable().aspectRatio(contentMode: .fit)
                .frame(width: AOMIcon.row, height: AOMIcon.row)
                .accessibilityHidden(true)
        } else {
            DeviceGlyph(symbol: "app.dashed")
        }
    }
}

// MARK: - On-face meter

/// 7.32: an app's live level drawn inside its volume track — a thin bar along
/// the filled part, as long as the level is loud (Audio Hijack 4's on-face
/// meters; SoundSource 6). Green while live, red near clipping; the only
/// bright colour in the row. Only this view follows the 10 Hz meter updates.
struct AppAudioOnFaceMeter: View {
    let pid: pid_t
    /// 0…4, as the slider shows it.
    let volume: Double
    /// UI previews: a fixed level for a playing sample app.
    var previewLevel: Double?
    @ObservedObject private var meters = AppAudioMixerService.shared.meters

    var body: some View {
        let level = previewLevel ?? Double(meters.levels[pid] ?? 0)
        GeometryReader { geometry in
            let filled = geometry.size.width * AOMVolumeScale.position(for: volume)
            let width = AppAudioOnFaceMeter.barWidth(filled: filled, level: level)
            ZStack(alignment: .leading) {
                if width > 0.5 {
                    Capsule()
                        .fill(level >= 0.92 ? AOMColor.danger : AOMColor.success)
                        .frame(width: width, height: 2)
                        .opacity(0.9)
                }
                AudioPeakMarker(level: level, length: filled, vertical: false)
                    .id(pid)
            }
            .frame(maxHeight: .infinity, alignment: .center)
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
private struct AudioAppRouteMenu: View {
    @EnvironmentObject private var outputs: AudioWorkspaceOutputs
    @EnvironmentObject private var toast: AOMToastModel
    @ObservedObject private var service = AppAudioMixerService.shared
    let app: AppAudioState
    let compact: Bool

    private var directory: AudioWorkspaceDirectory { outputs.directory }
    private var route: AudioWorkspaceDirectory.Route { outputs.route(for: app) }
    private var hidden: Bool { service.isHidden(app.bundleID) }

    var body: some View {
        Menu {
            Text("Output for \(app.name)")
            Text(route.detail)
            Toggle("System Default", isOn: choice(nil))
            Divider()
            ForEach(directory.devices) { device in
                Toggle(directory.name(device), isOn: choice(device))
                    .disabled(directory.airPlay.contains(device.uid) && !service.airPlayProcessingEnabled)
            }
            if !directory.airPlay.isEmpty && !service.airPlayProcessingEnabled {
                Text("AirPlay needs HomePod effects under Devices.")
            }
            if hidden {
                Divider()
                Button("Show in List") {
                    guard !PresetManager.isUIPreview, service.isHidden(app.bundleID) else { return }
                    service.toggleHidden(app.bundleID)
                }
            }
        } label: {
            HStack(spacing: AOMSpace.x1) {
                if hidden { Image(systemName: "eye.slash") }
                else if route.missing { Image(systemName: "exclamationmark.triangle") }
                Text(compact ? (route.missing ? "Saved output" : route.label) : route.detail)
                    .lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down")
            }
            .aomText(compact ? AOMFont.caption : AOMFont.callout, route.missing ? AOMColor.warningText : AOMColor.text)
            .padding(.horizontal, AOMSpace.x1)
            .padding(.vertical, AOMSpace.x0_5)
            .background(AOMColor.group, in: Capsule())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .disabled(app.bundleID.isEmpty)
        .accessibilityLabel("Output preference for \(app.name)")
        .accessibilityValue(hidden ? "Hidden. \(route.detail)" : route.detail)
        .help("\(route.detail) • Changes only \(app.name), not System Output.")
    }

    private func choice(_ device: AudioOutputDevice?) -> Binding<Bool> {
        Binding(get: { route.uid == device?.uid }, set: { selected in
            guard selected, !PresetManager.isUIPreview, !app.bundleID.isEmpty, device?.uid != route.uid else { return }
            guard service.apps.contains(where: {
                $0.id == app.id && $0.bundleID == app.bundleID && $0.outputDeviceUID == app.outputDeviceUID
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
                    toast.show("Turn on HomePod effects under Devices first.", tone: .info)
                    return
                case .unknownTransport:
                    toast.show("Couldn’t identify this output. Reconnect it and try again.", tone: .info)
                    return
                }
            }
            service.setOutputRoute(uid: device?.uid, bundleID: app.bundleID)
            toast.show("Saved output for \(app.name): \(device.map(directory.name) ?? "System Default")", tone: .info)
        })
    }
}

// MARK: - Application effects (inline and in the inspector)

/// One app's effects: Volume Overdrive, balance, equalizer, output, timed
/// mute, favorite and reset. Drawn under the app's row (label column beside
/// the controls) or in the page's inspector (D18: labels above, controls the
/// inspector's width). The audio engine and its lifecycle are unchanged.
private struct ApplicationAudioEffects: View {
    @ObservedObject private var service = AppAudioMixerService.shared
    @EnvironmentObject private var toast: AOMToastModel
    @Environment(\.undoManager) private var undoManager
    let app: AppAudioState
    var stacked = false
    @State private var balance: Float
    @State private var showEQ = false

    init(app: AppAudioState, stacked: Bool = false) {
        self.app = app
        self.stacked = stacked
        _balance = State(initialValue: AudioBalance.clamp(app.balance))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: stacked ? AOMSpace.x3 : AOMSpace.x2) {
            row("Volume Overdrive") {
                Slider(value: Binding(get: { Double(app.overdrive) },
                                      set: { service.setOverdrive(Float($0), bundleID: app.bundleID) }),
                       in: 1...Double(AudioVolumeOverdrive.maximum), step: 0.05)
                .controlSize(.small)
                .frame(width: sliderWidth)
                .frame(maxWidth: stacked ? .infinity : nil)
                .accessibilityLabel("Volume Overdrive for \(app.name)")
                .accessibilityValue("\(Int((app.overdrive * 100).rounded())) percent")
                .help("Up to 400%, limited so loud audio never clips")
                RowValue(text: "\(Int((app.overdrive * 100).rounded()))%")
                if !stacked { Spacer(minLength: 0) }
            }
            row("Balance") {
                HStack(spacing: AOMSpace.x1) {
                    BalanceEnd("L")
                    Slider(value: Binding(get: { Double(balance) }, set: { newValue in
                        balance = AudioBalance.stepped(Float(newValue))
                        service.setBalance(balance, bundleID: app.bundleID)
                    }), in: -1...1, step: 0.01)
                    .controlSize(.small)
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
                Picker("Equalizer preset for \(app.name)", selection: Binding(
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
            row("Output") {
                AudioAppRouteMenu(app: app, compact: false)
                    .fixedSize(horizontal: !stacked, vertical: false)
                Spacer(minLength: AOMSpace.x2)
                if !stacked { commands }
            }
            if stacked {
                HStack(spacing: AOMSpace.x2) { commands; Spacer(minLength: 0) }
            }
            if app.error != nil, service.soundEnabled, app.pid > 0 {
                Button("Reconnect") {
                    service.reconnect(pid: app.pid)
                    toast.show("Reconnecting \(app.name)", tone: .info)
                }
                .controlSize(.small)
                .accessibilityLabel("Reconnect \(app.name)")
            }
        }
        .padding(.leading, stacked ? 0 : AOMSpace.rowSymbolInset)
        .padding(.trailing, stacked ? 0 : AOMSpace.rowInset)
        .padding(.bottom, stacked ? 0 : AOMSpace.x3)
        .sheet(isPresented: $showEQ) {
            EqualizerSheet(title: "Equalizer", subtitle: app.name,
                           enabled: Binding(get: { service.appEQEnabled(app.bundleID) },
                                            set: { service.setAppEQEnabled($0, bundleID: app.bundleID) }),
                           preset: Binding(get: { service.appEQPreset(app.bundleID) },
                                           set: { service.setAppEQPreset($0, bundleID: app.bundleID) }),
                           gains: service.appEQGains(app.bundleID),
                           onBand: { service.setAppBand($0, gain: $1, bundleID: app.bundleID) },
                           onDone: { showEQ = false })
        }
        .onChange(of: app.balance) { _, value in balance = AudioBalance.clamp(value) }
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
        } else {
            HStack(spacing: AOMSpace.x3) {
                PanelLabel(label)
                built
            }
        }
    }

    @ViewBuilder private var commands: some View {
        Menu("Timed Mute") {
            Button("30 Seconds") { service.timedMute(bundleID: app.bundleID, seconds: 30) }
            Button("1 Minute") { service.timedMute(bundleID: app.bundleID, seconds: 60) }
            Button("2 Minutes") { service.timedMute(bundleID: app.bundleID, seconds: 120) }
            if service.timedMuteEnds[app.bundleID] != nil {
                Divider()
                Button("End Timed Mute") { service.cancelTimedMute(bundleID: app.bundleID) }
            }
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
        AOMUndo.perform("Reset Effects", undoManager: undoManager, perform: apply, revert: revert)
        toast.show("Reset effects for \(app.name)", action: {
            if undoManager?.canUndo == true { undoManager?.undo() } else { revert() }
        })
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
    let onBand: (Int, Float) -> Void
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
                Picker("Preset", selection: $preset) {
                    ForEach(Array(AudioEQ.presets.keys.sorted()), id: \.self) { Text($0).tag($0) }
                    if preset == "Custom" { Text("Custom").tag("Custom") }
                }
                .controlSize(.small).fixedSize()
                Button("Flat") { preset = "Flat" }.controlSize(.small)
                    .help("Set every band to 0 dB")
                Button("Done", action: onDone).keyboardShortcut(.defaultAction).aomPrimaryButton()
            }
            AudioEqualizerControls(gains: gains, enabled: enabled, onChange: onBand)
            AOMFootnote("Boosts lower the level first to stay clean", detail: "Boosted bands lower the overall level first so loud passages stay clean; Magic Boost restores loudness.")
                .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
        }
        .padding(AOMSpace.x4)
        .frame(minWidth: Self.width, idealWidth: Self.width)
    }
}

// MARK: - Channel strips (7.34)

/// One app as a mixer channel: its name and where its sound goes, a vertical
/// fader on AOM's volume scale (the lower 60 % up to 100 %, the rest
/// Overdrive to 400 %, with the 100 % line at the same height on every
/// strip), its live peak beside the track, the figure, and Mute.
struct AudioChannelStrip: View {
    // Five strips still fit at 980 pt, including the saved-output menus.
    static let width: CGFloat = 124
    /// 7.34 (review): short enough that the strips' Mute buttons show at the
    /// window's smallest size without scrolling.
    static let faderHeight: CGFloat = 120
    /// Three strips and their dividers, the least the bank is shown at.
    static let minimumBankWidth: CGFloat = width * 3 + AOMSpace.x2 * 2

    @ObservedObject private var service = AppAudioMixerService.shared
    let app: AppAudioState
    let isSelected: Bool
    let inspectorShown: Bool
    @State private var showsEffects = false
    let onSelect: () -> Void
    @State private var volume: Double

    init(app: AppAudioState, isSelected: Bool, inspectorShown: Bool, onSelect: @escaping () -> Void) {
        self.app = app
        self.isSelected = isSelected
        self.inspectorShown = inspectorShown
        self.onSelect = onSelect
        _volume = State(initialValue: Double(min(max(app.gain, 0), 1)) * Double(app.overdrive))
    }

    private var combined: Double { Double(min(max(app.gain, 0), 1)) * Double(app.overdrive) }

    var body: some View {
        VStack(spacing: AOMSpace.x2) {
            VStack(spacing: AOMSpace.x1) {
                Button(action: onSelect) {
                    HStack(spacing: AOMSpace.x1) {
                        Group {
                            if let icon = AppMetadataCache.shared.icon(for: app.bundleID) {
                                Image(nsImage: icon).resizable()
                            } else {
                                Image(systemName: "app.dashed")
                                    .aomText(AOMFont.headline, AOMColor.textSecondary)
                            }
                        }
                        .frame(width: AOMIcon.identityRow, height: AOMIcon.identityRow)
                        .accessibilityHidden(true)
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
                AudioAppStatusLabel(app: app, enabled: service.soundEnabled)
            }
            AudioChannelFader(volume: Binding(get: { volume }, set: { newValue in
                                  volume = AOMVolumeScale.stored(newValue)
                                  _ = service.setVolume(newValue, bundleID: app.bundleID)
                              }),
                              muted: app.muted, live: service.soundEnabled, pid: app.pid,
                              metered: (app.tapped || PresetManager.isUIPreview && app.isPlaying && service.soundEnabled) && !app.muted,
                              previewLevel: PresetManager.isUIPreview && app.isPlaying ? 0.62 : nil,
                              name: app.name)
                .frame(height: Self.faderHeight)
                .disabled(!service.soundEnabled || app.bundleID.isEmpty)
            VStack(spacing: 0) {
                Text("\(Int((volume * 100).rounded()))%")
                    .font(AOMFont.metricLarge)
                    .foregroundStyle(!service.soundEnabled || app.muted ? AOMColor.textSecondary
                                     : (volume > 1.0001 ? AOMColor.warningText : AOMColor.text))
                    .contentTransition(.numericText())
            }
            .accessibilityElement(children: .combine)
            .help(service.soundEnabled ? "" : "Saved; applies when App Audio is on")
            HStack(spacing: AOMSpace.x1) {
                Button(app.muted ? "Unmute" : "Mute") { _ = service.toggleMute(bundleID: app.bundleID) }
                    .controlSize(.regular)
                    .disabled(!service.soundEnabled || app.bundleID.isEmpty)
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
                    .disabled(app.bundleID.isEmpty)
                    .help("Effects for \(app.name)")
                    .accessibilityLabel("Effects for \(app.name)")
                    .popover(isPresented: $showsEffects) {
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
        .frame(width: Self.width)
        .aomObjectCard(selected: isSelected)
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { onSelect() })
        .onChange(of: app.gain) { _, _ in volume = combined }
        .onChange(of: app.overdrive) { _, _ in volume = combined }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(app.name)
        .accessibilityAddTraits(.aomSelected(isSelected))
    }
}

/// A vertical fader that follows the pointer (drag anywhere on the strip's
/// track), with the 100 % line, the fill in the accent (amber beyond 100 %),
/// and the same keyboard and VoiceOver steps as the table.
private struct AudioChannelFader: View {
    @FocusState private var faderFocused: Bool
    @Binding var volume: Double
    let muted: Bool
    /// False while App Audio is off: the fader sets a saved value, drawn quiet.
    let live: Bool
    let pid: pid_t
    let metered: Bool
    let previewLevel: Double?
    let name: String
    @Environment(\.isEnabled) private var isEnabled

    private var fill: Color {
        muted || !live ? AOMColor.textTertiary : (volume > 1.0001 ? AOMColor.warning : AOMColor.accent)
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
                    let y = height * CGFloat(1 - AOMVolumeScale.position(for: mark))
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
                if metered {
                    AudioChannelMeter(pid: pid, previewLevel: previewLevel, height: height)
                        .offset(x: 24)
                }
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(Color.white)
                    .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(Color.black.opacity(0.2), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.2), radius: 1.5, y: 1)
                    .frame(width: 28, height: 12)
                    .offset(y: min(max(0, height * (1 - position) - 6), max(0, height - 12)))
            }
            .frame(width: proxy.size.width, height: height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                guard isEnabled, height > 0 else { return }
                volume = AOMVolumeScale.volume(for: Double(1 - drag.location.y / height))
            })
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
        .help("↑ and ↓ change volume by 1% up to 100%, then by 5%. Home sets 0%, End sets 100%.")
        .accessibilityLabel("Volume for \(name)")
        .accessibilityValue("\(Int((volume * 100).rounded())) percent\(live ? "" : ", saved")")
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
/// not the volume setting; green, red near clipping.
private struct AudioChannelMeter: View {
    let pid: pid_t
    let previewLevel: Double?
    let height: CGFloat
    @ObservedObject private var meters = AppAudioMixerService.shared.meters

    var body: some View {
        let level = CGFloat(min(max(previewLevel ?? Double(meters.levels[pid] ?? 0), 0), 1))
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            Capsule()
                .fill(level >= 0.92 ? AOMColor.danger : AOMColor.success)
                .frame(width: 5, height: height * level)
        }
        .frame(width: 5, height: height)
        .background(AOMColor.track, in: Capsule())
        .overlay(alignment: .bottom) {
            AudioPeakMarker(level: Double(level), length: height, vertical: true)
                .id(pid)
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
            .fill(hold.peak >= 0.92 ? AOMColor.danger : AOMColor.success)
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
