import AOMCore
import AppKit
import SwiftUI
import Combine

/// The navigation layers are owned by SwiftUI: the native split view and
/// toolbar float over the content on macOS 26+. The legacy window backdrop
/// is limited to older macOS; it must not sit behind the new chrome.
struct AOMMainShell<Content: View>: View {
    let appState: AppState
    @ObservedObject private var shell: AOMShellModel
    @ObservedObject private var palette = AOMPaletteShortcutModel.shared
    @ObservedObject private var hotKeys = GlobalHotKeyManager.shared
    @Binding var showingCommandPalette: Bool
    @Binding var showLog: Bool
    @Binding var showTouchVisualizer: Bool
    var appearance: String
    let content: Content
    /// The sidebar is collapsible (toolbar button, View ▸ Hide Sidebar) and
    /// remembers its state.
    @AppStorage("AOMSidebarVisible") private var sidebarVisible = true
    @State private var sidebarPresentation = AOMSidebarPresentation()
    @State private var roomForInspector = false
    @State private var hasJobs = false
    @AppStorage(AOMListRows.key) private var compactRows = false
    /// D08: View › Compact Sidebar.
    @AppStorage(AOMSidebarDensity.key) private var compactSidebar = false
    @AppStorage(AOMSidebarDensity.railKey) private var railSidebar = false

    init(appState: AppState,
         showingCommandPalette: Binding<Bool>,
         showLog: Binding<Bool>,
         showTouchVisualizer: Binding<Bool>,
         appearance: String,
         @ViewBuilder content: () -> Content) {
        self.appState = appState
        shell = appState.shell
        self._showingCommandPalette = showingCommandPalette
        self._showLog = showLog
        self._showTouchVisualizer = showTouchVisualizer
        self.appearance = appearance
        self.content = content()
    }

    private var sidebarShown: Bool { sidebarPresentation.isVisible(preferred: sidebarVisible) }

    private var columnVisibility: Binding<NavigationSplitViewVisibility> {
        // The native toolbar toggle and View menu write this same binding.
        // A temporary reveal at minimum width must not change the user's
        // wide-window preference.
        Binding(get: { sidebarShown ? .all : .detailOnly },
                set: { visibility in
                    guard visibility != .automatic else { return }
                    let shown = visibility != .detailOnly
                    guard shown != sidebarShown else { return }
                    if sidebarPresentation.narrow { sidebarPresentation.setTemporaryVisibility(shown) }
                    else { sidebarVisible = shown }
                })
    }

    var body: some View {
        let launcherKeys = hotKeys.registeredLauncher?.displayString ?? palette.shortcut.displayString
        NavigationSplitView(columnVisibility: columnVisibility) {
            AOMSidebarHost(appState: appState,
                           engineOn: shell.engineOn,
                           snappingOn: shell.snappingOn,
                           paletteKeys: launcherKeys)
                .navigationSplitViewColumnWidth(min: railSidebar ? AOMSize.sidebarRail : AOMSidebarDensity.minimum(compact: compactSidebar),
                                                ideal: railSidebar ? AOMSize.sidebarRail : AOMSidebarDensity.ideal(compact: compactSidebar),
                                                max: railSidebar ? AOMSize.sidebarRail : AOMSize.sidebarMax)
        } detail: {
            detail(launcherKeys: launcherKeys)
        }
        .navigationSplitViewStyle(.balanced)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("sidebar.layout", ["narrow": sidebarPresentation.narrow, "shown": sidebarShown])
#endif
        // Observe the containing split, never one of its columns: toggling the
        // sidebar cannot itself move us across the narrow boundary.
        .onGeometryChange(for: Bool.self, of: { AOMSidebarPresentation.isNarrow(width: $0.size.width) }) { narrow in
            sidebarPresentation.resize(narrow: narrow, revealNarrowPreview: Self.revealNarrowPreview)
        }
        .background(AOMMainWindowChrome(appearance: appearance).frame(width: 0, height: 0))
        .preferredColorScheme(appearance == "system" ? nil : (appearance == "dark" ? .dark : .light))
    }

    private static var revealNarrowPreview: Bool {
#if DEBUG || AOM_INTERNAL_PREVIEWS
        PresetManager.isUIPreview && ProcessInfo.processInfo.arguments.contains("--aom-preview-sidebar-shown")
#else
        false
#endif
    }

    private var drawerOpen: Bool { showLog || showTouchVisualizer }

    private func detail(launcherKeys: String) -> some View {
        GeometryReader { geometry in
            // A native inspector needs room to sit beside the page. Keep the
            // existing compact overlay so it never squeezes a tool's editor.
            let width = min(AOMSize.drawerWidth.upperBound,
                            max(AOMSize.drawerWidth.lowerBound, geometry.size.width * 0.32))
            actionPage
                .inspector(isPresented: Binding(get: { drawerOpen && roomForInspector },
                                                set: { if !$0 && roomForInspector { closeDrawer() } })) {
                    DiagnosticDrawerView(appState: appState, showLog: $showLog, showTouchVisualizer: $showTouchVisualizer,
                                         nativeInspector: true)
                        .inspectorColumnWidth(min: AOMSize.drawerWidth.lowerBound, ideal: width,
                                              max: AOMSize.drawerWidth.upperBound)
                }
                .overlay(alignment: .trailing) {
                    if drawerOpen && !roomForInspector {
                        DiagnosticDrawerView(appState: appState, showLog: $showLog, showTouchVisualizer: $showTouchVisualizer)
                            .frame(width: width)
                            .aomElevation(.raised)
                    }
                }
        }
        .onGeometryChange(for: Bool.self, of: { $0.size.width >= AOMSize.drawerSideBySideMinimum }) { fits in
            roomForInspector = fits
        }
        .background { AOMWorkspaceBackground() }
        .modifier(AOMShellTitle())
        .toolbar { shellToolbar(launcherKeys: launcherKeys) }
        .onReceive(AOMJobs.shared.$listed.map { !$0.isEmpty }.removeDuplicates()) { hasJobs = $0 }
    }

    private var page: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .font(AOMFont.body)
            .aomButtonDefaults()
            .environment(\.aomOpaqueContent, true)
            .environment(\.aomCompactRows, compactRows)
    }

    private var actionPage: some View { page.aomWindowPart(.list).aomBarPlace { AOMActionBar(nativeEdge: $0) } }

    @ToolbarContentBuilder
    private func shellToolbar(launcherKeys: String) -> some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            AOMHistoryButtons(appState: appState)
        }
        if #available(macOS 15.0, *) {
            launcherToolbarItem(keys: launcherKeys).hidden(sidebarShown)
        } else if !sidebarShown {
            launcherToolbarItem(keys: launcherKeys)
        }
        if #available(macOS 15.0, *) {
            jobsToolbarItem.hidden(!hasJobs)
        } else if hasJobs {
            jobsToolbarItem
        }
        AOMSelectionToolbarItem(appState: appState, paletteKeys: launcherKeys,
                                showingCommandPalette: $showingCommandPalette)
        if drawerOpen, #available(macOS 26.0, *) {
            ToolbarSpacer(.fixed)
        }
        if #available(macOS 15.0, *) {
            diagnosticsToolbarItem.hidden(!drawerOpen)
        } else if drawerOpen {
            diagnosticsToolbarItem
        }
    }

    private func launcherToolbarItem(keys: String) -> some ToolbarContent {
        ToolbarItem(placement: .automatic) {
            Button { AOMLauncherController.shared.show() } label: {
                Label("Open Launcher", systemImage: AOMSidebarRoutes.launcherSymbol).labelStyle(.iconOnly)
            }
            .help("Open Launcher (\(keys))")
            .accessibilityHint("Shortcut \(keys)")
        }
    }

    private var jobsToolbarItem: some ToolbarContent {
        ToolbarItem(placement: .automatic) { AOMJobsButton() }
    }

    private var diagnosticsToolbarItem: some ToolbarContent {
        ToolbarItem(placement: .automatic) {
            Button(action: closeDrawer) {
                Label(AOMDiagnosticsNames.close, systemImage: "xmark").labelStyle(.iconOnly)
            }
            .help(AOMDiagnosticsNames.close)
        }
    }

    private func closeDrawer() {
        showLog = false
        showTouchVisualizer = false
    }
}

/// Auto-collapse is a window layout, not a second persisted preference.
struct AOMSidebarPresentation: Equatable {
    private(set) var narrow = false
    private var revealed = false

    nonisolated static func isNarrow(width: CGFloat) -> Bool {
        width > 0 && width <= AOMSize.windowMinWidth + AOMSpace.x12
    }

    func isVisible(preferred: Bool) -> Bool { narrow ? revealed : preferred }

    mutating func resize(narrow next: Bool, revealNarrowPreview: Bool = false) {
        guard next != narrow else { return }
        narrow = next
        revealed = next && revealNarrowPreview
    }

    mutating func setTemporaryVisibility(_ visible: Bool) {
        guard narrow else { return }
        revealed = visible
    }
}

// MARK: - Sidebar

/// The only part of the sidebar column that observes the selected page, so a
/// page change compares the sidebar's values instead of re-rendering the shell.
private struct AOMSidebarHost: View {
    let appState: AppState
    let engineOn: Bool
    let snappingOn: Bool
    let paletteKeys: String
    @ObservedObject private var navigation = AOMNavigation.shared

    var body: some View {
        AOMSidebar(appState: appState,
                   selected: navigation.selected,
                   engineOn: engineOn,
                   snappingOn: snappingOn,
                   paletteKeys: paletteKeys)
            .equatable()
    }
}

/// The window title from the selected page and the subtitle the active page
/// reports through `AOMToolbarSubtitleKey`. Set once here: with several pages
/// alive, page-level titles would compete.
private struct AOMShellTitle: ViewModifier {
    @ObservedObject private var navigation = AOMNavigation.shared
    @ObservedObject private var subtitles = AOMToolbarSubtitles.shared

    func body(content: Content) -> some View {
        content
            .navigationTitle(navigation.selected.title)
            .navigationSubtitle(subtitles.values[navigation.selected] ?? "")
            // Under what scrolls the bar takes the page's own ground, solid, so
            // the title stays readable. A page that starts with a fixed bar
            // needs none: it had a white band there (9.10).
            .toolbarBackground(AOMColor.canvas, for: .windowToolbar)
            .toolbarBackground(Self.startsFixed(navigation.selected) ? .hidden : .automatic, for: .windowToolbar)
    }

    private static func startsFixed(_ page: AOMMainTab) -> Bool { [.gestures, .capture, .clipboard, .audio, .folderRules, .textActions].contains(page) }
}

/// Each page's context line, written by the page itself (5.1). It used to be
/// a preference: every update of any page — including the hidden ones —
/// re-collected it across all live pages, about 160 samples of main-thread
/// time per window reopen in a debug sample.
@MainActor
final class AOMToolbarSubtitles: ObservableObject {
    static let shared = AOMToolbarSubtitles()
    @Published private(set) var values: [AOMMainTab: String] = [:]

    func set(_ subtitle: String, for tab: AOMMainTab) {
        if values[tab] != subtitle { values[tab] = subtitle }
    }
}

/// A native List can write its binding during an update. Commit on the
/// next turn, but only the latest choice and only during this exact visit.
/// Checking just the page name would miss a route away and back.
@MainActor
final class AOMSidebarSelection {
    private var revision: UInt64 = 0

    func request(_ next: AOMMainTab?, from source: AOMMainTab,
                 in navigation: AOMNavigation) -> (@MainActor () -> Void)? {
        guard let next, navigation.selected == source else { return nil }
        revision &+= 1
        guard next != source else { return nil }
        let ticket = revision
        let visit = navigation.visit
        return { [weak self, weak navigation] in
            guard self?.revision == ticket, let navigation, navigation.selected == source,
                  navigation.visit == visit else { return }
            navigation.selected = next
        }
    }
}

/// Native page selection with one launcher button, one route per page
/// and a persistent utility footer. A keyboard hint is shown in context,
/// but never takes space from a badge or obscures a tool's name.
///
/// It takes the few values it draws instead of observing AppState, and
/// `==` compares them, so selecting an automation, typing a search or any
/// other app-state change no longer reconfigures every sidebar row.
struct AOMSidebar: View, Equatable {
    /// Not observed: only written to (selection, menu toggles).
    let appState: AppState
    let selected: AOMMainTab
    let engineOn: Bool
    let snappingOn: Bool
    let paletteKeys: String

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.selected == rhs.selected && lhs.engineOn == rhs.engineOn
            && lhs.snappingOn == rhs.snappingOn && lhs.paletteKeys == rhs.paletteKeys
    }

    @State private var pending = AOMSidebarSelection()
    private var selection: Binding<AOMMainTab?> {
        Binding(get: { selected }, set: { value in
            if let apply = pending.request(value, from: selected, in: appState.navigation) {
                DispatchQueue.main.async { apply() }
            }
        })
    }

    /// 7.2.2 (Codex audit R09): Activity leaves the sidebar unless kept there;
    /// ⌘8, Workspace's activity link and the launcher still open it.
    /// 7.40.2: shown by default, in its group, like every other page.
    @AppStorage("AOMSidebarShowsActivity") private var showsActivity = true
    /// 7.14: the pinned pages, in order (route raw values, comma-separated).
    @AppStorage(AOMSidebarFavorites.key) private var favoritesRaw = ""
    @Environment(\.openSettings) private var openSettings

    @Environment(\.aomContrast) private var sidebarContrast
    /// 9.0-d: groups folded by the person, and the 56 pt icon rail (⌥⌘S).
    @AppStorage(AOMSidebarDensity.collapsedKey) private var collapsedRaw = ""
    @AppStorage(AOMSidebarDensity.railKey) private var rail = false
    /// 9.4: tiles that show what the tool last held, and a value beside them.
    @AppStorage(AOMSidebarContent.key) private var showsContent = true

    /// The system's own sidebar header: a quiet semibold word, no capitals.
    private func sectionHeader(_ title: String) -> some View {
        Text(title).font(AOMFont.caption.weight(.semibold))
            .foregroundStyle(sidebarContrast == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(AOMColor.textGuide))
    }

    /// The folded group that is open because one of its pages was chosen.
    @State private var opened: AOMFeatureGroup?

    private func expanded(_ section: AOMSidebarRoutes.Group) -> Binding<Bool> {
        Binding(get: { AOMSidebarFolding(raw: collapsedRaw, opened: opened).isOpen(section.id) },
                set: { open in
                    var folding = AOMSidebarFolding(raw: collapsedRaw, opened: opened)
                    folding.set(section.id, open: open)
                    collapsedRaw = folding.raw
                    opened = folding.opened
                })
    }

    /// The page may have been chosen by its key, the launcher or a link.
    private func openGroup(of tab: AOMMainTab) {
        var folding = AOMSidebarFolding(raw: collapsedRaw, opened: opened)
        folding.show(AOMSidebarFavorites.decode(favoritesRaw).contains(tab) ? nil : AOMFeatureGroup.allCases.first { $0.tabs.contains(tab) })
        if folding.opened != opened { opened = folding.opened }
    }

    @ViewBuilder
    private func groupSection(_ section: AOMSidebarRoutes.Group, pinned: [AOMMainTab], short: Bool) -> some View {
        if rail {
            Section { ForEach(section.tabs) { tab in navigationItem(tab, pinned: pinned, short: short) } }
        } else {
            Section(isExpanded: expanded(section)) {
                ForEach(section.tabs) { tab in navigationItem(tab, pinned: pinned, short: short) }
            } header: { sectionHeader(section.id.title) }
        }
    }

    private var railToggle: some View {
        Button { withAnimation(AOMMotion.panelCurve) { rail.toggle() } } label: {
            Label(rail ? "Show Sidebar Names" : "Icon Sidebar", systemImage: rail ? "sidebar.left" : "sidebar.squares.left")
                .labelStyle(.iconOnly)
                .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(rail ? "Show page names (⌥⌘S)" : "Icons only (⌥⌘S)")
    }

    /// The smallest window, where all thirteen pages fit only as small rows.
    @State private var isShort = false
    /// The row size of System Settings › Appearance.
    @Environment(\.sidebarRowSize) private var rowSize

    /// Pure: whether the rows are macOS's small ones. Someone who chose Large
    /// keeps large rows and scrolls (9.2: a small window overruled the choice).
    nonisolated static func usesSmallRows(isShort: Bool, chosen: SidebarRowSize) -> Bool { isShort && chosen != .large }

    /// Pure: the height below which thirteen rows of the usual size don't fit.
    nonisolated static func isShort(height: CGFloat) -> Bool { height < 710 }

    var body: some View {
        sidebar(short: Self.usesSmallRows(isShort: isShort, chosen: rowSize))
            // Only the answer: a window being resized changes the height at
            // every step, and the whole list followed it.
            .onGeometryChange(for: Bool.self, of: { Self.isShort(height: $0.size.height) }) { isShort = $0 }
    }

    private func sidebar(short: Bool) -> some View {
        let routes = AOMSidebarRoutes(raw: favoritesRaw, showsActivity: showsActivity, selected: selected)
        let pinned = routes.favorites
        // 9.0-d: Now (Today, Recap) first, then Favorites, then Make,
        // Arrange, Run and Machine, each foldable.
        return List(selection: selection) {
            ForEach(routes.sections.filter { $0.id == .now }) { section in groupSection(section, pinned: pinned, short: short) }
            if !pinned.isEmpty {
                Section {
                    ForEach(pinned) { tab in navigationItem(tab, pinned: pinned, short: short) }
                        .onMove { source, destination in
                            favoritesRaw = AOMSidebarFavorites.moving(favoritesRaw, expected: pinned,
                                                                     from: source, to: destination)
                        }
                } header: { if !rail { sectionHeader("Favorites") } }
            }
            ForEach(routes.sections.filter { $0.id != .now }) { section in groupSection(section, pinned: pinned, short: short) }
        }
        // 9.0 (second pass; HIG Sidebars, WWDC25 310 "remove these visual
        // effect views"): no background of AOM's own. The flat wash of the
        // first pass hid the glass macOS draws here.
        .listStyle(.sidebar)
        .aomWindowPart(.sidebar)
        .aomSoftSelection()
        .onChange(of: selected, initial: true) { _, tab in openGroup(of: tab) }
        .modifier(AOMSidebarRailLabels(rail: rail))
        // The smallest window takes macOS's small sidebar rows, unless the
        // person chose Large; elsewhere their own size stands. (The list's
        // minimum row height alone is ignored below the system's row.)
        .environment(\.defaultMinListRowHeight, short ? AOMSize.sidebarRowShort : AOMSize.sidebarRow)
        .transformEnvironment(\.sidebarRowSize) { if short { $0 = .small } }
        // At rest the first group clears the bar over it; touching it, macOS
        // draws the line of a list that is scrolled under. (Inside the bar:
        // set after it, the margin has no effect.)
        .contentMargins(.top, AOMSpace.x1, for: .scrollContent)
        .aomSidebarBar(edge: .top) {
            Group {
                if rail {
                    VStack(spacing: AOMSpace.x1) {
                        railToggle
                        AOMSidebarLauncher(keys: paletteKeys, iconOnly: true)
                    }
                } else {
                    AOMSidebarLauncher(keys: paletteKeys)
                }
            }
            .padding(.horizontal, rail ? 0 : AOMSpace.rowInset)
            .padding(.bottom, AOMSpace.x2)
        }
        .contentMargins(.bottom, AOMSpace.x2, for: .scrollContent)
        .aomSidebarBar(edge: .bottom, spacing: AOMSpace.x2) {
            if rail {
                VStack(spacing: AOMSpace.x1) {
                    AOMContextSwitcher(rail: true)
                    settingsButton
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, AOMSpace.x2)
            } else {
                sidebarFooter(pinned: pinned, short: short)
            }
        }
        .accessibilityElement(children: .contain)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("sidebar.groups", ["groups": routes.sections.map(\.id.rawValue), "rail": rail,
                                              "collapsed": collapsedRaw])
#endif
    }

    private var settingsButton: some View {
        AOMIconButton("gearshape", label: "Settings") { openSettings() }
        .help("Settings (⌘,)")
        .aomCoachAnchor("shell.settings")
    }

    /// One row: whether AOM is on, then the context, More and Settings. The
    /// first pass had two rows, three unlabelled circles and a cut-off name.
    private func sidebarFooter(pinned: [AOMMainTab], short: Bool) -> some View {
        HStack(spacing: AOMSpace.x0_5) {
            engineSwitch
            Spacer(minLength: AOMSpace.x1)
            AOMContextSwitcher()
            moreMenu(pinned)
            settingsButton
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x2)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("sidebar.footer", ["compact": short])
#endif
    }

    /// Favorites, the icon rail and the setup guide: rarely used, so behind
    /// one button instead of three.
    private func moreMenu(_ pinned: [AOMMainTab]) -> some View {
        AOMIconMenu(label: "Sidebar Options", help: "Favorites, icon sidebar, sidebar content and the setup guide") {
            Menu("Favorites (\(pinned.count) of \(AOMSidebarFavorites.limit))") { favoriteChoices(pinned) }
            Button("Icon Sidebar") { withAnimation(AOMMotion.panelCurve) { rail.toggle() } }
            Toggle("Show Content in Sidebar", isOn: $showsContent)
            Divider()
            Button("Setup Guide") { AOMGuideRequest.shared.show() }
        }
        .aomCoachAnchor("home.setupGuide")
    }

    private var engineSwitch: some View {
        Toggle(isOn: Binding(get: { engineOn }, set: { on in
            if on != appState.globalEnabled { appState.toggleGlobalEnabled() }
        })) {
            Text(engineOn ? "AOM is on" : "Paused").font(AOMFont.callout.weight(.medium))
        }
        .toggleStyle(.switch).controlSize(.mini).fixedSize()
        .accessibilityLabel("AOM automation engine")
        .help(engineOn ? "Pause gestures, shortcuts and automations" : "Resume AOM")
        .aomCoachAnchor("shell.pause")
    }

    /// Every page has the same way into Favorites. It used to require
    /// discovering a secondary click on the right page first.
    @ViewBuilder
    private func favoriteChoices(_ favorites: [AOMMainTab]) -> some View {
        if favorites.count >= AOMSidebarFavorites.limit {
            Text("Uncheck a favorite to add another.")
        }
        ForEach(AOMFeatureGroup.allCases) { group in
            Section(group.title) {
                ForEach(group.tabs.filter { $0 != .home }, id: \.self) { tab in
                    Toggle(tab.title, isOn: Binding(get: { favorites.contains(tab) }, set: { pinned in
                        favoritesRaw = AOMSidebarFavorites.updating(favoritesRaw, tab: tab, pinned: pinned)
                    }))
                    .disabled(!favorites.contains(tab) && favorites.count >= AOMSidebarFavorites.limit)
                }
            }
        }
    }

    @ViewBuilder
    private func statusBadge(for tab: AOMMainTab) -> some View {
        switch tab {
        case .home: AOMWorkspaceSidebarBadge { AOMSidebarValue(tab: tab) }
        case .gestures:
            if !engineOn { AOMSidebarStatusBadge(text: "Paused", tone: .neutral) }
        case .capture: AOMLiveSidebarBadge(.recording) { AOMSidebarValue(tab: tab) }
        case .clipboard:
            if engineOn { AOMLiveSidebarBadge(.clipboard) { AOMSidebarValue(tab: tab) } }
            else { AOMSidebarStatusBadge(text: "Paused").accessibilityLabel("History paused with AOM") }
        case .audio: AOMLiveSidebarBadge(.audio) { AOMSidebarValue(tab: tab) }
        case .folderRules, .textActions, .files, .focus:
            if let module = AOMModule(tab: tab), let status = AOMModuleStatusBoard.status(for: module) {
                AOMModuleSidebarBadge(status: status) { AOMSidebarValue(tab: tab) }
            }
        case .tools: AOMSidebarValue(tab: tab)
        default: EmptyView()
        }
    }

    /// The row's context menu (design-3.4.0 b.4): open, the module's own
    /// switch as a checked item, and whether Workspace shows its tile.
    @ViewBuilder
    private func rowMenu(_ tab: AOMMainTab, pinned: [AOMMainTab]) -> some View {
        Button("Open \(tab.title)") { appState.selectedMainTab = tab }
        switch tab {
        case .gestures:
            Toggle("Automation", isOn: Binding(get: { engineOn },
                                               set: { if $0 != appState.globalEnabled { appState.toggleGlobalEnabled() } }))
        case .snapping:
            Toggle("Drag to Snap", isOn: Binding(get: { snappingOn },
                                                 set: { appState.setSnappingEnabled($0) }))
                .disabled(!engineOn)
        case .clipboard:
            let store = ClipboardStore.shared
            if !store.settings.enabled {
                Button("Clipboard History Settings…") { AOMSettingsLink.open(.clipboard) }
            } else {
                Toggle(engineOn ? "Collect Clipboard History" : "History Paused with AOM", isOn: Binding(
                    get: { engineOn && store.settings.enabled && !store.paused },
                    set: { collect in
                        WorkspaceHistoryState.setCollection(collect, in: store, engineOn: appState.globalEnabled)
                    }))
                    .disabled(!WorkspaceHistoryState.current(store).allowsCollection(store.paused, engineOn: engineOn))
            }
        case .audio:
            if AppAudioMixerService.shared.isSupported {
                Toggle("App Mixing", isOn: Binding(get: { AppAudioMixerService.shared.soundEnabled },
                                                  set: { AppAudioMixerService.shared.soundEnabled = $0 }))
            }
        case .folderRules, .textActions, .files, .focus:
            if let module = AOMModule(tab: tab), let status = AOMModuleStatusBoard.status(for: module),
               status.isOn != nil, let setOn = status.setOn {
                Toggle(module.title, isOn: Binding(get: { status.isOn ?? false }, set: { setOn($0) }))
            }
        case .insights:
            // A pinned page is always in Favorites. This preference only
            // controls whether Activity stays visible after it is unpinned.
            Toggle(pinned.contains(.insights) ? "Keep in Sidebar After Unpinning" : "Keep in Sidebar",
                   isOn: $showsActivity)
        default:
            EmptyView()
        }
        if tab != .home {
            Divider()
            if let index = pinned.firstIndex(of: tab) {
                Button("Remove from Favorites") {
                    favoritesRaw = AOMSidebarFavorites.updating(favoritesRaw, tab: tab, pinned: false)
                }
                if index > 0 {
                    Button("Move Up") {
                        favoritesRaw = AOMSidebarFavorites.moving(favoritesRaw, expected: pinned,
                                                                 from: IndexSet(integer: index), to: index - 1)
                    }
                }
                if index < pinned.count - 1 {
                    Button("Move Down") {
                        favoritesRaw = AOMSidebarFavorites.moving(favoritesRaw, expected: pinned,
                                                                 from: IndexSet(integer: index), to: index + 2)
                    }
                }
            } else {
                Button(pinned.count >= AOMSidebarFavorites.limit ? "Favorites Full (\(AOMSidebarFavorites.limit))" : "Add to Favorites") {
                    favoritesRaw = AOMSidebarFavorites.updating(favoritesRaw, tab: tab, pinned: true)
                }
                .disabled(pinned.count >= AOMSidebarFavorites.limit)
            }
        }
    }

    private func navigationItem(_ tab: AOMMainTab, pinned: [AOMMainTab], short: Bool) -> some View {
        let shortcut = AOMSidebarRoutes.shortcuts[tab]
        let hint = shortcut.map { "\(tab.subtitle) (\($0))" } ?? tab.subtitle
        return Label {
            AOMSidebarRowTitle(title: tab.title, selected: selected == tab, shortcut: shortcut, short: short) {
                statusBadge(for: tab)
            }
        } icon: {
            // The tool's icon tile, as System Settings lists its panes; macOS
            // 27 brought colour back to sidebar icons (N015, N019).
            // The smallest window has room for all thirteen pages only with
            // macOS's small icon: a row is its icon and the list's margins.
            // 9.4: or what the tool last held (`AOMSidebarTile`).
            AOMSidebarTile(tab: tab, size: short ? AOMIcon.row : AOMIcon.sidebarTile)
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .background {
            // The minimum-size check measures the sidebar's last row (9.0: System Tools).
            if tab == AOMMainTab.displayOrder.last, AOMPreviewSection.enabled {
                AOMPreviewSection(name: "sidebar.last", facts: ["selected": selected == tab])
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
#endif
        .tag(tab)
        .aomRowPlate(selected == tab, tint: tab.identity.tint)
        .help("\(tab.title) · \(hint)")
        .accessibilityHint(Text(hint))
        .contextMenu { rowMenu(tab, pinned: pinned) }
    }
}

/// Pure: which groups of the sidebar are folded. Choosing a page of a folded
/// group opens the group, so its row can be seen; the person can fold it
/// again. 9.2 (re-review 15-31): the group of the selected page stayed open
/// whatever its button was told.
struct AOMSidebarFolding: Equatable {
    private var folded: Set<AOMFeatureGroup>
    /// A folded group that is open for the page chosen in it.
    private(set) var opened: AOMFeatureGroup?

    /// The groups' raw values, comma-separated, as they are stored.
    init(raw: String, opened: AOMFeatureGroup? = nil) {
        folded = Set(raw.split(separator: ",").compactMap { AOMFeatureGroup(rawValue: String($0)) })
        self.opened = opened
    }

    var raw: String { AOMFeatureGroup.allCases.filter(folded.contains).map(\.rawValue).joined(separator: ",") }

    func isOpen(_ group: AOMFeatureGroup) -> Bool { !folded.contains(group) || opened == group }

    mutating func set(_ group: AOMFeatureGroup, open: Bool) {
        if open { folded.remove(group) } else { folded.insert(group) }
        if opened == group { opened = nil }
    }

    /// The page chosen now is in `group`; nil when it is among the favorites.
    mutating func show(_ group: AOMFeatureGroup?) {
        opened = group.flatMap { folded.contains($0) ? $0 : nil }
    }
}

/// 9.0-d: the icon rail draws each row's glyph alone, centred.
private struct AOMSidebarRailLabels: ViewModifier {
    let rail: Bool

    func body(content: Content) -> some View {
        if rail { content.labelStyle(.iconOnly) } else { content }
    }
}

private extension View {
    @ViewBuilder
    func aomSidebarBar<Bar: View>(edge: VerticalEdge, spacing: CGFloat = 0,
                                  @ViewBuilder _ bar: () -> Bar) -> some View {
        if #available(macOS 26.0, *) {
            safeAreaBar(edge: edge, spacing: spacing, content: bar)
        } else {
            safeAreaInset(edge: edge, spacing: spacing, content: bar)
        }
    }
}

/// Decode the user's routes once for rows, context menus and the editor.
/// A favorite leaves its original section. Hiding Activity never masks an
/// active selection, nor does reordering change the View menu's shortcuts.
struct AOMSidebarRoutes {
    struct Group: Identifiable {
        let id: AOMFeatureGroup
        let tabs: [AOMMainTab]
    }

    static let launcherSymbol = "command.square"

    /// Outline resolution consults AppKit for symbol availability. System
    /// symbols don't change with the selected page, appearance or shortcuts.
    private static let symbols = Dictionary(uniqueKeysWithValues: AOMMainTab.allCases.map {
        ($0, $0.identity.outlineSymbol)
    })

    static func symbol(for tab: AOMMainTab) -> String { symbols[tab] ?? tab.identity.outlineSymbol }

    static let shortcuts: [AOMMainTab: String] = {
        var result: [AOMMainTab: String] = [:]
        for tab in AOMMainTab.allCases { result[tab] = tab.pageShortcutLabel }
        return result
    }()

    let favorites: [AOMMainTab]
    let sections: [Group]

    init(raw: String, showsActivity: Bool, selected: AOMMainTab) {
        let pinned = AOMSidebarFavorites.decode(raw)
        favorites = pinned
        sections = AOMFeatureGroup.allCases.compactMap { group in
            let tabs = group.tabs.filter {
                !pinned.contains($0) && ($0 != .insights || showsActivity || selected == .insights)
            }
            return tabs.isEmpty ? nil : Group(id: group, tabs: tabs)
        }
    }
}

private struct AOMSidebarRowTitle<Badge: View>: View {
    let title: String
    let selected: Bool
    let shortcut: String?
    /// The smallest window's row: macOS would set its text in 11 pt.
    let short: Bool
    @ViewBuilder var badge: Badge
    @State private var hovering = false
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        HStack(spacing: AOMSpace.x1) {
            Text(title)
                .font(short ? AOMFont.body : nil)
                .foregroundStyle(prominence == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(AOMColor.text))
                .fontWeight(selected ? .semibold : .regular)
                .lineLimit(1)
                .frame(height: short ? AOMSize.sidebarRowShort - AOMSpace.x2 : nil)
                .layoutPriority(1)
            Spacer(minLength: 0)
            badge
            if let shortcut, selected || hovering {
                ViewThatFits(in: .horizontal) {
                    Text(shortcut)
                        .font(AOMFont.callout)
                        .foregroundStyle(prominence == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(AOMColor.textGuide))
                        .fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
                .layoutPriority(-1)
                .accessibilityHidden(true)
            }
        }
        .padding(.leading, AOMSpace.x1)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

// MARK: - Navigation history

/// Back and Forward in the toolbar. Only these two buttons observe the
/// history, so recording a page change redraws them, not the shell. They
/// also follow the selected page, which keeps the Back/Forward help current.
private struct AOMHistoryButtons: View {
    let appState: AppState
    @ObservedObject private var history = AOMNavigationHistory.shared
    @ObservedObject private var navigation: AOMNavigation

    init(appState: AppState) {
        self.appState = appState
        navigation = appState.navigation
    }

    var body: some View {
        // Availability can stay true through many visits. Observe page changes
        // here so both the next target and the spoken hint stay current.
        let page = navigation.selected.title
        Button { history.goBack(appState) } label: {
            Label("Back", systemImage: "chevron.left").labelStyle(.iconOnly)
        }
        .disabled(!history.canGoBack)
        .accessibilityHint(history.backTarget.map { "From \(page) to \($0.title)" } ?? "")
        .help(history.backTarget.map { "Back to \($0.title) (⌘[). Right-click for earlier pages." } ?? "Back (⌘[)")
        .contextMenu { AOMHistoryPaths(appState: appState, direction: .back) }
        Button { history.goForward(appState) } label: {
            Label("Forward", systemImage: "chevron.right").labelStyle(.iconOnly)
        }
        .disabled(!history.canGoForward)
        .accessibilityHint(history.forwardTarget.map { "From \(page) to \($0.title)" } ?? "")
        .help(history.forwardTarget.map { "Forward to \($0.title) (⌘]). Right-click for later pages." } ?? "Forward (⌘])")
        .contextMenu { AOMHistoryPaths(appState: appState, direction: .forward) }
    }
}

/// Back and Forward through the pages (Finder's Go menu, System Settings'
/// View menu): every page change is recorded, at most 50, and ⌘[ / ⌘] and
/// the toolbar chevrons walk it. A change made by Back or Forward itself is
/// not recorded again.
///
/// Only `canGoBack` and `canGoForward` are published, and only when they
/// change, so recording an ordinary page change publishes nothing.
@MainActor
final class AOMNavigationHistory: ObservableObject {
    static let shared = AOMNavigationHistory()
    static let limit = 50

    private(set) var backStack: [AOMMainTab] = [] { didSet { publishAvailability() } }
    private(set) var forwardStack: [AOMMainTab] = [] { didSet { publishAvailability() } }
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    /// The page Back or Forward is about to select.
    private var pending: AOMMainTab?
    private var visit: UInt64 = 0

    var backTarget: AOMMainTab? { backStack.last }
    var forwardTarget: AOMMainTab? { forwardStack.last }

    private func publishAvailability() {
        if canGoBack == backStack.isEmpty { canGoBack = !backStack.isEmpty }
        if canGoForward == forwardStack.isEmpty { canGoForward = !forwardStack.isEmpty }
    }

    /// Called for every page change.
    func record(from old: AOMMainTab, to new: AOMMainTab) {
        guard old != new else { return }
        visit &+= 1
        if pending == new {
            pending = nil
            return
        }
        pending = nil
        var back = backStack
        back.append(old)
        if back.count > Self.limit { back.removeFirst(back.count - Self.limit) }
        backStack = back
        if !forwardStack.isEmpty { forwardStack.removeAll() }
    }

    /// The next page change to `tab` is not a visit (launch restore).
    func skipRecording(_ tab: AOMMainTab) { pending = tab }

    /// Pops the page Back goes to; the caller selects it.
    func back(from current: AOMMainTab) -> AOMMainTab? {
        guard let target = backStack.popLast() else { return nil }
        forwardStack.append(current)
        pending = target
        return target
    }

    func forward(from current: AOMMainTab) -> AOMMainTab? {
        guard let target = forwardStack.popLast() else { return nil }
        backStack.append(current)
        pending = target
        return target
    }

    enum Direction { case back, forward }

    struct Destination: Identifiable {
        let id: AOMMainTab
        fileprivate let source: AOMMainTab
        fileprivate let direction: Direction
        fileprivate let visit: UInt64
    }

    /// One entry per destination, nearest visit first. Do not flatten or
    /// deduplicate the underlying trail: Forward must retrace every step.
    func destinations(from source: AOMMainTab, direction: Direction) -> [Destination] {
        var seen: Set<AOMMainTab> = [source]
        let path = direction == .back ? backStack : forwardStack
        return path.reversed().compactMap { tab in
            guard seen.insert(tab).inserted else { return nil }
            return Destination(id: tab, source: source, direction: direction, visit: visit)
        }
    }

    /// A menu may outlive a visit, even if the current page looks identical.
    /// Transfer the skipped entries without rendering any intermediate page.
    @discardableResult
    func jump(_ destination: Destination, in appState: AppState) -> Bool {
        let current = appState.selectedMainTab
        guard pending == nil, destination.visit == visit, current == destination.source,
              current != destination.id else { return false }
        let goingBack = destination.direction == .back
        let path = goingBack ? backStack : forwardStack
        guard let index = path.lastIndex(of: destination.id) else { return false }
        let skipped = [current] + Array(path.dropFirst(index + 1).reversed())
        let rest = Array(path.prefix(index))
        if goingBack {
            backStack = rest
            forwardStack += skipped
        } else {
            forwardStack = rest
            backStack += skipped
        }
        pending = destination.id
        appState.selectedMainTab = destination.id
        return true
    }

    func goBack(_ appState: AppState) {
        if let target = back(from: appState.selectedMainTab) { appState.selectedMainTab = target }
    }

    func goForward(_ appState: AppState) {
        if let target = forward(from: appState.selectedMainTab) { appState.selectedMainTab = target }
    }
}

/// View ▸ Back and Forward. Its own view, so the App's scene body does not
/// observe the history.
/// 7.21: the window root that applies the chosen highlight colour; the one
/// place that follows it (the App body no longer does).
struct AOMAccentRoot<Content: View>: View {
    @ObservedObject private var shell: AOMShellModel
    private let content: () -> Content

    init(appState: AppState, @ViewBuilder content: @escaping () -> Content) {
        shell = appState.shell
        self.content = content
    }

    var body: some View {
        content()
            .accentColor(shell.accent.color)
            .tint(shell.accent.color)
            .environment(\.themeColor, shell.accent.color)
            // For the small views that show whether AOM is on, or the color.
            .environmentObject(shell)
    }
}

/// The little of AppState that a window's frame shows, republished only when
/// it changes. 9.2 (re-review 15-9): the main window, its shell and the
/// highlight color observed all of AppState, so each letter typed into an
/// automation's name built them again, and looked for the launcher's shortcut
/// in the whole table of shortcuts.
@MainActor
final class AOMShellModel: ObservableObject {
    @Published private(set) var accent: AccentColorChoice
    @Published private(set) var engineOn: Bool
    @Published private(set) var snappingOn: Bool
    private weak var appState: AppState?

    init(of appState: AppState) {
        self.appState = appState
        accent = appState.accentColorChoice
        engineOn = appState.globalEnabled
        snappingOn = appState.currentPreset.snappingEnabled
        appState.$accentColorChoice.removeDuplicates().assign(to: &$accent)
        appState.$globalEnabled.removeDuplicates().assign(to: &$engineOn)
        appState.$currentPreset.map(\.snappingEnabled).removeDuplicates().assign(to: &$snappingOn)
        AOMPaletteShortcutModel.shared.follow(appState)
    }

    func choose(_ accent: AccentColorChoice) { appState?.chooseAccent(accent) }

    /// Turns AOM on again; nothing for one that is on.
    func resume() {
        if let appState, !appState.globalEnabled { appState.toggleGlobalEnabled() }
    }
}

/// View › Search…, whose key follows the launcher shortcut. It observes only
/// the resolved shortcut, so the menu is rebuilt when that changes and not on
/// every AppState change.
struct AOMSearchMenuItem: View {
    let showLauncher: () -> Void
    let showPreview: () -> Void
    @ObservedObject private var palette = AOMPaletteShortcutModel.shared

    /// Search is a panel command, not a page visit. Never order the main
    /// window forward behind it, even when Settings is the only window left.
    /// Only isolated snapshots use MainWindow's in-place palette.
    func open(isPreview: Bool = PresetManager.isUIPreview) {
        if isPreview { showPreview() } else { showLauncher() }
    }

    var body: some View {
        let keys = AOMPaletteShortcut.keyEquivalent(palette.shortcut)
        Button("Search…") { open() }
            .keyboardShortcut(keys.0, modifiers: keys.1)
    }
}

/// The resolved launcher shortcut, republished only when it changes.
@MainActor
final class AOMPaletteShortcutModel: ObservableObject {
    static let shared = AOMPaletteShortcutModel()
    @Published private(set) var shortcut: KeyboardShortcut = AOMPaletteShortcut.candidates[0]
    private var subscriptions: [AnyCancellable] = []

    /// The key steps aside for an automation's, a capture's and a clipboard
    /// command's. 9.2 (re-review 15-24): only the automations were followed,
    /// so the menu kept a key that a changed capture shortcut had taken.
    func follow(_ appState: AppState) {
        guard subscriptions.isEmpty else { return }
        update(appState.currentPreset)
        appState.$currentPreset
            .receive(on: DispatchQueue.main)
            .sink { [weak self] preset in self?.update(preset) }
            .store(in: &subscriptions)
        for name in [ClipboardShortcuts.didChange, CaptureShortcuts.didChange] {
            NotificationCenter.default.publisher(for: name)
                .receive(on: DispatchQueue.main)
                .sink { [weak self, weak appState] _ in if let appState { self?.update(appState.currentPreset) } }
                .store(in: &subscriptions)
        }
    }

    func update(_ preset: Preset) {
        let resolved = AOMPaletteShortcut.current(preset)
        if resolved != shortcut { shortcut = resolved }
    }
}

/// Track selection in the menu leaf only; normal visits do not publish
/// on the history object if Back/Forward availability is unchanged.
private struct AOMHistoryPaths: View {
    let appState: AppState
    let direction: AOMNavigationHistory.Direction
    var afterJump: (() -> Void)? = nil
    @ObservedObject private var navigation = AOMNavigation.shared

    var body: some View {
        let history = AOMNavigationHistory.shared
        ForEach(history.destinations(from: navigation.selected, direction: direction)) { destination in
            Button {
                if history.jump(destination, in: appState) { afterJump?() }
            } label: {
                Label(destination.id.title, systemImage: AOMSidebarRoutes.symbol(for: destination.id))
            }
        }
    }
}

struct AOMHistoryMenuItems: View {
    let appState: AppState
    let showMainWindow: () -> Void
    @ObservedObject private var history = AOMNavigationHistory.shared

    var body: some View {
        // 8.12.1: ⌘[ ⌘] meant for the app under a Quick Access card no longer
        // raise the main window (AOMOverlayActivation.mainWindowMenuCommandAllowed).
        Button("Back") {
            guard AOMOverlayActivation.mainWindowMenuCommandAllowed() else { return }
            showMainWindow()
            history.goBack(appState)
        }
        .keyboardShortcut("[", modifiers: .command)
        .disabled(!history.canGoBack)
        Button("Forward") {
            guard AOMOverlayActivation.mainWindowMenuCommandAllowed() else { return }
            showMainWindow()
            history.goForward(appState)
        }
        .keyboardShortcut("]", modifiers: .command)
        .disabled(!history.canGoForward)
        Menu("Page History") {
            if history.canGoBack {
                Section("Back") { AOMHistoryPaths(appState: appState, direction: .back, afterJump: showMainWindow) }
            }
            if history.canGoForward {
                Section("Forward") { AOMHistoryPaths(appState: appState, direction: .forward, afterJump: showMainWindow) }
            }
        }
        .disabled(!history.canGoBack && !history.canGoForward)
    }
}

/// A command, not a second imitation search field. The registered launcher
/// shortcut is shown whenever it fits; help includes it at every width.
private struct AOMSidebarLauncher: View {
    let keys: String
    /// 9.0-d: the icon rail shows the launcher's glyph alone.
    var iconOnly = false
    @State private var hovering = false

    var body: some View {
        if iconOnly {
            Button { AOMLauncherController.shared.show() } label: {
                Label("Launcher", systemImage: "magnifyingglass").labelStyle(.iconOnly)
                    .frame(width: AOMSpace.x8, height: AOMSpace.x8).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("Search apps, commands and settings (\(keys))")
            .accessibilityLabel("Open the launcher")
        } else {
            full
        }
    }

    /// A search field's look (System Settings keeps its own here): the whole
    /// width, the magnifying glass, the word and the keys that open it.
    private var full: some View {
        Button { AOMLauncherController.shared.show() } label: {
            HStack(spacing: AOMSpace.x1 + AOMSpace.x0_5) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                Text("Search").foregroundStyle(.aomGuide).lineLimit(1)
                Spacer(minLength: 0)
                Text(keys).font(AOMFont.callout).foregroundStyle(.aomGuide).lineLimit(1).accessibilityHidden(true)
            }
            .padding(.horizontal, AOMSpace.x3)
            .frame(height: AOMSpace.x8)
            .background(AOMFill.page(hovering ? .raised : .rest), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(LauncherChipPressStyle())
        .onHover { hovering = $0 }
        .aomAnimation(.hover, value: hovering)
        .help("Search apps, commands and settings (\(keys))")
        .accessibilityLabel("Open the launcher")
        .aomCoachAnchor("shell.launcher")
        .accessibilityHint("Shortcut \(keys)")
    }
}

/// A page's one-line context under the toolbar title ("All Apps · 3 of 5
/// on"). Pages set it with `aomToolbarSubtitle(_:)`; the shell
/// (`AOMShellTitle`) draws the selected page's as the window subtitle.
extension View {
    func aomToolbarSubtitle(_ subtitle: String) -> some View {
        aomToolbarSubtitle(subtitle, id: nil)
    }

    func aomToolbarSubtitle(_ subtitle: String, id: AOMHeaderContentID?) -> some View {
        modifier(AOMToolbarSubtitle(subtitle: subtitle))
            .environment(\.aomToolbarSubtitleID, subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : id)
    }
}

private struct AOMToolbarSubtitleIDKey: EnvironmentKey {
    static let defaultValue: AOMHeaderContentID? = nil
}

extension EnvironmentValues {
    var aomToolbarSubtitleID: AOMHeaderContentID? {
        get { self[AOMToolbarSubtitleIDKey.self] }
        set { self[AOMToolbarSubtitleIDKey.self] = newValue }
    }
}

private struct AOMToolbarSubtitle: ViewModifier {
    let subtitle: String
    @Environment(\.aomPageTab) private var tab

    func body(content: Content) -> some View {
        content
            .onAppear { publish() }
            .onChange(of: subtitle) { _, _ in publish() }
    }

    private func publish() {
        guard let tab else { return }
        // Outside the view update that produced it.
        let text = subtitle
        DispatchQueue.main.async { AOMToolbarSubtitles.shared.set(text, for: tab) }
    }
}

// MARK: - Menu commands for the shell

/// What the main window offers to the menu bar: the master switch and the
/// diagnostics drawer. Published by `MainWindow` as a focused scene value and
/// read by `AOMShellCommandMenus` (inside `TriggerEditorCommands`, which the
/// app already installs).
struct AOMShellCommandActions {
    var engineOn: Bool
    var toggleEngine: () -> Void
    var showLog: Bool
    var setShowLog: (Bool) -> Void
    var showTouchVisualizer: Bool
    var setShowTouchVisualizer: (Bool) -> Void
}

private struct AOMShellCommandsKey: FocusedValueKey { typealias Value = AOMShellCommandActions }

extension FocusedValues {
    var aomShellCommands: AOMShellCommandActions? {
        get { self[AOMShellCommandsKey.self] }
        set { self[AOMShellCommandsKey.self] = newValue }
    }
}

/// Controls › Pause AOM / Resume AOM, and Window › Diagnostics Console and
/// Touch Visualizer (these moved out of the sidebar footer).
struct AOMShellCommandMenus: Commands {
    @FocusedValue(\.aomShellCommands) private var shell
    @AppStorage(AOMListRows.key) private var compactRows = false
    @AppStorage(AOMSidebarDensity.key) private var compactSidebar = false
    @AppStorage(AOMSidebarDensity.railKey) private var railSidebar = false
    @AppStorage(AOMSidebarContent.key) private var sidebarContent = true

    var body: some Commands {
        CommandGroup(after: .sidebar) {
            Toggle("Compact Sidebar", isOn: $compactSidebar)
            Picker("List Rows", selection: $compactRows) {
                Text("Comfortable").tag(false)
                Text("Compact").tag(true)
            }
            Toggle("Show Content in Sidebar", isOn: $sidebarContent)
            // 9.2 (re-review 15-32): a key of the menu, as macOS shows keys,
            // where the title spelled it out. Only while the main window is in
            // front. 9.3 (U2): with ⌥, as ⌘S saves what is chosen in every
            // window, in this one too.
            Toggle("Icon Sidebar", isOn: Binding(get: { railSidebar }, set: { on in
                guard AOMOverlayActivation.mainWindowMenuCommandAllowed() else { return }
                withAnimation(AOMMotion.panelCurve) { railSidebar = on }
            }))
            .keyboardShortcut(shell == nil ? nil : SwiftUI.KeyboardShortcut("s", modifiers: [.command, .option]))
            // 9.3 (U8): from the sidebar to the list, the inspector and the bar.
            Button("Next Part of the Window") { AOMWindowParts.move(in: NSApp.keyWindow) }
                .keyboardShortcut(KeyEquivalent("\u{F709}"), modifiers: [])
                .disabled(shell == nil)
            Button("Previous Part of the Window") { AOMWindowParts.move(in: NSApp.keyWindow, backwards: true) }
                .keyboardShortcut(KeyEquivalent("\u{F709}"), modifiers: .shift)
                .disabled(shell == nil)
        }
        CommandMenu("Controls") {
            Button(shell?.engineOn == false ? "Resume AOM" : "Pause AOM") { shell?.toggleEngine() }
                .disabled(shell == nil)
        }
        CommandGroup(after: .windowArrangement) {
            Divider()
            Toggle(AOMDiagnosticsNames.console, isOn: Binding(get: { shell?.showLog ?? false },
                                                              set: { shell?.setShowLog($0) }))
                .disabled(shell == nil)
            Toggle(AOMDiagnosticsNames.touchVisualizer, isOn: Binding(get: { shell?.showTouchVisualizer ?? false },
                                                                      set: { shell?.setShowTouchVisualizer($0) }))
                .disabled(shell == nil)
        }
    }
}

/// Workbench 2 (D08): the sidebar's two widths.
enum AOMSidebarDensity {
    static let key = "AOMSidebarCompact"
    /// 9.0-d: the icon rail (⌥⌘S) and the folded groups.
    static let railKey = "AOMSidebarRail"
    static let collapsedKey = "AOMSidebarCollapsed"
    static func minimum(compact: Bool) -> CGFloat { compact ? AOMSize.sidebarCompactMin : AOMSize.sidebarMin }
    static func ideal(compact: Bool) -> CGFloat { compact ? AOMSize.sidebarCompactIdeal : AOMSize.sidebarIdeal }
}

/// Workbench 2 (D01): one set of names for the diagnostics drawer, shared by
/// the toolbar menu, the Window menu and their accessibility labels, and kept
/// apart from "Inspector" (a page's panel for the selected item).
enum AOMDiagnosticsNames {
    static let menu = "Diagnostics"
    static let close = "Close Diagnostics"
    static let console = "Diagnostics Console"
    static let touchVisualizer = "Touch Visualizer"
}

// MARK: - Command palette shortcut

/// The palette's key equivalent. ⌘K unless an enabled automation or a global
/// capture/clipboard shortcut already owns it — those fire before the menu
/// bar sees the key — then the first free alternative.
enum AOMPaletteShortcut {
    static let candidates: [KeyboardShortcut] = [
        KeyboardShortcut(keyCode: 40, modifiers: [.command]),
        KeyboardShortcut(keyCode: 40, modifiers: [.command, .shift]),
        KeyboardShortcut(keyCode: 40, modifiers: [.command, .option]),
        KeyboardShortcut(keyCode: 35, modifiers: [.command, .shift])
    ]

    static func resolve(taken: Set<KeyboardShortcut>) -> KeyboardShortcut {
        candidates.first { !taken.contains($0) } ?? candidates[0]
    }

    @MainActor
    static func current(_ preset: Preset) -> KeyboardShortcut {
        var taken = Set(preset.triggers.compactMap { trigger -> KeyboardShortcut? in
            guard trigger.isEnabled, case .keyboardShortcut(let shortcut) = trigger.input else { return nil }
            return shortcut
        })
        for command in ClipboardShortcuts.Command.allCases {
            if let shortcut = ClipboardShortcuts.shared.shortcut(for: command) { taken.insert(shortcut) }
        }
        for action in CaptureShortcutAction.allCases {
            if let shortcut = CaptureShortcuts.shared.shortcut(for: action) { taken.insert(shortcut) }
        }
        return resolve(taken: taken)
    }

    /// The SwiftUI key equivalent for a candidate (letters only).
    static func keyEquivalent(_ shortcut: KeyboardShortcut) -> (KeyEquivalent, EventModifiers) {
        let key: KeyEquivalent = shortcut.keyCode == 35 ? "p" : "k"
        var modifiers: EventModifiers = []
        if shortcut.modifiers.contains(.command) { modifiers.insert(.command) }
        if shortcut.modifiers.contains(.shift) { modifiers.insert(.shift) }
        if shortcut.modifiers.contains(.option) { modifiers.insert(.option) }
        if shortcut.modifiers.contains(.control) { modifiers.insert(.control) }
        return (key, modifiers)
    }
}

// MARK: - Sidebar badges

// Only the small status badge observes the state flags it displays.
// Recording ticks, clipboard entries and mixer levels never reach it.

/// State and warnings are readable words, with a glyph as a second cue
/// when needed. Selected ink comes from the native list, including inactive.
private struct AOMSidebarStatusBadge: View {
    let text: String
    var tone: AOMTone = .neutral
    var symbol: String?
    @Environment(\.backgroundProminence) private var prominence

    private var warning: Bool { tone == .warning || tone == .recording || tone == .danger }

    var body: some View {
        HStack(spacing: AOMSpace.x0_5) {
            if let symbol { Image(systemName: symbol).imageScale(.small) }
            Text(text).monospacedDigit()
        }
        .font(AOMFont.caption.weight(warning ? .semibold : .regular))
        .foregroundStyle(prominence == .increased || warning ? AnyShapeStyle(.primary) : AnyShapeStyle(AOMColor.textGuide))
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

/// Workspace: the number of problems that need fixing now (missing
/// permissions), polled like the Workspace hero does.
private struct AOMWorkspaceSidebarBadge<Value: View>: View {
    @ObservedObject private var access = AOMAccessWatch.shared
    @ViewBuilder let value: Value

    var body: some View {
        let missing = access.missing.count
        HStack(spacing: 0) {
            if missing > 0 {
                AOMSidebarStatusBadge(text: "\(missing)", tone: .warning, symbol: "exclamationmark.triangle.fill")
                    .accessibilityLabel("\(missing) to fix")
                    .help(missing == 1 ? "1 permission needs your attention" : "\(missing) permissions need your attention")
            } else {
                value
            }
        }
        // 7.12: only while the window is on screen. A hidden main window kept
        // asking tccd twice every 5 s for as long as AOM ran.
        .aomVisibleTask { await AOMAccessWatch.shared.follow() }
    }
}

/// A Productivity module: ⚠ while it needs something (its `attention`), and
/// otherwise the value of its row, if it has one.
private struct AOMModuleSidebarBadge<Value: View>: View {
    @ObservedObject var status: AOMModuleStatus
    @ViewBuilder let value: Value

    var body: some View {
        if let attention = status.attention, !attention.isEmpty {
            AOMSidebarStatusBadge(text: "1", tone: .warning, symbol: "exclamationmark.triangle.fill")
                .help(attention)
                .accessibilityLabel("Needs attention: \(attention)")
        } else {
            value
        }
    }
}

struct AOMSidebarSignal: Equatable {
    let text: String
    let detail: String
    var tone: AOMTone = .neutral

    static func recording(active: Bool, paused: Bool) -> Self? {
        guard active else { return nil }
        return Self(text: paused ? "Paused" : "Rec",
                    detail: paused ? "Recording paused" : "Recording screen", tone: .recording)
    }

    static func history(_ state: WorkspaceHistoryState) -> Self? {
        // AOM paused is shown by the parent, without an active subscription.
        switch state.status(engineOn: true) {
        case .historyOff: return Self(text: "History off", detail: "Clipboard History is off in Settings")
        case .paused: return Self(text: "Paused", detail: "Clipboard history paused")
        case .locked where !state.loading:
            return Self(text: "Locked", detail: "Help unlock clipboard history in Clipboard", tone: .warning)
        case .unreadable:
            return Self(text: "Review", detail: "History needs review before copies can be saved", tone: .warning)
        case .pausedWithAOM, .loading, .locked, .saving: return nil
        }
    }

    static func audio(enabled: Bool, bypassed: Bool, processing: Bool, effects: Bool) -> Self? {
        if !enabled { return Self(text: "Mixing off", detail: "App mixing is off") }
        if bypassed { return Self(text: "Direct", detail: "AirPlay bypasses app mixing") }
        if processing { return Self(text: "AirPlay", detail: "Processing AirPlay audio", tone: .success) }
        if effects { return Self(text: "Effects", detail: "Audio effects enabled", tone: .success) }
        return nil
    }
}

private enum AOMSidebarSource { case recording, clipboard, audio }

/// A signal of the tool, or the value of its row while there is none.
private struct AOMLiveSidebarBadge<Value: View>: View {
    @StateObject private var display: WorkspaceValueProjection<AOMSidebarSignal?>
    private let value: Value

    init(_ source: AOMSidebarSource, @ViewBuilder value: () -> Value) {
        _display = StateObject(wrappedValue: Self.projection(source))
        self.value = value()
    }

    private static func projection(_ source: AOMSidebarSource) -> WorkspaceValueProjection<AOMSidebarSignal?> {
        switch source {
        case .recording:
            let recorder = ScreenRecordingService.shared
            return .init(initial: nil, publisher: recorder.$isRecording.combineLatest(recorder.$isPaused)) {
                AOMSidebarSignal.recording(active: $0.0, paused: $0.1)
            }
        case .clipboard:
            return .init(initial: nil, publisher: WorkspaceHistoryState.changes(.shared), project: AOMSidebarSignal.history)
        case .audio:
            let audio = AppAudioMixerService.shared
            let effects = audio.$eqEnabled.combineLatest(audio.$allAppsBoostEnabled)
                .map { $0.0 || $0.1 }.removeDuplicates()
            let flags = audio.$soundEnabled.combineLatest(audio.$airPlayBypassed, audio.$airPlayProcessingActive, effects)
            return .init(initial: nil, publisher: flags) {
                AOMSidebarSignal.audio(enabled: $0.0, bypassed: $0.1, processing: $0.2, effects: $0.3)
            }
        }
    }

    var body: some View {
        if let signal = display.value {
            AOMSidebarStatusBadge(text: signal.text, tone: signal.tone)
                .help(signal.detail)
                .accessibilityLabel(signal.detail)
        } else {
            value
        }
    }
}

/// 7.14 (mock-up M02): the sidebar's Favorites, stored as route raw values.
enum AOMSidebarFavorites {
    static let key = "AOMSidebarFavorites"
    static let limit = 6

    /// Known pages only, Workspace never, no repeats, at most six.
    static func decode(_ raw: String) -> [AOMMainTab] {
        normalized(raw.split(separator: ",").lazy.compactMap { AOMMainTab(rawValue: String($0)) })
    }

    private static func normalized<T: Sequence>(_ tabs: T) -> [AOMMainTab] where T.Element == AOMMainTab {
        var seen = Set<AOMMainTab>()
        var result: [AOMMainTab] = []
        for tab in tabs where tab != .home && seen.insert(tab).inserted {
            result.append(tab)
            if result.count == limit { break }
        }
        return result
    }

    /// A menu or drag can outlive the order its indices refer to.
    static func moving(_ raw: String, expected: [AOMMainTab], from source: IndexSet, to destination: Int) -> String {
        guard decode(raw) == expected, !source.isEmpty, source.allSatisfy({ expected.indices.contains($0) }),
              (0...expected.count).contains(destination) else { return raw }
        var next = expected
        next.move(fromOffsets: source, toOffset: destination)
        return encode(next)
    }

    static func updating(_ raw: String, tab: AOMMainTab, pinned: Bool) -> String {
        let current = decode(raw)
        if pinned {
            return encode(current + [tab])
        }
        return encode(current.filter { $0 != tab })
    }

    static func encode(_ tabs: [AOMMainTab]) -> String {
        normalized(tabs).map(\.rawValue).joined(separator: ",")
    }
}
