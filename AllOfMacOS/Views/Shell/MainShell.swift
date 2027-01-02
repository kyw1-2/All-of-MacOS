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
    @AppStorage(AOMWorkspaceDestination.key) private var homeToday = true

    private var title: String {
        guard navigation.selected == .home else { return navigation.selected.title }
        return AOMWorkspaceDestination.visible(showingToday: homeToday).title
    }

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .navigationSubtitle(subtitles.values[navigation.selected] ?? "")
            .modifier(AOMBareToolbar())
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

    /// A place without a tag of its own was chosen: what the list asked for before is over.
    func invalidate() { revision &+= 1 }

    /// The row's explicit "Open Today" command names a particular Home
    /// destination even when the currently selected Home is All Tools.
    /// Its choice supersedes a native List write still queued on main.
    func openRow(_ tab: AOMMainTab, in navigation: AOMNavigation,
                 workspace: @MainActor (AOMWorkspaceDestination, AOMNavigation) -> Void) {
        invalidate()
        if tab == .home { workspace(.today, navigation) }
        else if navigation.selected != tab { navigation.selected = tab }
    }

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
struct AOMHistoryPaths: View {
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
struct AOMSidebarLauncher: View {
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
            .help("Searches apps, files, commands and settings on this Mac (\(keys)). A page’s own field looks only in that page.")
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
                // 9.16: this one looks everywhere; a page's own field names its list.
                Text("Search Everything").foregroundStyle(.aomGuide).lineLimit(1)
                Spacer(minLength: 0)
                Text(keys).font(AOMFont.callout).foregroundStyle(.aomGuide).lineLimit(1).accessibilityHidden(true)
            }
            .padding(.horizontal, AOMSpace.x3)
            .frame(height: AOMSpace.x8)
            .background(AOMFill.page(hovering ? .raised : .rest), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(AOMPressStyle())
        .onHover { hovering = $0 }
        .aomAnimation(.hover, value: hovering)
        .help("Searches apps, files, commands and settings on this Mac (\(keys)). A page’s own field looks only in that page.")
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
    @AppStorage(AOMSidebarFirstPages.allKey) private var allPages = false

    var body: some Commands {
        CommandGroup(after: .sidebar) {
            Toggle("Show All Pages in Sidebar", isOn: $allPages)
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
            Button("What AOM Is Doing…") { AOMSettingsLink.open(AOMSettingsLink.ownLoad) }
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
