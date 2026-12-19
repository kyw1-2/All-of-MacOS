import AOMCore
import AppKit
import SwiftUI

/// The click panel keeps live work first. Sound and the shelf share one
/// instrument; commands have the same order and labels as the editor. The
/// unpinned controls remain keyboard accessible from the search field.
struct AOMMenuBarCraftPanel: View {
    /// 7.43.1: 396 → 360 pt; the tools are one column, no half tiles.
    static let width: CGFloat = 360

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
        var pending = false
    }

    struct QuickAction: Identifiable {
        let id: String
        let title: String
        let symbol: String
        var fullTitle: String? = nil
        var isEnabled = true
        let onRun: () -> Void
    }

    /// 7.24 (SoundSource): the output and its volume, in the panel.
    struct SoundStrip {
        struct Device: Identifiable, Hashable {
            let id: String
            let name: String
            var handle: UInt32 = 0
        }
        var deviceName: String
        var devices: [Device]
        var currentDeviceID: String?
        /// 0…1; nil when the output has no volume AOM can set (AirPlay).
        var volume: Double?
        var muted: Bool
        var canMute: Bool
        var levelNote: String
        var needsRead: Bool
        var busy: Bool
        var appAudioOn: Bool
        var appAudioAvailable: Bool
        var onSelectDevice: (Device) -> Void
        var onVolume: (Double) -> Void
        var onToggleMute: () -> Void
        var onToggleAppAudio: (Bool) -> Void
        var onRead: () -> Void
        var onOpenMixer: () -> Void
        var onVolumeBegan: () -> Void
        /// 7.53.7 (A31): the drag ended; the next one picks its output anew.
        var onVolumeEnded: () -> Void = {}
        var onVolumeCancelled: () -> Void = {}
        /// Set when a drag stopped because the output changed under it.
        var volumeIssue: String? = nil
        /// 7.53.8 (A32): a switch in progress or one that didn't take.
        var outputNote: String? = nil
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

        /// A pause/resume command can change its meaning without changing
        /// its catalog ID. Never retain clipboard contents in selection state.
        var intent: String { id.hasPrefix("c.") ? id + "|" + title : id }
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
    var onArrangeIcons: () -> Void = {}
    var onSetupStats: () -> Void = {}
    /// 8.13: the Mac's state — processor, memory, disk, battery — on top.
    var status: AnyView? = nil
    var accessory: AnyView? = nil
    var onCommand: (AOMFeatureCommand) -> Void = { $0.run() }
    var onResize: () -> Void = {}

    @State private var query = ""
    @State private var openMenu: String?
    /// The body's height when the search opens: the results take the same
    /// space, so the panel doesn't jump (spec MBP-3).
    @State private var bodyHeight: CGFloat = 260
    @FocusState private var searchFocused: Bool
    @State private var selectedIntent: String?
    @State private var renderedQuery = ""
    /// 7.42 (U-05): with the field empty, ↑↓ move through the tool rows,
    /// ↩ turns the selected one on or off and → opens its choices.
    @State private var selectedModule: Int?
    @State private var selectedModuleID: String?
    /// 7.42.1 (startup report U03): with a tool's choices open, ↑↓ and ↩
    /// act on its choices, not on the tool rows behind them.
    @State private var selectedOption: Int?
    @State private var selectedOptionID: String?
    /// 7.24.1 (agy §6.1-1): the newest copy only, unless opened — the panel
    /// stays under 560 pt even on a laptop with the battery row.
    @AppStorage("AOMPanelClipsExpanded") private var clipsExpanded = false

    /// Measure the one visible body. Hosting a second, hidden copy would
    /// duplicate the live controls, layout work and accessibility tree.
    @State private var naturalBodyHeight: CGFloat = 0

    /// What the body may take of the screen's height: the header, the
    /// search field, the footer, the gaps and the padding take about 140 pt.
    static var bodyLimit: CGFloat {
        // 7.42.2 (N08): the screen the icon is on, as the window uses.
        AOMStatusPanelController.shared.heightLimit - 140
    }

    @State private var headerHeight: CGFloat = 36

    /// Reserve the actual header including a wrapped pause reason. The other
    /// fixed controls and three gaps are shared by search, options and home.
    static func availableHeight(limit: CGFloat, header: CGFloat) -> CGFloat {
        let chrome = header + AOMMenuBarPanelStyle.fieldHeight + AOMMenuBarPanelStyle.footerHeight
            + 2 * AOMMenuBarPanelStyle.inset + 3 * AOMMenuBarPanelStyle.sectionGap
        return max(1, limit - max(0, chrome - 140))
    }

    private var availableHeight: CGFloat { Self.availableHeight(limit: Self.bodyLimit, header: headerHeight) }

    private var measuredBody: some View {
        mainBody
            .fixedSize(horizontal: false, vertical: true)
            .background(GeometryReader { geometry in
                Color.clear.onChange(of: geometry.size.height, initial: true) { _, height in
                    guard height > 0, abs(height - naturalBodyHeight) > 0.5 else { return }
                    naturalBodyHeight = height
                    bodyHeight = min(availableHeight, max(180, height))
                    DispatchQueue.main.async { onResize() }
                }
            })
    }

    private var isComposing: Bool {
        (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() == true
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
        VStack(spacing: AOMMenuBarPanelStyle.sectionGap) {
            header
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { geometry in
                    Color.clear.onChange(of: geometry.size.height, initial: true) { _, height in
                        if height > 0 { headerHeight = height }
                    }
                })
            searchField
            if !queryIsBlank {
                resultsList.frame(height: bodyHeight)
            } else if let tile = openTile, let commands = tile.menu {
                // 7.42.2 (menu bar report §5): a tool's choices take the
                // body's place at the body's height — the header and the
                // footer stay where they were (Capture grew the panel from
                // 558 to 699 pt when its choices slid in below the rows).
                optionsDetail(tile, commands).frame(height: bodyHeight, alignment: .top)
            } else if naturalBodyHeight > availableHeight {
                // 7.25.1: only when even the whole screen height isn't
                // enough (a small display with everything open) does the
                // body scroll; otherwise the window grows to fit it.
                ScrollViewReader { proxy in
                    ScrollView { AOMOverlayScrollers { measuredBody }}
                        .frame(height: availableHeight)
                        .onChange(of: selectedModule, initial: true) { _, index in
                            guard let index, tileIDs.indices.contains(index) else { return }
                            proxy.scrollTo(tileIDs[index])
                        }
                }
            } else {
                measuredBody
            }
            footer
        }
        .onChange(of: availableHeight) { _, limit in
            bodyHeight = min(limit, max(180, naturalBodyHeight))
            DispatchQueue.main.async { onResize() }
        }
        .onChange(of: tileIDs) { _, ids in
            selectedModule = Self.moduleIndex(selectedModuleID, in: ids)
            if selectedModule == nil { selectedModuleID = nil }
            if let openMenu, !ids.contains(openMenu) { toggleMenu(nil) }
        }
        .padding(AOMMenuBarPanelStyle.inset)
        .frame(width: min(Self.width, AOMStatusPanelController.shared.widthLimit))
        .onChange(of: openMenu) { _, _ in DispatchQueue.main.async { onResize() } }
        .onChange(of: openCommands?.map(\.id)) { _, ids in
            guard let selectedOptionID else { return }
            selectedOption = ids?.firstIndex(of: selectedOptionID)
            if selectedOption == nil { self.selectedOptionID = nil }
        }
        .onChange(of: query) { _, text in
            renderedQuery = text
            selectedIntent = results.first?.intent
        }
        .onAppear {
            DispatchQueue.main.async { searchFocused = true }
            // 7.42.2 (N02): Esc has one owner — the panel's window asks this
            // view for one step back first, and closes only when there is none.
            AOMStatusPanelController.shared.escapeStep = { stepBack() }
        }
        // 7.1: Apple's Liquid Glass (macOS 26+; a material before, an opaque
        // surface with Reduce Transparency or Increase Contrast).
        .aomFloatingGlass(radius: AOMCraftRadius.floatingPanel, systemGlass: true)
    }

    // MARK: Header and search

    /// 7.54 (Control Center): the app's mark and state on the left; the two
    /// ways out of the panel as round buttons and the one large switch on
    /// the right. "Arrange" and "Set Up" were words beside a switch, three
    /// controls of three kinds on one line.
    private var header: some View {
        HStack(spacing: AOMSpace.x2) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: AOMMenuBarPanelStyle.appIcon, height: AOMMenuBarPanelStyle.appIcon)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text("All of MacOS").font(AOMFont.headline.weight(.semibold))
                HStack(spacing: AOMSpace.x1) {
                    Image(systemName: isEngineRunning && !triggersPaused ? "checkmark.circle.fill" : "pause.circle.fill")
                        .foregroundStyle(isEngineRunning && !triggersPaused ? AOMColor.successText : AOMColor.warningText)
                        .accessibilityHidden(true)
                    Text(Self.stateText(engineOn: isEngineRunning, triggersPaused: triggersPaused))
                        .foregroundStyle(isEngineRunning && !triggersPaused ? AOMColor.textGuide : AOMColor.warningText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(AOMFont.caption.weight(.medium))
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            // 8.13: one round button for the panel's rarer ways out (Arrange
            // was a second round button beside it, a click used once a week).
            Menu {
                Button("Arrange Menu Bar Icons…", action: onArrangeIcons)
                Button("Stats in the Menu Bar…", action: onSetupStats)
                Divider()
                Button("Settings…", action: onOpenSettings)
            } label: {
                headerButton("gearshape")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            // A borderless menu drops its label's fill: the circle goes on
            // the menu itself, so both header buttons read the same.
            .frame(width: AOMMenuBarPanelStyle.headerButton, height: AOMMenuBarPanelStyle.headerButton)
            .background(AOMMenuBarPanelStyle.controlFill, in: Circle())
            .contentShape(Circle())
            .accessibilityLabel("Menu bar and settings")
            .help("Arrange menu bar icons, choose stats for the menu bar or open Settings")
            masterButton
        }
    }

    /// 8.11 (the owner: "make the buttons look active"): the master switch
    /// is a lit capsule — the power glyph and "On" on the accent while AOM
    /// runs, grey "Paused" while it doesn't — so its state reads at a glance.
    private var masterButton: some View {
        let on = isEngineRunning
        return Button(action: onToggleMaster) {
            HStack(spacing: AOMSpace.x1) {
                Image(systemName: "power")
                    .font(AOMFont.callout.weight(.bold))
                    .accessibilityHidden(true)
                Text(on ? "On" : "Paused")
                    .font(AOMFont.callout.weight(.semibold))
                    .fixedSize()
            }
            .foregroundStyle(on ? AOMMenuBarPanelStyle.onAccent : AOMCraftColor.ink)
            .padding(.horizontal, AOMSpace.x3)
            .frame(height: AOMMenuBarPanelStyle.headerButton)
            .background(on ? AOMColor.accent : AOMMenuBarPanelStyle.controlFill, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(AOMPanelPressStyle())
        .accessibilityLabel("All of MacOS")
        .accessibilityValue(on ? "On" : "Paused")
        .accessibilityAddTraits(.isToggle)
        .help(on ? "Pause All of MacOS" : "Resume All of MacOS")
    }

    /// A round header button: one size, one fill, the glyph in ink.
    private func headerButton(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .aomText(AOMFont.body.weight(.semibold), AOMCraftColor.ink)
            .frame(width: AOMMenuBarPanelStyle.headerButton, height: AOMMenuBarPanelStyle.headerButton)
            .background(AOMMenuBarPanelStyle.controlFill, in: Circle())
            .contentShape(Circle())
    }

    /// 7.24 (Ice's search panel, MBP-5): a real field — typing finds AOM's
    /// commands, hidden menu bar icons and recent copies; ↩ runs the first,
    /// ↑↓ move, esc clears, ⌘K opens the full launcher.
    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .aomText(AOMFont.callout.weight(.semibold), AOMCraftColor.inkSecondary)
            TextField("", text: $query)
                .accessibilityLabel("Search commands, icons, copies")
                .background(alignment: .leading) {
                    if query.isEmpty {
                        Text("Search commands, icons, copies")
                            .aomText(AOMFont.body, AOMColor.textGuide)
                            .lineLimit(1)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .textFieldStyle(.plain).focusEffectDisabled()
                .font(AOMFont.body)
                .focused($searchFocused)
                .onSubmit(runSelected)
                .onKeyPress(.downArrow) { navigate(1) }
                .onKeyPress(.upArrow) { navigate(-1) }
                .onKeyPress(.rightArrow) {
                    // → opens the selected tool's choices; ← closes them.
                    guard !isComposing, queryIsBlank, openMenu == nil, let index = currentModuleIndex,
                          toggles.indices.contains(index), let commands = toggles[index].menu else { return .ignored }
                    toggleMenu(toggles[index].id)
                    selectedOption = commands.isEmpty ? nil : 0
                    selectedOptionID = commands.first?.id
                    return .handled
                }
                .onKeyPress(.leftArrow) {
                    guard !isComposing, queryIsBlank, openMenu != nil else { return .ignored }
                    closeMenuToModule()
                    return .handled
                }
                .accessibilityLabel("Search the panel")
            if !query.isEmpty {
                Button {
                    query = ""
                    searchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(AOMColor.textGuide)
                        .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
                .help("Clear search (Esc)")
            }
            // 7.42.2 (N03): the keycap is the key that works here (⌘K); the
            // launcher's own key is in the tooltip, and what is typed goes
            // along (it opened empty).
            Button { onOpenLauncher(trimmedQuery) } label: {
                HStack(spacing: 4) {
                    AOMCraftKeycap(text: "⌘K")
                }
            }
            .buttonStyle(.plain)
            .keyboardShortcut("k", modifiers: .command)
            .help(Self.launcherHelp(global: launcherShortcutText))
        }
        .padding(.horizontal, 10)
        .frame(height: AOMMenuBarPanelStyle.fieldHeight)
        .background(AOMMenuBarPanelStyle.controlFill, in: AOMMenuBarPanelStyle.row)
        .aomFocusRing(searchFocused, radius: AOMMenuBarPanelStyle.rowRadius)
    }

    /// The choices of the open tool, if any.
    private var openCommands: [AOMFeatureCommand]? {
        guard let openMenu else { return nil }
        return toggles.first { $0.id == openMenu }?.menu
    }

    /// ← and Esc from the choices: they close, and the tool whose choices
    /// they were is the selected row again.
    private func closeMenuToModule() {
        selectModule(Self.moduleIndex(openMenu, in: tileIDs))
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
        case .clearSelection: selectModule(nil)
        case .closePanel: return false
        }
        return true
    }

    /// A live control can disappear while arrows are held. Never send Return
    /// to the item that happens to have inherited its row.
    static func moduleIndex(_ id: String?, in ids: [String]) -> Int? {
        guard let id, let index = ids.firstIndex(of: id), index == ids.lastIndex(of: id) else { return nil }
        return index
    }

    private var currentModuleIndex: Int? { Self.moduleIndex(selectedModuleID, in: tileIDs) }

    /// 7.54.1: what the arrows walk — the tools, then the Drop Shelf, in the
    /// order the tiles are drawn (it was the tools only, so the keys skipped
    /// the shelf).
    static let shelfTileID = "aom.dropShelf"
    private var tileIDs: [String] { toggles.map(\.id) + (shelf == nil ? [] : [Self.shelfTileID]) }

    private func selectModule(_ index: Int?) {
        let ids = tileIDs
        selectedModule = index.flatMap { ids.indices.contains($0) ? $0 : nil }
        selectedModuleID = selectedModule.map { ids[$0] }
    }

    /// Pure: where ↑↓ go in the tool rows — one column, wrapping (7.67; a
    /// grid of two tiles to a row before).
    static func rowTarget(from index: Int?, count: Int, down: Bool) -> Int? {
        guard count > 0 else { return nil }
        guard let index, (0..<count).contains(index) else { return down ? 0 : count - 1 }
        return (index + (down ? 1 : count - 1)) % count
    }

    private func navigate(_ delta: Int) -> KeyPress.Result {
        guard !isComposing else { return .ignored }
        move(delta)
        return .handled
    }

    private func move(_ delta: Int) {
        if queryIsBlank, let commands = openCommands, !commands.isEmpty {
            let count = commands.count
            selectedOption = selectedOption.map { ($0 + delta + count) % count } ?? (delta > 0 ? 0 : count - 1)
            selectedOptionID = selectedOption.map { commands[$0].id }
            return
        }
        if queryIsBlank {
            selectModule(Self.rowTarget(from: currentModuleIndex, count: tileIDs.count, down: delta > 0))
            return
        }
        let list = results
        let count = list.count
        guard count > 0 else { return }
        let current = Self.selection(selectedIntent, in: list)
        let index = current.map { ($0 + delta + count) % count } ?? (delta > 0 ? 0 : count - 1)
        selectedIntent = list[index].intent
        renderedQuery = query
    }

    private func runSelected() {
        guard !isComposing else { return }
        if queryIsBlank {
            // With choices open, ↩ runs the highlighted choice and nothing
            // else: never the tool row behind it.
            if let commands = openCommands {
                guard let option = selectedOption, commands.indices.contains(option) else { return }
                let command = commands[option]
                guard selectedOptionID == command.id else {
                    selectedOption = nil
                    selectedOptionID = nil
                    return
                }
                toggleMenu(nil)
                onCommand(command)
                return
            }
            if let index = currentModuleIndex {
                if toggles.indices.contains(index) { badgeAction(toggles[index]) } else { shelf?.onOpen() }
            }
            return
        }
        let list = results
        // 7.42.2 (N01): with nothing found, the one thing on screen is
        // "Search … in the launcher", so Return does that, with the same text.
        guard renderedQuery == query else { return }
        if let intent = selectedIntent {
            guard let index = Self.selection(intent, in: list) else {
                // A fresh search must not retarget Return to another command,
                // a different clipboard entry or the launcher on this press.
                selectedIntent = list.first?.intent
                return
            }
            list[index].run()
            query = ""
            return
        }
        guard !list.isEmpty else { onOpenLauncher(trimmedQuery); return }
        selectedIntent = list.first?.intent
    }

    static func selection(_ intent: String?, in list: [SearchResult]) -> Int? {
        guard let intent else { return nil }
        let matches = list.indices.filter { list[$0].intent == intent }
        return matches.count == 1 ? matches[0] : nil
    }

    private var resultsList: some View {
        let list = results
        let selectedResult = Self.selection(selectedIntent, in: list)
        return ScrollViewReader { proxy in ScrollView { AOMOverlayScrollers {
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
        }}
        // The row the keys moved to is always in view (earlier report item 1).
        .onChange(of: selectedResult) { _, next in
            guard let next, list.indices.contains(next) else { return }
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

    private var mainBody: some View {
        VStack(spacing: AOMMenuBarPanelStyle.sectionGap) {
            if !liveSessions.isEmpty { liveSection }
            if !isEngineRunning { pausedLine }
            // 8.13: what the Mac is doing first (the owner: "put status where
            // it looks empty"); then the two switches people use daily, the
            // sound bar and the person's quick actions as round keys.
            if let status { status }
            if !toggles.isEmpty || shelf != nil { toolGrid }
            if sound != nil { nowGroup }
            commandDeck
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
                .aomText(AOMFont.callout.weight(.semibold), AOMColor.warning)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("All of MacOS is paused").font(AOMFont.callout.weight(.semibold))
                Text("Gestures, snapping, clipboard and automations are off")
                    .font(AOMFont.caption).foregroundStyle(AOMCraftColor.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            if liveSessions.isEmpty {
                Button("Resume", action: onToggleMaster)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .accessibilityHint("Turns gestures, snapping, clipboard and automations back on")
            } else {
                Button("Resume", action: onToggleMaster).controlSize(.small)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(AOMMenuBarPanelStyle.wash(AOMColor.warning), in: AOMMenuBarPanelStyle.row)
    }

    private var pinnedActions: [QuickAction] {
        Self.pinned(quickActions, sessionIDs: Set(liveSessions.map(\.id)), hasShelfRow: shelf != nil)
    }

    /// Only suppress built-ins whose action already has a dedicated control.
    /// A renamed scene can share its title. Never mutate the user's saved order.
    static func pinned(_ actions: [QuickAction], sessionIDs: Set<String>, hasShelfRow: Bool) -> [QuickAction] {
        actions.filter { !hasDedicatedRow($0.id, sessionIDs: sessionIDs, hasShelfRow: hasShelfRow) }
    }

    /// The editor simulates a session with this same rule. IDs, not titles,
    /// distinguish the real control from a similarly named custom command.
    static func hasDedicatedRow(_ id: String, sessionIDs: Set<String>, hasShelfRow: Bool) -> Bool {
        switch id {
        case "qa.dropShelf": return hasShelfRow
        case "qa.recordScreen": return sessionIDs.contains("rec")
        case "qa.muteMicrophone": return sessionIDs.contains("mic")
        case "focus.awake": return sessionIDs.contains("awake")
        default: return false
        }
    }

    /// 7.46: a row names its state in words, "On" or "Off" beside its switch
    /// too, so the list reads without looking at the switches.
    static func rowDetail(_ subtitle: String, hasSwitch: Bool) -> String? {
        subtitle.isEmpty ? nil : subtitle
    }

    // MARK: Tools (8.12: Control Center tiles)

    /// 8.12 (the owner: "redo it, not bigger text"): the tools are tiles, two
    /// to a row, like Control Center's modules. A tool that is on lights its
    /// whole tile — the accent, white type, a white disc — so what runs reads
    /// at a glance; off is the panel's grey. The whole tile is the switch;
    /// its chevron (or a right click) opens the tool's choices. A tool that
    /// needs a step turns amber and the tile runs the step. An odd last tile
    /// (usually the Drop Shelf) spans the row. ↑↓ still walk them in order.
    private var toolGrid: some View {
        VStack(spacing: AOMMenuBarPanelStyle.tileGap) {
            ForEach(Self.tileRows(count: tileIDs.count), id: \.self) { row in
                HStack(alignment: .top, spacing: AOMMenuBarPanelStyle.tileGap) {
                    ForEach(row, id: \.self) { index in tileCell(index) }
                }
                // Both tiles of a row take the taller one's height.
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Pure: the tiles in rows of two; an odd last one alone.
    static func tileRows(count: Int) -> [[Int]] {
        stride(from: 0, to: max(0, count), by: 2).map { Array($0..<min($0 + 2, count)) }
    }

    /// Pure: how a tool's tile looks — pending, a step it needs, on or off.
    static func tileLook(_ tile: ToggleTile) -> AOMPanelToggleGlyph.Look {
        if tile.pending { return .pending }
        if tile.onToggle == nil, tile.primary != nil { return .attention }
        return tile.isOn ? .on : .off
    }

    static func tileHelp(_ tile: ToggleTile) -> String {
        if tile.onToggle != nil, !tile.pending {
            return (tile.isOn ? "Turn off " : "Turn on ") + tile.title
        }
        if let primary = tile.primary { return "\(tile.title): \(primary.title)" }
        return tile.menu != nil ? "\(tile.title) options" : tile.title
    }

    /// Pure: an odd last tile spans the row as a slim bar.
    static func tileIsWide(_ index: Int, count: Int) -> Bool { count % 2 == 1 && index == count - 1 }

    @ViewBuilder
    private func tileCell(_ index: Int) -> some View {
        let wide = Self.tileIsWide(index, count: tileIDs.count)
        if toggles.indices.contains(index) {
            toolTile(toggles[index], selected: selectedModule == index, wide: wide)
                .id(toggles[index].id)
        } else if let shelf {
            shelfTile(shelf, selected: selectedModule == index, wide: wide)
                .id(Self.shelfTileID)
        }
    }

    private func toolTile(_ tile: ToggleTile, selected: Bool, wide: Bool) -> some View {
        let look = Self.tileLook(tile)
        let acts = tile.onToggle != nil || tile.primary != nil || tile.menu != nil
        let step = tile.onToggle == nil && !tile.pending ? tile.primary?.title : nil
        return ZStack(alignment: wide ? .trailing : .topTrailing) {
            Button { badgeAction(tile) } label: {
                AOMPanelTile(symbol: tile.symbol, title: tile.title,
                             detail: Self.rowDetail(tile.subtitle, hasSwitch: tile.onToggle != nil),
                             look: look, step: step, reservesCorner: tile.menu != nil && step == nil, wide: wide)
            }
            .buttonStyle(AOMPanelPressStyle(scale: AOMMenuBarPanelStyle.tilePressScale))
            .disabled(tile.pending || !acts)
            .focusable(false)
            .accessibilityLabel(tile.title)
            .accessibilityValue(Text(tile.onToggle != nil ? (tile.isOn ? "On" : "Off") : tile.subtitle))
            .accessibilityAddTraits(.aomIf(tile.onToggle != nil, .isToggle))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help(Self.tileHelp(tile))
            if tile.menu != nil, step == nil {
                Button { toggleMenu(openMenu == tile.id ? nil : tile.id) } label: {
                    AOMPanelTileChevron(lit: look == .on)
                }
                .buttonStyle(AOMPanelPressStyle())
                .focusable(false)
                .padding(AOMSpace.x2)
                .accessibilityLabel("\(tile.title) options")
                .help("\(tile.title) options (→)")
            }
        }
        .contextMenu {
            if let menu = tile.menu {
                ForEach(menu, id: \.id) { command in
                    Button { onCommand(command) } label: { Label(command.title, systemImage: command.symbol) }
                }
            }
        }
        .aomFocusRing(selected, radius: AOMMenuBarPanelStyle.tileRadius)
    }

    /// What is running, first (report §5.4: the live sessions on the top
    /// one or two rows); the first session's way out leads (7.42.2).
    private var liveSection: some View {
        VStack(spacing: 0) {
            ForEach(Array(liveSessions.enumerated()), id: \.element.id) { index, session in
                HStack(spacing: 10) {
                    // 7.54: a running session's mark is its status colour, filled.
                    Image(systemName: session.symbol)
                        .aomText(AOMFont.callout.weight(.semibold), AOMMenuBarPanelStyle.onAccent)
                        .frame(width: AOMMenuBarPanelStyle.badge, height: AOMMenuBarPanelStyle.badge)
                        .background(session.tint, in: Circle())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(session.title).font(AOMFont.body.weight(.semibold)).lineLimit(1)
                        // 7.40: Caption is 11 pt; nothing in a sentence goes below it (DESIGN.md, Type).
                        Text(session.detail)
                            .aomText(AOMFont.caption.monospacedDigit(), AOMCraftColor.inkSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    if index == 0 {
                        Button(session.stopLabel, action: session.onStop)
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    } else {
                        Button(session.stopLabel, action: session.onStop)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: AOMMenuBarPanelStyle.liveRowHeight)
                if index < liveSessions.count - 1 { Divider().padding(.leading, AOMMenuBarPanelStyle.dividerInset) }
            }
        }
        .background(AOMMenuBarPanelStyle.wash(liveSessions.first?.tint ?? AOMColor.accent), in: AOMMenuBarPanelStyle.group)
    }

    /// 7.43.1: one kind of quick button (Control Center): the starts that
    /// need nothing running (Focus, Keep Awake) and the pinned actions.
    private struct QuickItem: Identifiable {
        let id: String
        let title: String
        let symbol: String
        var fullTitle: String? = nil
        var isEnabled = true
        let run: () -> Void
    }

    private var quickItems: [QuickItem] {
        let starts = liveSessions.isEmpty
            ? idleChips.map { QuickItem(id: "start.\($0.id)", title: $0.title, symbol: $0.symbol, run: $0.run) } : []
        // 7.67: the person's own order first; a start fills a place they leave.
        return pinnedActions.map {
            QuickItem(id: "action.\($0.id)", title: $0.title, symbol: $0.symbol, fullTitle: $0.fullTitle, isEnabled: $0.isEnabled, run: $0.onRun)
        } + starts
    }

    /// Pure: how many quick buttons a row holds (3 to 5; 4 by default).
    static func quickColumns(_ perRow: Int) -> Int { min(5, max(3, perRow)) }

    /// Pure: the quick buttons shown — one row (7.67, redesign P1: four by
    /// default, two rows and More before); the rest are a search or All
    /// Commands away.
    static func quickVisible(count: Int, columns: Int) -> Int { min(max(0, count), columns) }

    private var commandDeck: some View {
        let items = quickItems
        return VStack(spacing: AOMSpace.x1) {
            HStack {
                Text("Quick Actions")
                    .font(AOMFont.callout.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Edit Panel…", action: onEditMenu)
                    .foregroundStyle(AOMColor.textGuide)
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .help("Choose and order the quick actions")
                    .accessibilityHint("Opens the click panel editor")
            }
            .padding(.horizontal, AOMSpace.x1)
            .frame(minHeight: AOMIcon.hitArea)
            if !items.isEmpty { quickGrid(items) }
        }
    }

    private func quickGrid(_ items: [QuickItem]) -> some View {
        let columns = Self.quickColumns(quickPerRow)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AOMSpace.x2, alignment: .top), count: columns),
                         alignment: .center, spacing: AOMSpace.x2) {
            ForEach(items.prefix(Self.quickVisible(count: items.count, columns: columns))) { item in
                Button(action: item.run) { AOMPanelCommandKey(title: item.title, symbol: item.symbol) }
                    .buttonStyle(AOMPanelPressStyle(scale: AOMMenuBarPanelStyle.keyPressScale))
                    .disabled(!item.isEnabled)
                    .help(item.fullTitle ?? item.title)
                    .accessibilityLabel(item.fullTitle ?? item.title)
            }
        }
    }

    /// 7.54 (Control Center's Sound): the output as its own card — a title,
    /// the device to switch, and a wide level bar. The Drop Shelf moved to
    /// the tiles.
    private var nowGroup: some View {
        Group {
            if let sound {
                soundRows(sound)
                    .background(AOMMenuBarPanelStyle.groupFill, in: AOMMenuBarPanelStyle.group)
            }
        }
    }

    /// 8.12 (Control Center's Sound): a title with the output to switch and
    /// the mixer, then one thick bar — drag or click anywhere on it — with
    /// the level glyph inside and the mute switch at its end.
    private func soundRows(_ sound: SoundStrip) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack(spacing: AOMSpace.x2) {
                Text("Sound")
                    .font(AOMFont.body.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: AOMSpace.x1)
                Menu {
                    ForEach(sound.devices) { device in
                        Toggle(AOMMenuBarPanelModel.outputLabel(device, among: sound.devices),
                               isOn: Binding(get: { device.id == sound.currentDeviceID },
                                             set: { if $0 { sound.onSelectDevice(device) } }))
                            .disabled(sound.busy || sound.currentDeviceID == nil)
                    }
                    if sound.appAudioAvailable {
                        Divider()
                        Toggle("App Mixing", isOn: Binding(get: { sound.appAudioOn }, set: sound.onToggleAppAudio))
                    }
                } label: {
                    Text(sound.deviceName)
                        .font(AOMFont.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .menuStyle(.borderlessButton)
                .fixedSize(horizontal: false, vertical: true)
                .help("\(sound.deviceName) · System output")
                .accessibilityLabel("System output, \(sound.deviceName)")
                if sound.appAudioAvailable {
                    Button(action: sound.onOpenMixer) {
                        AOMPanelRoundIcon(symbol: "slider.vertical.3", lit: sound.appAudioOn)
                    }
                    .buttonStyle(AOMPanelPressStyle())
                    .accessibilityLabel("Open Audio, Mixer")
                    .accessibilityValue(sound.appAudioOn ? "App mixing on" : "App mixing off")
                    .help(sound.appAudioOn ? "Open the mixer · App mixing on" : "Open the mixer · App mixing off")
                }
            }
            soundLevels(sound)
            // 7.53.8 (A31, A32): a switch that didn't take, or a drag that
            // stopped, is said in the panel, not only in a tooltip.
            if let note = sound.outputNote ?? sound.volumeIssue {
                Text(note)
                    .aomText(AOMFont.caption, AOMColor.warningText)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .padding(AOMSpace.x3)
    }

    private func soundLevels(_ sound: SoundStrip) -> some View {
        HStack(spacing: AOMSpace.x2) {
            if let volume = sound.volume {
                AOMPanelVolumeBar(value: volume, muted: sound.muted, deviceName: sound.deviceName,
                                  onBegan: sound.onVolumeBegan, onChange: sound.onVolume,
                                  onEnded: sound.onVolumeEnded, onCancelled: sound.onVolumeCancelled)
                    .disabled(sound.busy)
                    .help(sound.volumeIssue ?? "Output volume")
            } else {
                Text(sound.levelNote)
                    .aomText(AOMFont.callout, sound.needsRead ? AOMColor.warningText : AOMColor.textGuide)
                Spacer(minLength: 0)
                if sound.needsRead {
                    Button("Read Again", action: sound.onRead)
                        .buttonStyle(AOMSoftButtonStyle())
                        .controlSize(.small).disabled(sound.busy)
                        .accessibilityLabel("Read system output again")
                }
            }
            if sound.canMute {
                Button(action: sound.onToggleMute) {
                    AOMPanelToggleGlyph(symbol: "speaker.slash.fill", state: sound.muted ? .attention : .off)
                }
                .buttonStyle(AOMPanelPressStyle())
                .disabled(sound.busy)
                .accessibilityLabel("Mute \(sound.deviceName)")
                .accessibilityValue(sound.muted ? "On" : "Off")
                .accessibilityAddTraits(.isToggle)
                .help(sound.muted ? "Unmute output" : "Mute output")
            }
        }
    }

    private var clipStrip: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Recent Copies").font(AOMFont.caption.weight(.semibold)).foregroundStyle(AOMCraftColor.inkSecondary)
                Spacer()
                if recentClips.count > 1 {
                    Button {
                        clipsExpanded.toggle()
                        DispatchQueue.main.async { onResize() }
                    } label: {
                        HStack(spacing: 2) {
                            Text(clipsExpanded ? "Less" : "\(recentClips.count - 1) more").font(AOMFont.caption)
                            Image(systemName: clipsExpanded ? "chevron.up" : "chevron.down").font(AOMFont.caption.weight(.semibold))
                        }
                        .foregroundStyle(AOMCraftColor.inkSecondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(clipsExpanded ? "Show only the last copy" : "Show the last three copies")
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            ForEach(clipsExpanded ? recentClips : Array(recentClips.prefix(1))) { clip in
                HStack(spacing: AOMSpace.x1) {
                    Button(action: clip.onPaste) {
                        HStack(spacing: AOMSpace.x2) {
                            AOMMenuBarPanelMark(symbol: clip.concealed ? "lock.fill" : clip.symbol)
                            Text(clip.title).font(AOMFont.body).lineLimit(1).truncationMode(.tail)
                            Spacer(minLength: 0)
                            Text(clip.detail).font(AOMFont.caption.monospacedDigit())
                                .foregroundStyle(AOMColor.textGuide).lineLimit(1).fixedSize()
                        }
                        .padding(.horizontal, AOMSpace.x2)
                        .frame(height: AOMMenuBarPanelStyle.rowHeight)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .aomCalmHover(radius: AOMMenuBarPanelStyle.rowRadius)
                    .help("Paste into the app in front (⌥-click copies)")
                    .accessibilityLabel(clip.concealed ? "Hidden secret" : clip.title)
                    .accessibilityHint("Pastes it into the app in front")
                    if !clip.concealed {
                        Button(action: clip.onCopy) {
                            Image(systemName: "doc.on.doc")
                                .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .aomCalmHover(radius: AOMMenuBarPanelStyle.rowRadius)
                        .accessibilityLabel("Copy without pasting")
                        .help("Copy without pasting")
                        .padding(.trailing, AOMSpace.x2)
                    }
                }
            }
        }
        .padding(.bottom, 2)
        .background(AOMMenuBarPanelStyle.groupFill, in: AOMMenuBarPanelStyle.group)
    }

    // MARK: Footer (MBP-7: the window first, the rest quiet)

    /// 7.42.2 (N07): two things, named: the window and every command.
    /// Customize sits with the quick actions; Set Up is in the header.
    private var footer: some View {
        // 8.11: two real buttons of one height, the window first in the
        // accent; they were a grey capsule and a grey caption link.
        HStack(spacing: AOMSpace.x2) {
            Button(action: onOpenMainWindow) {
                Label("Open All of MacOS", systemImage: "macwindow")
                    // 7.54: one line; it wrapped beside Displays and All Commands.
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(AOMPrimaryButtonStyle())
            .controlSize(.regular)
            .keyboardShortcut("o", modifiers: .command)
            .help("Open the main window (⌘O)")

            // 7.67 (redesign P1): Displays is in All Commands.
            Button(action: onShowClassicMenu) {
                Label("All Commands", systemImage: "list.bullet")
                    .lineLimit(1)
                    .fixedSize()
            }
            .buttonStyle(AOMSoftButtonStyle())
            .controlSize(.regular)
            .help("Every AOM command, Displays, and Quit")
        }
        .padding(.top, AOMSpace.x1)
        .overlay(alignment: .top) { Divider().offset(y: -AOMSpace.x1) }
    }

    // MARK: Tiles (MBP-3: one rule — the badge acts, the name opens)

    private func badgeAction(_ tile: ToggleTile) {
        if let toggle = tile.onToggle { toggle(); return }
        if let primary = tile.primary { onCommand(primary); return }
        if tile.menu != nil { toggleMenu(openMenu == tile.id ? nil : tile.id) }
    }

    private func toggleMenu(_ id: String?) {
        selectedOption = nil
        selectedOptionID = nil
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
                        Image(systemName: "chevron.left").font(AOMFont.badge.weight(.bold))
                        Text("Tools").font(AOMFont.caption)
                    }
                    .foregroundStyle(AOMCraftColor.inkSecondary)
                    .frame(height: 24)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close \(tile.title) choices")
                .accessibilityLabel("Back to the tools")
                Image(systemName: tile.symbol).font(AOMFont.caption.weight(.semibold)).foregroundStyle(AOMCraftColor.inkSecondary)
                    .accessibilityHidden(true)
                Text(tile.title).font(AOMFont.callout.weight(.semibold))
                if let note = tile.menuNote {
                    Text(note).font(AOMFont.caption).foregroundStyle(AOMCraftColor.inkSecondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            ScrollViewReader { proxy in
                ScrollView { AOMOverlayScrollers {
                    commandRows(commands)
                }}
                .onChange(of: selectedOption, initial: true) { _, next in
                    guard let next, commands.indices.contains(next) else { return }
                    proxy.scrollTo(commands[next].id)
                }
            }
            Text("↑ ↓ Select    ↩ Run    ← Back")
                .aomText(AOMFont.caption, AOMColor.textGuide)
                .padding(.horizontal, 6)
                .accessibilityHidden(true)
        }
        .padding(8)
        .background(AOMMenuBarPanelStyle.groupFill, in: AOMMenuBarPanelStyle.group)
        .transition(.opacity)
    }

    private func commandRows(_ commands: [AOMFeatureCommand]) -> some View {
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
                .id(command.id)
            }
        }
    }

    /// 8.12: the Drop Shelf as a tile — its count on an accent badge.
    private func shelfTile(_ shelf: ShelfRow, selected: Bool, wide: Bool) -> some View {
        Button(action: shelf.onOpen) {
            AOMPanelTile(symbol: shelf.count == 0 ? "tray" : "tray.full.fill", title: "Drop Shelf",
                         detail: Self.shelfText(shelf.count), look: .off,
                         badge: shelf.count > 0 ? "\(shelf.count)" : nil, wide: wide)
        }
        .buttonStyle(AOMPanelPressStyle(scale: AOMMenuBarPanelStyle.tilePressScale))
        .focusable(false)
        .help("Open the Drop Shelf")
        .accessibilityLabel("Drop Shelf, \(Self.shelfText(shelf.count))")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint("Opens the shelf")
        .aomFocusRing(selected, radius: AOMMenuBarPanelStyle.tileRadius)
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
    static let groupFill = Color.primary.opacity(0.07)
    /// Fields and chips: the search field, the idle chips, Open All of MacOS.
    static let controlFill = Color.primary.opacity(0.09)
    /// A row inside the panel: a live session, a quick action, a module row's hover.
    static let rowRadius: CGFloat = AOMCraftRadius.row
    /// The selected search result.
    static let selectionFill = Color.accentColor.opacity(0.16)
    static let selectionRadius: CGFloat = AOMCraftRadius.control

    /// 7.43.1: the panel's rhythm — its inset, the gap between groups, one
    /// row height for every tool, output, shelf and copy row, and the inset
    /// of a divider (it starts under the name, past the mark).
    static let inset: CGFloat = AOMSpace.cardPadding
    static let sectionGap: CGFloat = AOMSpace.x2
    static let fieldHeight: CGFloat = 36
    static let footerHeight: CGFloat = 28
    static let commandHeight: CGFloat = 68
    /// 8.11: a tool's round switch (Control Center's module buttons) and
    /// the row that holds it.
    static let toggleCircle: CGFloat = 34
    /// 8.12: Control Center tiles — their corner, gap, least height, the
    /// chevron in a corner, and how far a pressed tile or key dips.
    static let tileRadius: CGFloat = AOMRadius.card + 4
    static let tileGap: CGFloat = AOMSpace.x2
    static let tileMinHeight: CGFloat = 84
    static let tileWideHeight: CGFloat = 56
    static let tileCorner: CGFloat = 26
    static let tileDisc: CGFloat = 34
    static let tilePressScale: CGFloat = 0.96
    /// 8.14: how long a closing panel waits before another floating panel or
    /// the launcher opens, and before a capture starts (it must not catch the
    /// panel while the system fades it out).
    static let panelDelay: TimeInterval = 0.08
    static let captureDelay: TimeInterval = 0.15
    static let keyPressScale: CGFloat = 0.93
    /// The quick actions' round key and the sound bar's thickness.
    static let keyDisc: CGFloat = 44
    static let volumeBarHeight: CGFloat = 34
    /// A running session's round badge, a row's glyph column, a header
    /// button and the app's mark.
    static let badge: CGFloat = 28
    static let glyphWidth: CGFloat = 20
    static let headerButton: CGFloat = 32
    static let appIcon: CGFloat = 30
    /// A glyph on the accent or a status fill.
    static let onAccent = Color.white
    static let rowHeight: CGFloat = AOMSize.rowDetail
    static let liveRowHeight: CGFloat = 46
    static let dividerInset: CGFloat = 44

    static var group: RoundedRectangle { RoundedRectangle(cornerRadius: groupRadius, style: .continuous) }
    static var row: RoundedRectangle { RoundedRectangle(cornerRadius: rowRadius, style: .continuous) }
    /// A tool's or a state's colour behind its own row.
    static func wash(_ tint: Color) -> Color { tint.opacity(0.12) }
}

/// 7.43.1: a panel row's mark — one shape for the tools, the output, the
/// shelf, the copies and the battery.
struct AOMMenuBarPanelMark: View {
    let symbol: String
    var glyph: Color = AOMCraftColor.inkSecondary

    /// 7.67 (redesign P1): the glyph alone — a circle inside a group was a
    /// second box in the first.
    var body: some View {
        Image(systemName: symbol)
            .aomText(AOMFont.callout.weight(.medium), glyph)
            .frame(width: AOMMenuBarPanelStyle.glyphWidth)
            .accessibilityHidden(true)
    }
}

/// The actual command surface, also used by both read-only previews.
/// Give each key the same baseline, even for short labels. Full actions are
/// announced and available on hover when a custom name wraps.
struct AOMPanelCommandKey: View {
    let title: String
    let symbol: String
    var selected = false

    /// 8.12: a round key with its name under it (Control Center's small
    /// modules) — the glyph in the accent on a grey disc; chosen in an
    /// editor, the disc is the accent. The panel and both editors draw it.
    var body: some View {
        VStack(spacing: AOMSpace.x1) {
            Image(systemName: symbol)
                .font(AOMFont.section)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(selected ? AOMMenuBarPanelStyle.onAccent : AOMColor.accent)
                .frame(width: AOMMenuBarPanelStyle.keyDisc, height: AOMMenuBarPanelStyle.keyDisc)
                .background(selected ? AOMColor.accent : AOMMenuBarPanelStyle.controlFill, in: Circle())
                .accessibilityHidden(true)
            Text(title)
                .aomText(AOMFont.caption.weight(.medium), selected ? AOMColor.accent : AOMCraftColor.ink)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, AOMSpace.x1)
        .frame(maxWidth: .infinity, minHeight: AOMMenuBarPanelStyle.commandHeight, alignment: .top)
        .contentShape(Rectangle())
    }
}

/// 8.11 (the owner: "make the buttons look active"): the panel's round
/// switch. On is the accent with a white glyph, off a grey disc with the
/// glyph in ink, attention the warning colour (a step the tool needs), and
/// pending a spinner in the disc. Pressing dips it (`AOMPanelPressStyle`).
struct AOMPanelToggleGlyph: View {
    enum Look: Equatable { case on, off, attention, pending }
    let symbol: String
    let state: Look
    @Environment(\.colorSchemeContrast) private var contrast

    static func fill(_ state: Look) -> Color {
        switch state {
        case .on: return AOMColor.accent
        case .attention: return AOMColor.warning
        case .off, .pending: return AOMColor.chromeSelection
        }
    }

    static func ink(_ state: Look) -> Color {
        switch state {
        case .on, .attention: return AOMMenuBarPanelStyle.onAccent
        case .off, .pending: return AOMCraftColor.ink
        }
    }

    var body: some View {
        ZStack {
            Circle().fill(Self.fill(state))
            if contrast == .increased, state == .off || state == .pending {
                Circle().strokeBorder(AOMColor.hairline, lineWidth: 1)
            }
            if state == .pending {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: symbol)
                    .font(AOMFont.callout.weight(.semibold))
                    .foregroundStyle(Self.ink(state))
                    .contentTransition(.symbolEffect(.replace))
            }
        }
        .frame(width: AOMMenuBarPanelStyle.toggleCircle, height: AOMMenuBarPanelStyle.toggleCircle)
        .contentShape(Circle())
        .aomAnimation(.hover, value: state)
        .accessibilityHidden(true)
    }
}

/// 8.11: the panel's press response for round and capsule buttons — a
/// little brighter under the pointer, darker and dipped (92 %) while held,
/// springing back on release. Reduce Motion keeps the shade without the dip.
struct AOMPanelPressStyle: ButtonStyle {
    static let pressScale: CGFloat = 0.92
    /// 8.12: big tiles dip less than round buttons.
    var scale: CGFloat = AOMPanelPressStyle.pressScale

    func makeBody(configuration: Configuration) -> some View {
        AOMPanelPressBody(configuration: configuration, scale: scale)
    }
}

private struct AOMPanelPressBody: View {
    let configuration: ButtonStyle.Configuration
    let scale: CGFloat
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        configuration.label
            .brightness(configuration.isPressed ? -0.10 : (hovering && isEnabled ? 0.05 : 0))
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
            .animation(reduceMotion ? nil : AOMMotion.pressSpring, value: configuration.isPressed)
            .animation(reduceMotion ? nil : AOMMotion.hoverCurve, value: hovering)
            .onHover { inside in hovering = inside && isEnabled }
    }
}

/// 8.12 (the owner: "redo the menu bar, not bigger text"): one Control
/// Center tile — a disc with the tool's glyph, the name, the state. On, the
/// whole tile is lit: the accent with white type, a white disc with the glyph
/// in the accent and a soft top highlight. Off is the panel's grey. Amber is
/// a step the tool needs ("Retry"), drawn as a capsule in the corner.
struct AOMPanelTile: View {
    typealias Look = AOMPanelToggleGlyph.Look

    let symbol: String
    let title: String
    let detail: String?
    let look: Look
    /// A step the tool needs, in the top corner ("Retry", "Settings…").
    var step: String? = nil
    /// Leaves the top corner to the chevron drawn over the tile.
    var reservesCorner = false
    /// A count in the corner (the Drop Shelf's items).
    var badge: String? = nil
    /// The odd last tile: one slim bar across the row, the disc beside the name.
    var wide = false
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func fill(_ look: Look) -> Color {
        switch look {
        case .on: return AOMColor.accent
        case .attention: return AOMColor.warning.opacity(0.16)
        case .off, .pending: return AOMMenuBarPanelStyle.groupFill
        }
    }

    static func discFill(_ look: Look) -> Color {
        switch look {
        case .on: return AOMMenuBarPanelStyle.onAccent
        case .attention: return AOMColor.warning
        case .off, .pending: return AOMColor.chromeSelection
        }
    }

    static func glyphInk(_ look: Look) -> Color {
        switch look {
        case .on: return AOMColor.accent
        case .attention: return AOMMenuBarPanelStyle.onAccent
        case .off, .pending: return AOMCraftColor.ink
        }
    }

    static func titleInk(_ look: Look) -> Color { look == .on ? AOMMenuBarPanelStyle.onAccent : AOMCraftColor.ink }

    static func detailInk(_ look: Look) -> Color {
        switch look {
        case .on: return AOMMenuBarPanelStyle.onAccent.opacity(0.9)
        case .attention: return AOMColor.warningText
        case .off, .pending: return AOMColor.textGuide
        }
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: AOMMenuBarPanelStyle.tileRadius, style: .continuous)
    }

    var body: some View {
        Group {
            if wide {
                HStack(spacing: AOMSpace.x3) {
                    disc
                    names
                    Spacer(minLength: 0)
                    corner
                }
                .padding(.horizontal, AOMSpace.x3)
                .padding(.vertical, AOMSpace.x2)
                .frame(maxWidth: .infinity, minHeight: AOMMenuBarPanelStyle.tileWideHeight, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: AOMSpace.x1) {
                    HStack(alignment: .top, spacing: AOMSpace.x1) {
                        disc
                        Spacer(minLength: 0)
                        corner
                    }
                    Spacer(minLength: 0)
                    names
                }
                .padding(.horizontal, AOMSpace.x3)
                .padding(.vertical, AOMSpace.x2 + AOMSpace.x0_5)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .frame(minHeight: AOMMenuBarPanelStyle.tileMinHeight)
            }
        }
        .background {
            ZStack {
                shape.fill(Self.fill(look))
                if look == .on {
                    // The lit tile's one detail: light from above.
                    shape.fill(LinearGradient(colors: [Color.white.opacity(0.18), .clear],
                                              startPoint: .top, endPoint: .center))
                }
            }
        }
        .overlay {
            if contrast == .increased {
                shape.strokeBorder(look == .on ? AOMMenuBarPanelStyle.onAccent.opacity(0.6) : AOMColor.hairline, lineWidth: 1)
            }
        }
        .contentShape(shape)
        .animation(reduceMotion ? nil : AOMMotion.quick, value: look)
    }

    @ViewBuilder
    private var corner: some View {
        if let step {
            Text(step)
                .aomText(AOMFont.caption.weight(.semibold), AOMMenuBarPanelStyle.onAccent)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, AOMSpace.x2)
                .frame(height: AOMMenuBarPanelStyle.tileCorner)
                .background(AOMColor.warning, in: Capsule())
        } else if let badge {
            Text(badge)
                .aomText(AOMFont.caption.weight(.semibold).monospacedDigit(), AOMMenuBarPanelStyle.onAccent)
                .padding(.horizontal, AOMSpace.x2)
                .frame(minWidth: AOMMenuBarPanelStyle.tileCorner, minHeight: AOMMenuBarPanelStyle.tileCorner)
                .background(AOMColor.accent, in: Capsule())
        } else if reservesCorner {
            Color.clear.frame(width: AOMMenuBarPanelStyle.tileCorner, height: AOMMenuBarPanelStyle.tileCorner)
        }
    }

    private var names: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
            Text(title)
                .aomText(AOMFont.body.weight(.semibold), Self.titleInk(look))
                .lineLimit(1)
            if let detail {
                Text(detail)
                    .aomText(AOMFont.caption, Self.detailInk(look))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var disc: some View {
        ZStack {
            Circle().fill(Self.discFill(look))
            if look == .pending {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: symbol)
                    .font(AOMFont.section)
                    .foregroundStyle(Self.glyphInk(look))
                    .contentTransition(.symbolEffect(.replace))
                    .modifier(AOMBounceOnChange(value: look, enabled: !reduceMotion))
            }
        }
        .frame(width: AOMMenuBarPanelStyle.tileDisc, height: AOMMenuBarPanelStyle.tileDisc)
        .accessibilityHidden(true)
    }
}

/// A tile's way into its choices: a small round chevron in its corner.
struct AOMPanelTileChevron: View {
    let lit: Bool

    var body: some View {
        Image(systemName: "chevron.right")
            .aomText(AOMFont.caption.weight(.bold), lit ? AOMMenuBarPanelStyle.onAccent : AOMCraftColor.inkSecondary)
            .frame(width: AOMMenuBarPanelStyle.tileCorner, height: AOMMenuBarPanelStyle.tileCorner)
            .background(lit ? AOMMenuBarPanelStyle.onAccent.opacity(0.24) : AOMMenuBarPanelStyle.controlFill, in: Circle())
            .contentShape(Circle())
            .accessibilityHidden(true)
    }
}

/// A round icon button of the panel (the mixer): grey, or the accent's
/// wash while what it opens is on.
struct AOMPanelRoundIcon: View {
    let symbol: String
    var lit = false

    var body: some View {
        Image(systemName: symbol)
            .aomText(AOMFont.callout.weight(.semibold), lit ? AOMColor.accent : AOMCraftColor.ink)
            .frame(width: AOMMenuBarPanelStyle.headerButton, height: AOMMenuBarPanelStyle.headerButton)
            .background(lit ? AOMColor.accent.opacity(0.16) : AOMMenuBarPanelStyle.controlFill, in: Circle())
            .contentShape(Circle())
            .accessibilityHidden(true)
    }
}

/// A glyph that bounces once when its state changes; still under Reduce Motion.
private struct AOMBounceOnChange<Value: Equatable>: ViewModifier {
    let value: Value
    let enabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled { content.symbolEffect(.bounce, value: value) } else { content }
    }
}

/// 8.12 (Control Center's Sound): the output level as one thick bar. Click
/// or drag anywhere on it; the level glyph sits inside at the start and the
/// percentage at the end. VoiceOver adjusts it in sixteenths.
struct AOMPanelVolumeBar: View {
    let value: Double
    let muted: Bool
    let deviceName: String
    let onBegan: () -> Void
    let onChange: (Double) -> Void
    let onEnded: () -> Void
    let onCancelled: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var dragging = false

    /// Pure: the level at a point of the bar.
    static func fraction(x: CGFloat, width: CGFloat) -> Double {
        guard width > 0 else { return 0 }
        return min(1, max(0, Double(x / width)))
    }

    /// Pure: one step for the keys and VoiceOver.
    static func step(_ value: Double, up: Bool) -> Double {
        min(1, max(0, value + (up ? 1.0 : -1.0) / 16))
    }

    /// Pure: the speaker glyph for a level.
    static func symbol(_ value: Double, muted: Bool) -> String {
        if muted || value <= 0 { return "speaker.slash.fill" }
        if value < 0.34 { return "speaker.wave.1.fill" }
        return value < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }

    var body: some View {
        let level = min(1, max(0, value))
        let label = "\(Int((level * 100).rounded()))%"
        GeometryReader { geometry in
            let width = geometry.size.width
            let height = AOMMenuBarPanelStyle.volumeBarHeight
            ZStack(alignment: .leading) {
                Capsule().fill(AOMColor.chromeSelection)
                if level > 0 {
                    Capsule()
                        .fill(muted ? AOMColor.textGuide : AOMColor.accent)
                        .frame(width: max(height, width * level))
                }
                HStack(spacing: AOMSpace.x2) {
                    Image(systemName: Self.symbol(level, muted: muted))
                        .font(AOMFont.callout.weight(.semibold))
                        .foregroundStyle(level > 0 ? AOMMenuBarPanelStyle.onAccent : AOMCraftColor.ink)
                        .contentTransition(.symbolEffect(.replace))
                    Spacer(minLength: 0)
                    Text(muted ? "Muted" : label)
                        .aomText(AOMFont.metric, level > 0.82 ? AOMMenuBarPanelStyle.onAccent : AOMColor.textGuide)
                }
                .padding(.horizontal, AOMSpace.x3)
            }
            .contentShape(Capsule())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        guard isEnabled else { return }
                        if !dragging {
                            dragging = true
                            onBegan()
                        }
                        onChange(Self.fraction(x: drag.location.x, width: width))
                    }
                    .onEnded { _ in
                        guard dragging else { return }
                        dragging = false
                        onEnded()
                    }
            )
        }
        .frame(height: AOMMenuBarPanelStyle.volumeBarHeight)
        .opacity(isEnabled ? 1 : 0.5)
        .onDisappear {
            dragging = false
            onCancelled()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Volume for \(deviceName)")
        .accessibilityValue(muted ? "Muted, level \(label)" : label)
        .accessibilityAdjustableAction { direction in
            guard isEnabled else { return }
            onBegan()
            switch direction {
            case .increment: onChange(Self.step(level, up: true))
            case .decrement: onChange(Self.step(level, up: false))
            @unknown default: break
            }
            onEnded()
        }
    }
}
