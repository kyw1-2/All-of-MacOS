import AOMCore
import AppKit
import SwiftUI
import Combine

/// The navigation layers are owned by SwiftUI: the native split view and
/// toolbar float over the content on macOS 26+. The legacy window backdrop
/// is limited to older macOS; it must not sit behind the new chrome.
struct AOMMainShell<Content: View>: View {
    @EnvironmentObject var appState: AppState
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
    /// D08: View › Compact Sidebar.
    @AppStorage(AOMSidebarDensity.key) private var compactSidebar = false
    @AppStorage(AOMSidebarDensity.railKey) private var railSidebar = false

    init(showingCommandPalette: Binding<Bool>,
         showLog: Binding<Bool>,
         showTouchVisualizer: Binding<Bool>,
         appearance: String,
         @ViewBuilder content: () -> Content) {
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
        let launcherKeys = hotKeys.registeredLauncher?.displayString
            ?? AOMPaletteShortcut.current(appState.currentPreset).displayString
        NavigationSplitView(columnVisibility: columnVisibility) {
            AOMSidebarHost(appState: appState,
                           engineOn: appState.globalEnabled,
                           snappingOn: appState.currentPreset.snappingEnabled,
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
                    DiagnosticDrawerView(showLog: $showLog, showTouchVisualizer: $showTouchVisualizer,
                                         nativeInspector: true)
                        .inspectorColumnWidth(min: AOMSize.drawerWidth.lowerBound, ideal: width,
                                              max: AOMSize.drawerWidth.upperBound)
                }
                .overlay(alignment: .trailing) {
                    if drawerOpen && !roomForInspector {
                        DiagnosticDrawerView(showLog: $showLog, showTouchVisualizer: $showTouchVisualizer)
                            .frame(width: width)
                            .aomElevation(.raised)
                    }
                }
        }
        .onGeometryChange(for: Bool.self, of: { $0.size.width >= AOMSize.drawerSideBySideMinimum }) { fits in
            roomForInspector = fits
        }
        .background { detailBackdrop }
        .modifier(AOMShellTitle())
        .toolbar { shellToolbar(launcherKeys: launcherKeys) }
    }

    private var page: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .font(AOMFont.body)
            .aomButtonDefaults()
            .environment(\.aomOpaqueContent, true)
    }

    @ViewBuilder private var actionPage: some View {
        if #available(macOS 26.0, *) {
            page.safeAreaBar(edge: .bottom, spacing: 0) { AOMActionBar(nativeEdge: true) }
        } else {
            page.safeAreaInset(edge: .bottom, spacing: 0) { AOMActionBar() }
        }
    }

    @ViewBuilder private var detailBackdrop: some View {
        if #available(macOS 26.0, *) {
            // Extend the canvas only, never text or interactive controls.
            AOMColor.canvas.backgroundExtensionEffect()
                .accessibilityHidden(true).allowsHitTesting(false)
        } else {
            AOMWorkspaceBackground()
        }
    }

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
    }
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
        let activity = navigation.activity(for: source)
        let visit = activity.generation
        return { [weak self, weak navigation] in
            guard self?.revision == ticket, let navigation, navigation.selected == source,
                  activity.isActive, activity.generation == visit else { return }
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

    @ObservedObject private var layout = AOMWorkspaceLayout.shared
    /// 7.2.2 (Codex audit R09): Activity leaves the sidebar unless kept there;
    /// ⌘8, Workspace's activity link and the launcher still open it.
    /// 7.40.2: shown by default, in its group, like every other page.
    @AppStorage("AOMSidebarShowsActivity") private var showsActivity = true
    /// 7.14: the pinned pages, in order (route raw values, comma-separated).
    @AppStorage(AOMSidebarFavorites.key) private var favoritesRaw = ""
    @Environment(\.undoManager) private var undoManager
    @Environment(\.openSettings) private var openSettings

    @Environment(\.aomContrast) private var sidebarContrast
    /// 9.0-d: groups folded by the person, and the 56 pt icon rail (⌘S).
    @AppStorage(AOMSidebarDensity.collapsedKey) private var collapsedRaw = ""
    @AppStorage(AOMSidebarDensity.railKey) private var rail = false
    @ObservedObject private var context = AOMContextStore.shared

    private func sectionHeader(_ title: String) -> some View {
        Text(title).font(AOMFont.caption.weight(.semibold))
            .textCase(.uppercase)
            .foregroundStyle(sidebarContrast == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(AOMColor.textGuide))
    }

    private var collapsed: Set<String> { Set(collapsedRaw.split(separator: ",").map(String.init)) }

    /// A folded group opens again while one of its pages is selected.
    private func expanded(_ section: AOMSidebarRoutes.Group) -> Binding<Bool> {
        Binding(get: { !collapsed.contains(section.id.rawValue) || section.tabs.contains(selected) },
                set: { open in
                    var next = collapsed
                    if open { next.remove(section.id.rawValue) } else { next.insert(section.id.rawValue) }
                    collapsedRaw = AOMFeatureGroup.allCases.map(\.rawValue).filter(next.contains).joined(separator: ",")
                })
    }

    @ViewBuilder
    private func groupSection(_ section: AOMSidebarRoutes.Group, pinned: [AOMMainTab]) -> some View {
        if rail {
            Section { ForEach(section.tabs) { tab in navigationItem(tab, pinned: pinned) } }
        } else {
            Section(isExpanded: expanded(section)) {
                ForEach(section.tabs) { tab in navigationItem(tab, pinned: pinned) }
            } header: { sectionHeader(section.id.title) }
        }
    }

    /// 9.0-d (spec: sidebarWash, one step darker than the canvas, with the
    /// context's colour at 8 %; none with Increase Contrast).
    private var sidebarBackground: some View {
        ZStack {
            AOMColor.sidebarWash
            AOMColor.context(context.state.current, .sidebar, increaseContrast: sidebarContrast == .increased)
        }
        .ignoresSafeArea()
    }

    private var railToggle: some View {
        Button { withAnimation(AOMMotion.panelCurve) { rail.toggle() } } label: {
            Label(rail ? "Show Sidebar Names" : "Icon Sidebar", systemImage: rail ? "sidebar.left" : "sidebar.squares.left")
                .labelStyle(.iconOnly)
                .frame(width: AOMSpace.x8, height: AOMSpace.x8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .keyboardShortcut("s", modifiers: .command)
        .help(rail ? "Show page names (⌘S)" : "Icons only (⌘S)")
    }

    var body: some View {
        GeometryReader { geometry in
            sidebar(short: geometry.size.height < 710)
        }
    }

    private func sidebar(short: Bool) -> some View {
        let routes = AOMSidebarRoutes(raw: favoritesRaw, showsActivity: showsActivity, selected: selected)
        let pinned = routes.favorites
        // 9.0-d: Now (Today, Recap) first, then Favorites, then Make,
        // Arrange, Run and Machine, each foldable.
        return List(selection: selection) {
            ForEach(routes.sections.filter { $0.id == .now }) { section in groupSection(section, pinned: pinned) }
            if !pinned.isEmpty {
                Section {
                    ForEach(pinned) { tab in navigationItem(tab, pinned: pinned) }
                        .onMove { source, destination in
                            favoritesRaw = AOMSidebarFavorites.moving(favoritesRaw, expected: pinned,
                                                                     from: source, to: destination)
                        }
                } header: { if !rail { sectionHeader("Favorites") } }
            }
            ForEach(routes.sections.filter { $0.id != .now }) { section in groupSection(section, pinned: pinned) }
        }
        .listStyle(.sidebar)
        .modifier(AOMSidebarRailLabels(rail: rail))
        .scrollContentBackground(.hidden)
        .background { sidebarBackground }
        // 9.0-d: 28 pt rows (spec), the system sidebar's medium height.
        .environment(\.defaultMinListRowHeight, AOMSize.sidebarRow)
        .aomSidebarBar(edge: .top) {
            Group {
                if rail {
                    VStack(spacing: AOMSpace.x1) {
                        railToggle
                        AOMSidebarLauncher(keys: paletteKeys, iconOnly: true)
                    }
                } else {
                    HStack(spacing: AOMSpace.x2) {
                        AOMSidebarLauncher(keys: paletteKeys)
                        engineSwitch
                        railToggle
                    }
                }
            }
            .padding(.horizontal, rail ? 0 : AOMSpace.rowInset)
            .padding(.vertical, AOMSpace.x1)
        }
        .contentMargins(.bottom, AOMSpace.x2, for: .scrollContent)
        .aomSidebarBar(edge: .bottom, spacing: AOMSpace.x2) {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                // A short window keeps the dots in the footer's own row.
                if rail || !short {
                    AOMContextSwitcher(rail: rail)
                        .padding(.horizontal, rail ? 0 : AOMSpace.rowInset)
                        .frame(maxWidth: rail ? .infinity : nil)
                }
                if rail {
                    Button { openSettings() } label: {
                        Label("Settings", systemImage: "gearshape").labelStyle(.iconOnly)
                            .frame(width: AOMSpace.x8, height: AOMSpace.x8).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless).help("Settings (⌘,)")
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, AOMSpace.x2)
                } else {
                    sidebarFooter(pinned: pinned, short: short)
                }
            }
        }
        .accessibilityElement(children: .contain)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("sidebar.groups", ["groups": routes.sections.map(\.id.rawValue), "rail": rail,
                                              "collapsed": collapsedRaw])
#endif
    }

    private func sidebarFooter(pinned: [AOMMainTab], short: Bool) -> some View {
        HStack(spacing: AOMSpace.x1) {
            if short { AOMContextSwitcher() }
            Button { openSettings() } label: {
                Label("Settings", systemImage: "gearshape")
                    .labelStyle(AOMSidebarFooterLabelStyle(iconOnly: short))
                    .frame(maxWidth: short ? nil : .infinity, alignment: .leading)
                    .frame(minWidth: AOMSpace.x8, minHeight: AOMSpace.x8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("Settings (⌘,)")
            .aomCoachAnchor("shell.settings")
            favoritesEditor(pinned)
            Button { AOMGuideRequest.shared.show() } label: {
                Label("Setup Guide", systemImage: "questionmark.circle").labelStyle(.iconOnly)
                    .frame(width: AOMSpace.x8, height: AOMSpace.x8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("Setup Guide")
            .aomCoachAnchor("home.setupGuide")
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.bottom, AOMSpace.x2)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("sidebar.footer", ["compact": short])
#endif
    }

    private var engineSwitch: some View {
        Toggle(isOn: Binding(get: { engineOn }, set: { on in
            if on != appState.globalEnabled { appState.toggleGlobalEnabled() }
        })) {
            Text("AOM").font(AOMFont.callout)
        }
        .toggleStyle(.switch).controlSize(.small).fixedSize()
        .accessibilityLabel("AOM automation engine")
        .help(engineOn ? "Pause gestures, shortcuts and automations" : "Resume AOM")
    }

    /// Every page has the same way into Favorites. It used to require
    /// discovering a secondary click on the right page first.
    private func favoritesEditor(_ favorites: [AOMMainTab]) -> some View {
        Menu {
            Text("Favorites · \(favorites.count) of \(AOMSidebarFavorites.limit)")
            if favorites.count >= AOMSidebarFavorites.limit {
                Text("Uncheck a favorite to add another.")
            }
            ForEach(AOMFeatureGroup.allCases) { group in
                Section {
                    ForEach(group.tabs.filter { $0 != .home }, id: \.self) { tab in
                        Toggle(isOn: Binding(get: { favorites.contains(tab) }, set: { pinned in
                            favoritesRaw = AOMSidebarFavorites.updating(favoritesRaw, tab: tab, pinned: pinned)
                        })) {
                            Label(tab.title, systemImage: AOMSidebarRoutes.symbol(for: tab))
                        }
                        .disabled(!favorites.contains(tab) && favorites.count >= AOMSidebarFavorites.limit)
                    }
                } header: { sectionHeader(group.title) }
            }
        } label: {
            Label("Choose favorite pages", systemImage: favorites.isEmpty ? "star" : "star.fill")
                .labelStyle(.iconOnly)
                .frame(width: AOMSpace.x8, height: AOMSpace.x8)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Choose favorite pages")
        .accessibilityLabel("Choose favorite pages")
        .accessibilityValue("\(favorites.count) of \(AOMSidebarFavorites.limit)")
    }

    @ViewBuilder
    private func statusBadge(for tab: AOMMainTab) -> some View {
        switch tab {
        case .home: AOMWorkspaceSidebarBadge()
        case .gestures:
            if !engineOn { AOMSidebarStatusBadge(text: "Paused", tone: .neutral) }
        case .capture: AOMLiveSidebarBadge(.recording)
        case .clipboard:
            if engineOn { AOMLiveSidebarBadge(.clipboard) }
            else { AOMSidebarStatusBadge(text: "Paused").accessibilityLabel("History paused with AOM") }
        case .audio: AOMLiveSidebarBadge(.audio)
        case .folderRules, .textActions, .files, .focus:
            if let module = AOMModule(tab: tab), let status = AOMModuleStatusBoard.status(for: module) {
                AOMModuleSidebarBadge(status: status)
            }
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
                Button("Clipboard History Settings…") { AOMModuleSwitches.openSettings(.clipboard) }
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
        if let module = AOMModule(tab: tab) {
            let visible = layout.showsTile(module)
            Divider()
            Button(visible ? "Hide from Workspace" : "Show on Workspace") {
                layout.change(visible ? "Hide Tile" : "Show Tile", undoManager: undoManager) {
                    $0.setTile(module, visible: !visible)
                }
            }
        }
    }

    private func navigationItem(_ tab: AOMMainTab, pinned: [AOMMainTab]) -> some View {
        let shortcut = AOMSidebarRoutes.shortcuts[tab]
        let hint = shortcut.map { "\(tab.subtitle) (\($0))" } ?? tab.subtitle
        return Label {
            AOMSidebarRowTitle(title: tab.title, selected: selected == tab, shortcut: shortcut) {
                statusBadge(for: tab)
            }
        } icon: {
            // A bare monochrome Label icon can resolve to black even in a
            // dark sidebar. Bind only idle icons to the adaptive system ink;
            // the native list still owns active and inactive selection.
            let glyph = Image(systemName: AOMSidebarRoutes.symbol(for: tab))
                .symbolRenderingMode(.monochrome)
                // Sidebar Label's default symbol size can overhang its
                // measured width (notably Folder Rules with its gear badge).
                .font(AOMFont.body)
                .imageScale(.medium)
                .frame(width: AOMIcon.sidebarGlyph, height: AOMIcon.sidebarGlyph)
                .accessibilityHidden(true)
            // 8.8 (R-01): macOS 27 colours sidebar icons with the accent
            // colour, as Finder and Mail do, so AOM leaves them to the system
            // there; the adaptive ink is only for macOS 26 and earlier.
            if selected == tab || AOMSidebarRoutes.systemTintsIcons { glyph } else { glyph.foregroundStyle(AOMColor.text) }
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
        .help("\(tab.title) · \(hint)")
        .accessibilityHint(Text(hint))
        .contextMenu { rowMenu(tab, pinned: pinned) }
    }
}

/// Settings in the footer: its name, or the gear alone on a short window.
private struct AOMSidebarFooterLabelStyle: LabelStyle {
    let iconOnly: Bool

    func makeBody(configuration: Configuration) -> some View {
        if iconOnly { configuration.icon } else { Label(configuration) }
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

    /// 8.8 (R-01, WWDC26): from macOS 27 the system draws sidebar icons in
    /// the accent colour (List and Label do it, per item if tinted). AOM
    /// paints idle icons with its adaptive ink only before that.
    static func tintsIcons(onMajorVersion major: Int) -> Bool { major >= 27 }
    static let systemTintsIcons: Bool = Self.tintsIcons(onMajorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion)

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
    @ViewBuilder var badge: Badge
    @State private var hovering = false
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        HStack(spacing: AOMSpace.x1) {
            Text(title)
                .fontWeight(selected ? .semibold : .regular)
                .lineLimit(1)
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
/// place that observes AppState for it (the App body no longer does).
struct AOMAccentRoot<Content: View>: View {
    @ObservedObject var appState: AppState
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .accentColor(appState.accentColorChoice.color)
            .tint(appState.accentColorChoice.color)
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
    private var subscription: AnyCancellable?

    func follow(_ appState: AppState) {
        guard subscription == nil else { return }
        update(appState.currentPreset)
        subscription = appState.$currentPreset
            .receive(on: DispatchQueue.main)
            .sink { [weak self] preset in self?.update(preset) }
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

    var body: some View {
        if iconOnly {
            Button { AOMLauncherController.shared.show() } label: {
                Label("Launcher", systemImage: "command").labelStyle(.iconOnly)
                    .frame(width: AOMSpace.x8, height: AOMSpace.x8).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("Search apps, commands and settings (\(keys))")
            .accessibilityLabel("Open the launcher")
        } else {
            full
        }
    }

    private var full: some View {
        Button { AOMLauncherController.shared.show() } label: {
            HStack(spacing: AOMSpace.x2) {
                Label("Launcher", systemImage: "command")
                    .font(AOMFont.headline).lineLimit(1)
                Spacer(minLength: 0)
                ViewThatFits(in: .horizontal) {
                    AOMKeycap(text: keys).fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
                .layoutPriority(-1)
                .accessibilityHidden(true)
            }
            .padding(.horizontal, AOMSpace.x2)
            .frame(minHeight: AOMSize.rowStandard)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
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
    @AppStorage(AOMSidebarDensity.key) private var compactSidebar = false
    @AppStorage(AOMSidebarDensity.railKey) private var railSidebar = false

    var body: some Commands {
        CommandGroup(after: .sidebar) {
            Toggle("Compact Sidebar", isOn: $compactSidebar)
            // 9.0-d: ⌘S in the main window (a menu key would take ⌘S from
            // the capture and clipboard editors' Save).
            Toggle("Icon Sidebar (⌘S)", isOn: $railSidebar)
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
    /// 9.0-d: the icon rail (⌘S) and the folded groups.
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
private struct AOMWorkspaceSidebarBadge: View {
    @State private var missing = 0

    var body: some View {
        HStack(spacing: 0) {
            if missing > 0 {
                AOMSidebarStatusBadge(text: "\(missing)", tone: .warning, symbol: "exclamationmark.triangle.fill")
                    .accessibilityLabel("\(missing) to fix")
                    .help(missing == 1 ? "1 permission needs your attention" : "\(missing) permissions need your attention")
            }
        }
        // 7.12: only while the window is on screen. A hidden main window kept
        // asking tccd twice every 5 s for as long as AOM ran.
        .aomVisibleTask {
            while !Task.isCancelled {
                let count = AOMPermission.required.filter { [.denied, .notDetermined].contains(AOMPermissionCache.status($0)) }.count
                if count != missing { missing = count }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }
}

/// A Productivity module: ⚠ while it needs something (its `attention`),
/// A module that needs attention; nothing in the normal state.
private struct AOMModuleSidebarBadge: View {
    @ObservedObject var status: AOMModuleStatus

    var body: some View {
        if let attention = status.attention, !attention.isEmpty {
            AOMSidebarStatusBadge(text: "1", tone: .warning, symbol: "exclamationmark.triangle.fill")
                .help(attention)
                .accessibilityLabel("Needs attention: \(attention)")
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

private struct AOMLiveSidebarBadge: View {
    enum Source { case recording, clipboard, audio }
    @StateObject private var display: WorkspaceValueProjection<AOMSidebarSignal?>

    init(_ source: Source) {
        _display = StateObject(wrappedValue: Self.projection(source))
    }

    private static func projection(_ source: Source) -> WorkspaceValueProjection<AOMSidebarSignal?> {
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
