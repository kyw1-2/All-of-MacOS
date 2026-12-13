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
        AOMStatusPanelController.maxHeight(visible: AOMStatusPanelController.shared.screenVisibleFrame) - 140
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
                    ScrollView { measuredBody }
                        .frame(height: availableHeight)
                        .onChange(of: selectedModule, initial: true) { _, index in
                            guard let index, toggles.indices.contains(index) else { return }
                            proxy.scrollTo(toggles[index].id)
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
        .onChange(of: toggles.map(\.id)) { _, ids in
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

    private var header: some View {
        HStack(spacing: AOMSpace.x2) {
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text("All of MacOS").font(AOMFont.section)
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
            Toggle("Automation engine", isOn: Binding(get: { isEngineRunning }, set: { _ in onToggleMaster() }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.regular)
                .help(isEngineRunning ? "Pause All of MacOS" : "Resume All of MacOS")
            Spacer(minLength: 0)
            Button(action: onArrangeIcons) {
                Label("Arrange", systemImage: "menubar.rectangle")
                    .font(AOMFont.callout.weight(.medium))
                    .frame(minHeight: AOMIcon.hitArea).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Arrange menu bar icons")
            .help("Arrange menu bar icons")
            Menu {
                Button("System Stats…", action: onSetupStats)
                Button("Settings…", action: onOpenSettings)
            } label: {
                HStack(spacing: 0) {
                    Text("Set Up").font(AOMFont.callout.weight(.medium))
                    Image(systemName: "ellipsis.circle")
                        .font(AOMFont.body)
                        .foregroundStyle(AOMColor.textGuide)
                        .frame(width: 26, height: 24)
                        .contentShape(Rectangle())
                }
                .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Set up the menu bar")
            .help("Choose system stats or open Settings")
        }
        .padding(.leading, 4)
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
                    guard !isComposing, queryIsBlank, let index = currentModuleIndex,
                          let commands = toggles[index].menu else { return .ignored }
                    if openMenu != toggles[index].id { toggleMenu(toggles[index].id) }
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
        selectModule(Self.moduleIndex(openMenu, in: toggles.map(\.id)))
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

    private var currentModuleIndex: Int? { Self.moduleIndex(selectedModuleID, in: toggles.map(\.id)) }

    private func selectModule(_ index: Int?) {
        selectedModule = index
        selectedModuleID = index.map { toggles[$0].id }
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
            let count = toggles.count
            guard count > 0 else { return }
            selectModule(currentModuleIndex.map { ($0 + delta + count) % count } ?? (delta > 0 ? 0 : count - 1))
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
            if let index = currentModuleIndex { badgeAction(toggles[index]) }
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
            if sound != nil || shelf != nil { nowGroup }
            commandDeck
            if !toggles.isEmpty { toolsGroup }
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
            case "qa.focusSession": return !sessionIDs.contains("focus")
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

    /// A tool as one row (report §5.4: mark, name, switch): the mark runs it
    /// (a switch turns it on or off, an action runs its first choice), the
    /// name opens its choices, the switch is the switch.
    private func moduleRow(_ tile: ToggleTile) -> some View {
        HStack(spacing: 10) {
            Button { badgeAction(tile) } label: {
                Group {
                    if tile.onToggle == nil {
                        // 7.42.2 (N06): an action (Capture) has no on or off.
                        mark(tile.symbol, glyph: AOMCraftColor.ink)
                    } else {
                        mark(tile.symbol, glyph: tile.isOn ? AOMColor.accent : AOMCraftColor.inkSecondary)
                    }
                }
                .frame(height: AOMMenuBarPanelStyle.rowHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(tile.onToggle == nil ? (tile.primary?.title ?? tile.title)
                  : (tile.isOn ? "Turn off \(tile.title)" : "Turn on \(tile.title)"))
            .accessibilityLabel(tile.onToggle == nil ? (tile.primary?.title ?? tile.title) : "\(tile.title) switch")
            .accessibilityHidden(true)
            .focusable(false)
            Button {
                if tile.menu != nil { toggleMenu(openMenu == tile.id ? nil : tile.id) } else { badgeAction(tile) }
            } label: {
                HStack(spacing: 6) {
                    Text(tile.title)
                        .font(AOMFont.body.weight(.medium))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let detail = Self.rowDetail(tile.subtitle, hasSwitch: tile.onToggle != nil) {
                        Text(detail)
                            .font(AOMFont.caption)
                            .foregroundStyle(tile.primary == nil ? AOMColor.textGuide : AOMColor.warningText)
                            .lineLimit(2)
                            .multilineTextAlignment(.trailing)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if tile.menu != nil {
                        Image(systemName: "chevron.right")
                            .font(AOMFont.caption.weight(.semibold))
                            .foregroundStyle(AOMColor.textGuide)
                    }
                }
                .frame(minHeight: AOMMenuBarPanelStyle.rowHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tile.menu != nil ? "\(tile.title) options" : tile.title)
            .accessibilityValue(Text(tile.subtitle))
            .accessibilityHidden(tile.menu == nil && (tile.onToggle != nil || tile.primary != nil))
            .focusable(tile.menu != nil)
            if let toggle = tile.onToggle {
                Toggle(tile.title, isOn: Binding(get: { tile.isOn }, set: { _ in toggle() }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .accessibilityValue(Text(tile.subtitle))
                    .help(tile.isOn ? "Turn off \(tile.title)" : "Turn on \(tile.title)")
            } else if tile.pending {
                ProgressView().controlSize(.small).accessibilityLabel(tile.subtitle)
            } else if let action = tile.primary {
                Button(action.title) { onCommand(action) }
                    .controlSize(.small)
                    .accessibilityLabel("\(tile.title): \(action.title)")
            }
        }
        .padding(.horizontal, 10)
        .disabled(tile.onToggle == nil && tile.menu == nil && tile.primary == nil)
        .aomCalmHover(radius: AOMMenuBarPanelStyle.rowRadius)
    }

    /// The tools, one column (report §5.4), ↑↓ and ↩ with the field empty.
    private var toolsGroup: some View {
        VStack(spacing: 0) {
            ForEach(Array(toggles.enumerated()), id: \.element.id) { index, tile in
                moduleRow(tile)
                    .accessibilityAddTraits(selectedModule == index ? .isSelected : [])
                    .id(tile.id)
                    .background(selectedModule == index ? AOMMenuBarPanelStyle.selectionFill : .clear,
                                in: AOMMenuBarPanelStyle.row)
                if index < toggles.count - 1 { Divider().padding(.leading, AOMMenuBarPanelStyle.dividerInset) }
            }
        }
        .background(AOMMenuBarPanelStyle.groupFill, in: AOMMenuBarPanelStyle.group)
    }

    /// What is running, first (report §5.4: the live sessions on the top
    /// one or two rows); the first session's way out leads (7.42.2).
    private var liveSection: some View {
        VStack(spacing: 0) {
            ForEach(Array(liveSessions.enumerated()), id: \.element.id) { index, session in
                HStack(spacing: 10) {
                    mark(session.symbol, fill: AOMMenuBarPanelStyle.wash(session.tint), glyph: session.tint)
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
        .background(AOMMenuBarPanelStyle.groupFill, in: AOMMenuBarPanelStyle.group)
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
                    .font(AOMFont.headline)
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
    }

    private var quickGrid: some View {
        let items = quickItems
        let columns = Self.quickColumns(quickPerRow)
        let layout = Self.quickShown(count: items.count, columns: columns, expanded: quickExpanded)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AOMSpace.x1), count: columns), spacing: AOMSpace.x1) {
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

    /// Keep both live controls visible at once. The output owns the flexible
    /// column; a long device name never squeezes the file count off the edge.
    private var nowGroup: some View {
        HStack(spacing: 0) {
            if let sound { soundRows(sound).frame(maxWidth: .infinity, alignment: .leading) }
            if sound != nil, shelf != nil { Divider().frame(height: AOMSpace.x10) }
            if let shelf { shelfRow(shelf).frame(width: sound == nil ? nil : 88) }
        }
        .background(AOMMenuBarPanelStyle.groupFill, in: AOMMenuBarPanelStyle.group)
    }

    /// The output (its menu holds the devices, per-app volume and the mixer)
    /// over its volume.
    private func soundRows(_ sound: SoundStrip) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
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
                        .font(AOMFont.body.weight(.medium))
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .multilineTextAlignment(.leading)
                }
                .menuStyle(.borderlessButton)
                .layoutPriority(1)
                .help("\(sound.deviceName) · Sound output and mixer")
                .accessibilityLabel("Sound output, \(sound.deviceName)")
                Spacer(minLength: 0)
                if sound.appAudioAvailable {
                    Button(action: sound.onOpenMixer) {
                        Image(systemName: "slider.horizontal.3")
                            .font(AOMFont.body.weight(.medium))
                            .foregroundStyle(sound.appAudioOn ? AOMColor.accent : AOMColor.textGuide)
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
            .padding(.horizontal, 10)
            .frame(minHeight: AOMMenuBarPanelStyle.rowHeight)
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
                    Slider(value: Binding(get: { volume }, set: { sound.onVolume($0) }), in: 0...1,
                           onEditingChanged: { editing in if !editing { sound.onVolumeEnded() } })
                        .controlSize(.small)
                        .accessibilityLabel("Volume")
                        .help(sound.volumeIssue ?? "Output volume")
                    Text("\(Int((volume * 100).rounded()))%")
                        .font(AOMFont.caption.monospacedDigit())
                        .foregroundStyle(AOMCraftColor.inkSecondary)
                        .frame(width: 36, alignment: .trailing)
                } else {
                    Text("This output sets its own volume")
                        .font(AOMFont.caption).foregroundStyle(AOMCraftColor.inkSecondary)
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
            // 7.53.8 (A31, A32): a switch that didn't take, or a drag that
            // stopped, is said in the panel, not only in a tooltip.
            if let note = sound.outputNote ?? sound.volumeIssue {
                Text(note)
                    .font(AOMFont.caption)
                    .foregroundStyle(AOMColor.warningText)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.bottom, AOMSpace.x1)
                    .accessibilityAddTraits(.updatesFrequently)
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
        HStack(spacing: 4) {
            Button(action: onOpenMainWindow) {
                Label("Open All of MacOS", systemImage: "macwindow")
                    .font(AOMFont.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .frame(height: AOMMenuBarPanelStyle.footerHeight)
                    .background(AOMMenuBarPanelStyle.controlFill, in: Capsule())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("o", modifiers: .command)
            .help("Open the main window (⌘O)")

            Spacer()

            Button { DisplayMenu.present() } label: {
                Text("Displays")
                    .font(AOMFont.caption.weight(.medium))
                    .foregroundStyle(AOMCraftColor.inkSecondary)
                    .padding(.horizontal, 8)
                    .frame(height: AOMMenuBarPanelStyle.footerHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .aomCalmHover(radius: AOMCraftRadius.control)
            .help("Adjust brightness, resolution and refresh rate by display")

            Button(action: onShowClassicMenu) {
                Text("All Commands")
                    .font(AOMFont.caption.weight(.medium))
                    .foregroundStyle(AOMCraftColor.inkSecondary)
                    .padding(.horizontal, 8)
                    .frame(height: AOMMenuBarPanelStyle.footerHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .aomCalmHover(radius: AOMCraftRadius.control)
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
                ScrollView {
                    commandRows(commands)
                }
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

    /// 7.42.2: the Drop Shelf's count beside the sound output, opened in one click.
    private func shelfRow(_ shelf: ShelfRow) -> some View {
        Button(action: shelf.onOpen) {
            VStack(spacing: AOMSpace.x0_5) {
                Image(systemName: shelf.count == 0 ? "tray" : "tray.full.fill")
                    .font(AOMFont.pageTitle)
                    .foregroundStyle(shelf.count > 0 ? AOMColor.accent : AOMColor.text)
                    .accessibilityHidden(true)
                Text("Drop Shelf").font(AOMFont.callout.weight(.medium))
                Text(Self.shelfText(shelf.count))
                    .font(AOMFont.caption.monospacedDigit())
                    .foregroundStyle(AOMColor.textGuide)
            }
            .frame(maxWidth: .infinity, minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .aomCalmHover(radius: AOMMenuBarPanelStyle.rowRadius)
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

    /// 7.43.1: the panel's rhythm — its inset, the gap between groups, one
    /// row height for every tool, output, shelf and copy row, and the inset
    /// of a divider (it starts under the name, past the mark).
    static let inset: CGFloat = AOMSpace.cardPadding
    static let sectionGap: CGFloat = 10
    static let fieldHeight: CGFloat = 36
    static let footerHeight: CGFloat = 28
    static let commandHeight: CGFloat = 56
    static let rowHeight: CGFloat = AOMSize.rowDetail
    static let liveRowHeight: CGFloat = 46
    static let dividerInset: CGFloat = 44
    static let markRadius: CGFloat = AOMCraftRadius.keycap + 2
    static var mark: RoundedRectangle { RoundedRectangle(cornerRadius: markRadius, style: .continuous) }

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
            .background(fill, in: AOMMenuBarPanelStyle.mark)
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

    var body: some View {
        VStack(spacing: AOMSpace.x1) {
            Image(systemName: symbol)
                .font(AOMFont.command.weight(.medium))
                .symbolRenderingMode(.hierarchical)
                .frame(height: AOMSpace.x5)
                .accessibilityHidden(true)
            Text(title)
                .font(AOMFont.caption.weight(.medium))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(AOMColor.text)
        .padding(AOMSpace.x1)
        .frame(maxWidth: .infinity, minHeight: AOMMenuBarPanelStyle.commandHeight)
        .background(selected ? AOMMenuBarPanelStyle.selectionFill : AOMMenuBarPanelStyle.controlFill,
                    in: AOMMenuBarPanelStyle.row)
        .contentShape(Rectangle())
    }
}
