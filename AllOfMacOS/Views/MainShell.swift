import AOMCore
import AppKit
import SwiftUI
import Combine

/// The main window in the macOS arrangement (d.6–d.8): the system sidebar for
/// the eight places, the selected page in the detail column with its own
/// contextual toolbar (title, filter, one primary action), and the optional
/// diagnostics drawer.
///
/// The frame is the system's: macOS 26+ floats the sidebar as Liquid Glass and
/// the toolbar picks up the automatic scroll edge effect over the one opaque
/// page canvas, so AOM draws no window material, bar background or footer of
/// its own. Global controls live where macOS puts them: Pause AOM in the
/// Workspace hero, the menu-bar extra and Controls › Pause AOM; Settings in
/// the app menu (⌘,); Diagnostics Console and Touch Visualizer in the Window
/// menu; Show Welcome Again in Help.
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
    /// D08: View › Compact Sidebar.
    @AppStorage(AOMSidebarDensity.key) private var compactSidebar = false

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

    private var columnVisibility: Binding<NavigationSplitViewVisibility> {
        Binding(get: { sidebarVisible ? .all : .detailOnly },
                set: { sidebarVisible = $0 != .detailOnly })
    }

    var body: some View {
        let launcherKeys = hotKeys.registeredLauncher?.displayString
            ?? AOMPaletteShortcut.current(appState.currentPreset).displayString
        NavigationSplitView(columnVisibility: columnVisibility) {
            AOMSidebarHost(appState: appState,
                           engineOn: appState.globalEnabled,
                           snappingOn: appState.currentPreset.snappingEnabled,
                           paletteKeys: launcherKeys)
                .navigationSplitViewColumnWidth(min: AOMSidebarDensity.minimum(compact: compactSidebar),
                                                ideal: AOMSidebarDensity.ideal(compact: compactSidebar),
                                                max: AOMSize.sidebarMax)
        } detail: {
            GeometryReader { geometry in
                let drawerOpen = showLog || showTouchVisualizer
                // Beside the page when there is room; otherwise it floats over
                // the trailing edge (an inspector-style overlay) instead of
                // squeezing the page below its usable width.
                let sideBySide = geometry.size.width >= AOMSize.drawerSideBySideMinimum
                let drawerWidth = min(AOMSize.drawerWidth.upperBound,
                                      max(AOMSize.drawerWidth.lowerBound, geometry.size.width * 0.32))
                HStack(spacing: 0) {
                    content
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        // Body text and regular controls for every page
                        // (design-3.3.6 b.1, b.6); dense tables opt into small.
                        .font(AOMFont.body)
                        // 6.0: page buttons without a style of their own are soft.
                        .aomButtonDefaults()
                        .environment(\.aomOpaqueContent, true)
                    if drawerOpen && sideBySide {
                        DiagnosticDrawerView(showLog: $showLog, showTouchVisualizer: $showTouchVisualizer)
                            .frame(width: drawerWidth)
                            .background(AOMPageTint())
                            .font(AOMFont.body)
                    }
                }
                .overlay(alignment: .trailing) {
                    if drawerOpen && !sideBySide {
                        DiagnosticDrawerView(showLog: $showLog, showTouchVisualizer: $showTouchVisualizer)
                            .frame(width: drawerWidth)
                            .frame(maxHeight: .infinity)
                            .font(AOMFont.body)
                            .background(AOMColor.raised)
                            .aomElevation(.raised)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AOMWorkspaceBackground())
            // 7.15: only a selection's actions under the page (M03).
            .safeAreaInset(edge: .bottom, spacing: 0) {
                AOMActionBar()
            }
            // The system toolbar title (design-3.3.6 b.11): standard size,
            // with the page's subtitle from `aomToolbarSubtitle`.
            .modifier(AOMShellTitle())
            // Back and Forward beside the title (System Settings, Finder's Go
            // menu; design-3.4.0 b.3, #228–#229, #233).
            .toolbar {
                ToolbarItemGroup(placement: .navigation) {
                    AOMHistoryButtons(appState: appState)
                }
                AOMSelectionToolbarItem(
                    appState: appState,
                    paletteKeys: launcherKeys,
                    showingCommandPalette: $showingCommandPalette
                )
                if showLog || showTouchVisualizer {
                    ToolbarItem(placement: .automatic) {
                        Button {
                            withAnimation(AOMMotion.panel) {
                                showLog = false
                                showTouchVisualizer = false
                            }
                        } label: {
                            Label(AOMDiagnosticsNames.close, systemImage: "xmark")
                        }
                        .help(AOMDiagnosticsNames.close)
                    }
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .background(AOMMainWindowChrome(appearance: appearance).frame(width: 0, height: 0))
        .preferredColorScheme(appearance == "system" ? nil : (appearance == "dark" ? .dark : .light))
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

    private var selection: Binding<AOMMainTab?> {
        // 7.21.1: the List writes its selection during a view update. Setting
        // `selectedMainTab` there published AppState, AOMNavigation,
        // AOMPageActivity and the history inside that update — the 49–77
        // "Publishing changes from within view updates" faults per launch or
        // page switch (backtrace: this setter → AOMNavigation.selected.didSet
        // → AOMPageActivity.setActive). The write now lands on the next turn.
        Binding(get: { selected },
                set: { value in
                    guard let tab = value, tab != appState.selectedMainTab else { return }
                    DispatchQueue.main.async { [appState] in
                        if appState.selectedMainTab != tab { appState.selectedMainTab = tab }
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

    /// 7.42.1 (startup report U02): the sidebar's group titles measured
    /// 1.88:1 (light) and 2.69:1 (dark) in the system's header ink; guide ink
    /// is 4.5:1 or more on the sidebar in both, and stronger with Increase
    /// Contrast. The pages' own colours stay on their icons.
    private func sectionHeader(_ title: String) -> some View {
        Text(title).foregroundStyle(AOMColor.textGuide)
            .font(AOMFont.callout.weight(.semibold))
    }

    var body: some View {
        GeometryReader { geometry in
            sidebar(short: geometry.size.height < 710)
        }
    }

    private func sidebar(short: Bool) -> some View {
        let routes = AOMSidebarRoutes(raw: favoritesRaw, showsActivity: showsActivity, selected: selected)
        let pinned = routes.favorites
        return List(selection: selection) {
            navigationItem(.home, pinned: pinned)
            if !pinned.isEmpty {
                Section {
                    ForEach(pinned) { tab in navigationItem(tab, pinned: pinned) }
                        .onMove { source, destination in
                            var ordered = pinned
                            ordered.move(fromOffsets: source, toOffset: destination)
                            favoritesRaw = AOMSidebarFavorites.encode(ordered)
                        }
                } header: { sectionHeader("Favorites") }
            }
            ForEach(routes.sections) { section in
                Section {
                    ForEach(section.tabs) { tab in navigationItem(tab, pinned: pinned) }
                } header: { sectionHeader(section.id.rawValue) }
            }
        }
        .listStyle(.sidebar)
        // Keep the system row height on small windows. A tall window has
        // room for a larger pointer target without hiding the last tool.
        .environment(\.defaultMinListRowHeight, short ? AOMSize.rowSingle : AOMSpace.x8)
        .safeAreaInset(edge: .top, spacing: 0) {
            AOMSidebarLauncher(keys: paletteKeys)
                .padding(.horizontal, AOMSpace.rowInset)
                .padding(.vertical, AOMSpace.x1)
        }
        // A fixed gap above the controls, plus room at the end of the native
        // scroll range when Favorites or larger type add another row.
        .contentMargins(.bottom, AOMSpace.x2, for: .scrollContent)
        .safeAreaInset(edge: .bottom, spacing: AOMSpace.x2) {
            sidebarFooter(pinned: pinned, short: short)
        }
        .accessibilityElement(children: .contain)
    }

    private func sidebarFooter(pinned: [AOMMainTab], short: Bool) -> some View {
        // At the 600 pt content minimum, a second footer line clipped the
        // last tool. Keep the same controls and their focus across resizes.
        let controls = short ? AnyLayout(HStackLayout(spacing: AOMSpace.x1))
                             : AnyLayout(VStackLayout(spacing: AOMSpace.x1))
        return VStack(spacing: AOMSpace.x1) {
            Divider()
            controls {
                HStack(spacing: short ? AOMSpace.x1 : AOMSpace.x2) {
                    if !short {
                        Image(systemName: engineOn ? "play.circle" : "pause.circle")
                            .frame(width: AOMIcon.sidebarGlyph)
                            .accessibilityHidden(true)
                    }
                    ViewThatFits(in: .horizontal) {
                        Text(engineOn ? "Running" : "Paused").fixedSize()
                        Text("AOM").fixedSize()
                    }
                    .aomText(AOMFont.body, AOMColor.textGuide)
                    Spacer(minLength: 0)
                    engineSwitch
                }
                .padding(.leading, short ? AOMSpace.x1 : AOMSpace.x2)
                .padding(.trailing, short ? 0 : AOMSpace.x2)
                .frame(minHeight: short ? AOMSize.rowSingle : AOMSize.rowStandard)
                HStack(spacing: short ? 0 : AOMSpace.x1) {
                    Button { openSettings() } label: {
                        HStack(spacing: AOMSpace.x2) {
                            Image(systemName: "gearshape").frame(width: AOMIcon.sidebarGlyph)
                            if !short {
                                Text("Settings")
                                Spacer(minLength: 0)
                                AOMKeycap(text: "⌘,")
                            }
                        }
                        .padding(.horizontal, short ? 0 : AOMSpace.x2)
                        .frame(minWidth: AOMSpace.x8, minHeight: AOMSpace.x8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(AOMRowButtonStyle())
                    .accessibilityLabel("Settings")
                    .help("Settings (⌘,)")
                    favoritesEditor(pinned)
                    Button { AOMGuideRequest.shared.show() } label: {
                        Image(systemName: "questionmark.circle")
                            .font(AOMFont.section)
                            .frame(width: AOMSpace.x8, height: AOMSpace.x8)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(AOMRowButtonStyle())
                    .help("Setup Guide")
                    .accessibilityLabel("Setup Guide")
                }
            }
        }
        .padding(.horizontal, AOMSpace.x2 + AOMSpace.x0_5)
        .padding(.bottom, AOMSpace.x2)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("sidebar.footer", ["compact": short])
#endif
    }

    private var engineSwitch: some View {
        Toggle("AOM", isOn: Binding(get: { engineOn }, set: { on in
            if on != appState.globalEnabled { appState.toggleGlobalEnabled() }
        }))
        .toggleStyle(.switch).controlSize(.mini).labelsHidden().fixedSize()
        .accessibilityLabel("AOM running")
        .help(engineOn ? "Pause gestures, shortcuts and automations" : "Resume AOM")
    }

    /// Every page has the same way into Favorites. It used to require
    /// discovering a secondary click on the right page first.
    private func favoritesEditor(_ favorites: [AOMMainTab]) -> some View {
        Menu {
            Text("Favorites · \(favorites.count) of \(AOMSidebarFavorites.limit)")
            ForEach(AOMFeatureGroup.allCases) { group in
                Section {
                    ForEach(group.tabs, id: \.self) { tab in
                        Toggle(isOn: Binding(get: { favorites.contains(tab) }, set: { pinned in
                            favoritesRaw = AOMSidebarFavorites.updating(favoritesRaw, tab: tab, pinned: pinned)
                        })) {
                            Label(tab.title, systemImage: tab.identity.outlineSymbol)
                        }
                        .disabled(!favorites.contains(tab) && favorites.count >= AOMSidebarFavorites.limit)
                    }
                } header: { sectionHeader(group.rawValue) }
            }
        } label: {
            Image(systemName: favorites.isEmpty ? "star" : "star.fill")
                .font(AOMFont.section)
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
        case .capture: AOMRecordingSidebarBadge()
        case .clipboard: AOMClipboardSidebarBadge()
        case .audio: AOMAudioSidebarBadge()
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
            Toggle("Clipboard History", isOn: Binding(get: { !ClipboardStore.shared.paused },
                                                      set: { $0 ? ClipboardStore.shared.resume() : ClipboardStore.shared.pause() }))
        case .audio:
            if AppAudioMixerService.shared.isSupported {
                Toggle("App Audio", isOn: Binding(get: { AppAudioMixerService.shared.soundEnabled },
                                                  set: { AppAudioMixerService.shared.soundEnabled = $0 }))
            }
        case .folderRules, .textActions, .files, .focus:
            if let module = AOMModule(tab: tab), let status = AOMModuleStatusBoard.status(for: module),
               status.isOn != nil, let setOn = status.setOn {
                Toggle(module.title, isOn: Binding(get: { status.isOn ?? false }, set: { setOn($0) }))
            }
        case .insights:
            Toggle("Keep in Sidebar", isOn: $showsActivity)
        default:
            EmptyView()
        }
        if tab != .home {
            Divider()
            if let index = pinned.firstIndex(of: tab) {
                Button("Remove from Favorites") { favoritesRaw = AOMSidebarFavorites.encode(pinned.filter { $0 != tab }) }
                if index > 0 {
                    Button("Move Up") {
                        var list = pinned; list.swapAt(index, index - 1); favoritesRaw = AOMSidebarFavorites.encode(list)
                    }
                }
                if index < pinned.count - 1 {
                    Button("Move Down") {
                        var list = pinned; list.swapAt(index, index + 1); favoritesRaw = AOMSidebarFavorites.encode(list)
                    }
                }
            } else {
                Button("Add to Favorites") { favoritesRaw = AOMSidebarFavorites.encode(pinned + [tab]) }
                    .disabled(pinned.count >= AOMSidebarFavorites.limit)
            }
        }
        if let module = AOMModule(tab: tab) {
            let id = AOMWorkspaceLayout.tileID(module)
            let hidden = layout.hidden.contains(id)
            Divider()
            Button(hidden ? "Show on Workspace" : "Hide from Workspace") {
                layout.change(hidden ? "Show Tile" : "Hide Tile", undoManager: undoManager) { $0.setHidden(id, !hidden) }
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
            AOMToolGlyph(tab, active: tab == .gestures ? engineOn : true)
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .background {
            if tab == .insights, AOMPreviewSection.enabled {
                AOMPreviewSection(name: "sidebar.activity", facts: ["selected": selected == tab])
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
#endif
        .tag(tab)
        .help(hint)
        .accessibilityHint(Text(hint))
        .contextMenu { rowMenu(tab, pinned: pinned) }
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
                        .aomText(AOMFont.callout, prominence == .increased ? .white : AOMColor.textGuide)
                        .fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
                .layoutPriority(-1)
                .accessibilityHidden(true)
            }
        }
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
    @ObservedObject private var navigation = AOMNavigation.shared

    var body: some View {
        Button { history.goBack(appState) } label: {
            Label("Back", systemImage: "chevron.left")
        }
        .disabled(!history.canGoBack)
        .help(history.backTarget.map { "Back to \($0.title) (⌘[)" } ?? "Back (⌘[)")
        Button { history.goForward(appState) } label: {
            Label("Forward", systemImage: "chevron.right")
        }
        .disabled(!history.canGoForward)
        .help(history.forwardTarget.map { "Forward to \($0.title) (⌘])" } ?? "Forward (⌘])")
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

    var backTarget: AOMMainTab? { backStack.last }
    var forwardTarget: AOMMainTab? { forwardStack.last }

    private func publishAvailability() {
        if canGoBack == backStack.isEmpty { canGoBack = !backStack.isEmpty }
        if canGoForward == forwardStack.isEmpty { canGoForward = !forwardStack.isEmpty }
    }

    /// Called for every page change.
    func record(from old: AOMMainTab, to new: AOMMainTab) {
        guard old != new else { return }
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
    let appState: AppState
    let showMainWindow: () -> Void
    @ObservedObject private var palette = AOMPaletteShortcutModel.shared

    var body: some View {
        let keys = AOMPaletteShortcut.keyEquivalent(palette.shortcut)
        Button("Search…") {
            showMainWindow()
            appState.showingCommandPalette = true
        }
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

struct AOMHistoryMenuItems: View {
    let appState: AppState
    let showMainWindow: () -> Void
    @ObservedObject private var history = AOMNavigationHistory.shared

    var body: some View {
        Button("Back") {
            showMainWindow()
            history.goBack(appState)
        }
        .keyboardShortcut("[", modifiers: .command)
        .disabled(!history.canGoBack)
        Button("Forward") {
            showMainWindow()
            history.goForward(appState)
        }
        .keyboardShortcut("]", modifiers: .command)
        .disabled(!history.canGoForward)
    }
}

/// A command, not a second imitation search field. The registered launcher
/// shortcut is shown whenever it fits; help includes it at every width.
private struct AOMSidebarLauncher: View {
    let keys: String

    var body: some View {
        Button { AOMLauncherController.shared.show() } label: {
            HStack(spacing: AOMSpace.x2) {
                Image(systemName: "command")
                    .frame(width: AOMIcon.sidebarGlyph)
                    .accessibilityHidden(true)
                Text("Launcher").font(AOMFont.headline).lineLimit(1)
                Spacer(minLength: 0)
                ViewThatFits(in: .horizontal) {
                    AOMKeycap(text: keys).fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
                .layoutPriority(-1)
            }
            .padding(.horizontal, AOMSpace.x2)
            .frame(minHeight: AOMSize.rowStandard)
            .contentShape(Rectangle())
        }
        .buttonStyle(AOMRowButtonStyle())
        .help("Search apps, commands and settings (\(keys))")
        .accessibilityLabel("Open the launcher")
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

    var body: some Commands {
        CommandGroup(after: .sidebar) {
            Toggle("Compact Sidebar", isOn: $compactSidebar)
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
    static let symbol = "stethoscope"
    /// Words a selection inspector uses, which the diagnostics controls must not.
    static let inspectorWords = ["inspect", "inspector"]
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

// Only the small status badge observes recording ticks/clipboard updates.
// Navigation selection and the full List no longer redraw for these events.

/// A sidebar badge: a few words of trailing secondary text, like Mail's
/// counts. Only warnings and recording take their tone's colour (with a
/// glyph for warnings, so colour is never the only signal). On the accent
/// selection of the key window everything turns white.
private struct AOMSidebarStatusBadge: View {
    let text: String
    var tone: AOMTone = .neutral
    var symbol: String?
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        let onSelection = prominence == .increased
        let colour: Color = onSelection ? .white
            : (tone == .warning || tone == .recording || tone == .danger ? tone.textColor : AOMColor.textSecondary)
        // 7.14: a capsule, as Mail's counts and Bartender 7's badges.
        // 7.21 (Linear 2026 "don't compete for attention you haven't earned",
        // Finder/Mail sidebars): a neutral or success state ("Off", "Paused",
        // "AirPlay") is plain trailing text; only warnings and recording keep
        // the tinted capsule, so the capsule itself means "look here".
        let quiet = tone == .neutral || tone == .success
        let fill: Color = quiet ? .clear : (onSelection ? Color.white.opacity(0.22) : colour.opacity(0.14))
        HStack(spacing: AOMSpace.x0_5) {
            if let symbol { Image(systemName: symbol).imageScale(.small) }
            Text(text).monospacedDigit()
        }
        .aomText(quiet ? AOMFont.caption : AOMFont.caption.weight(.semibold), colour)
        .lineLimit(1)
        .padding(.horizontal, AOMSpace.x1 + AOMSpace.x0_5)
        .padding(.vertical, 1)
        .background(fill, in: Capsule())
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

private struct AOMRecordingSidebarBadge: View {
    @ObservedObject private var recording = ScreenRecordingService.shared
    var body: some View {
        if recording.isRecording {
            AOMSidebarStatusBadge(text: recording.isPaused ? "Paused" : "Rec", tone: .recording)
        }
    }
}

private struct AOMClipboardSidebarBadge: View {
    @ObservedObject private var clipboard = ClipboardStore.shared
    var body: some View {
        if clipboard.paused { AOMSidebarStatusBadge(text: "Paused", tone: .neutral) }
    }
}

private struct AOMAudioSidebarBadge: View {
    @ObservedObject private var audio = AppAudioMixerService.shared
    var body: some View {
        if !audio.soundEnabled { AOMSidebarStatusBadge(text: "Off", tone: .neutral) }
        else if audio.airPlayBypassed { AOMSidebarStatusBadge(text: "Direct", tone: .neutral) }
        else if audio.airPlayProcessingActive { AOMSidebarStatusBadge(text: "AirPlay", tone: .success) }
        else if audio.eqEnabled || audio.allAppsBoostEnabled {
            AOMSidebarStatusBadge(text: "Effects", tone: .success)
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
