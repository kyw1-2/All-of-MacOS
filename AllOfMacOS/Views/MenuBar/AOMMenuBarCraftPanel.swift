import AOMCore
import SwiftUI

/// The menu bar panel's layout. 7.24 (menu bar spec 2026-11-28, §2.3): a
/// working pocket rather than a board of switches — a search field that takes
/// typing at once, the sound output and volume, the last three copies, four
/// tiles that all behave the same, and four quick actions from four tools.
struct AOMMenuBarCraftPanel: View {
    /// 7.24: 340 → 396 pt, so a half tile (180 pt) holds its subtitle.
    static let width: CGFloat = 396

    struct LiveSession: Identifiable {
        let id: String
        let symbol: String
        let title: String
        let detail: String
        let tint: Color
        let stopLabel: String
        let onStop: () -> Void
    }

    struct ToggleTile: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let symbol: String
        let tint: Color
        let isOn: Bool
        /// The switch; nil for a tile that is an action (Capture).
        let onToggle: (() -> Void)?
        /// The feature's commands, opened under the tiles (7.11 behaviour,
        /// kept at the user's request: the choices slide in below, the panel
        /// doesn't turn into another page).
        var menu: [AOMFeatureCommand]? = nil
        /// A line at the top of the open menu ("25 min left").
        var menuNote: String? = nil
        /// 7.24: what the round badge does when there is no switch (Capture Area).
        var primary: AOMFeatureCommand? = nil
    }

    struct QuickAction: Identifiable {
        let id: String
        let title: String
        let symbol: String
        let onRun: () -> Void
    }

    /// 7.24 (SoundSource): the output and its volume, in the panel.
    struct SoundStrip {
        struct Device: Identifiable, Hashable { let id: String; let name: String }
        var deviceName: String
        var devices: [Device]
        var currentDeviceID: String?
        /// 0…1; nil when the output has no volume AOM can set (AirPlay).
        var volume: Double?
        var muted: Bool
        var appAudioOn: Bool
        var appAudioAvailable: Bool
        var onSelectDevice: (Device) -> Void
        var onVolume: (Double) -> Void
        var onToggleMute: () -> Void
        var onToggleAppAudio: () -> Void
        var onOpenMixer: () -> Void
    }

    /// 7.24 (Paste): one recent copy.
    struct ClipSlot: Identifiable {
        let id: UUID
        let title: String
        let detail: String
        let symbol: String
        let concealed: Bool
        let onPaste: () -> Void
        let onCopy: () -> Void
    }

    /// 7.24: one search result (a command, a hidden menu bar icon, a copy).
    struct SearchResult: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let symbol: String
        let run: () -> Void
    }

    /// 7.42.2 (menu bar report, recommended pin): the Drop Shelf beside the
    /// sound output — its count and the way to open it.
    struct ShelfRow {
        let count: Int
        let onOpen: () -> Void
    }

    /// 7.24: a one-tap start when nothing is running (Focus, Keep Awake 1 h).
    struct Chip: Identifiable {
        let id: String
        let title: String
        let symbol: String
        let run: () -> Void
    }

    let isEngineRunning: Bool
    /// 7.42.2 (N05): gestures and shortcuts paused (Pause AOM for 5 min…)
    /// while the engine runs — the icon showed it, the header said Running.
    var triggersPaused = false
    let liveSessions: [LiveSession]
    let toggles: [ToggleTile]
    let quickActions: [QuickAction]
    var quickPerRow = 4
    let launcherShortcutText: String?
    var sound: SoundStrip? = nil
    var shelf: ShelfRow? = nil
    var recentClips: [ClipSlot] = []
    var idleChips: [Chip] = []
    var search: (String) -> [SearchResult] = { _ in [] }

    let onToggleMaster: () -> Void
    /// The launcher, opened with this text typed ("" for an empty launcher).
    let onOpenLauncher: (String) -> Void
    let onOpenMainWindow: () -> Void
    let onOpenSettings: () -> Void
    let onShowClassicMenu: () -> Void
    var onEditMenu: () -> Void = {}
    var accessory: AnyView? = nil
    var onCommand: (AOMFeatureCommand) -> Void = { $0.run() }
    var onResize: () -> Void = {}

    @State private var query = ""
    @State private var openMenu: String?
    /// The body's height when the search opens: the results take the same
    /// space, so the panel doesn't jump (spec MBP-3).
    @State private var bodyHeight: CGFloat = 260
    @FocusState private var searchFocused: Bool
    @State private var selectedResult = 0
    /// 7.42 (U-05): with the field empty, ↑↓ move through the tool rows,
    /// ↩ turns the selected one on or off and → opens its choices.
    @State private var selectedModule: Int?
    /// 7.42.1 (startup report U03): with a tool's choices open, ↑↓ and ↩
    /// act on its choices, not on the tool rows behind them.
    @State private var selectedOption: Int?
    /// 7.24.1 (agy §6.1-1): the newest copy only, unless opened — the panel
    /// stays under 560 pt even on a laptop with the battery row.
    @AppStorage("AOMPanelClipsExpanded") private var clipsExpanded = false

    /// The body's height laid out in full (a hidden copy, measured).
    @State private var naturalBodyHeight: CGFloat = 0

    /// What the body may take of the screen's height: the header, the
    /// search field, the footer, the gaps and the padding take about 140 pt.
    static var bodyLimit: CGFloat {
        // 7.42.2 (N08): the screen the icon is on, as the window uses.
        AOMStatusPanelController.maxHeight(visible: AOMStatusPanelController.shared.screenVisibleFrame) - 140
    }

    private var bodyMeasure: some View {
        mainBody
            .fixedSize(horizontal: false, vertical: true)
            .hidden()
            .accessibilityHidden(true)
            .allowsHitTesting(false)
            .background(GeometryReader { geometry in
                Color.clear
                    .onAppear { naturalBodyHeight = geometry.size.height }
                    .onChange(of: geometry.size.height) { _, height in
                        naturalBodyHeight = height
                        // 7.25.1: the window follows the content down.
                        DispatchQueue.main.async { onResize() }
                    }
            })
            .frame(height: 0, alignment: .top)
            .clipped()
    }

    /// 7.42.2 (earlier report item 1): spaces, tabs and new lines alone are
    /// no search, for the screen and for the keys alike.
    static func isBlank(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var queryIsBlank: Bool { Self.isBlank(query) }
    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var results: [SearchResult] { queryIsBlank ? [] : search(query) }

    /// The tool whose choices are open.
    private var openTile: ToggleTile? {
        guard let openMenu else { return nil }
        return toggles.first { $0.id == openMenu && $0.menu != nil }
    }

    var body: some View {
        VStack(spacing: 10) {
            header
            searchField
            if !queryIsBlank {
                resultsList.frame(height: bodyHeight)
            } else if let tile = openTile, let commands = tile.menu {
                // 7.42.2 (menu bar report §5): a tool's choices take the
                // body's place at the body's height — the header and the
                // footer stay where they were (Capture grew the panel from
                // 558 to 699 pt when its choices slid in below the rows).
                optionsDetail(tile, commands).frame(height: bodyHeight, alignment: .top)
            } else if naturalBodyHeight > Self.bodyLimit {
                // 7.25.1: only when even the whole screen height isn't
                // enough (a small display with everything open) does the
                // body scroll; otherwise the window grows to fit it.
                ScrollView { mainBody }
                    .frame(height: Self.bodyLimit)
                    .background(bodyMeasure)
                    .onAppear { bodyHeight = Self.bodyLimit }
            } else {
                mainBody
                    .background(bodyMeasure)
                    .background(GeometryReader { geometry in
                        Color.clear
                            .onAppear { bodyHeight = max(180, geometry.size.height) }
                            .onChange(of: geometry.size.height) { _, height in bodyHeight = max(180, height) }
                    })
            }
            footer
        }
        .padding(14)
        .frame(width: Self.width)
        .onChange(of: openMenu) { _, _ in DispatchQueue.main.async { onResize() } }
        .onChange(of: query) { _, _ in selectedResult = 0 }
        .onAppear {
            DispatchQueue.main.async { searchFocused = true }
            // 7.42.2 (N02): Esc has one owner — the panel's window asks this
            // view for one step back first, and closes only when there is none.
            AOMStatusPanelController.shared.escapeStep = { stepBack() }
        }
        // 7.1: Apple's Liquid Glass (macOS 26+; a material before, an opaque
        // surface with Reduce Transparency or Increase Contrast).
        .aomFloatingGlass(radius: AOMCraftRadius.floatingPanel)
    }

    // MARK: Header and search

    private var header: some View {
        HStack {
            HStack(spacing: 8) {
                Circle()
                    .fill(isEngineRunning && !triggersPaused ? AOMColor.success : AOMColor.warning)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                Text("All of MacOS").font(AOMFont.headline.weight(.semibold))
                Text(Self.stateText(engineOn: isEngineRunning, triggersPaused: triggersPaused))
                    .font(AOMFont.caption)
                    .foregroundStyle(isEngineRunning && !triggersPaused ? AOMColor.textSecondary : AOMColor.warningText)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            Toggle("Automation engine", isOn: Binding(get: { isEngineRunning }, set: { _ in onToggleMaster() }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .help(isEngineRunning ? "Pause All of MacOS" : "Resume All of MacOS")
            // 7.42.2 (N07): editing the panel and Settings live here; the
            // footer keeps the window and the full command list.
            Menu {
                Button("Customize This Panel…", action: onEditMenu)
                Button("Settings…", action: onOpenSettings)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(AOMFont.callout)
                    .foregroundStyle(AOMCraftColor.inkSecondary)
                    .frame(width: 26, height: 24)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Panel options")
            .help("Customize this panel, or open Settings")
        }
    }

    /// 7.24 (Ice's search panel, MBP-5): a real field — typing finds AOM's
    /// commands, hidden menu bar icons and recent copies; ↩ runs the first,
    /// ↑↓ move, esc clears, ⌘K opens the full launcher.
    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(AOMFont.callout.weight(.semibold))
                .foregroundStyle(AOMCraftColor.inkSecondary)
            TextField("Search commands, icons, copies", text: $query)
                .textFieldStyle(.plain)
                .font(AOMFont.body)
                .focused($searchFocused)
                .onSubmit(runSelected)
                .onKeyPress(.downArrow) { move(1); return .handled }
                .onKeyPress(.upArrow) { move(-1); return .handled }
                .onKeyPress(.rightArrow) {
                    guard queryIsBlank, let index = selectedModule, toggles.indices.contains(index),
                          let commands = toggles[index].menu else { return .ignored }
                    if openMenu != toggles[index].id { toggleMenu(toggles[index].id) }
                    selectedOption = commands.isEmpty ? nil : 0
                    return .handled
                }
                .onKeyPress(.leftArrow) {
                    guard queryIsBlank, openMenu != nil else { return .ignored }
                    closeMenuToModule()
                    return .handled
                }
                .accessibilityLabel("Search the panel")
            // 7.42.2 (N03): the keycap is the key that works here (⌘K); the
            // launcher's own key is in the tooltip, and what is typed goes
            // along (it opened empty).
            Button { onOpenLauncher(trimmedQuery) } label: {
                HStack(spacing: 4) {
                    Text("Launcher").font(AOMFont.caption).foregroundStyle(AOMCraftColor.inkSecondary)
                    AOMCraftKeycap(text: "⌘K")
                }
            }
            .buttonStyle(.plain)
            .keyboardShortcut("k", modifiers: .command)
            .help(Self.launcherHelp(global: launcherShortcutText))
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(AOMMenuBarPanelStyle.controlFill, in: AOMMenuBarPanelStyle.row)
    }

    /// The choices of the open tool, if any.
    private var openCommands: [AOMFeatureCommand]? {
        guard let openMenu else { return nil }
        return toggles.first { $0.id == openMenu }?.menu
    }

    /// ← and Esc from the choices: they close, and the tool whose choices
    /// they were is the selected row again.
    private func closeMenuToModule() {
        if let openMenu, let index = toggles.firstIndex(where: { $0.id == openMenu }) { selectedModule = index }
        toggleMenu(nil)
    }

    /// "Running", "Running · gestures paused" or "Paused".
    static func stateText(engineOn: Bool, triggersPaused: Bool) -> String {
        guard engineOn else { return "Paused" }
        return triggersPaused ? "Running · gestures paused" : "Running"
    }

    static func launcherHelp(global: String?) -> String {
        "Open the full launcher with this search (⌘K)" + (global.map { ". From any app: \($0)" } ?? "")
    }

    /// What Esc does next, one step at a time: clear the search, close the
    /// choices (back to their tool), drop the row selection — and only then
    /// close the panel.
    enum EscapeStep: Equatable { case clearSearch, closeChoices, clearSelection, closePanel }

    static func escapeStep(query: String, choicesOpen: Bool, rowSelected: Bool) -> EscapeStep {
        if !query.isEmpty { return .clearSearch }
        if choicesOpen { return .closeChoices }
        if rowSelected { return .clearSelection }
        return .closePanel
    }

    /// One step back; false when the panel should close.
    private func stepBack() -> Bool {
        switch Self.escapeStep(query: query, choicesOpen: openMenu != nil, rowSelected: selectedModule != nil) {
        case .clearSearch: query = ""
        case .closeChoices: closeMenuToModule()
        case .clearSelection: selectedModule = nil
        case .closePanel: return false
        }
        return true
    }

    private func move(_ delta: Int) {
        if queryIsBlank, let commands = openCommands, !commands.isEmpty {
            let count = commands.count
            selectedOption = selectedOption.map { ($0 + delta + count) % count } ?? (delta > 0 ? 0 : count - 1)
            return
        }
        if queryIsBlank {
            let count = toggles.count
            guard count > 0 else { return }
            selectedModule = selectedModule.map { ($0 + delta + count) % count } ?? (delta > 0 ? 0 : count - 1)
            return
        }
        let count = results.count
        guard count > 0 else { return }
        selectedResult = (selectedResult + delta + count) % count
    }

    private func runSelected() {
        if queryIsBlank {
            // With choices open, ↩ runs the highlighted choice and nothing
            // else: never the tool row behind it.
            if let commands = openCommands {
                guard let option = selectedOption, commands.indices.contains(option) else { return }
                let command = commands[option]
                toggleMenu(nil)
                onCommand(command)
                return
            }
            if let index = selectedModule, toggles.indices.contains(index) { badgeAction(toggles[index]) }
            return
        }
        let list = results
        // 7.42.2 (N01): with nothing found, the one thing on screen is
        // "Search … in the launcher", so Return does that, with the same text.
        guard !list.isEmpty else { onOpenLauncher(trimmedQuery); return }
        guard list.indices.contains(selectedResult) else { return }
        list[selectedResult].run()
        query = ""
    }

    private var resultsList: some View {
        let list = results
        return ScrollViewReader { proxy in ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                if list.isEmpty {
                    Button { onOpenLauncher(trimmedQuery) } label: {
                        row(symbol: "magnifyingglass", title: "Search “\(trimmedQuery)” in the launcher", subtitle: "Apps, files, AI and more")
                    }
                    .buttonStyle(.plain)
                    // It is the selection, so Return runs it (N01).
                    .background(AOMMenuBarPanelStyle.selectionFill,
                                in: RoundedRectangle(cornerRadius: AOMMenuBarPanelStyle.selectionRadius, style: .continuous))
                    .accessibilityAddTraits(.isSelected)
                }
                ForEach(Array(list.enumerated()), id: \.element.id) { index, result in
                    Button {
                        result.run()
                        query = ""
                    } label: {
                        row(symbol: result.symbol, title: result.title, subtitle: result.subtitle)
                            .background(index == selectedResult ? AOMMenuBarPanelStyle.selectionFill : .clear,
                                        in: RoundedRectangle(cornerRadius: AOMMenuBarPanelStyle.selectionRadius, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .aomCalmHover(radius: AOMMenuBarPanelStyle.selectionRadius)
                    .accessibilityAddTraits(index == selectedResult ? .isSelected : [])
                    .id(result.id)
                }
            }
        }
        // The row the keys moved to is always in view (earlier report item 1).
        .onChange(of: selectedResult) { _, next in
            guard list.indices.contains(next) else { return }
            proxy.scrollTo(list[next].id)
        }
        }
    }

    private func row(symbol: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(AOMFont.callout).frame(width: 20)
                .foregroundStyle(AOMCraftColor.inkSecondary)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(AOMFont.callout.weight(.medium)).lineLimit(1)
                Text(subtitle).font(AOMFont.caption).foregroundStyle(AOMCraftColor.inkSecondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .frame(height: 38)
        .contentShape(Rectangle())
    }

    // MARK: Body

    /// 7.36 (docs/AOM-7.33-Redesign-Spec-KO.md §16): what is running on one
    /// line first, then the sound output and the pinned actions together, and
    /// every other tool as one column of its name and real state (the choices
    /// still slide in under their row, as since 7.24.1).
    private var mainBody: some View {
        VStack(spacing: 10) {
            if !isEngineRunning { pausedLine }
            sessionsOrChips
            if let sound { soundStrip(sound) }
            if let shelf { shelfRow(shelf) }
            if !pinnedActions.isEmpty { quickActionRow }
            VStack(spacing: 0) {
                ForEach(Array(toggles.enumerated()), id: \.element.id) { index, tile in
                    moduleRow(tile)
                        .background(selectedModule == index ? AOMMenuBarPanelStyle.selectionFill : .clear,
                                    in: RoundedRectangle(cornerRadius: AOMMenuBarPanelStyle.selectionRadius, style: .continuous))
                    if index < toggles.count - 1 { Divider().opacity(0.5) }
                }
            }
            .background(AOMMenuBarPanelStyle.groupFill, in: AOMMenuBarPanelStyle.group)
            if !recentClips.isEmpty { clipStrip }
            if let accessory { accessory }
        }
    }

    /// 7.40 (design-7.39 §5.4, left open): with AOM paused the panel says so
    /// on its first line, with the way back beside it — before, only the
    /// header's small "Paused" and a switch said it.
    private var pausedLine: some View {
        HStack(spacing: 8) {
            Image(systemName: "pause.circle.fill")
                .font(AOMFont.callout.weight(.semibold))
                .foregroundStyle(AOMColor.warning)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("All of MacOS is paused").font(AOMFont.callout.weight(.semibold))
                Text("Gestures, snapping, clipboard and automations are off")
                    .font(AOMFont.caption).foregroundStyle(AOMCraftColor.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button("Resume", action: onToggleMaster)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .accessibilityHint("Turns gestures, snapping, clipboard and automations back on")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(AOMMenuBarPanelStyle.wash(AOMColor.warning), in: AOMMenuBarPanelStyle.row)
    }

    /// The pinned actions without the ones a tool row already runs.
    private var pinnedActions: [QuickAction] {
        let covered = Set(toggles.compactMap { $0.primary?.title })
        return quickActions.filter { !covered.contains($0.title) }
    }

    /// A tool as one row: its switch (the badge), its name and its state as
    /// the tool reports it, and the chevron of its choices.
    private func moduleRow(_ tile: ToggleTile) -> some View {
        HStack(spacing: 8) {
            Button { badgeAction(tile) } label: {
                // 7.42 (U-05): on and off differ in shape, not only in colour
                // — a filled accent disc when on, an outlined one when off —
                // and the module's own hue stays on its icon in the menu
                // (DESIGN.md: no per-module colour on controls).
                ZStack {
                    if tile.onToggle == nil {
                        // 7.42.2 (N06): an action (Capture) has no on or off,
                        // so it isn't drawn as an off switch.
                        EmptyView()
                    } else if tile.isOn {
                        Circle().fill(AOMColor.accent).frame(width: 22, height: 22)
                    } else {
                        Circle().strokeBorder(AOMCraftColor.inkSecondary, lineWidth: 1.5).frame(width: 22, height: 22)
                    }
                    Image(systemName: tile.symbol)
                        .font(tile.onToggle == nil ? AOMFont.callout : AOMFont.caption.weight(.semibold))
                        .foregroundStyle(tile.onToggle == nil ? AnyShapeStyle(tile.tint) : (tile.isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary)))
                }
                .frame(width: 30, height: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(tile.onToggle == nil ? (tile.primary?.title ?? tile.title)
                  : (tile.isOn ? "Turn off \(tile.title)" : "Turn on \(tile.title)"))
            .accessibilityLabel(tile.onToggle == nil ? (tile.primary?.title ?? tile.title) : "\(tile.title) switch")
            .accessibilityValue(tile.onToggle == nil ? Text("") : (tile.isOn ? Text("On") : Text("Off")))
            Button {
                if tile.menu != nil { toggleMenu(openMenu == tile.id ? nil : tile.id) } else { tile.onToggle?() }
            } label: {
                HStack(spacing: 6) {
                    Text(tile.title)
                        .font(AOMFont.callout.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(tile.subtitle)
                        .font(AOMFont.caption)
                        .foregroundStyle(AOMCraftColor.inkSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if tile.menu != nil {
                        Image(systemName: "chevron.down")
                            .font(Font.caption2.weight(.bold))
                            .foregroundStyle(AOMCraftColor.inkSecondary)
                            .rotationEffect(.degrees(openMenu == tile.id ? 180 : 0))
                    }
                }
                .frame(height: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tile.menu != nil ? "\(tile.title) options" : tile.title)
            .accessibilityValue(Text(tile.subtitle))
        }
        .padding(.horizontal, 8)
        .aomCalmHover(radius: AOMMenuBarPanelStyle.rowRadius)
    }

    @ViewBuilder private var sessionsOrChips: some View {
        if !liveSessions.isEmpty {
            VStack(spacing: 6) {
                ForEach(Array(liveSessions.enumerated()), id: \.element.id) { index, session in
                    HStack(spacing: 8) {
                        Image(systemName: session.symbol)
                            .font(AOMFont.callout.weight(.semibold))
                            .foregroundStyle(session.tint)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(session.title).font(AOMFont.callout.weight(.semibold))
                            // 7.40: Caption is 10 pt; nothing in a sentence goes below 11 (DESIGN.md, Type).
                            Text(session.detail).font(AOMFont.caption).foregroundStyle(AOMCraftColor.inkSecondary)
                        }
                        Spacer()
                        // 7.42.2 (menu bar report §5): the first session's
                        // way out (Stop and Save while recording) leads.
                        if index == 0 {
                            Button(session.stopLabel, action: session.onStop)
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                        } else {
                            Button(session.stopLabel, action: session.onStop)
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(AOMMenuBarPanelStyle.wash(session.tint), in: AOMMenuBarPanelStyle.row)
                }
            }
        } else if !idleChips.isEmpty {
            HStack(spacing: 6) {
                ForEach(idleChips) { chip in
                    Button(action: chip.run) {
                        Label(chip.title, systemImage: chip.symbol)
                            .font(AOMFont.caption.weight(.medium))
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                            .background(AOMMenuBarPanelStyle.controlFill, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .aomCalmHover(radius: 13)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func soundStrip(_ sound: SoundStrip) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(sound.devices) { device in
                        Toggle(device.name, isOn: Binding(get: { device.id == sound.currentDeviceID },
                                                          set: { _ in sound.onSelectDevice(device) }))
                    }
                } label: {
                    Label(sound.deviceName, systemImage: "hifispeaker")
                        .font(AOMFont.callout.weight(.medium))
                        .lineLimit(1)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Sound output")
                Spacer(minLength: 0)
                if sound.appAudioAvailable {
                    Button(action: sound.onOpenMixer) {
                        Text("Apps").font(AOMFont.caption)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(AOMCraftColor.inkSecondary)
                    .help("Per-app volume in the Audio page")
                    Toggle("App Audio", isOn: Binding(get: { sound.appAudioOn }, set: { _ in sound.onToggleAppAudio() }))
                        .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                        .help(sound.appAudioOn ? "Per-app volume is on" : "Turn on per-app volume")
                }
            }
            HStack(spacing: 8) {
                Button(action: sound.onToggleMute) {
                    // 7.41 (UI/UX review): the whole 24 pt square clicks, not
                    // only the glyph's pixels (a plain button took 13 × 10).
                    Image(systemName: sound.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(AOMFont.callout)
                        .foregroundStyle(sound.muted ? AOMColor.warning : AOMCraftColor.inkSecondary)
                        .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(sound.muted ? "Unmute" : "Mute")
                if let volume = sound.volume {
                    Slider(value: Binding(get: { volume }, set: { sound.onVolume($0) }), in: 0...1)
                        .controlSize(.small)
                        .accessibilityLabel("Volume")
                    Text("\(Int((volume * 100).rounded()))")
                        .font(AOMFont.caption.monospacedDigit())
                        .foregroundStyle(AOMCraftColor.inkSecondary)
                        .frame(width: 26, alignment: .trailing)
                } else {
                    Text("This output sets its own volume")
                        .font(AOMFont.caption).foregroundStyle(AOMCraftColor.inkSecondary)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(AOMMenuBarPanelStyle.groupFill, in: AOMMenuBarPanelStyle.group)
    }

    private var clipStrip: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("Recent copies").font(AOMFont.caption.weight(.semibold)).foregroundStyle(AOMCraftColor.inkSecondary)
                Spacer()
                if recentClips.count > 1 {
                    Button {
                        clipsExpanded.toggle()
                        DispatchQueue.main.async { onResize() }
                    } label: {
                        HStack(spacing: 2) {
                            Text(clipsExpanded ? "Less" : "\(recentClips.count - 1) more").font(AOMFont.caption)
                            Image(systemName: clipsExpanded ? "chevron.up" : "chevron.down").font(Font.caption2.weight(.bold))
                        }
                        .foregroundStyle(AOMCraftColor.inkSecondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(clipsExpanded ? "Show only the last copy" : "Show the last three copies")
                }
            }
            .padding(.horizontal, 4)
            ForEach(clipsExpanded ? recentClips : Array(recentClips.prefix(1))) { clip in
                Button(action: clip.onPaste) {
                    HStack(spacing: 8) {
                        Image(systemName: clip.concealed ? "lock.fill" : clip.symbol)
                            .font(AOMFont.caption).frame(width: 16)
                            .foregroundStyle(AOMCraftColor.inkSecondary)
                        Text(clip.title).font(AOMFont.callout).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 6)
                        Text(clip.detail).font(AOMFont.caption.monospacedDigit()).foregroundStyle(AOMCraftColor.inkTertiary)
                            .lineLimit(1).fixedSize()
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .aomCalmHover(radius: 7)
                .help("Paste into the app in front (⌥-click copies)")
                .accessibilityLabel(clip.concealed ? "Hidden secret" : clip.title)
                .accessibilityHint("Pastes it into the app in front")
            }
        }
        .padding(6)
        .background(AOMMenuBarPanelStyle.groupFill, in: AOMMenuBarPanelStyle.group)
    }

    private var quickActionRow: some View {
        HStack(spacing: 8) {
            ForEach(pinnedActions.prefix(quickPerRow)) { item in
                Button(action: item.onRun) {
                    VStack(spacing: 4) {
                        Image(systemName: item.symbol).font(AOMFont.title)
                        Text(item.title)
                            .font(AOMFont.badge)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(AOMMenuBarPanelStyle.groupFill, in: AOMMenuBarPanelStyle.row)
                }
                .buttonStyle(.plain)
                .aomCalmHover(radius: AOMMenuBarPanelStyle.rowRadius)
                .help(item.title)
            }
            // 7.42.2 (N07): the pinned actions past the row open from the
            // row itself (they were "More" in the footer, beside "…").
            if pinnedActions.count > quickPerRow {
                Menu {
                    ForEach(pinnedActions.dropFirst(quickPerRow)) { item in
                        Button(item.title, action: item.onRun)
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(AOMFont.callout.weight(.semibold))
                        .foregroundStyle(AOMCraftColor.inkSecondary)
                        .frame(width: 28)
                        .frame(maxHeight: .infinity)
                        .background(AOMMenuBarPanelStyle.groupFill, in: AOMMenuBarPanelStyle.row)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityLabel("More actions")
                .help("More pinned actions")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Footer (MBP-7: the window first, the rest quiet)

    /// 7.42.2 (N07): two things, named: the window and every command.
    /// Customize and Settings are in the header's …; the pinned actions
    /// past the row are at the row's end.
    private var footer: some View {
        HStack(spacing: 6) {
            Button(action: onOpenMainWindow) {
                Label("Open All of MacOS", systemImage: "macwindow")
                    .font(AOMFont.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(AOMMenuBarPanelStyle.controlFill, in: Capsule())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("o", modifiers: .command)
            .help("Open the main window (⌘O)")

            Spacer()

            Button { DisplayMenu.present() } label: {
                Label("Displays", systemImage: "display")
                    .font(AOMFont.caption.weight(.medium))
                    .frame(minHeight: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Adjust brightness, resolution and refresh rate by display")

            Button(action: onShowClassicMenu) {
                Text("All Commands")
                    .font(AOMFont.caption.weight(.medium))
                    .foregroundStyle(AOMCraftColor.inkSecondary)
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .aomCalmHover(radius: 6)
            .help("Every AOM command, and Quit")
        }
    }

    // MARK: Tiles (MBP-3: one rule — the badge acts, the name opens)

    private func badgeAction(_ tile: ToggleTile) {
        if let toggle = tile.onToggle { toggle(); return }
        if let primary = tile.primary { onCommand(primary); return }
        if tile.menu != nil { toggleMenu(openMenu == tile.id ? nil : tile.id) }
    }

    private func toggleMenu(_ id: String?) {
        selectedOption = nil
        withAnimation(AOMCraftMotion.resolve(AOMCraftMotion.crossfade, reduceMotion: AOMMotion.systemReduceMotion)) {
            openMenu = id
        }
    }

    /// 7.42.2 (menu bar report §5): a tool's choices as the body, in place:
    /// the way back and the tool's name on top, the choices, then the keys.
    /// The highlighted choice is what Return runs.
    private func optionsDetail(_ tile: ToggleTile, _ commands: [AOMFeatureCommand]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button { closeMenuToModule() } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left").font(Font.caption2.weight(.bold))
                        Text("Tools").font(AOMFont.caption)
                    }
                    .foregroundStyle(AOMCraftColor.inkSecondary)
                    .frame(height: 24)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close \(tile.title) choices")
                .accessibilityLabel("Back to the tools")
                Image(systemName: tile.symbol).font(AOMFont.caption.weight(.semibold)).foregroundStyle(tile.tint)
                    .accessibilityHidden(true)
                Text(tile.title).font(AOMFont.callout.weight(.semibold))
                if let note = tile.menuNote {
                    Text(note).font(AOMFont.caption).foregroundStyle(AOMCraftColor.inkSecondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(commands.enumerated()), id: \.element.id) { index, command in
                        Button {
                            toggleMenu(nil)
                            onCommand(command)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: command.symbol).font(AOMFont.callout).frame(width: 18)
                                Text(command.title).font(AOMFont.callout)
                                Spacer()
                            }
                            .padding(.horizontal, 8)
                            .frame(height: 34)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .aomCalmHover(radius: AOMMenuBarPanelStyle.selectionRadius)
                        .background(selectedOption == index ? AOMMenuBarPanelStyle.selectionFill : .clear,
                                    in: RoundedRectangle(cornerRadius: AOMMenuBarPanelStyle.selectionRadius, style: .continuous))
                        .accessibilityAddTraits(selectedOption == index ? .isSelected : [])
                    }
                }
            }
            Text("↑ ↓ Select    ↩ Run    ← Back")
                .font(AOMFont.caption)
                .foregroundStyle(AOMColor.textGuide)
                .padding(.horizontal, 6)
                .accessibilityHidden(true)
        }
        .padding(8)
        .background(AOMMenuBarPanelStyle.groupFill, in: AOMMenuBarPanelStyle.group)
        .transition(.opacity)
    }

    /// 7.42.2: the Drop Shelf's count beside the sound output, opened in one click.
    private func shelfRow(_ shelf: ShelfRow) -> some View {
        Button(action: shelf.onOpen) {
            HStack(spacing: 8) {
                Image(systemName: "tray").font(AOMFont.callout).foregroundStyle(AOMCraftColor.inkSecondary).frame(width: 18)
                Text("Drop Shelf").font(AOMFont.callout.weight(.medium))
                Spacer(minLength: 4)
                Text(Self.shelfText(shelf.count)).font(AOMFont.caption.monospacedDigit()).foregroundStyle(AOMCraftColor.inkSecondary)
                Image(systemName: "chevron.right").font(Font.caption2.weight(.bold)).foregroundStyle(AOMCraftColor.inkSecondary)
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(AOMMenuBarPanelStyle.groupFill, in: AOMMenuBarPanelStyle.group)
        .aomCalmHover(radius: AOMMenuBarPanelStyle.groupRadius)
        .help("Open the Drop Shelf")
        .accessibilityLabel("Drop Shelf, \(Self.shelfText(shelf.count))")
        .accessibilityHint("Opens the shelf")
    }

    static func shelfText(_ count: Int) -> String {
        count == 0 ? "Empty" : (count == 1 ? "1 item" : "\(count) items")
    }
}

/// 7.40: the panel's surfaces, named once. Twelve fills and corners were
/// written in place, with five near-identical opacities (0.04 to 0.07) and
/// three tint washes (0.10, 0.13); a group, a control and a wash are one each.
enum AOMMenuBarPanelStyle {
    /// Groups of rows: the module list, the sound strip, recent copies, the battery.
    static let groupRadius: CGFloat = AOMRadius.card
    static let groupFill = Color.primary.opacity(0.05)
    /// Fields and chips: the search field, the idle chips, Open All of MacOS.
    static let controlFill = Color.primary.opacity(0.065)
    /// A row inside the panel: a live session, a quick action, a module row's hover.
    static let rowRadius: CGFloat = AOMCraftRadius.row
    /// The selected search result.
    static let selectionFill = Color.accentColor.opacity(0.16)
    static let selectionRadius: CGFloat = AOMCraftRadius.control

    static var group: RoundedRectangle { RoundedRectangle(cornerRadius: groupRadius, style: .continuous) }
    static var row: RoundedRectangle { RoundedRectangle(cornerRadius: rowRadius, style: .continuous) }
    /// A tool's or a state's colour behind its own row.
    static func wash(_ tint: Color) -> Color { tint.opacity(0.12) }
}
