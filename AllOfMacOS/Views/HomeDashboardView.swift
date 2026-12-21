import AOMCore
import AppKit
import SwiftUI

// MARK: - Workspace

/// Workspace is a workbench, not a page of status tiles. Recent work labels
/// each effect; Quick Actions run commands and Quick Links only navigate.
/// The same sections stack when there isn't room for both work areas.
///
/// Every value comes from state the app already publishes (AppState and the
/// module services); every control calls the same code as its page.
struct AOMHomeView: View {
    @EnvironmentObject var appState: AppState
    private let stats = GestureStatistics.shared
    @StateObject private var activity = WorkspaceValueProjection(statistics: GestureStatistics.shared)
    @State private var hasFired = GestureStatistics.shared.totalFired > 0
    /// When the status was last polled: selecting Workspace again within a
    /// poll interval waits for the rest of it instead of polling at once.
    @State private var statusClock = AOMRefreshClock()
    @State private var weekCache = WorkspaceWeekCache()
    @State private var graphDay = Calendar.current.startOfDay(for: Date())
    @State private var runCache = WorkspaceRunCache()
    @State private var recentCopies = WorkspaceCopyGate()
    /// 7.53: read in actions, not observed. The page redraws from the
    /// summaries below, which change only when what it shows changes.
    private let clipboard = ClipboardStore.shared
    private let history = CaptureHistory.shared
    private let recording = ScreenRecordingService.shared
    @StateObject private var clipboardSummary = WorkspaceValueProjection(clipboard: ClipboardStore.shared)
    @StateObject private var captureSummary = WorkspaceValueProjection(captures: CaptureHistory.shared)
    @StateObject private var storeStatus = WorkspaceValueProjection(clipboard: ClipboardStore.shared,
                                                                   recorder: ScreenRecordingService.shared)
    private let audio = AppAudioMixerService.shared
    @StateObject private var audioDisplay = WorkspaceValueProjection(audio: AppAudioMixerService.shared)
    @ObservedObject private var keepAwake = KeepAwakeService.shared
    @StateObject private var toast = AOMToastModel()
    @State private var permissions: [(AOMPermission, AOMPermissionStatus)] = []
    @State private var shortcutConflict: ShortcutConflicts.Conflict?
    @State fileprivate var automationPause: TriggerSuppression.GlobalPause?
    @State private var titleBarSnapOn = false
    @State private var outputDevice: String?
    @State private var runStates: [UUID: AOMRunState] = [:]
    /// "Skip for Now" on the setup checklist lives in scene storage, not
    /// @State: the page is rebuilt when the window is, and a skipped setup
    /// must not come back when you return to Workspace.
    @SceneStorage("workspace.setupSkipped") private var setupSkipped = false
    /// The setup steps are open until the first step is done, then fold into
    /// one line with the next step's button; "Show/Hide Steps" overrides that
    /// for the rest of the session.
    @State private var setupExpandedChoice: Bool?
    @State private var showsAllAttention = false
    /// What this page shows and in which order (design-3.4.0 b.15).
    @ObservedObject private var layout = AOMWorkspaceLayout.shared
    @Environment(\.undoManager) private var undoManager
    @Environment(\.openSettings) private var openSettings
    @State private var showsCustomize = false
    @SceneStorage("workspace.showAllCommands") private var showAllCommands = false
    @State private var directoryQuery = ""
    @State private var directoryScope: AOMDirectoryScope = .all
    @State private var focusDirectorySearch = false
    /// 6.7: Workspace opens on Now — what is running, what needs you, what
    /// you did last (the Codex report, p. 3) — and All Tools is the
    /// directory. The choice is remembered.
    @AppStorage("AOMWorkspaceShowsNow") private var savedOverview = true
#if DEBUG || AOM_INTERNAL_PREVIEWS
    // Setup Guide selects All Tools. A real preview must not write that
    // choice into the user's preferences or the next window's fixture.
    @State private var previewOverview = true
#endif
    private var showsOverview: Bool {
        get {
#if DEBUG || AOM_INTERNAL_PREVIEWS
            if PresetManager.isUIPreview { return previewOverview }
#endif
            return savedOverview
        }
        nonmutating set {
#if DEBUG || AOM_INTERNAL_PREVIEWS
            if PresetManager.isUIPreview { previewOverview = newValue; return }
#endif
            savedOverview = newValue
        }
    }

    /// Which summary to show below recent work, in either size class.
    @AppStorage("AOMWorkspaceRailPart") private var railPart = AOMWorkspaceLayout.Part.today.rawValue
    @State private var micMuted = false
    /// The Productivity modules' `attention` lines, polled with the rest of
    /// the status so a module's countdown never redraws the whole page.
    @State private var moduleAttention: [AOMModule: String] = [:]
    /// Read in actions, not observed: the page body never depends on it.
    @Environment(\.aomPageActivity) private var pageActivity

    static let maximumContentWidth: CGFloat = AOMSize.contentMaxWidth
    static let statusInterval: TimeInterval = 4
    static let attentionLimit = 3
    static let recentLimit = 5

    private var triggers: [Trigger] { appState.currentPreset.triggers }
    fileprivate var runIndex: WorkspaceRunIndex {
        runCache.index(state: appState, activity: activity)
    }

    var body: some View {
        let snapshot = WorkspaceSnapshot(home: self)
        ScrollView {
            VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                if showsOverview {
                    // 9.0: Today — the sky, what comes next, Focus, the Mac,
                    // quick actions and what was captured and copied last.
                    AOMTodaySection(width: contentWidth,
                                    status: Self.todayStatus(snapshot.hero),
                                    statusPreview: todayPreviewName(snapshot.hero),
                                    modulesOn: Self.modulesOn(snapshot.hero),
                                    recent: recentCard,
                                    openPage: { appState.selectedMainTab = $0 })
                    if storeStatus.value.recording { recordingStrip }
                    if !snapshot.attention.isEmpty { notices(snapshot.attention, suggestions: false) }
                    runningNow
                    if snapshot.showsSetup { setupCard(snapshot) }
                    if !snapshot.suggestions.isEmpty { notices(snapshot.suggestions, suggestions: true) }
                } else {
                    workspaceStart(snapshot.hero)
                    if storeStatus.value.recording { recordingStrip }
                    AOMFeatureDirectory(query: $directoryQuery, scope: $directoryScope, focusSearch: $focusDirectorySearch)
                        .aomPageFocusedSceneValue(\.pageFind, AOMPageFind { focusDirectorySearch = true })
                    if layout.shows(.quickActions) { quickActions(snapshot.runs) }
                    if snapshot.showsSetup { setupCard(snapshot) }
                    if !snapshot.attention.isEmpty { notices(snapshot.attention, suggestions: false) }
                    utilities
                }
            }
            .frame(maxWidth: Self.maximumContentWidth, alignment: .leading)
            // 7.37 (B1 profile): the width is read where it is measured. A
            // preference read on this column was combined through the whole
            // page on every update (2–3.5 % of the main thread in the profile).
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { if abs(proxy.size.width - contentWidth) > 1 { contentWidth = proxy.size.width } }
                        .onChange(of: proxy.size.width) { _, width in
                            if abs(width - contentWidth) > 1 { contentWidth = width }
                        }
                }
            }
            .padding(.horizontal, AOMSpace.pageMargin)
            .padding(.top, AOMSpace.pageTop)
            .padding(.bottom, AOMSpace.x6)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.automatic)
        .defaultScrollAnchor(AOMPreviewHooks.scrollAnchor)
        .aomScrollEdge()
        .background(AOMPageTint())
        .aomPageToolbar {
            // 7.21 (HIG Segmented controls: "use a segmented control to switch
            // views in a toolbar", not in the main window area): Now / All
            // Tools is the page's view switch, where Finder keeps its own.
            ToolbarItem(placement: .primaryAction) {
                Picker("Today view", selection: Binding(get: { showsOverview }, set: { showsOverview = $0 })) {
                    Text("Today").tag(true)
                    Text("All Tools").tag(false)
                }
                .aomSegmented().labelsHidden().frame(width: AOMSize.workspaceModeWidth)
                .help("Today: what comes next. All Tools: every module.")
            }
            // View options, then the page's one primary action (b.3).
            ToolbarItem(placement: .primaryAction) {
                Button { showsCustomize = true } label: {
                    Label("Customize All Tools", systemImage: "slider.horizontal.3")
                }
                .help("Choose and order what All Tools shows")
            }
            ToolbarItem(placement: .primaryAction) {
                Button(action: newAutomation) {
                    Label("New Automation", systemImage: "plus")
                }
                .help("New Automation (⌘N)")
            }
        }
        .onChange(of: showsOverview) { _, _ in recentCopies.invalidate() }
        .onChange(of: showsRecent) { _, _ in recentCopies.invalidate() }
        .onReceive(AOMGuideRequest.shared.$pending) { pending in
            guard pending else { return }
            AOMGuideRequest.shared.taken()
            showGuide()
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .onAppear {
            guard PresetManager.isUIPreview else { return }
            let args = ProcessInfo.processInfo.arguments
            if args.contains("--aom-preview-setup-guide") { showGuide() }
            guard AOMPreviewSection.enabled else { return }
            if args.contains("--aom-preview-workspace-tools") { showsOverview = false }
            if args.contains("--aom-preview-workspace-paused") {
                // Isolated in-memory state; do not run or persist an engine command.
                appState.globalEnabled = false
            }
            if args.contains("--aom-preview-workspace-customize") { showsCustomize = true }
        }
#endif
        .sheet(isPresented: $showsCustomize) {
            WorkspaceCustomizeSheet(layout: layout)
        }
        .aomPageLifecycle(onActivate: {
            refreshGraphDay()
            openRequestedCustomize()
        })
        .onChange(of: layout.customizeRequested) { _, _ in openRequestedCustomize() }
        // Each mode supplies Find from the field it actually displays.
        .aomPageFocusedSceneValue(\.pageNewItem, AOMPageNewItem(title: "New Automation", run: newAutomation))
        .onReceive(stats.hasFiredPublisher) { hasFired = $0 }
        // Polls while Workspace is the selected page and on screen.
        .aomVisibleTask {
            // Isolated previews only (`--aom-preview-panel-appearance`).
            AOMFeaturePreview.applyPanelAppearance()
            while !Task.isCancelled {
                let wait = statusClock.remaining(of: Self.statusInterval)
                if wait > 0 { do { try await Task.sleep(for: .seconds(wait)) } catch { break } }
                statusClock.mark()
                await refreshStatus()
                do { try await Task.sleep(for: .seconds(Self.statusInterval)) } catch { break }
            }
        }
        .onAppear { seedPreviewAutomations() }
        .aomToast(toast)
    }

    /// 7.36: a sample-data snapshot of Workspace sees the Automation page's
    /// sample automations, not "No automations yet" beside their runs.
    private func seedPreviewAutomations() {
#if DEBUG || AOM_INTERNAL_PREVIEWS
        AOMWorkbenchPreviewData.seedAutomations(into: appState)
#endif
    }

    /// Polled state that nothing publishes (permissions, Paste's shortcut,
    /// the timed pause, the title-bar snap switch, the output device).
    private func refreshStatus() async {
        refreshGraphDay()
        let current = AOMPermission.required.map { ($0, AOMPermissionCache.status($0)) }
        if current.map(\.0) != permissions.map(\.0) || current.map(\.1) != permissions.map(\.1) { permissions = current }
        let shortcut = ClipboardShortcuts.shared.shortcut(for: .history)
        // The optional Audio tile is the only consumer of the output name.
        // The default desk and All Tools do not enumerate hardware every 4 s.
        let readsOutput = showsOverview && expandedWorkspace && layout.shows(.tools)
            && layout.shows(.audio) && audio.isSupported && audio.soundEnabled
        let external = await Task.detached(priority: .utility) {
            let conflict = ShortcutConflicts.clipboardHistoryConflict(shortcut: shortcut)
            guard readsOutput else { return (conflict, nil as String?) }
            let currentID = AudioOutputService.currentDeviceID()
            let device = AudioOutputService.devices().first { $0.id == currentID }?.name
            return (conflict, device)
        }.value
        guard !Task.isCancelled else { return }
        if external.0 != shortcutConflict { shortcutConflict = external.0 }
        if external.1 != outputDevice { outputDevice = external.1 }
        let pause = TriggerSuppression.shared.globalPause
        if pause != automationPause { automationPause = pause }
        let titleBar = UserDefaults.standard.bool(forKey: TitleBarWindowSnap.enabledKey)
        if titleBar != titleBarSnapOn { titleBarSnapOn = titleBar }
        var attention: [AOMModule: String] = [:]
        for status in AOMModuleStatusBoard.all {
            if let text = status.attention, !text.isEmpty { attention[status.module] = text }
        }
        if attention != moduleAttention { moduleAttention = attention }
        let mic = MicMuteController.shared.isMuted
        if mic != micMuted { micMuted = mic }
    }

    // MARK: Running now

    /// One row per session, including its remaining time and stop action.
    @ViewBuilder
    private var runningNow: some View {
        let rows = runningRows
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
                AOMSectionTitle("Active Sessions", detail: String(rows.count))
                WorkspaceLiveRows(items: rows)
            }
        }
    }

    private var expandedWorkspace: Bool { layout.state.toolGroups }
    private var singleColumn: Bool { layout.state.singleColumn }

    /// The overview has one query field. All Tools has its own filter.
    /// Permission and pause notices stay full-width, never squeezed into
    /// the running summary's slot beside a search field.
    @ViewBuilder private func workspaceStart(_ state: WorkspaceHeroState) -> some View {
        let statusWidth = usesRail ? startWidth : Self.railWidth
        let inline = showsOverview && state.canUseInlineSummary
            && contentWidth >= WorkspaceHubLayout.inlineStatusWidth(rail: statusWidth)
        let columns = inline
            ? AnyLayout(HStackLayout(alignment: .top, spacing: AOMSpace.sectionGap))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: AOMSpace.x2))
        columns {
            if showsOverview {
                AOMLauncherField()
                    .frame(maxWidth: .infinity)
            }
            // In All Tools the adjacent Setup Guide scope already owns that route.
            WorkspaceStatusLine(state: state) { heroAction(state) }
                .frame(width: inline ? statusWidth : nil)
                .frame(minHeight: inline ? AOMSize.commandField : nil)
#if DEBUG || AOM_INTERNAL_PREVIEWS
                .aomPreviewSection("workspace.status", ["state": state.previewName, "overview": showsOverview])
#endif
        }
    }

    /// 9.0: the last captures and copies, for Today's Recent card. Hidden
    /// with Recent Work in Customize.
    private var recentCard: AOMTodayRecentCard {
        AOMTodayRecentCard(captures: showsRecent ? captureSummary.value.head : [],
                           clips: showsRecent ? clipboardSummary.value.head : [],
                           picture: { $0.resolve(in: history.entries, limit: Self.recentLimit)?.thumbnail },
                           openCapture: { openCapture($0, copy: false) },
                           copyClip: { copy($0) },
                           openPage: { appState.selectedMainTab = $0 })
    }

    /// 9.0-e: the engine in a word for Today's pill.
    static func todayStatus(_ state: WorkspaceHeroState) -> String {
        switch state {
        case .running: return "Running"
        case .paused: return "Paused"
        case .automationsPaused: return "Automations paused"
        case .blocked: return "Needs access"
        }
    }

    static func modulesOn(_ state: WorkspaceHeroState) -> Int {
        if case let .running(on, _, _, _) = state { return on }
        return 0
    }

    private func todayPreviewName(_ state: WorkspaceHeroState) -> String {
#if DEBUG || AOM_INTERNAL_PREVIEWS
        return state.previewName
#else
        return ""
#endif
    }

    /// 7.65: the Setup Guide is All Tools' last scope, its search focused.
    private func showGuide() {
        showsOverview = false
        directoryScope = .setup
        focusDirectorySearch = true
    }

    /// Three deep links that the sidebar cannot reach in one step. The
    /// More menu keeps the secondary routes available with the sidebar shut.
    private var workspaceDestinations: some View {
        VStack(alignment: .leading, spacing: 0) {
            AOMSectionTitle("Quick Links") {
                Menu {
                    Button("Setup Guide", systemImage: "book", action: showGuide)
                    Button("Menu Bar", systemImage: "menubar.rectangle") { appState.selectedMainTab = .menuBar }
                    Divider()
                    ForEach(utilityLinks.filter { $0.id != "globalShortcuts" }) { link in
                        Button(action: link.action) { Label(link.title, systemImage: link.symbol) }
                    }
                } label: {
                    HStack(spacing: AOMSpace.x0_5) {
                        Text("More")
                        Image(systemName: "chevron.down").imageScale(.small)
                    }
                    .aomText(AOMFont.callout.weight(.medium), AOMColor.textSecondary)
                    .padding(.horizontal, AOMSpace.x2)
                    .frame(minHeight: AOMIcon.row + AOMSpace.x0_5)
                    .contentShape(Capsule())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .tint(AOMColor.textSecondary)
                .fixedSize()
                .help("Open Setup Guide, Menu Bar or another utility")
                .accessibilityLabel("More links and utilities")
                .aomCoachAnchor("home.quickLinks")
            }
            AOMDivider()
            WorkspaceDestinationKey(title: "Displays", symbol: "display") { DisplayMenu.present() }
            WorkspaceDestinationKey(title: "Audio · Mixer", symbol: AOMSidebarRoutes.symbol(for: .audio), action: openAudio)
                .help("Open Audio on the Mixer tab")
                .accessibilityLabel("Open the Mixer in Audio")
            WorkspaceDestinationKey(title: "Keyboard Shortcuts", symbol: "keyboard") { openSettingsTarget("shortcuts") }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Quick Links")
    }

    private var runningRows: [WorkspaceLiveItem] {
        var rows: [WorkspaceLiveItem] = []
        // The recording strip already owns the timer, Pause and Stop.
        if keepAwake.isActive {
            rows.append(.init(id: "awake", symbol: "cup.and.saucer.fill", title: "Keep Awake",
                              detail: "The Mac stays awake \(keepAwake.remainingDescription ?? "")", button: "Turn Off") {
                keepAwake.stop()
            })
        }
        if micMuted {
            rows.append(.init(id: "mic", symbol: "mic.slash.fill", title: "Microphone muted",
                              detail: "Apps hear silence until you unmute", button: "Unmute") {
                if MicMuteController.shared.isMuted { MicMuteModule.toggleMute() }
                micMuted = MicMuteController.shared.isMuted
            })
        }
        if storeStatus.value.history.allowsCollection(true, engineOn: appState.globalEnabled) {
            let minutes = storeStatus.value.clipboardPauseMinutes
            let detail = minutes > 0 ? "The pause ends in \(minutes) min." : "New copies aren't saved"
            rows.append(.init(id: "clipboard", symbol: "pause.circle.fill", title: "Clipboard history paused",
                              detail: detail, button: "Resume") {
                WorkspaceHistoryState.setCollection(true, in: clipboard, engineOn: appState.globalEnabled)
            })
        }
        // The automation pause has one owner: the full-width status line.
        return rows
    }

    /// ⌘Z stays on the native undo stack. The toast targets only this hide
    /// and never runs another editor's most recent undo operation.
    private func hide(_ id: String, name: String, title: String) {
        guard let receipt = layout.hide(id, name: name, undoManager: undoManager) else { return }
        toast.show("\(title) hidden from Workspace", actionTitle: "Show", undoRegistered: undoManager != nil) {
            [weak layout, weak undoManager, weak toast] in
            guard let layout else { return }
            let shown = layout.show(receipt, undoManager: undoManager)
            if !shown, layout.hidden.contains(id) {
                toast?.show("All Tools changed. Choose what to show in Customize All Tools.", tone: .neutral)
            }
        }
    }

    /// View ▸ Customize Workspace… asks while selecting Workspace; a hidden
    /// page answers when it is selected.
    private func openRequestedCustomize() {
        guard pageActivity.isActive, layout.customizeRequested else { return }
        layout.customizeRequested = false
        showsCustomize = true
    }

    private func move(_ kind: WorkspaceQuickActionKind, by offset: Int) {
        layout.change("Move Quick Action", undoManager: undoManager) { $0.move(kind, by: offset) }
    }

    private func move(_ kind: WorkspaceQuickActionKind, before target: WorkspaceQuickActionKind) {
        layout.change("Move Quick Action", undoManager: undoManager) { $0.move(kind, before: target) }
    }

    /// The items every tile's context menu ends with.
    @ViewBuilder
    private func tileMenu(_ module: AOMModule) -> some View {
        Divider()
        Button("Hide from Workspace") {
            hide(AOMWorkspaceLayout.tileID(module), name: "Tile", title: module.title)
        }
        Button("Customize All Tools…") { showsCustomize = true }
    }

    private func newAutomation() {
        appState.selectedMainTab = .gestures
        appState.showingAddTrigger = true
    }

    // MARK: Layout

    static let railWidth: CGFloat = 260
    private var showsRecent: Bool { layout.shows(.recent) }
    private var showsSummary: Bool { layout.shows(.today) || layout.shows(.thisMac) }
    private var usesRail: Bool {
        showsOverview && WorkspaceHubLayout.showsRail(
            contentWidth: contentWidth, railWidth: Self.railWidth,
            hasContent: showsRecent || showsSummary)
    }

    /// Keep the command list narrow even on an external display. The remainder
    /// belongs to the user's content, especially long clip and capture titles.
    private var startWidth: CGFloat {
        usesRail ? min(320, max(Self.railWidth, contentWidth / 3)) : contentWidth
    }

    @ViewBuilder
    private func workbench(_ snapshot: WorkspaceSnapshot) -> some View {
        if usesRail {
            HStack(alignment: .top, spacing: AOMSpace.sectionGap) {
                VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                    if showsRecent { recentActivity(snapshot.recent) }
                    if showsSummary { overview(snapshot.runs) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                    if layout.shows(.quickActions) { quickActions(snapshot.runs) }
                    workspaceDestinations
                }
                .frame(width: startWidth, alignment: .leading)
            }
        } else {
            if showsRecent { recentActivity(snapshot.recent) }
            if layout.shows(.quickActions) { quickActions(snapshot.runs) }
            workspaceDestinations
            if showsSummary { overview(snapshot.runs) }
        }
        // User-enabled groups use the whole width, not a third grid inside
        // one of the columns. All Tools is always available in the toolbar.
        if expandedWorkspace {
            if layout.shows(.tools) { toolModules(snapshot) }
            if layout.shows(.productivity) { productivityModules }
            utilities
        }
    }

    /// Only build the selected summary, even on narrow windows. In particular
    /// a hidden This Mac must not start a two-second sensor monitor.
    private func overview(_ runs: WorkspaceRunIndex) -> some View {
        let parts = [AOMWorkspaceLayout.Part.today, .thisMac].filter(layout.shows)
        return Group {
            // 8.15: a wide window shows Today and This Mac together instead of
            // hiding one behind a switch (the page's empty lower half).
            if parts.count > 1 && contentWidth >= Self.bothSummariesWidth {
                VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                    summary(.today, runs: runs)
                    summary(.thisMac, runs: runs)
                }
            } else {
                switchedOverview(runs, parts: parts)
            }
        }
    }

    /// Content width from which Today and This Mac both show.
    static let bothSummariesWidth: CGFloat = 900

    private func summary(_ part: AOMWorkspaceLayout.Part, runs: WorkspaceRunIndex) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
            HStack(spacing: AOMSpace.x2) {
                Text(part.title).font(AOMFont.section).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if part == .thisMac {
                    AOMCardLink("System Tools") { appState.selectedMainTab = .tools }
                } else if !showsRecent {
                    AOMCardLink("Recap") { appState.selectedMainTab = .insights }
                }
            }
            .padding(.horizontal, AOMSpace.rowInset)
            if part == .thisMac { WorkspaceSystemCard().aomCard(padding: 0) }
            else { todayCard(runs) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func switchedOverview(_ runs: WorkspaceRunIndex, parts: [AOMWorkspaceLayout.Part]) -> some View {
        let shown = WorkspaceRailChoice.resolve(railPart, available: parts)
        return VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
            if let shown {
                HStack(spacing: AOMSpace.x2) {
                    if parts.count > 1 {
                        Picker("Overview", selection: Binding(get: { shown }, set: { railPart = $0.rawValue })) {
                            ForEach(parts) { Text(WorkspaceRailChoice.shortTitle($0)).tag($0) }
                        }
                        .aomSegmented()
                        .labelsHidden()
                        .frame(maxWidth: Self.railWidth)
                        .help("Today or This Mac")
                    } else {
                        Text(shown.title).font(AOMFont.section).accessibilityAddTraits(.isHeader)
                    }
                    Spacer(minLength: 0)
                    if shown == .thisMac {
                        AOMCardLink("System Tools") { appState.selectedMainTab = .tools }
                    } else if !showsRecent {
                        AOMCardLink("Recap") { appState.selectedMainTab = .insights }
                    }
                }
                .padding(.horizontal, AOMSpace.rowInset)
                if shown == .thisMac { WorkspaceSystemCard().aomCard(padding: 0) }
                else { todayCard(runs) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Hero

    // Small buttons like the rest of the page: the hero is a status line,
    // not a billboard.
    @ViewBuilder
    private func heroAction(_ state: WorkspaceHeroState) -> some View {
        switch state {
        case .running:
            // 7.67 (redesign P1): a status menu — Pause and the way to every
            // tool, each two clicks away — instead of a bare pause button.
            Menu {
                Button("Pause AOM", systemImage: "pause.fill") {
                    if appState.globalEnabled { appState.toggleGlobalEnabled() }
                }
                .help("Pause every gesture, shortcut, snap and clipboard capture")
                Divider()
                if showsOverview {
                    Button("All Tools", systemImage: "square.grid.2x2") { showsOverview = false }
                } else {
                    Button("Now", systemImage: "clock") { showsOverview = true }
                }
                Button("Recap", systemImage: "chart.bar") { appState.selectedMainTab = .insights }
            } label: {
                Label("Status", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            // 8.3 (UI pass): a secondary menu, grey like Quick Links' More;
            // the accent blue made it look like the row's one action.
            .tint(AOMColor.textSecondary)
            .fixedSize()
            .help(showsOverview ? "Pause AOM, or open All Tools or Activity" : "Pause AOM, or open Now or Activity")
            .accessibilityLabel("Status menu")
            .aomCoachAnchor("home.pause")
        case .paused:
            Button {
                if !appState.globalEnabled { appState.toggleGlobalEnabled() }
            } label: {
                Label("Resume AOM", systemImage: "play.fill")
            }
            .aomPrimaryButton()
        case .automationsPaused(let pause):
            if !pause.recordingMacro {
                Button {
                    guard appState.globalEnabled else { return }
                    TriggerSuppression.shared.resumeGlobalPause(matching: pause)
                    automationPause = TriggerSuppression.shared.globalPause
                } label: {
                    Label("Resume Automations", systemImage: "play.fill")
                }
                .aomPrimaryButton()
            }
        case .blocked(let permission, _):
            Button("Allow \(permission.shortTitle)…") { _ = permission.openSettings() }
                .aomPrimaryButton()
        }
    }

    private var recordingStrip: some View {
        HStack(spacing: AOMSpace.x2) {
            WorkspaceRecordingGlyph(paused: storeStatus.value.recordingPaused)
            Text(storeStatus.value.recordingPaused ? "Recording paused" : "Recording screen")
                .font(AOMFont.headline)
            // 7.53: the only part of the page that changes every second.
            WorkspaceRecordingClock()
            Spacer(minLength: AOMSpace.x2)
            Button(storeStatus.value.recordingPaused ? "Resume" : "Pause") { recording.togglePause() }
                .buttonStyle(AOMSoftButtonStyle())
            Button {
                stopRecording()
            } label: {
                Label("Stop", systemImage: "stop.fill")
            }
            .aomPrimaryButton()
            .tint(AOMColor.recording)
        }
        .padding(.horizontal, AOMSpace.x2)
        .frame(minHeight: AOMSize.rowStandard + AOMSpace.x0_5)
        // Concentric with the hero card around it.
        .background(AOMTone.recording.wash(increasedContrast: false),
                    in: RoundedRectangle(cornerRadius: AOMRadius.concentric(AOMRadius.card, inset: AOMSpace.x2),
                                         style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Recording")
    }

    static func elapsed(_ seconds: Int) -> String { AOMFormatters.clock(seconds) }

    private func setupCard(_ snapshot: WorkspaceSnapshot) -> some View {
        let accessibility = snapshot.status(.accessibility)
        let screen = snapshot.status(.screenRecording)
        let steps = [
            WorkspaceSetupItem(number: 1, title: "Allow Accessibility",
                               detail: "Lets gestures and shortcuts move windows and press keys.",
                               done: accessibility == .granted, actionTitle: "Allow…") {
                _ = AOMPermission.accessibility.openSettings()
            },
            WorkspaceSetupItem(number: 2, title: "Allow Screen Recording",
                               detail: "Needed only for Capture and Record.",
                               done: screen == .granted, actionTitle: "Allow…") {
                _ = AOMPermission.screenRecording.openSettings()
            },
            WorkspaceSetupItem(number: 3, title: "Create your first automation",
                               detail: "Connect a gesture, key or mouse button to an action.",
                               done: !triggers.isEmpty, actionTitle: "New Automation", action: newAutomation)
        ]
        // The header's prominent "Allow Accessibility…" already asks for step 1;
        // one prominent button per action, so the step's own stays bordered then.
        var heroAsksForNext = false
        if case .blocked(let permission, _) = snapshot.hero, permission == .accessibility, accessibility != .granted {
            heroAsksForNext = true
        }
        let anyDone = steps.contains(where: \.done)
        let expanded = Binding(get: { setupExpandedChoice ?? !anyDone }, set: { setupExpandedChoice = $0 })
        return WorkspaceSetupCard(steps: steps, expanded: expanded, prominentNext: !heroAsksForNext,
                                  skip: { withAnimation(AOMMotion.standard) { setupSkipped = true } },
                                  tour: { appState.showTutorialRequested = true })
    }

    // MARK: Needs attention

    private func notices(_ items: [WorkspaceAttention], suggestions: Bool) -> some View {
        let heading = suggestions ? "Suggestions" : "Needs Attention"
        let shown = suggestions || showsAllAttention ? items : Array(items.prefix(Self.attentionLimit))
        return VStack(alignment: .leading, spacing: 0) {
            if !suggestions || items.count > 1 {
                AOMSectionTitle(heading, detail: "\(items.count)") {
                    if !suggestions && items.count > Self.attentionLimit {
                        AOMCardLink(showsAllAttention ? "Show Less" : "Show All",
                                    symbol: showsAllAttention ? "chevron.up" : "chevron.down") {
                            showsAllAttention.toggle()
                        }
                    }
                }
            }
            AOMDivider()
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
                WorkspaceAttentionRow(item: item, showsDivider: index > 0) {
                    hide(item.id, name: "Suggestion", title: "Suggestion")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(heading)
    }

    /// A disabled optional tool is not a fault. The permission the hero's
    /// primary action already fixes, and what the setup strip already asks
    /// for, are not repeated here.
    fileprivate func attentionItems(hero: WorkspaceHeroState, setup: Bool) -> [WorkspaceAttention] {
        var items: [WorkspaceAttention] = []
        let missing = permissions.filter { $0.1 == .denied || $0.1 == .notDetermined }.map(\.0)
        for permission in missing {
            // 7.40.2: the status line counts every missing permission and its
            // Allow… takes them one by one, so no row repeats them meanwhile.
            if case .blocked = hero { continue }
            if setup, permission == .accessibility || permission == .screenRecording { continue }
            items.append(WorkspaceAttention(id: "permission.\(permission.rawValue)", kind: .fixNow, tone: .warning,
                                            text: permission.attentionSentence,
                                            actionTitle: "Allow…") { _ = permission.openSettings() })
        }
        for module in AOMModule.allCases {
            guard let text = moduleAttention[module] else { continue }
            items.append(WorkspaceAttention(id: "module.\(module.rawValue)", kind: .fixNow, tone: .warning,
                                            text: "\(module.title): \(text)",
                                            actionTitle: "Open \(module.title)") { appState.selectedMainTab = module.tab })
        }
        if let conflict = shortcutConflict {
            let alternative = ShortcutConflicts.alternativeHistoryShortcut
            items.append(WorkspaceAttention(
                id: "conflict.history", kind: .fixNow, tone: .warning,
                text: "\(conflict.shortcut.displayString) is also used by \(conflict.appName). Clipboard History may not open with it.",
                actionTitle: "Use \(alternative.displayString)") {
                    ClipboardShortcuts.shared.setShortcut(alternative, for: .history)
                    shortcutConflict = nil
                })
        }
        if let notice = WorkspaceStorageNotice(status: storeStatus.value.history.storage, loading: storeStatus.value.history.loading) {
            // A failure to save history must not disappear below Show All.
            items.insert(WorkspaceAttention(id: "clipboard.storage", kind: .fixNow, tone: .danger,
                                            text: notice.message, actionTitle: notice.actionTitle) {
                notice.perform(openClipboard: { appState.selectedMainTab = .clipboard },
                               retry: { Task { await clipboard.retrySavingNow() } })
            }, at: 0)
        }
        if !setup && needsFirstAutomation {
            items.append(WorkspaceAttention(id: "suggest.automation", kind: .suggestion, tone: .info,
                                            text: "Connect a gesture, key or mouse button to an action.",
                                            actionTitle: "New Automation", action: newAutomation))
        }
        if let offer = WorkspaceEntryPolicy.tilingOffer(engine: appState.globalEnabled,
                                                       drag: appState.currentPreset.snappingEnabled,
                                                       swipe: titleBarSnapOn, zones: appState.effectiveSnapZones) {
            let draft = SnapProfileDraft(preset: appState.currentPreset, displays: appState.displayIDs)
            let prompt = offer == .enable ? "Use your saved snap zones when dragging windows."
                                          : "Choose where to drop windows and preview the layout first."
            items.append(WorkspaceAttention(id: "suggest.tiling", kind: .suggestion, tone: .info, text: prompt,
                                            actionTitle: offer == .enable ? "Turn On" : "Set Up Tiling") {
                guard appState.globalEnabled, !appState.currentPreset.snappingEnabled,
                      !UserDefaults.standard.bool(forKey: TitleBarWindowSnap.enabledKey) else { return }
                guard offer == .enable else { appState.selectedMainTab = .snapping; return }
                let screens = NSScreen.screens
                guard draft.isCurrent(.init(preset: appState.currentPreset, displays: appState.displayIDs),
                                      liveIDs: screens.compactMap(DisplayTopology.identifier), screenCount: screens.count) else {
                    toast.show("Display setup changed. Review Window Tiling first.", tone: .warning)
                    return
                }
                appState.setSnappingEnabled(true)
            })
        }
        return items.filter { $0.kind != .suggestion || !layout.hidden.contains($0.id) }
    }

    // MARK: Modules

    static let toolModuleList: [AOMModule] = [.automation, .tiling, .capture, .clipboard, .audio, .systemTools]
    static let productivityModuleList: [AOMModule] = [.folderRules, .textActions, .files, .focus]

    /// The same controls and commands in both the grid and the row layout.
    private func moduleGrid<Content: View>(count: Int, @ViewBuilder content: () -> Content) -> some View {
        let columns = WorkspaceHubLayout.toolColumns(width: contentWidth, count: count, singleColumn: singleColumn)
        let track = GridItem(.flexible(), spacing: AOMSpace.tileGap, alignment: .top)
        return LazyVGrid(columns: Array(repeating: track, count: columns),
                         alignment: .leading, spacing: AOMSpace.tileGap, content: content)
            .environment(\.workspaceCardLayout, columns > 1)
    }

    private func toolModules(_ snapshot: WorkspaceSnapshot) -> some View {
        let shown = Self.toolModuleList.filter(layout.shows)
        return VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
            AOMSectionTitle("Tools", detail: "\(snapshot.toolsOnCount) of \(Self.toolModuleList.count) ready",
                            help: "Includes System Tools and Capture when screen recording is allowed. The total above also includes Productivity.")
            if shown.isEmpty {
                hiddenTilesRow("Every Tools tile is hidden.")
            } else {
                moduleGrid(count: shown.count) {
                    ForEach(shown) { module in
                        tile(module, snapshot)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tools")
    }

    /// Folder Rules, Text Actions, Files and Focus, each drawn from the live
    /// status its module publishes on `AOMModuleStatusBoard`.
    private var productivityModules: some View {
        let shown = Self.productivityModuleList.filter(layout.shows)
        return VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
            WorkspaceProductivityTitle()
            if shown.isEmpty {
                hiddenTilesRow("Every Productivity tile is hidden.")
            } else {
                moduleGrid(count: shown.count) {
                    ForEach(shown) { module in
                        if let status = AOMModuleStatusBoard.status(for: module) {
                            AOMModuleStatusTile(status: status, open: { appState.selectedMainTab = module.tab }) {
                                tileMenu(module)
                            }
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Productivity")
    }

    private func hiddenTilesRow(_ message: String) -> some View {
        AOMInlineEmpty(symbol: "eye.slash", message: message, actionTitle: "Customize…") { showsCustomize = true }
            .aomCard(padding: 0)
    }

    /// Measured width of the content column (drives the grid and the
    /// overview's column count).
    @State private var contentWidth: CGFloat = 1000

    private static func plural(_ count: Int, _ noun: String) -> String {
        count == 1 ? noun : noun + "s"
    }

    @ViewBuilder
    private func tile(_ module: AOMModule, _ snapshot: WorkspaceSnapshot) -> some View {
        let globalPaused = !appState.globalEnabled
        switch module {
        case .automation:
            let enabled = snapshot.runs.plan.enabledCount
            let latest = snapshot.lastRun
            AOMModuleTile(.automation,
                          metric: "\(triggers.count)", unit: Self.plural(triggers.count, "automation"),
                          status: globalPaused ? "Paused" : (triggers.isEmpty ? "Create one to start"
                              : "\(enabled) on" + (latest.map { ", last ran \(AOMRelativeTime.string($0).lowercased())" } ?? "")),
                          statusTone: globalPaused ? .neutral : nil,
                          history: weekCache.counts(.actions, dates: snapshot.runs.plan.timestamps, now: graphDay),
                          active: !globalPaused && enabled > 0,
                          menuButton: true,
                          open: { appState.selectedMainTab = .gestures }) {
                if triggers.isEmpty {
                    Button("Create…", action: newAutomation).buttonStyle(AOMSoftButtonStyle())
                } else {
                    WorkspaceTileChevron()
                }
            } menu: {
                Button("New Automation", action: newAutomation)
                tileMenu(.automation)
            }
        case .tiling:
            let zones = appState.effectiveSnapZones.filter(\.isEnabled).count
            let drag = appState.currentPreset.snappingEnabled
            // 7.53.7 (A02): "on" only when it can snap — a layout enabled and
            // the monitor listening, not the switch alone.
            let dragState = !drag ? "Drag off" : zones == 0 ? "Drag on, no area enabled"
                : appState.snapIsWorking ? "Drag on" : "Drag not listening"
            let swipeState = titleBarSnapOn ? "swipes on" : "swipes off"
            AOMModuleTile(.tiling,
                          metric: "\(zones)", unit: Self.plural(zones, "snap area"),
                          status: globalPaused ? "Paused" : dragState + " · " + swipeState,
                          statusTone: globalPaused ? .neutral : drag && !appState.snapIsWorking ? .warning : nil,
                          active: appState.snapIsWorking,
                          menuButton: true,
                          open: { appState.selectedMainTab = .snapping }) {
                Toggle("Drag to Snap", isOn: Binding(get: { appState.currentPreset.snappingEnabled },
                                                     set: { appState.setSnappingEnabled($0) }))
                    .disabled(globalPaused)
                    .help("Place windows by dragging them to an edge, corner or snap area")
            } menu: {
                if !globalPaused {
                    Button(drag ? "Turn Off Drag to Snap" : "Turn On Drag to Snap") { appState.setSnappingEnabled(!drag) }
                }
                tileMenu(.tiling)
            }
        case .capture:
            let counts = weekCache.counts(.captures, dates: captureSummary.value.recent, now: graphDay)
            let count = counts.last ?? 0
            let needsSetup = snapshot.status(.screenRecording) != .granted && snapshot.status(.screenRecording) != nil
            AOMModuleTile(.capture,
                          metric: "\(count)", unit: count == 1 ? "capture today" : "captures today",
                          status: storeStatus.value.recording ? "Recording"
                              : (needsSetup ? "Needs Screen Recording"
                                 : (history.entries.first.map { "Last: \($0.kind.displayName) · \(AOMRelativeTime.string($0.capturedAt).lowercased())" }
                                    ?? "No captures yet")),
                          statusTone: storeStatus.value.recording ? .recording : (needsSetup ? .warning : nil),
                          history: counts,
                          active: !needsSetup,
                          running: storeStatus.value.recording,
                          menuButton: true,
                          open: { appState.selectedMainTab = .capture }) {
                if storeStatus.value.recording {
                    Button {
                        stopRecording()
                    } label: { Label("Stop Recording", systemImage: "stop.fill") }
                        .labelStyle(.iconOnly)
                        .buttonStyle(AOMSoftButtonStyle())
                        .help("Stop Recording")
                } else if needsSetup {
                    Button("Set Up…") { _ = AOMPermission.screenRecording.openSettings() }
                        .buttonStyle(AOMSoftButtonStyle())
                        .help("Allow Screen Recording in System Settings")
                } else {
                    Button { CaptureCoordinator.shared.captureArea() } label: {
                        Label("Capture Area", systemImage: "viewfinder")
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(AOMSoftButtonStyle())
                    .help("Capture Area" + (captureKeys(.captureArea).map { " (\($0))" } ?? ""))
                }
            } menu: {
                if !needsSetup && !storeStatus.value.recording {
                    AOMFeatureMenus.menuItems(AOMFeatureMenus.capture())
                    Button("Record Screen") { recording.promptAndStartRecording() }
                }
                tileMenu(.capture)
            }
        case .clipboard:
            let count = clipboardSummary.value.count
            let pinnedCount = clipboardSummary.value.pinned
            let clipStatus = storeStatus.value
            // 7.40.2: the line says whether copies are saved: AOM paused and
            // a locked Keychain stop saving too, not only Clipboard's pause.
            let savingStatus = clipStatus.history.status(engineOn: !globalPaused,
                                                         resumesSoon: clipStatus.clipboardPauseMinutes > 0)
            let saving = savingStatus.isSaving
            AOMModuleTile(.clipboard,
                          metric: clipStatus.history.loading && count == 0 ? "" : count.formatted(),
                          unit: clipStatus.history.loading && count == 0 ? nil : Self.plural(count, "item"),
                          status: savingStatus == .locked && clipStatus.history.loading ? "Unlocking history"
                              : savingStatus.tileStatus + (saving && pinnedCount > 0 ? ", \(pinnedCount) pinned" : ""),
                          statusTone: savingStatus.tone,
                          history: weekCache.counts(.created, dates: clipboardSummary.value.created, now: graphDay),
                          active: saving,
                          menuButton: true,
                          open: { appState.selectedMainTab = .clipboard }) {
                clipboardTileControl(savingStatus, globalPaused: globalPaused)
            } menu: {
                // The same commands as the menu bar panel's Clipboard menu.
                AOMFeatureMenus.menuItems(AOMFeatureMenus.clipboard())
                tileMenu(.clipboard)
            }
        case .audio:
            let custom = audioDisplay.value.customApps
            let detail = [outputDevice.map { "Output: \($0)" }, audio.eqEnabled ? "EQ \(audio.eqPreset)" : nil].compactMap { $0 }
            AOMModuleTile(.audio,
                          // The switch says on or off; the figure is the
                          // per-app settings, kept while App Audio is off.
                          metric: "\(custom)",
                          unit: custom == 1 ? "app setting" : "app settings",
                          status: !audio.isSupported ? "Needs macOS 14.2 or later"
                              : (audio.soundEnabled ? (detail.isEmpty ? "Per-app volume and effects" : ListFormatter.localizedString(byJoining: detail))
                                 : "Apps play directly"),
                          statusTone: audio.soundEnabled ? nil : .neutral,
                          active: audio.soundEnabled,
                          open: openAudio) {
                Toggle("App Mixing", isOn: Binding(get: { audio.soundEnabled }, set: { audio.soundEnabled = $0 }))
                    .disabled(!audio.isSupported)
                    .help(audio.soundEnabled ? "Turn off per-app volume and effects" : "Turn on per-app volume and effects")
            } menu: {
                if audio.isSupported {
                    let target = !audio.soundEnabled
                    Button(target ? "Turn On App Mixing" : "Turn Off App Mixing") {
                        if audio.isSupported && audio.soundEnabled != target { audio.soundEnabled = target }
                    }
                }
                tileMenu(.audio)
            }
        case .folderRules, .textActions, .files, .focus:
            if let status = AOMModuleStatusBoard.status(for: module) {
                AOMModuleStatusTile(status: status, open: { appState.selectedMainTab = module.tab })
            }
        case .systemTools:
            AOMModuleTile(.systemTools,
                          metric: "\(SystemToolsInventory.count)", unit: "tools",
                          status: keepAwake.isActive ? "Keep Awake \(keepAwake.remainingDescription ?? "on")"
                              : SystemToolsInventory.subtitle,
                          statusTone: keepAwake.isActive ? .info : nil,
                          active: true,
                          menuButton: true,
                          open: { appState.selectedMainTab = .tools }) {
                WorkspaceTileChevron()
            } menu: {
                Section("Keep Awake") { AOMFeatureMenus.menuItems(AOMFeatureMenus.keepAwake()) }
                tileMenu(.systemTools)
            }
        }
    }

    /// A slow initial read must not take away the option to stop collecting.
    /// An explicit retry can never dismiss the archive review step.
    @ViewBuilder
    private func clipboardTileControl(_ status: ClipboardSavingStatus, globalPaused: Bool) -> some View {
        switch status {
        case .locked where storeStatus.value.history.loading:
            clipboardProgress
        case .locked:
            Button("Try Again") { Task { await clipboard.retrySavingNow() } }
                .buttonStyle(AOMSoftButtonStyle())
                .help("Ask macOS to unlock clipboard history again")
        case .unreadable:
            Button("Review…") { appState.selectedMainTab = .clipboard }
                .buttonStyle(AOMSoftButtonStyle())
                .help("Review storage recovery in Clipboard")
        case .historyOff:
            // 7.53.7 (A01): turned off in Settings; only Settings turns it on.
            Button("Settings…") { AOMModuleSwitches.openSettings(.clipboard) }
                .buttonStyle(AOMSoftButtonStyle())
                .help("Clipboard History is off in Settings")
        default:
            HStack(spacing: AOMSpace.x1) {
                if status == .loading { clipboardProgress }
                Toggle("Save clipboard history", isOn: Binding(
                    get: { !storeStatus.value.history.paused && !globalPaused },
                    set: { WorkspaceHistoryState.setCollection($0, in: clipboard, engineOn: appState.globalEnabled) }))
                    .disabled(!storeStatus.value.history.allowsCollection(storeStatus.value.history.paused, engineOn: !globalPaused))
                    .help(globalPaused ? "AOM is paused: nothing is collected until you resume AOM"
                          : storeStatus.value.history.paused ? "Resume clipboard history" : "Stop saving what you copy until you resume")
            }
        }
    }

    private var clipboardProgress: some View {
        AOMDelayedProgress(delay: .milliseconds(300)) {
            ProgressView().controlSize(.small)
                .accessibilityLabel("Unlocking clipboard history")
        }
    }

    private func openAudio() {
        WorkspaceEntryPolicy.audioMixer(in: appState)
    }

    private func captureKeys(_ action: CaptureShortcutAction) -> String? {
        CaptureShortcuts.shared.shortcut(for: action)?.displayString
    }

    // MARK: Quick actions

    /// The first commands are always the user's pins, in their existing order.
    /// Do not build hidden buttons or read their shortcut settings until opened.
    private func quickActions(_ runs: WorkspaceRunIndex) -> some View {
        let kinds = layout.visibleQuickActions
        let plan = WorkspaceStartPlan(pinCount: runs.plan.pinOffsets.count, actionCount: kinds.count,
                                      width: startWidth, expanded: showAllCommands)
        let columns = Array(repeating: GridItem(.flexible(), spacing: AOMSpace.x2), count: plan.columns)
        return VStack(alignment: .leading, spacing: 0) {
            AOMSectionTitle("Quick Actions") {
                if plan.canExpand {
                    AOMCardLink(showAllCommands ? "Show Less" : "Show All (\(plan.total))",
                                symbol: showAllCommands ? "chevron.up" : "chevron.down") {
                        showAllCommands.toggle()
                    }
                    .accessibilityLabel(showAllCommands ? "Show fewer quick actions" : "Show all \(plan.total) quick actions")
                }
            }
            AOMDivider()
            if plan.total == 0 {
                AOMInlineEmpty(symbol: "eye.slash", message: "Quick actions hidden", actionTitle: "Customize…") {
                    showsCustomize = true
                }
            } else {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 0) {
                    ForEach(runs.pins(limit: plan.visiblePins)) { trigger in
                        pinnedAction(trigger)
                    }
                    ForEach(kinds.prefix(plan.visibleActions)) { kind in
                        quickActionTile(kind)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Quick Actions")
        .aomCoachAnchor("home.quickActions")
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("workspace.actions", ["total": plan.total, "expanded": showAllCommands])
#endif
    }

    private func pinnedAction(_ trigger: Trigger) -> some View {
        let command = WorkspacePinnedCommand(trigger)
        return WorkspaceQuickAction(trigger.displayName, symbol: command.canRun ? "pin.fill" : "pin",
                                    active: command.canRun, keys: command.shortcut,
                                    running: runStates[trigger.id] == .running,
                                    failed: { if case .failed = runStates[trigger.id] { return true }; return false }(),
                                    help: command.label, pinned: true) {
            if command.canRun { run(trigger) } else { open(trigger) }
        }
        .contextMenu {
            if command.canRun { Button("Run") { run(trigger) } }
            Button("Open in Automation") { open(trigger) }
            Divider()
            Button("Unpin from Workspace") {
                if validate(trigger) { appState.toggleFavorite(trigger) }
            }
        }
    }

    // MARK: Utilities: the deeper settings, one click away

    private func openSettingsTarget(_ target: String) {
        openSettings()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            NotificationCenter.default.post(name: .aomShowSettingsCategory, object: target)
        }
    }

    private var utilityLinks: [WorkspaceLink] {
        [
            WorkspaceLink(id: "hyperKey", title: "Hyper Key & Remaps", detail: "Caps Lock as ⌃⌥⌘⇧, key remaps",
                        symbol: "command.square") { openSettingsTarget("automation") },
            WorkspaceLink(id: "inputSources", title: "Input Sources", detail: "Switch Korean and English by app",
                        symbol: "globe") { openSettingsTarget("input") },
            WorkspaceLink(id: "linkRules", title: "Browser Links", detail: "Route URLs, strip tracking tags",
                        symbol: "arrow.triangle.branch") { openSettingsTarget("sheet:linkRules") },
            WorkspaceLink(id: "floatingWidgets", title: "Floating Menus", detail: "Palettes and screen widgets",
                        symbol: "menubar.rectangle") { FloatingMenuController.shared.edit() },
            WorkspaceLink(id: "snapZones", title: "Snap Zones", detail: "Drop areas and display layouts",
                        symbol: "rectangle.split.3x3") { appState.selectedMainTab = .snapping },
            WorkspaceLink(id: "clickHints", title: "Click Hints", detail: "Click anything from the keyboard",
                        symbol: "keyboard") { appState.selectedMainTab = .textActions },
            WorkspaceLink(id: "audioMixer", title: "Floating Mixer", detail: "Per-app volume and EQ",
                        symbol: "slider.vertical.3") { AppAudioMixerService.shared.showPanel() },
            WorkspaceLink(id: "globalShortcuts", title: "Shortcuts", detail: "Capture, clipboard and tool keys",
                        symbol: "keyboard.badge.ellipsis") { openSettingsTarget("shortcuts") }
        ]
    }

    private var utilities: some View {
        let links = utilityLinks
        let columns = WorkspaceHubLayout.toolColumns(width: contentWidth, count: links.count, singleColumn: singleColumn)
        return VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
            AOMSectionTitle("Utilities")
            WorkspaceLinkGrid(links: links, columns: columns)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Utilities")
    }

    private func quickActionTile(_ kind: WorkspaceQuickActionKind) -> some View {
        let command = WorkspaceCommand(kind, recording: storeStatus.value.recording, muted: micMuted)
        let perform = {
            // Never restart a session (or mute a mic) from a stale Stop,
            // End or Unmute label while the four-second poll catches up.
            guard command.matches(recording: recording.isRecording, muted: MicMuteController.shared.isMuted) else {
                micMuted = MicMuteController.shared.isMuted
                toast.show("The state changed. Check the updated action and try again.")
                return
            }
            if kind == .recordScreen && recording.isRecording { stopRecording() } else { kind.run() }
            if kind == .muteMicrophone { micMuted = MicMuteController.shared.isMuted }
        }
        return WorkspaceQuickActionCell(command: command, accepts: { $0 != kind },
                                        drop: { dragged in move(dragged, before: kind) }, action: perform)
        .contextMenu {
            Button(command.title, action: perform)
            Button("Open \(kind.module.title)") { appState.selectedMainTab = kind.module.tab }
            Divider()
            if let first = layout.visibleQuickActions.first, first != kind {
                Button("Move to First Command") { move(kind, before: first) }
            }
            if layout.canMove(kind, by: -1) { Button("Move Earlier") { move(kind, by: -1) } }
            if layout.canMove(kind, by: 1) { Button("Move Later") { move(kind, by: 1) } }
            Button("Remove from Quick Actions", role: .destructive) { hide(kind.layoutID, name: "Quick Action", title: kind.title) }
            Button("Customize All Tools…") { showsCustomize = true }
        }
    }

    /// 7.40.2: Workspace stops a recording the way Capture does: a take that
    /// couldn't be finished says so in red with the reason, instead of
    /// "Recording saved" over an empty history. The HUD already says
    /// "Recording Saved"; the toast says where it went.
    private func stopRecording() {
        Task {
            do {
                if try await recording.stopRecording() != nil { toast.show("Added to Capture history") }
            } catch {
                toast.show("Couldn't save the recording because \(error.localizedDescription)", tone: .danger)
            }
        }
    }

    private func validate(_ trigger: Trigger) -> Bool {
        guard WorkspaceEntryPolicy.stillCurrent(trigger, in: triggers) else {
            toast.show("This automation changed. Check the updated action and try again.")
            return false
        }
        return true
    }

    private func run(_ trigger: Trigger) {
        guard validate(trigger) else { return }
        runStates[trigger.id] = .running
        ActionExecutor.executeActions(trigger.actions, fromTrackpad: trigger.input.category == .trackpad,
                                      triggerID: trigger.id) { ok in
            DispatchQueue.main.async {
                runStates[trigger.id] = ok ? .succeeded(Date()) : .failed(Date())
                // 7.40.2: a failure is red, as on the Automation page, and the
                // row keeps its failed state after the toast is gone.
                toast.show(ok ? "Ran “\(trigger.displayName)”" : "“\(trigger.displayName)” failed or was stopped",
                           tone: ok ? .success : .danger)
            }
        }
    }

    private func open(_ trigger: Trigger) {
        guard validate(trigger) else { return }
        appState.selectedTrigger = trigger
        appState.selectedActivationGroupID = trigger.activationGroupID
        if trigger.activationGroupID == nil {
            if let bundle = trigger.appBundleID, !bundle.isEmpty,
               let target = appState.currentPreset.appTargets.first(where: { $0.bundleID == bundle }) {
                appState.selectedAppTarget = target
            } else {
                appState.selectedAppTarget = .allApps
            }
        }
        appState.selectedMainTab = .gestures
    }

    // MARK: Recent work

    private func recentActivity(_ events: [WorkspaceActivity]) -> some View {
        AOMSection("Recent Work", accessory: {
            AOMCardLink("Recap") { appState.selectedMainTab = .insights }
                .help("Open automation activity")
        }) {
            if events.isEmpty {
                AOMInlineEmpty(symbol: "clock.arrow.circlepath", message: "Runs, captures and copies appear here.",
                               actionTitle: "All Tools") { showsOverview = false }
            } else {
                ForEach(Array(events.enumerated()), id: \.element.id) { index, event in
                    WorkspaceActivityRow(event: event, showsDivider: index > 0)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Recent Work")
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("workspace.recent", ["count": events.count])
#endif
    }

    // MARK: Today

    /// Reuse the existing visible-only refresh for midnight, sleep and
    /// time-zone changes. No extra timer and no idle invalidations.
    private func refreshGraphDay() {
        let today = Calendar.current.startOfDay(for: Date())
        if graphDay != today { graphDay = today }
    }

    /// Counts from the logs AOM already keeps: fired automations
    /// (GestureStatistics), captures (CaptureHistory) and copies
    /// (ClipboardStore), for today and each of the last seven days.
    private func week(_ runs: WorkspaceRunIndex) -> [WorkspaceDay] {
        weekCache.days(actions: runs.plan.timestamps,
                       captures: captureSummary.value.recent,
                       copies: clipboardSummary.value.copied, now: graphDay)
    }

    private func todayCard(_ runs: WorkspaceRunIndex) -> some View {
        let days = week(runs)
        let today = days.last ?? WorkspaceDay(date: Date(), actions: 0, captures: 0, copies: 0)
        return HStack(spacing: 0) {
            ForEach(WorkspaceDay.Kind.allCases) { kind in
                // The bars need the wide layout's room; a narrow strip keeps the figures.
                WorkspaceFigure(value: today.count(kind), kind: kind,
                                week: contentWidth >= Self.bothSummariesWidth ? days.map { $0.count(kind) } : []) {
                    appState.selectedMainTab = kind.destination
                }
                .overlay(alignment: .leading) {
                    if kind != .actions {
                        AOMDivider(axis: .vertical).padding(.vertical, AOMSpace.x3)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Today")
    }

    // MARK: Recent activity

    fileprivate func recentEvents(using index: WorkspaceRunIndex) -> [WorkspaceActivity] {
        let captures = captureSummary.value.head
        let clips = clipboardSummary.value.head
        let order = index.recent(captures: captures, clips: clips, limit: Self.recentLimit, lookback: Self.runLookback)
        return order.rows.map { row in
            switch row.source {
            case .run(let offset):
                let event = index.events[offset]
                let trigger = index.resolve(event).trigger
                let title = WorkspaceRunAttribution.title(event, trigger: trigger)
                return WorkspaceActivity(id: row.id, module: row.module, title: title, date: row.date,
                                         open: { if let trigger { open(trigger) } else { appState.selectedMainTab = .gestures } },
                                         dates: row.dates, groupKey: row.groupingKey, subject: trigger?.displayName)
            case .capture(let offset):
                let entry = captures[offset]
                let verb = entry.kind == .videoRecording ? "Recorded" : "Captured"
                return WorkspaceActivity(id: row.id, module: row.module, title: "\(verb) \(entry.displayName)", date: row.date,
                                         open: { openCapture(entry, copy: false) },
                                         menu: [("Copy", { openCapture(entry, copy: true) }),
                                                ("Show in Capture", { appState.selectedMainTab = .capture })],
                                         openLabel: "Edit", dates: row.dates,
                                         groupKey: row.groupingKey, subject: entry.displayName)
            case .clip(let offset):
                let entry = clips[offset]
                let source = entry.sourceName.map { " from \($0)" } ?? ""
                let label = "“\(entry.title)”\(source)"
                return WorkspaceActivity(id: row.id, module: row.module, title: "Copied \(label)", date: row.date,
                                         open: { copy(entry) },
                                         menu: [("Show in Clipboard", { appState.selectedMainTab = .clipboard })],
                                         openLabel: "Copy", dates: row.dates, groupKey: row.groupingKey, subject: label)
            }
        }
    }

    /// How many automation runs per listed line are read for grouping.
    static let runLookback = 8

    private func copy(_ entry: WorkspaceClipboardSummary.Item) {
        guard !PresetManager.isUIPreview, showsOverview, showsRecent,
              let current = recentCopies.begin(on: pageActivity) else { return }
        Task {
            do {
                let title = try await entry.intent.write(to: clipboard) {
                    guard current(), showsOverview, showsRecent else { return nil }
                    return entry.candidate(in: clipboard.visibleEntries(), limit: Self.recentLimit)
                }
                if current() { toast.show("Copied “\(title)”") }
            } catch is CancellationError {
                if !Task.isCancelled, current() { toast.show("This copy changed or expired.", tone: .warning) }
            } catch {
                if current() { toast.show("Could not copy: \(error.localizedDescription)", tone: .danger) }
            }
        }
    }

    private func openCapture(_ entry: WorkspaceCaptureSummary.Item, copy: Bool) {
        guard !PresetManager.isUIPreview, pageActivity.isActive, showsOverview, showsRecent else { return }
        guard let live = entry.resolve(in: history.entries, limit: Self.recentLimit) else {
            toast.show("This capture changed. Choose it again.", tone: .warning)
            return
        }
        if !copy { CaptureItemActions.edit(live); return }
        guard let current = recentCopies.begin(on: pageActivity) else { return }
        CaptureItemActions.copy(live, isCurrent: {
            current() && showsOverview && showsRecent && entry.resolve(in: history.entries, limit: Self.recentLimit) != nil
        }) { failure in
            guard current() else { return }
            if let failure { toast.show(failure, tone: .warning) }
            else { toast.show("Copied capture") }
        }
    }

    // MARK: Snapshot inputs

    fileprivate var permissionStatuses: [(AOMPermission, AOMPermissionStatus)] { permissions }
    private var needsFirstAutomation: Bool {
        WorkspaceEntryPolicy.needsFirstAutomation(hasTriggers: !triggers.isEmpty, hasFired: hasFired,
                                                  hasRuns: !activity.value.isEmpty)
    }
    fileprivate var isFreshSetup: Bool {
        !setupSkipped && needsFirstAutomation && captureSummary.value.count == 0
    }
    /// The six Tools modules that are on (System Tools is always available).
    fileprivate func toolsOnCount(automationsOn: Int) -> Int {
        let enabled = appState.globalEnabled
        var count = 0
        if enabled && automationsOn > 0 { count += 1 }
        // 7.53.7 (A02): a switch with no area or no monitor isn't running.
        if enabled && (appState.snapIsWorking || titleBarSnapOn) { count += 1 }
        if permissions.first(where: { $0.0 == .screenRecording })?.1 == .granted { count += 1 }
        if storeStatus.value.history.status(engineOn: enabled).isSaving { count += 1 }
        if audio.soundEnabled { count += 1 }
        count += 1 // System Tools are always available.
        return count
    }
    fileprivate func lastActionDate(lastRun: Date?) -> Date? {
        [lastRun, history.entries.first?.capturedAt, clipboardSummary.value.head.first?.lastCopiedAt]
            .compactMap { $0 }.max()
    }
}

// MARK: - Snapshot

struct WorkspaceSnapshot {
    let hero: WorkspaceHeroState
    /// First-run setup strip (under the status line, not instead of it).
    let showsSetup: Bool
    let attention: [WorkspaceAttention]
    let suggestions: [WorkspaceAttention]
    let runs: WorkspaceRunIndex
    let toolsOnCount: Int
    var lastRun: Date? { runs.latest }
    private let home: AOMHomeView
    /// Only Recent Work builds the list. All Tools skips it.
    @MainActor var recent: [WorkspaceActivity] { home.recentEvents(using: runs) }
    private let statuses: [AOMPermission: AOMPermissionStatus]

    @MainActor
    init(home: AOMHomeView) {
        let permissions = home.permissionStatuses
        statuses = Dictionary(permissions.map { ($0.0, $0.1) }, uniquingKeysWith: { first, _ in first })
        let index = home.runIndex
        runs = index
        let tools = home.toolsOnCount(automationsOn: index.plan.enabledCount)
        toolsOnCount = tools
        let blocking = permissions
            .filter { ($0.0 == .accessibility || $0.0 == .inputMonitoring) && ($0.1 == .denied || $0.1 == .notDetermined) }
            .map(\.0)
        let state: WorkspaceHeroState
        if let first = blocking.first {
            // Match the sidebar badge: all missing permissions, not just the blocking two.
            let missing = permissions.filter { $0.1 == .denied || $0.1 == .notDetermined }.count
            state = .blocked(first, count: max(missing, blocking.count))
        } else if !home.appState.globalEnabled {
            state = .paused(detail: home.automationPause == nil ? nil : "Automations have a separate pause.")
        } else if let pause = home.automationPause {
            state = .automationsPaused(pause)
        } else {
            let active = tools + AOMModuleStatusBoard.all.filter { $0.isOn == true }.count
            state = .running(on: active, total: AOMModule.allCases.count,
                             automations: index.plan.enabledCount, last: home.lastActionDate(lastRun: index.latest))
        }
        hero = state
        showsSetup = home.isFreshSetup
        let notices = home.attentionItems(hero: state, setup: showsSetup)
        attention = notices.filter { $0.kind == .fixNow }
        suggestions = notices.filter { $0.kind == .suggestion }
        self.home = home
    }

    func status(_ permission: AOMPermission) -> AOMPermissionStatus? { statuses[permission] }
}

/// The status line's states (d.2; there is no observable "helper stopped"
/// state). First-run setup is a separate strip since 3.3.5.
enum WorkspaceHeroState: Equatable {
    case running(on: Int, total: Int, automations: Int, last: Date?)
    case paused(detail: String?)
    case automationsPaused(TriggerSuppression.GlobalPause)
    case blocked(AOMPermission, count: Int)

#if DEBUG || AOM_INTERNAL_PREVIEWS
    var previewName: String {
        switch self {
        case .running: return "running"
        case .blocked: return "blocked"
        case .paused: return "paused"
        case .automationsPaused: return "automationsPaused"
        }
    }
#endif

    var canUseInlineSummary: Bool {
        if case .running = self { return true }
        return false
    }

    var tone: AOMTone {
        switch self {
        case .running: return .success
        case .paused, .automationsPaused: return .neutral
        case .blocked: return .warning
        }
    }

    var sentence: String {
        switch self {
        case .running: return "AOM is running"
        case .paused: return "AOM is paused"
        case .automationsPaused: return "Automations are paused"
        case .blocked(_, let count): return count == 1 ? "AOM needs 1 permission" : "AOM needs \(count) permissions"
        }
    }

    static func enabledLabel(_ count: Int) -> String {
        "\(count) automation\(count == 1 ? "" : "s") enabled"
    }

    func detail(now: Date = Date()) -> String {
        switch self {
        case .running(let on, let total, let automations, let last):
            let counts = "\(on) of \(total) modules ready · \(Self.enabledLabel(automations))"
            return last.map { "\(counts) · last action \(AOMRelativeTime.string($0, now: now).lowercased())" } ?? counts
        case .paused(let detail):
            return detail ?? "Gestures, shortcuts and snapping are off until you resume."
        case .automationsPaused(let pause): return pause.detail
        case .blocked(let permission, let count):
            let first = permission == .accessibility
                ? "Gestures, shortcuts and window actions can't run until Accessibility is allowed."
                : "Keyboard shortcuts can't be detected until Input Monitoring is allowed."
            return count > 1 ? first + " Then \(count - 1) more." : first
        }
    }
}

// MARK: - Needs attention rows

struct WorkspaceAttention: Identifiable {
    enum Kind { case fixNow, suggestion }
    let id: String
    let kind: Kind
    let tone: AOMTone
    let text: String
    let actionTitle: String
    let action: () -> Void
}

private struct WorkspaceAttentionRow: View {
    let item: WorkspaceAttention
    let showsDivider: Bool
    let dismiss: () -> Void

    private var symbol: String {
        switch item.kind {
        case .fixNow: return item.tone == .danger ? "xmark.octagon.fill" : "exclamationmark.triangle.fill"
        case .suggestion: return "lightbulb"
        }
    }

    /// Only problems take a status colour; a suggestion or a reminder is
    /// secondary text, so the one real warning stands out.
    private var tint: Color {
        switch item.kind {
        case .fixNow: return item.tone.color
        case .suggestion: return AOMColor.textSecondary
        }
    }

    var body: some View {
        // A grouped-form row: Body glyph and sentence, one regular button,
        // 44 pt tall, the divider starting under the text.
        HStack(spacing: AOMSpace.x2) {
            Image(systemName: symbol)
                .aomText(AOMFont.body, tint)
                .frame(width: AOMIcon.row)
                .accessibilityHidden(true)
            Text(item.text)
                .aomText(AOMFont.body, item.kind == .suggestion ? AOMColor.textGuide : AOMColor.text)
                .lineLimit(item.kind == .suggestion ? 2 : nil)
                .help(item.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(item.actionTitle, action: item.action)
                .buttonStyle(AOMSoftButtonStyle())
                .accessibilityLabel("\(item.actionTitle): \(item.text)")
            if item.kind == .suggestion {
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .imageScale(.small)
                        .fontWeight(.semibold)
                        .foregroundStyle(AOMColor.textSecondary)
                        .frame(width: AOMIcon.hitArea - AOMSpace.x1, height: AOMIcon.hitArea - AOMSpace.x1)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Hide this suggestion. Restore it in Customize All Tools.")
                .accessibilityLabel("Hide suggestion: \(item.text)")
            }
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x1 + AOMSpace.x0_5)
        .frame(minHeight: AOMSize.rowDouble)
        .overlay(alignment: .top) {
            if showsDivider { AOMRowDivider(inset: AOMSpace.rowSymbolInset) }
        }
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Tiles and quick actions

/// The control slot of a tile that only opens its page.
private struct WorkspaceTileChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .aomText(AOMFont.body.weight(.semibold), AOMColor.textTertiary)
            // Trailing, so the chevron ends on the same line as the switches
            // and buttons in the module rows' control slot.
            .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea, alignment: .trailing)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// One command row. The height is a minimum so long names can still wrap.
private struct WorkspaceQuickAction: View {
    let title: String
    let symbol: String
    var active = true
    var keys: String?
    var running = false
    /// 7.40.2: the last run from here failed; it stays marked after the toast.
    var failed = false
    var live = false
    var help: String?
    let pinned: Bool
    var opensPanel = false
    let action: () -> Void

    init(_ title: String, symbol: String, active: Bool = true, keys: String? = nil, running: Bool = false,
         failed: Bool = false, live: Bool = false, help: String? = nil, pinned: Bool = false,
         opensPanel: Bool = false, action: @escaping () -> Void) {
        self.failed = failed
        self.pinned = pinned
        self.opensPanel = opensPanel
        self.title = title
        self.symbol = symbol
        self.active = active
        self.keys = keys
        self.running = running
        self.live = live
        self.help = help
        self.action = action
    }

    // 7.38: the row, its shape, colours and tooltip as typed values; as one
    // chain the body took 0.33 s to type-check.
    private var titleColor: Color { active ? AOMColor.text : AOMColor.textGuide }
    private var actionLabel: String {
        let name = pinned ? (help ?? title) : title
        if running { return "\(name), running" }
        return failed ? "\(name), last run failed" : name
    }
    private var tooltip: String {
        let name = help ?? title
        let base = keys.map { "\(name) (\($0))" } ?? name
        return failed ? "Last run failed or was stopped. \(base)" : base
    }

    @ViewBuilder private var destinationMark: some View {
        if opensPanel {
            Image(systemName: "arrow.up.forward")
                .aomText(AOMFont.caption.weight(.semibold), AOMColor.textGuide)
                .accessibilityHidden(true)
        }
    }

    private var row: some View {
        HStack(spacing: AOMSpace.x2) {
            badge
            // 7.40.2: two lines before the name is cut ("Capture Win…"), and
            // the name wins the room over its shortcut.
            Text(title)
                .aomText(pinned ? AOMFont.headline : AOMFont.body.weight(.medium), titleColor)
                .lineLimit(2)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            Spacer(minLength: AOMSpace.x1)
            if failed {
                Image(systemName: AOMTone.danger.symbol)
                    .foregroundStyle(AOMColor.danger)
                    .accessibilityLabel("Last run failed")
            }
            if pinned && !running {
                Text(active ? "Run" : "Open")
                    .aomText(AOMFont.callout.weight(.medium), AOMColor.textGuide)
                    .fixedSize()
            }
            if active, let keys {
                ViewThatFits(in: .horizontal) {
                    AOMKeycap(text: keys).fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
                .layoutPriority(-1)
            }
            destinationMark
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.rowPadding)
        .frame(minHeight: AOMSize.rowDetail)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    var body: some View {
        Button(action: action) { row }
            .buttonStyle(AOMRowButtonStyle())
            .help(tooltip)
            .accessibilityLabel(actionLabel)
            .accessibilityHint(keys.map { "Shortcut \($0)" } ?? "")
            .accessibilityAddTraits(.aomIf(live, .updatesFrequently))
    }

    /// A static stop mark and verb identify an active recording; only the
    /// separate elapsed clock needs to tick while the session is running.
    private var badge: some View {
        ZStack {
            if running {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: symbol)
                    .font(AOMFont.section.weight(.medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(live ? AOMColor.recording : AOMColor.textGuide)
            }
        }
        .frame(width: AOMIcon.identityRow, height: AOMIcon.identityRow)
        .accessibilityHidden(true)
    }
}

/// A built-in action uses the same verb on its tile, menu and accessibility label.
private struct WorkspaceQuickActionCell: View {
    let command: WorkspaceCommand
    let accepts: (WorkspaceQuickActionKind) -> Bool
    let drop: (WorkspaceQuickActionKind) -> Void
    let action: () -> Void
    @State private var targeted = false

    var body: some View {
        let kind = command.kind
        WorkspaceQuickAction(command.title, symbol: command.symbol,
                             keys: kind.shortcut, live: command.endsRecording,
                             help: command.help,
                             opensPanel: command.opensPanel, action: action)
            .aomDropTarget(targeted, radius: AOMRadius.well)
            .draggable(kind.rawValue)
            .dropDestination(for: String.self) { items, _ in
                guard let dragged = items.first.flatMap(WorkspaceQuickActionKind.init(rawValue:)), accepts(dragged) else {
                    return false
                }
                drop(dragged)
                return true
            } isTargeted: { targeted = $0 }
    }
}

/// "Productivity  n of 4 on", observing the four modules' status objects so
/// the count stays live without redrawing the whole page.
private struct WorkspaceProductivityTitle: View {
    @ObservedObject private var folderRules = AOMModuleStatusBoard.folderRules
    @ObservedObject private var textActions = AOMModuleStatusBoard.textActions
    @ObservedObject private var files = AOMModuleStatusBoard.files
    @ObservedObject private var focus = AOMModuleStatusBoard.focus

    var body: some View {
        let statuses = [folderRules, textActions, files, focus]
        let on = statuses.filter { $0.isOn == true }.count
        let switchable = statuses.filter { $0.isOn != nil }.count
        AOMSectionTitle("Productivity", detail: switchable == 0 ? nil : "\(on) of \(switchable) on")
    }
}

// MARK: - Permission wording

extension AOMPermission {
    /// Short chip name ("Screen Recording" instead of the full pane title).
    var shortTitle: String {
        switch self {
        case .screenRecording: return "Screen Recording"
        default: return title
        }
    }

    /// One sentence: the problem and its consequence (d.3).
    var attentionSentence: String {
        switch self {
        case .accessibility: return "Accessibility is off. Gestures, shortcuts and window actions can't run."
        case .inputMonitoring: return "Input Monitoring is off. Keyboard shortcuts can't be detected."
        case .screenRecording: return "Screen Recording is off. Capture and Record can't start."
        case .microphone: return "Microphone is off. Recordings can't include your voice."
        default: return "\(title) is off. Some actions may not run."
        }
    }

    /// The trap KeyCastr's permission prompt names (2026-11-18 binary
    /// review): after an update macOS can keep a stale entry that looks on
    /// but no longer matches the app. Symptom, fix and trap in one place.
    var recoveryHint: String {
        "If All of MacOS is already listed and switched on, select it, remove it with −, then add it again with + (macOS can keep an entry from an earlier build)."
    }

    /// The sentence and the recovery hint, for tooltips and detail lines.
    var attentionDetail: String { attentionSentence + "\n\n" + recoveryHint }
}

// MARK: - Capture actions shared by Workspace and Capture

@MainActor
enum CaptureItemActions {
    /// Workspace and the launcher offer a file + PNG together. Use the
    /// gallery's off-main encoder and its single guarded pasteboard commit.
    static func copy(_ entry: CaptureHistoryEntry, isCurrent: @escaping @MainActor () -> Bool = { true },
                     completion: ((String?) -> Void)? = nil) {
        CapturePreviewActions.copyReporting(entry, includeVerifiedFile: true, isCurrent: isCurrent) { failure in
            if let completion { completion(failure) }
            else if let failure { GestureHUD.shared.show(title: "Copy Failed", detail: failure) }
        }
    }

    static func edit(_ entry: CaptureHistoryEntry) {
        CapturePreviewActions.edit(entry)
    }

    /// Drag out the saved file when there is one, else a screenshot's pixels.
    static func dragProvider(_ entry: CaptureHistoryEntry) -> NSItemProvider {
        if let url = entry.currentCaptureURL {
            return NSItemProvider(contentsOf: url) ?? NSItemProvider(object: url as NSURL)
        }
        guard entry.kind != .videoRecording else { return NSItemProvider() }
        return NSItemProvider(object: NSImage(cgImage: entry.image, size: .zero))
    }

}

// MARK: - Shared row components

/// A 3.4 module's tile, drawn from the live `AOMModuleStatus` the module
/// publishes: its count, one status line, and its switch when it has one.
/// The context menu has Turn On/Off (when the module has a switch) and the
/// caller's items (Hide from Workspace, Customize Workspace…).
struct AOMModuleStatusTile<MenuItems: View>: View {
    @ObservedObject var status: AOMModuleStatus
    let open: () -> Void
    @ViewBuilder var menuItems: MenuItems

    init(status: AOMModuleStatus, open: @escaping () -> Void, @ViewBuilder menu: () -> MenuItems) {
        self.status = status
        self.open = open
        self.menuItems = menu()
    }

    var body: some View {
        // With a switch, a tile without a count shows no figure: the switch
        // already says on or off. A module with neither a count nor an on/off
        // state (Files, an idle Focus) shows none either — its status line
        // says what it does; a lone "…" read as a broken value.
        let hasSwitch = status.isOn != nil && status.setOn != nil
        let stated = status.count.map { $0.formatted() }
            ?? (hasSwitch ? "" : (status.isOn == false ? "Off" : (status.isOn == true ? "On" : "")))
        // 7.33: when the status line already reads "Off", the figure stays empty.
        let metric = stated == (status.attention ?? status.detail) ? "" : stated
        AOMModuleTile(status.module,
                      metric: metric,
                      unit: status.count == nil ? nil : status.unit,
                      status: status.attention ?? status.detail,
                      statusTone: status.attention != nil ? .warning : (status.isOn == false ? .neutral : nil),
                      active: status.isOn ?? true,
                      open: open) {
            if let isOn = status.isOn, let setOn = status.setOn {
                Toggle(status.module.title, isOn: Binding(get: { isOn }, set: { setOn($0) }))
                    .help(isOn ? "Turn off \(status.module.title)" : "Turn on \(status.module.title)")
            } else {
                WorkspaceTileChevron()
            }
        } menu: {
            if let isOn = status.isOn, let setOn = status.setOn {
                Button(isOn ? "Turn Off \(status.module.title)" : "Turn On \(status.module.title)") { setOn(!isOn) }
            }
            menuItems
        }
    }
}

extension AOMModuleStatusTile where MenuItems == EmptyView {
    init(status: AOMModuleStatus, open: @escaping () -> Void) {
        self.init(status: status, open: open, menu: { EmptyView() })
    }
}

/// D11: the rail's one visible overview.
enum WorkspaceRailChoice {
    /// The saved choice while it is one of the parts shown, else the first.
    static func resolve(_ saved: String, available: [AOMWorkspaceLayout.Part]) -> AOMWorkspaceLayout.Part? {
        if let part = AOMWorkspaceLayout.Part(rawValue: saved), available.contains(part) { return part }
        return available.first
    }

    static func shortTitle(_ part: AOMWorkspaceLayout.Part) -> String {
        part == .recent ? "Recent" : part.title
    }
}
