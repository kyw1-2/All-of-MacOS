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
        /// 7.53.7 (A31): the drag ended; the next one picks its output anew.
        var onVolumeEnded: () -> Void = {}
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
    /// 7.43.1: the quick actions past two rows, shown.
    @State private var quickExpanded = false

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
        .frame(width: Self.width)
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
        .aomFloatingGlass(radius: AOMCraftRadius.floatingPanel)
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
            Button(action: onArrangeIcons) { headerButton("menubar.rectangle") }
                .buttonStyle(.plain)
                .accessibilityLabel("Arrange menu bar icons")
                .help("Arrange menu bar icons")
            Menu {
                Button("System Stats…", action: onSetupStats)
                Button("Settings…", action: onOpenSettings)
            } label: {
                headerButton("gearshape")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Set up the menu bar")
            .help("Choose system stats or open Settings")
            Toggle("Automation engine", isOn: Binding(get: { isEngineRunning }, set: { _ in onToggleMaster() }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.regular)
                .help(isEngineRunning ? "Pause All of MacOS" : "Resume All of MacOS")
        }
    }

    /// A round header button: one size, one fill, the glyph in ink.
    private func headerButton(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(AOMFont.callout.weight(.semibold))
            .foregroundStyle(AOMCraftColor.ink)
            .frame(width: AOMMenuBarPanelStyle.headerButton, height: AOMMenuBarPanelStyle.headerButton)
            .background(AOMMenuBarPanelStyle.controlFill, in: Circle())
            .contentShape(Circle())
            .aomCalmHover(radius: AOMMenuBarPanelStyle.headerButton / 2)
    }

    /// 7.24 (Ice's search panel, MBP-5): a real field — typing finds AOM's
    /// commands, hidden menu bar icons and recent copies; ↩ runs the first,
    /// ↑↓ move, esc clears, ⌘K opens the full launcher.
    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(AOMFont.callout.weight(.semibold))
                .foregroundStyle(AOMCraftColor.inkSecondary)
            TextField("", text: $query)
                .accessibilityLabel("Search commands, icons, copies")
                .background(alignment: .leading) {
                    if query.isEmpty {
                        Text("Search commands, icons, copies")
                            .font(AOMFont.body)
                            .foregroundStyle(AOMColor.textGuide)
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
                    guard !isComposing, queryIsBlank, openMenu == nil, let index = currentModuleIndex else { return .ignored }
                    // 7.54.1: → moves to the tile on the right; at the
                    // right edge it goes into the tile's choices.
                    if let next = Self.gridTarget(from: index, count: tileIDs.count, move: .right) {
                        selectModule(next)
                        return .handled
                    }
                    guard toggles.indices.contains(index), let commands = toggles[index].menu else { return .ignored }
                    if openMenu != toggles[index].id { toggleMenu(toggles[index].id) }
                    selectedOption = commands.isEmpty ? nil : 0
                    selectedOptionID = commands.first?.id
                    return .handled
                }
                .onKeyPress(.leftArrow) {
                    guard !isComposing, queryIsBlank else { return .ignored }
                    if openMenu != nil {
                        closeMenuToModule()
                        return .handled
                    }
                    guard let next = Self.gridTarget(from: currentModuleIndex, count: tileIDs.count, move: .left) else { return .ignored }
                    selectModule(next)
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

    enum GridMove { case up, down, left, right }

    /// Pure: where an arrow goes in the tiles' grid — two to a row, a lone
    /// last tile the row's width (7.54.1; ↑↓ went through the tiles in
    /// reading order, so ↓ from the top left landed top right). ↑↓ keep the
    /// column and wrap; ←→ stay in the row, nil at its edge.
    static func gridTarget(from index: Int?, count: Int, move: GridMove) -> Int? {
        guard count > 0 else { return nil }
        guard let index, (0..<count).contains(index) else {
            return move == .down || move == .right ? 0 : count - 1
        }
        let lone = count % 2 == 1 ? count - 1 : nil
        switch move {
        case .down:
            if index + 2 < count { return index + 2 }
            if let lone, index != lone { return lone }
            return index % 2
        case .up:
            if index - 2 >= 0 { return index - 2 }
            if let lone { return lone }
            return count - 2 + index % 2
        case .right:
            return index % 2 == 0 && index + 1 < count && index != lone ? index + 1 : nil
        case .left:
            return index % 2 == 1 ? index - 1 : nil
        }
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
            selectModule(Self.gridTarget(from: currentModuleIndex, count: tileIDs.count, move: delta > 0 ? .down : .up))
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
            // 7.54 (Control Center): the switches first, as tiles; the sound
            // under them; then the one-tap actions.
            if !toggles.isEmpty || shelf != nil { toolsGroup }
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
        actions.filter { action in
            switch action.id {
            case "qa.dropShelf": return !hasShelfRow
            case "qa.recordScreen": return !sessionIDs.contains("rec")
            case "qa.muteMicrophone": return !sessionIDs.contains("mic")
            case "focus.awake": return !sessionIDs.contains("awake")
            default: return true
            }
        }
    }

    /// 7.43.1: every row's mark is one shape — a 24 pt squircle with the
    /// glyph at Callout. Neutral; the accent while a tool is on; a running
    /// session's status colour (DESIGN.md: identity colour is not for controls).
    private func mark(_ symbol: String, fill: Color = AOMMenuBarPanelStyle.controlFill,
                      glyph: Color = AOMCraftColor.inkSecondary) -> some View {
        AOMMenuBarPanelMark(symbol: symbol, fill: fill, glyph: glyph)
    }

    /// 7.46: a row names its state in words, "On" or "Off" beside its switch
    /// too, so the list reads without looking at the switches.
    static func rowDetail(_ subtitle: String, hasSwitch: Bool) -> String? {
        subtitle.isEmpty ? nil : subtitle
    }

    /// 7.54 (Control Center): a tool as a tile. The round badge is the
    /// switch — filled with the accent while the tool is on — and the name
    /// opens its choices. An action (Capture) has no on or off: its badge
    /// stays plain and runs its first choice.
    private func moduleTile(_ tile: ToggleTile) -> some View {
        HStack(spacing: AOMSpace.x2) {
            Button { badgeAction(tile) } label: { tileBadge(tile) }
                .buttonStyle(.plain)
                .help(tile.onToggle == nil ? (tile.primary?.title ?? tile.title)
                      : (tile.isOn ? "Turn off \(tile.title)" : "Turn on \(tile.title)"))
                .accessibilityLabel(tile.onToggle == nil ? (tile.primary?.title ?? tile.title) : tile.title)
                .accessibilityValue(tile.onToggle == nil ? Text(tile.subtitle) : Text(tile.isOn ? "On" : "Off"))
                .accessibilityAddTraits(tile.onToggle == nil ? [] : .isToggle)
                .focusable(false)
                .disabled(tile.onToggle == nil && tile.menu == nil && tile.primary == nil)
            Button {
                if tile.menu != nil { toggleMenu(openMenu == tile.id ? nil : tile.id) } else { badgeAction(tile) }
            } label: {
                HStack(spacing: AOMSpace.x1) {
                    VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                        Text(tile.title)
                            .font(AOMFont.callout.weight(.semibold))
                            .foregroundStyle(AOMCraftColor.ink)
                            .lineLimit(1)
                        if let detail = Self.rowDetail(tile.subtitle, hasSwitch: tile.onToggle != nil) {
                            Text(detail)
                                .font(AOMFont.caption)
                                .foregroundStyle(tile.primary == nil ? AOMColor.textGuide : AOMColor.warningText)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 0)
                    if tile.pending {
                        ProgressView().controlSize(.small).accessibilityLabel(tile.subtitle)
                    } else if tile.menu != nil {
                        Image(systemName: "chevron.right")
                            .font(AOMFont.caption.weight(.semibold))
                            .foregroundStyle(AOMColor.textGuide)
                            .accessibilityHidden(true)
                    }
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tile.menu != nil ? "\(tile.title) options" : tile.title)
            .accessibilityValue(Text(tile.subtitle))
            .accessibilityHidden(tile.menu == nil)
            .focusable(tile.menu != nil)
        }
        // 7.54.1: a tool that needs a step (Clipboard's Retry or Settings…,
        // Snap's Accessibility) shows it as a button — it was only the badge.
        .safeAreaInset(edge: .bottom, spacing: AOMSpace.x1) {
            if tile.onToggle == nil, !tile.pending, let action = tile.primary {
                Button(action.title) { onCommand(action) }
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, AOMMenuBarPanelStyle.badge + AOMSpace.x2)
                    .accessibilityLabel("\(tile.title): \(action.title)")
            }
        }
        .padding(.horizontal, AOMSpace.x2)
        .padding(.vertical, AOMMenuBarPanelStyle.tilePadding)
        .frame(maxWidth: .infinity, minHeight: AOMMenuBarPanelStyle.tileHeight, maxHeight: .infinity, alignment: .leading)
    }

    /// The tile's badge: a circle, the accent while on.
    private func tileBadge(_ tile: ToggleTile) -> some View {
        let on = tile.onToggle != nil && tile.isOn
        return Image(systemName: tile.symbol)
            .font(AOMFont.callout.weight(.semibold))
            .foregroundStyle(on ? AOMMenuBarPanelStyle.onAccent : AOMCraftColor.ink)
            .frame(width: AOMMenuBarPanelStyle.badge, height: AOMMenuBarPanelStyle.badge)
            .background(on ? AOMColor.accent : AOMMenuBarPanelStyle.controlFill, in: Circle())
            .contentShape(Circle())
            .aomAnimation(.quick, value: on)
    }

    /// Pure: the tiles in rows of two, a lone last tile the row's width.
    static func tileRows(count: Int) -> [[Int]] {
        stride(from: 0, to: max(0, count), by: 2).map { Array($0..<min($0 + 2, count)) }
    }

    /// The tools as tiles, two to a row (Control Center), the Drop Shelf
    /// last; ↑↓ and ↩ with the field empty, in reading order.
    private var toolsGroup: some View {
        let count = toggles.count + (shelf == nil ? 0 : 1)
        return VStack(spacing: AOMMenuBarPanelStyle.tileGap) {
            ForEach(Self.tileRows(count: count), id: \.self) { row in
                HStack(spacing: AOMMenuBarPanelStyle.tileGap) {
                    ForEach(row, id: \.self) { index in
                        if index < toggles.count {
                            moduleTile(toggles[index])
                                .background(selectedModule == index ? AOMMenuBarPanelStyle.selectionFill : AOMMenuBarPanelStyle.groupFill,
                                            in: AOMMenuBarPanelStyle.group)
                                .aomCalmHover(radius: AOMMenuBarPanelStyle.groupRadius)
                                .accessibilityAddTraits(selectedModule == index ? .isSelected : [])
                                .id(toggles[index].id)
                        } else if let shelf {
                            shelfRow(shelf, selected: selectedModule == index)
                                .id(Self.shelfTileID)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// What is running, first (report §5.4: the live sessions on the top
    /// one or two rows); the first session's way out leads (7.42.2).
    private var liveSection: some View {
        VStack(spacing: 0) {
            ForEach(Array(liveSessions.enumerated()), id: \.element.id) { index, session in
                HStack(spacing: 10) {
                    // 7.54: a running session's mark is its status colour, filled.
                    Image(systemName: session.symbol)
                        .font(AOMFont.callout.weight(.semibold))
                        .foregroundStyle(AOMMenuBarPanelStyle.onAccent)
                        .frame(width: AOMMenuBarPanelStyle.badge, height: AOMMenuBarPanelStyle.badge)
                        .background(session.tint, in: Circle())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(session.title).font(AOMFont.body.weight(.semibold)).lineLimit(1)
                        // 7.40: Caption is 11 pt; nothing in a sentence goes below it (DESIGN.md, Type).
                        Text(session.detail)
                            .font(AOMFont.caption.monospacedDigit())
                            .foregroundStyle(AOMCraftColor.inkSecondary)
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
        let run: () -> Void
    }

    private var quickItems: [QuickItem] {
        let starts = liveSessions.isEmpty
            ? idleChips.map { QuickItem(id: "start.\($0.id)", title: $0.title, symbol: $0.symbol, run: $0.run) } : []
        return starts + pinnedActions.map {
            QuickItem(id: "action.\($0.id)", title: $0.title, symbol: $0.symbol, fullTitle: $0.fullTitle, run: $0.onRun)
        }
    }

    /// Pure: how many quick buttons a row holds (3 to 5; 4 by default).
    static func quickColumns(_ perRow: Int) -> Int { min(5, max(3, perRow)) }

    /// Pure: the quick buttons shown — two rows, the last place "More" when
    /// there are more; all of them once opened.
    static func quickShown(count: Int, columns: Int, expanded: Bool) -> (shown: Int, more: Bool) {
        let capacity = columns * 2
        if expanded || count <= capacity { return (count, count > capacity) }
        return (capacity - 1, true)
    }

    private var commandDeck: some View {
        VStack(spacing: AOMSpace.x1) {
            HStack {
                Text("Quick Actions")
                    .font(AOMFont.callout.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Customize This Panel…", action: onEditMenu)
                    .foregroundStyle(AOMColor.textGuide)
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .accessibilityHint("Opens the click panel editor")
            }
            .padding(.horizontal, AOMSpace.x1)
            .frame(minHeight: AOMIcon.hitArea)
            if !quickItems.isEmpty {
                quickGrid.aomAnimation(.quick, value: quickExpanded)
            }
        }
        // 7.54 (Control Center): the actions are a module like the others.
        .padding(AOMSpace.x2)
        .background(AOMMenuBarPanelStyle.groupFill, in: AOMMenuBarPanelStyle.group)
    }

    private var quickGrid: some View {
        let items = quickItems
        let columns = Self.quickColumns(quickPerRow)
        let layout = Self.quickShown(count: items.count, columns: columns, expanded: quickExpanded)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AOMSpace.x1), count: columns), spacing: AOMSpace.x2) {
            ForEach(items.prefix(layout.shown)) { item in
                Button(action: item.run) { quickCell(symbol: item.symbol, title: item.title) }
                    .buttonStyle(AOMRowButtonStyle(radius: AOMMenuBarPanelStyle.rowRadius))
                    .help(item.fullTitle ?? item.title)
                    .accessibilityLabel(item.fullTitle ?? item.title)
            }
            if layout.more {
                // 7.42.2 (N07): the pinned actions past the rows open from the
                // rows themselves.
                Button {
                    quickExpanded.toggle()
                    DispatchQueue.main.async { onResize() }
                } label: {
                    quickCell(symbol: quickExpanded ? "chevron.up" : "ellipsis", title: quickExpanded ? "Less" : "More")
                }
                .buttonStyle(AOMRowButtonStyle(radius: AOMMenuBarPanelStyle.rowRadius))
                .accessibilityLabel(quickExpanded ? "Show fewer actions" : "More actions")
                .accessibilityValue(quickExpanded ? Text("Shown") : Text("Hidden"))
                .help(quickExpanded ? "Show two rows" : "More pinned actions")
            }
        }
    }

    private func quickCell(symbol: String, title: String) -> some View {
        AOMPanelCommandKey(title: title, symbol: symbol)
            .aomCalmHover(radius: AOMMenuBarPanelStyle.rowRadius)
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

    private func soundRows(_ sound: SoundStrip) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack(spacing: AOMSpace.x2) {
                Text("Sound")
                    .font(AOMFont.callout.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: AOMSpace.x1)
                Menu {
                    ForEach(sound.devices) { device in
                        Toggle(device.name, isOn: Binding(get: { device.id == sound.currentDeviceID },
                                                          set: { _ in sound.onSelectDevice(device) }))
                    }
                    if sound.appAudioAvailable {
                        Divider()
                        Toggle("Per-App Volume", isOn: Binding(get: { sound.appAudioOn }, set: { _ in sound.onToggleAppAudio() }))
                        Button("Open Mixer…", action: sound.onOpenMixer)
                    }
                } label: {
                    Text(sound.deviceName)
                        .font(AOMFont.caption.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .menuStyle(.borderlessButton)
                .fixedSize(horizontal: false, vertical: true)
                .help("\(sound.deviceName) · Sound output and mixer")
                .accessibilityLabel("Sound output, \(sound.deviceName)")
                if sound.appAudioAvailable {
                    Button(action: sound.onOpenMixer) {
                        Image(systemName: "slider.horizontal.3")
                            .font(AOMFont.callout.weight(.semibold))
                            .foregroundStyle(sound.appAudioOn ? AOMColor.accent : AOMCraftColor.ink)
                            .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .aomCalmHover(radius: AOMMenuBarPanelStyle.rowRadius)
                    .accessibilityLabel("Open audio mixer")
                    .accessibilityValue(sound.appAudioOn ? "Per-app volume on" : "Per-app volume off")
                    .help(sound.appAudioOn ? "Open Mixer · Per-app volume on" : "Open Mixer")
                }
            }
            HStack(spacing: AOMSpace.x2) {
                Button(action: sound.onToggleMute) {
                    // 7.41 (UI/UX review): the whole 24 pt square clicks, not
                    // only the glyph's pixels (a plain button took 13 × 10).
                    // 7.61 (Control Center): the glyph swaps in place.
                    Image(systemName: sound.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(AOMFont.callout.weight(.semibold))
                        .foregroundStyle(sound.muted ? AOMColor.warningText : AOMCraftColor.ink)
                        .contentTransition(.symbolEffect(.replace))
                        .aomAnimation(.quick, value: sound.muted)
                        .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(sound.muted ? "Unmute" : "Mute")
                if let volume = sound.volume {
                    // 7.54.1: the system slider again — the drawn bar set the
                    // level where the pointer went down, so a click on the
                    // knob at 100 % took it to about 95 %, and it had no keys.
                    Slider(value: Binding(get: { volume }, set: { sound.onVolume($0) }), in: 0...1,
                           onEditingChanged: { editing in if !editing { sound.onVolumeEnded() } })
                        .tint(sound.muted ? AOMColor.textGuide : AOMColor.accent)
                        .accessibilityLabel("Volume")
                        .help(sound.volumeIssue ?? "Output volume")
                    Text("\(Int((volume * 100).rounded()))%")
                        .font(AOMFont.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(AOMColor.textGuide)
                        .frame(width: 36, alignment: .trailing)
                } else {
                    Text("This output sets its own volume")
                        .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    Spacer(minLength: 0)
                }
            }
            // 7.53.8 (A31, A32): a switch that didn't take, or a drag that
            // stopped, is said in the panel, not only in a tooltip.
            if let note = sound.outputNote ?? sound.volumeIssue {
                Text(note)
                    .font(AOMFont.caption)
                    .foregroundStyle(AOMColor.warningText)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .padding(.horizontal, AOMSpace.x3)
        .padding(.vertical, AOMSpace.x2)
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
                            mark(clip.concealed ? "lock.fill" : clip.symbol)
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
        HStack(spacing: AOMSpace.x1) {
            Button(action: onOpenMainWindow) {
                Label("Open All of MacOS", systemImage: "macwindow")
                    .font(AOMFont.caption.weight(.semibold))
                    .foregroundStyle(AOMCraftColor.ink)
                    // 7.54: one line; it wrapped beside Displays and All Commands.
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 10)
                    .frame(height: AOMMenuBarPanelStyle.footerHeight)
                    .background(AOMMenuBarPanelStyle.controlFill, in: Capsule())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("o", modifiers: .command)
            .help("Open the main window (⌘O)")

            Spacer()

            Button { DisplayMenu.present() } label: {
                footerLink(Text("Displays"))
            }
            .buttonStyle(.plain)
            .aomCalmHover(radius: AOMCraftRadius.control)
            .help("Adjust brightness, resolution and refresh rate by display")

            Button(action: onShowClassicMenu) {
                footerLink(Text("All Commands"))
            }
            .buttonStyle(.plain)
            .aomCalmHover(radius: AOMCraftRadius.control)
            .help("Every AOM command, and Quit")
        }
        .padding(.top, AOMSpace.x1)
        .overlay(alignment: .top) { Divider().offset(y: -AOMSpace.x1) }
    }

    /// 7.54: words only, on one line — with glyphs the three footer items
    /// were wider than the panel and "All Commands" was cut.
    private func footerLink(_ title: Text) -> some View {
        title
        .lineLimit(1)
        .fixedSize()
        .font(AOMFont.caption.weight(.medium))
        .foregroundStyle(AOMColor.textGuide)
        .padding(.horizontal, 8)
        .frame(height: AOMMenuBarPanelStyle.footerHeight)
        .contentShape(Rectangle())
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
                .font(AOMFont.caption)
                .foregroundStyle(AOMColor.textGuide)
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

    /// 7.54: the Drop Shelf as a tile among the tools — its count, opened
    /// in one click.
    private func shelfRow(_ shelf: ShelfRow, selected: Bool) -> some View {
        Button(action: shelf.onOpen) {
            HStack(spacing: AOMSpace.x2) {
                Image(systemName: shelf.count == 0 ? "tray" : "tray.full.fill")
                    .font(AOMFont.callout.weight(.semibold))
                    .foregroundStyle(shelf.count > 0 ? AOMColor.accent : AOMCraftColor.ink)
                    .frame(width: AOMMenuBarPanelStyle.badge, height: AOMMenuBarPanelStyle.badge)
                    .background(AOMMenuBarPanelStyle.controlFill, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    Text("Drop Shelf").font(AOMFont.callout.weight(.semibold)).foregroundStyle(AOMCraftColor.ink)
                    Text(Self.shelfText(shelf.count))
                        .font(AOMFont.caption.monospacedDigit())
                        .foregroundStyle(AOMColor.textGuide)
                }
                Spacer(minLength: 0)
            }
            .padding(AOMSpace.x2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .frame(minHeight: AOMMenuBarPanelStyle.tileHeight)
            .background(selected ? AOMMenuBarPanelStyle.selectionFill : AOMMenuBarPanelStyle.groupFill, in: AOMMenuBarPanelStyle.group)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .aomCalmHover(radius: AOMMenuBarPanelStyle.groupRadius)
        .help("Open the Drop Shelf")
        .accessibilityLabel("Drop Shelf, \(Self.shelfText(shelf.count))")
        .accessibilityAddTraits(selected ? .isSelected : [])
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
    static let commandHeight: CGFloat = 54
    /// 7.54 (Control Center): a tool tile, its round badge, the gap between
    /// tiles, a quick action's circle, a header button and the app's mark.
    static let tileHeight: CGFloat = 46
    static let tilePadding: CGFloat = 6
    static let badge: CGFloat = 28
    static let tileGap: CGFloat = AOMSpace.x2
    static let quickCircle: CGFloat = 32
    static let headerButton: CGFloat = 28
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
    var fill: Color = AOMMenuBarPanelStyle.controlFill
    var glyph: Color = AOMCraftColor.inkSecondary

    var body: some View {
        Image(systemName: symbol)
            .font(AOMFont.callout.weight(.semibold))
            .foregroundStyle(glyph)
            .frame(width: AOMIcon.tileBadge, height: AOMIcon.tileBadge)
            // 7.54: round, as every badge in the panel is now.
            .background(fill, in: Circle())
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

    /// 7.54 (Control Center): a round button over its name — the panel's
    /// quick actions and both editors' previews draw this one shape.
    var body: some View {
        VStack(spacing: AOMSpace.x1) {
            Image(systemName: symbol)
                .font(AOMFont.body.weight(.semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(selected ? AOMMenuBarPanelStyle.onAccent : AOMCraftColor.ink)
                .frame(width: AOMMenuBarPanelStyle.quickCircle, height: AOMMenuBarPanelStyle.quickCircle)
                .background(selected ? AOMColor.accent : AOMMenuBarPanelStyle.controlFill, in: Circle())
                .accessibilityHidden(true)
            Text(title)
                .font(AOMFont.caption.weight(.medium))
                .foregroundStyle(AOMCraftColor.ink)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, AOMSpace.x1)
        .frame(maxWidth: .infinity, minHeight: AOMMenuBarPanelStyle.commandHeight, alignment: .top)
        .contentShape(Rectangle())
    }
}
