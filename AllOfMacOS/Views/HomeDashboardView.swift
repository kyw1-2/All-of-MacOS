import AOMCore
import AppKit
import SwiftUI

// MARK: - Workspace

/// Workspace opens with the launcher and live status. After any urgent
/// controls, a full-width deck keeps pins and commands in reading order.
/// Destinations open pages; they never run the command beside them.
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
    @State private var suppressionPaused = false
    @State private var suppressionDescription: String?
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
    @SceneStorage("workspace.showAllCommands") private var showAllCommands = true
    @State private var directoryQuery = ""
    @State private var directoryScope: AOMDirectoryScope = .all
    @State private var focusDirectorySearch = false
    /// 6.7: Workspace opens on Now — what is running, what needs you, what
    /// you did last (the Codex report, p. 3) — and All Tools is the
    /// directory. The choice is remembered.
    @AppStorage("AOMWorkspaceShowsNow") private var showsOverview = true
    /// D11: which overview the rail shows.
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
    private var pinned: [Trigger] { triggers.filter(\.isFavorite) }

    /// When each trigger last ran, from the statistics log. 7.37 (D1): a
    /// run names its trigger; an older record (the input's display name
    /// only) counts for a trigger only when no other automation shares
    /// that input, so two triggers on "⌃⌥←" no longer share their times.
    private var lastRuns: [UUID: Date] {
        let uses = Dictionary(triggers.map { ($0.input.displayName, 1) }, uniquingKeysWith: +)
        var latestByTrigger: [UUID: Date] = [:]
        var latestByInput: [String: Date] = [:]
        for event in activity.value {
            if let id = event.triggerID {
                if (latestByTrigger[id] ?? .distantPast) < event.timestamp { latestByTrigger[id] = event.timestamp }
            } else if (latestByInput[event.gesture] ?? .distantPast) < event.timestamp {
                latestByInput[event.gesture] = event.timestamp
            }
        }
        var result: [UUID: Date] = [:]
        for trigger in triggers {
            let name = trigger.input.displayName
            let legacy = uses[name] == 1 ? latestByInput[name] : nil
            if let date = [latestByTrigger[trigger.id], legacy].compactMap({ $0 }).max() { result[trigger.id] = date }
        }
        return result
    }

    var body: some View {
        let snapshot = WorkspaceSnapshot(home: self)
        ScrollView {
            VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                workspaceStart(snapshot.hero)
                if storeStatus.value.recording { recordingStrip }
                // D10: Now leads with what asks for you, then what is
                // running, then setup — the directory is All Tools.
                if showsOverview && !snapshot.attention.isEmpty {
                    notices(snapshot.attention, suggestions: false)
                }
                if showsOverview {
                    runningNow
                }
                if showsOverview && snapshot.showsSetup {
                    setupCard(snapshot)
                }
                // The deck is one region above both columns, not a list
                // competing with the overview for a narrow, tall rail.
                if showsOverview && !usesRail { resumeRow(snapshot) }
                if !showsOverview {
                    AOMFeatureDirectory(query: $directoryQuery, scope: $directoryScope, focusSearch: $focusDirectorySearch)
                        .aomPageFocusedSceneValue(\.pageFind, AOMPageFind { focusDirectorySearch = true })
                    if layout.shows(.quickActions) { quickActions }
                    if snapshot.showsSetup { setupCard(snapshot) }
                    if !snapshot.attention.isEmpty { notices(snapshot.attention, suggestions: false) }
                    utilities
                } else if usesRail {
                    VStack(alignment: .leading, spacing: AOMSpace.x4) {
                        if layout.shows(.quickActions) { quickActions }
                        HStack(alignment: .top, spacing: AOMSpace.sectionGap) {
                            VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                                if showRecent && layout.shows(.recent) { recentActivity(snapshot.recent) }
                                mainColumn(snapshot)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                                overviewRail(snapshot)
                                workspaceDestinations
                            }
                            .frame(width: Self.railWidth)
                        }
                    }
                } else {
                    mainColumn(snapshot)
                    overview(snapshot)
                }
                if showsOverview && !snapshot.suggestions.isEmpty {
                    notices(snapshot.suggestions, suggestions: true)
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
                Picker("Workspace view", selection: $showsOverview) {
                    Text("Now").tag(true)
                    Text("All Tools").tag(false)
                }
                .aomSegmented().labelsHidden().frame(width: AOMSize.workspaceModeWidth)
                .help("Now: what needs you and what is running. All Tools: every module.")
            }
            // View options, then the page's one primary action (b.3).
            ToolbarItem(placement: .primaryAction) {
                Button { showsCustomize = true } label: {
                    Label("Customize Workspace", systemImage: "slider.horizontal.3")
                }
                .help("Choose and order what Workspace shows")
            }
            ToolbarItem(placement: .primaryAction) {
                Button(action: newAutomation) {
                    Label("New Automation", systemImage: "plus")
                }
                .help("New Automation (⌘N)")
            }
        }
        .onReceive(AOMGuideRequest.shared.$pending) { pending in
            guard pending else { return }
            AOMGuideRequest.shared.taken()
            showGuide()
        }
        .onAppear {
            if PresetManager.isUIPreview && ProcessInfo.processInfo.arguments.contains("--aom-preview-setup-guide") {
                showGuide()
            }
        }
        .sheet(isPresented: $showsCustomize) {
            WorkspaceCustomizeSheet(layout: layout)
        }
        .aomPageLifecycle(onActivate: openRequestedCustomize)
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
        let current = AOMPermission.required.map { ($0, AOMPermissionCache.status($0)) }
        if current.map(\.0) != permissions.map(\.0) || current.map(\.1) != permissions.map(\.1) { permissions = current }
        let shortcut = ClipboardShortcuts.shared.shortcut(for: .history)
        // LaunchServices, other apps' preferences and HAL reads can block.
        // Snapshot the MainActor-only shortcut before dispatching the reads.
        let external = await Task.detached(priority: .utility) {
            let conflict = ShortcutConflicts.clipboardHistoryConflict(shortcut: shortcut)
            let currentID = AudioOutputService.currentDeviceID()
            let device = AudioOutputService.devices().first { $0.id == currentID }?.name
            return (conflict, device)
        }.value
        guard !Task.isCancelled else { return }
        if external.0 != shortcutConflict { shortcutConflict = external.0 }
        if external.1 != outputDevice { outputDevice = external.1 }
        let suppression = TriggerSuppression.shared
        let paused = suppression.isPaused
        if paused != suppressionPaused { suppressionPaused = paused }
        let description = paused ? suppression.statusDescription : nil
        if description != suppressionDescription { suppressionDescription = description }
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

    /// 7.67 (redesign P1): off by default — Now opens on what asks for you
    /// and what you use; View › Show Tool Groups brings the grids back here.
    @AppStorage("AOMWorkspaceShowsToolGroups") private var expandedWorkspace = false
    @AppStorage("AOMWorkspaceShowRecent") private var showRecent = true
    @AppStorage("AOMWorkspaceSingleColumn") private var singleColumn = false

    /// The overview has one query field. All Tools has its own filter.
    /// Permission and pause notices stay full-width, never squeezed into
    /// the running summary's slot beside a search field.
    @ViewBuilder private func workspaceStart(_ state: WorkspaceHeroState) -> some View {
        let inline = showsOverview && state.canUseInlineSummary && contentWidth >= WorkspaceHubLayout.inlineStatusWidth(rail: Self.railWidth)
        let columns = inline
            ? AnyLayout(HStackLayout(alignment: .top, spacing: AOMSpace.x4))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: AOMSpace.x2))
        columns {
            if showsOverview {
                AOMLauncherField()
                    .frame(maxWidth: .infinity)
            }
            HStack(spacing: AOMSpace.x3) {
                WorkspaceStatusLine(state: state) { heroAction(state) }
                if !showsOverview {
                    Button(action: showGuide) {
                        Label("Setup Guide", systemImage: "book")
                    }
                    .buttonStyle(AOMSoftButtonStyle())
                    .help("Find settings for menu bar stats, icons, shortcuts and more")
                }
            }
            .frame(width: inline ? Self.railWidth : nil)
        }
    }

    /// 7.65: the Setup Guide is All Tools' last scope, its search focused.
    private func showGuide() {
        showsOverview = false
        directoryScope = .setup
        focusDirectorySearch = true
    }

    /// Opening a tool and performing a command have different consequences.
    /// Keep these destinations together even when Quick Actions are hidden.
    private var workspaceDestinations: some View {
        let count = usesRail ? 2 : 3
        let tracks = Array(repeating: GridItem(.flexible(), spacing: AOMSpace.x1), count: count)
        return VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
            AOMSectionTitle("Open") { workspaceOptions }
            LazyVGrid(columns: tracks, alignment: .leading, spacing: 0) {
                WorkspaceDestinationKey(title: "Displays", symbol: "display") { DisplayMenu.present() }
                WorkspaceDestinationKey(title: "Mixer", symbol: "slider.vertical.3", action: openAudio)
                WorkspaceDestinationKey(title: "Menu Bar", symbol: "menubar.rectangle") { appState.selectedMainTab = .menuBar }
                WorkspaceDestinationKey(title: "Shortcuts", symbol: "keyboard") { openSettingsTarget("shortcuts") }
                WorkspaceDestinationKey(title: "Setup Guide", symbol: "book", action: showGuide)
                    .help("Find settings for menu bar stats, icons, shortcuts and more")
                Menu {
                    ForEach(utilityLinks.filter { $0.id != "globalShortcuts" }) { link in
                        Button(action: link.action) { Label(link.title, systemImage: link.symbol) }
                    }
                } label: {
                    Label("Utilities", systemImage: "wrench.and.screwdriver")
                        .labelStyle(.titleAndIcon)
                        .font(AOMFont.callout.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: AOMSize.rowStandard, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .controlSize(.small)
                .padding(.horizontal, AOMSpace.x2)
            }
            .aomCard(padding: AOMSpace.x1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Open tools and settings")
    }

    private var workspaceOptions: some View {
        Menu {
            Toggle("Show Tool Groups", isOn: $expandedWorkspace)
            Toggle("Show Recent Activity", isOn: $showRecent).disabled(!layout.shows(.recent))
            Toggle("Single Column for Tools", isOn: $singleColumn)
            if layout.hidden.contains(where: { $0.hasPrefix("suggest.") }) {
                Button("Restore Suggestions") {
                    layout.change("Restore Suggestions", undoManager: undoManager) { current in
                        for id in current.hidden where id.hasPrefix("suggest.") { current.setHidden(id, false) }
                    }
                }
            }
            Divider()
            Button("Customize Workspace…") { showsCustomize = true }
        } label: { Label("View", systemImage: "rectangle.3.group") }
        .controlSize(.small)
        .fixedSize()
        .help("Show or hide parts of Workspace")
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
        if storeStatus.value.clipboardPaused {
            let minutes = storeStatus.value.clipboardPauseMinutes
            let detail = minutes > 0 ? "The pause ends in \(minutes) min." : "New copies aren't saved"
            rows.append(.init(id: "clipboard", symbol: "pause.circle.fill", title: "Clipboard history paused",
                              detail: detail, button: "Resume") {
                clipboard.resume()
            })
        }
        if suppressionPaused {
            rows.append(.init(id: "suppression", symbol: "pause.circle.fill", title: "Automations paused",
                              detail: suppressionDescription ?? "Triggers don't run", button: "Resume") {
                TriggerSuppression.shared.resume(); suppressionPaused = false
            })
        }
        return rows
    }

    /// Hides one part, tile or quick action as an undoable step, with Undo in
    /// the toast (HIG Undo and redo; no confirmation for undoable actions).
    private func hide(_ id: String, name: String, title: String) {
        let before = layout.state
        layout.change("Hide \(name)", undoManager: undoManager) { $0.setHidden(id, true) }
        toast.show("\(title) hidden from Workspace", action: { [undoManager] in
            if let undoManager, undoManager.canUndo { undoManager.undo() } else { layout.restore(before) }
        })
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
        Button("Customize Workspace…") { showsCustomize = true }
    }

    private func newAutomation() {
        appState.selectedMainTab = .gestures
        appState.showingAddTrigger = true
    }

    // MARK: Layout

    /// 7.18: 260 pt so the rail sits beside two module columns at the
    /// default 1280 × 800 window (content ≈ 1004 pt).
    static let railWidth: CGFloat = 260
    /// If both overviews are hidden, the destinations share the full
    /// width and the narrow secondary column gives its space back.
    private var usesRail: Bool {
        showsOverview && WorkspaceHubLayout.showsRail(
            contentWidth: contentWidth, railWidth: Self.railWidth,
            hasContent: layout.shows(.today) || layout.shows(.thisMac))
    }
    /// Width of the column the module grid and utilities sit in.
    private var mainWidth: CGFloat { usesRail ? contentWidth - Self.railWidth - AOMSpace.sectionGap : contentWidth }

    @ViewBuilder
    private func mainColumn(_ snapshot: WorkspaceSnapshot) -> some View {
        if expandedWorkspace {
            if layout.shows(.tools) { toolModules(snapshot) }
            if layout.shows(.productivity) { productivityModules }
            utilities
        } else {
            HStack(spacing: AOMSpace.x3) {
                Button { showsOverview = false } label: {
                    Label("View All Tools", systemImage: "square.grid.2x2")
                }
                .buttonStyle(AOMSoftButtonStyle())
                .help("Every tool, with its switch and settings")
                Text("\(toolsOnCount) of \(Self.toolModuleList.count) tools ready")
                    .aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
            }
        }
    }

    /// Preserve access even in a narrow window or with both overviews hidden.
    @ViewBuilder
    private func resumeRow(_ snapshot: WorkspaceSnapshot) -> some View {
        if layout.shows(.quickActions) { quickActions }
        workspaceDestinations
        if showRecent && layout.shows(.recent) { recentActivity(snapshot.recent) }
    }

    /// Only the selected overview is built or refreshed.
    private func overviewRail(_ snapshot: WorkspaceSnapshot) -> some View {
        let parts = [AOMWorkspaceLayout.Part.today, .thisMac].filter(layout.shows)
        let shown = WorkspaceRailChoice.resolve(railPart, available: parts)
        return VStack(alignment: .leading, spacing: AOMSpace.x3) {
            if parts.count > 1 {
                Picker("Overview", selection: Binding(get: { shown ?? parts[0] }, set: { railPart = $0.rawValue })) {
                    ForEach(parts) { Text(WorkspaceRailChoice.shortTitle($0)).tag($0) }
                }
                .aomSegmented()
                .labelsHidden()
                .help("Today or This Mac")
            }
            if let shown {
                overviewCard(shown, snapshot)
                    .fixedSize(horizontal: false, vertical: true)
                    .id(shown)
            }
        }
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
                Button("Pause AOM", systemImage: "pause.fill") { appState.toggleGlobalEnabled() }
                    .help("Pause every gesture, shortcut, snap and clipboard capture")
                Divider()
                Button("All Tools", systemImage: "square.grid.2x2") { showsOverview = false }
                Button("Insights", systemImage: "chart.bar") { appState.selectedMainTab = .insights }
            } label: {
                Label("Status", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Pause AOM, or open All Tools or Insights")
            .accessibilityLabel("Status menu")
        case .paused:
            Button(action: resumeAOM) {
                Label("Resume", systemImage: "play.fill")
            }
            .aomPrimaryButton()
        case .blocked(let permission, _):
            Button("Allow \(permission.shortTitle)…") { _ = permission.openSettings() }
                .aomPrimaryButton()
        }
    }

    private func resumeAOM() {
        if !appState.globalEnabled { appState.toggleGlobalEnabled() }
        if suppressionPaused { TriggerSuppression.shared.resume(); suppressionPaused = false }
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
        return AOMSection(heading, detail: "\(items.count)") {
            if !suggestions && items.count > Self.attentionLimit {
                // The same quiet link as "View All ›"; the count is already beside the title.
                AOMCardLink(showsAllAttention ? "Show Less" : "Show All",
                            symbol: showsAllAttention ? "chevron.up" : "chevron.down") {
                    withAnimation(AOMMotion.standard) { showsAllAttention.toggle() }
                }
            }
        } content: {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
                WorkspaceAttentionRow(item: item, showsDivider: index > 0) {
                    hide(item.id, name: "Suggestion", title: "Suggestion")
                }
            }
        }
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
        if let notice = WorkspaceStorageNotice(status: storeStatus.value.clipboardStorage, loading: storeStatus.value.clipboardLoading) {
            // A failure to save history must not disappear below Show All.
            items.insert(WorkspaceAttention(id: "clipboard.storage", kind: .fixNow, tone: .danger,
                                            text: notice.message, actionTitle: notice.actionTitle) {
                notice.perform(openClipboard: { appState.selectedMainTab = .clipboard },
                               retry: { Task { await clipboard.retrySavingNow() } })
            }, at: 0)
        }
        if !setup && triggers.isEmpty {
            items.append(WorkspaceAttention(id: "suggest.automation", kind: .suggestion, tone: .info,
                                            text: "No automations yet. Connect a gesture, key or mouse button to an action.",
                                            actionTitle: "New Automation", action: newAutomation))
        }
        if !appState.currentPreset.snappingEnabled && !titleBarSnapOn {
            items.append(WorkspaceAttention(id: "suggest.tiling", kind: .suggestion, tone: .info,
                                            text: "Window Tiling is off. Turn on Drag to Snap to place windows by dragging them to an edge.",
                                            actionTitle: "Turn On") { appState.setSnappingEnabled(true) })
        }
        return items.filter { $0.kind != .suggestion || !layout.hidden.contains($0.id) }
    }

    // MARK: Modules

    static let toolModuleList: [AOMModule] = [.automation, .tiling, .capture, .clipboard, .audio, .systemTools]
    static let productivityModuleList: [AOMModule] = [.folderRules, .textActions, .files, .focus]

    /// The same controls and commands in both the grid and the row layout.
    private func moduleGrid<Content: View>(count: Int, @ViewBuilder content: () -> Content) -> some View {
        let columns = WorkspaceHubLayout.toolColumns(width: mainWidth, count: count, singleColumn: singleColumn)
        let track = GridItem(.flexible(), spacing: AOMSpace.tileGap, alignment: .top)
        return LazyVGrid(columns: Array(repeating: track, count: columns),
                         alignment: .leading, spacing: AOMSpace.tileGap, content: content)
            .environment(\.workspaceCardLayout, columns > 1)
    }

    private func toolModules(_ snapshot: WorkspaceSnapshot) -> some View {
        let shown = Self.toolModuleList.filter(layout.shows)
        return VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
            AOMSectionTitle("Tools", detail: "\(toolsOnCount) of \(Self.toolModuleList.count) ready",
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
            let enabled = triggers.filter(\.isEnabled).count
            let latest = snapshot.lastRun
            AOMModuleTile(.automation,
                          metric: "\(triggers.count)", unit: Self.plural(triggers.count, "automation"),
                          status: globalPaused ? "Paused" : (triggers.isEmpty ? "Create one to start"
                              : "\(enabled) on" + (latest.map { ", last ran \(AOMRelativeTime.string($0).lowercased())" } ?? "")),
                          statusTone: globalPaused ? .neutral : nil,
                          history: AOMDailyCounts.counts(activity.value.lazy.map(\.timestamp)),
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
            let today = Calendar.current.startOfDay(for: Date())
            let count = captureSummary.value.capturedToday(now: today)
            let needsSetup = snapshot.status(.screenRecording) != .granted && snapshot.status(.screenRecording) != nil
            AOMModuleTile(.capture,
                          metric: "\(count)", unit: count == 1 ? "capture today" : "captures today",
                          status: storeStatus.value.recording ? "Recording"
                              : (needsSetup ? "Needs Screen Recording"
                                 : (history.entries.first.map { "Last: \($0.kind.displayName) · \(AOMRelativeTime.string($0.capturedAt).lowercased())" }
                                    ?? "No captures yet")),
                          statusTone: storeStatus.value.recording ? .recording : (needsSetup ? .warning : nil),
                          history: AOMDailyCounts.counts(captureSummary.value.recent),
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
            let savingStatus = ClipboardSavingStatus.resolve(engineOn: !globalPaused, enabled: clipStatus.clipboardEnabled,
                                                            paused: clipStatus.clipboardPaused,
                                                            resumesSoon: clipStatus.clipboardPauseMinutes > 0,
                                                            loading: clipStatus.clipboardLoading, storage: clipStatus.clipboardStorage)
            let saving = savingStatus.isSaving
            AOMModuleTile(.clipboard,
                          metric: clipStatus.clipboardLoading && count == 0 ? "" : count.formatted(),
                          unit: clipStatus.clipboardLoading && count == 0 ? nil : Self.plural(count, "item"),
                          status: savingStatus == .locked && clipStatus.clipboardLoading ? "Unlocking history"
                              : savingStatus.tileStatus + (saving && pinnedCount > 0 ? ", \(pinnedCount) pinned" : ""),
                          statusTone: savingStatus.tone,
                          history: AOMDailyCounts.counts(clipboardSummary.value.created),
                          active: saving,
                          menuButton: true,
                          open: { appState.selectedMainTab = .clipboard }) {
                clipboardTileControl(savingStatus, globalPaused: globalPaused)
            } menu: {
                // The same commands as the menu bar panel's Clipboard menu.
                AOMFeatureMenus.menuItems(AOMFeatureMenus.clipboard().filter { !globalPaused || $0.id == "clipboard.open" })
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
                Toggle("App Audio", isOn: Binding(get: { audio.soundEnabled }, set: { audio.soundEnabled = $0 }))
                    .disabled(!audio.isSupported)
                    .help(audio.soundEnabled ? "Turn off per-app volume and effects" : "Turn on per-app volume and effects")
            } menu: {
                if audio.isSupported {
                    Button(audio.soundEnabled ? "Turn Off App Audio" : "Turn On App Audio") { audio.soundEnabled.toggle() }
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
        case .locked where storeStatus.value.clipboardLoading:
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
                Toggle("Save clipboard history", isOn: Binding(get: { !storeStatus.value.clipboardPaused && !globalPaused },
                                                               set: { $0 ? clipboard.resume() : clipboard.pause() }))
                    .disabled(globalPaused)
                    .help(globalPaused ? "AOM is paused: nothing is collected until you resume AOM"
                          : storeStatus.value.clipboardPaused ? "Resume clipboard history" : "Stop saving what you copy until you resume")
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
        UserDefaults.standard.set("Mixer", forKey: "AOMAudioWorkspaceSection")
        appState.selectedMainTab = .audio
    }

    private func captureKeys(_ action: CaptureShortcutAction) -> String? {
        CaptureShortcuts.shared.shortcut(for: action)?.displayString
    }

    // MARK: Quick actions

    /// The first row is the fastest path into the user's own commands.
    /// Resize, collapse and reordering all use the same visible sequence.
    private var quickActions: some View {
        let pins = pinned
        let kinds = layout.visibleQuickActions
        let total = pins.count + kinds.count
        let count = WorkspaceHubLayout.commandColumns(width: contentWidth, count: total)
        let visible = WorkspaceHubLayout.visibleCommands(total: total, columns: count, expanded: showAllCommands)
        let firstPins = min(count, pins.count)
        let firstKinds = max(0, count - firstPins)
        let columns = Array(repeating: GridItem(.flexible(), spacing: AOMSpace.x2), count: count)
        return VStack(alignment: .leading, spacing: AOMSpace.x3) {
            HStack(spacing: AOMSpace.x3) {
                Text("Quick Actions")
                    .aomText(AOMFont.pageDisplay, AOMColor.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: AOMSpace.x1)
                if total > count {
                    Button {
                        showAllCommands.toggle()
                    } label: {
                        HStack(spacing: AOMSpace.x1) {
                            Text(showAllCommands ? "Show Less" : "Show All (\(total))")
                            Image(systemName: showAllCommands ? "chevron.up" : "chevron.down")
                                .font(AOMFont.caption.weight(.semibold))
                        }
                        .aomText(AOMFont.callout.weight(.medium), AOMColor.textGuide)
                        .padding(.horizontal, AOMSpace.x2)
                        .frame(minHeight: AOMSize.rowStandard)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(AOMRowButtonStyle())
                    .accessibilityLabel(showAllCommands ? "Show first row only" : "Show all \(total) quick actions")
                }
                AOMIconButton("slider.horizontal.3", label: "Customize Quick Actions") { showsCustomize = true }
            }
            if total == 0 {
                hiddenTilesRow("Every quick action is hidden.")
            } else {
                LazyVGrid(columns: columns, alignment: .leading, spacing: AOMSpace.x2) {
                    ForEach(pins.prefix(firstPins)) { trigger in
                        pinnedAction(trigger, featured: true)
                    }
                    ForEach(kinds.prefix(firstKinds)) { kind in
                        quickActionTile(kind, featured: true)
                    }
                }
                if visible > count {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: AOMSpace.x1) {
                        ForEach(pins.dropFirst(firstPins)) { trigger in
                            pinnedAction(trigger, featured: false)
                        }
                        ForEach(kinds.dropFirst(firstKinds)) { kind in
                            quickActionTile(kind, featured: false)
                        }
                    }
                    .aomCard(padding: AOMSpace.x1)
                    .transition(.opacity)
                }
            }
        }
        .aomAnimation(.standard, value: showAllCommands)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Quick actions")
    }

    private func pinnedAction(_ trigger: Trigger, featured: Bool) -> some View {
        let command = WorkspacePinnedCommand(trigger)
        return WorkspaceQuickAction(trigger.displayName, symbol: command.canRun ? "pin.fill" : "pin",
                                    active: command.canRun, keys: command.shortcut,
                                    running: runStates[trigger.id] == .running,
                                    failed: { if case .failed = runStates[trigger.id] { return true }; return false }(),
                                    help: command.label, pinned: true, featured: featured) {
            if command.canRun { run(trigger) } else { open(trigger) }
        }
        .contextMenu {
            if command.canRun { Button("Run") { run(trigger) } }
            Button("Open in Automation") { open(trigger) }
            Divider()
            Button("Unpin from Workspace") { appState.toggleFavorite(trigger) }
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
            WorkspaceLink(id: "audioMixer", title: "Audio Mixer", detail: "Per-app volume and EQ",
                        symbol: "slider.vertical.3") { AppAudioMixerService.shared.showPanel() },
            WorkspaceLink(id: "globalShortcuts", title: "Shortcuts", detail: "Capture, clipboard and tool keys",
                        symbol: "keyboard.badge.ellipsis") { openSettingsTarget("shortcuts") }
        ]
    }

    private var utilities: some View {
        let links = utilityLinks
        let columns = WorkspaceHubLayout.toolColumns(width: mainWidth, count: links.count, singleColumn: singleColumn)
        return VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
            AOMSectionTitle("Utilities")
            WorkspaceLinkGrid(links: links, columns: columns)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Utilities")
    }

    private func quickActionTile(_ kind: WorkspaceQuickActionKind, featured: Bool) -> some View {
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
        return WorkspaceQuickActionCell(command: command, featured: featured, accepts: { $0 != kind },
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
            Button("Customize Workspace…") { showsCustomize = true }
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

    private func run(_ trigger: Trigger) {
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

    // MARK: Overview: recent activity, today, this Mac

    /// Today and This Mac side by side (recent activity leads the page since
    /// 7.34), one column in narrow windows.
    @ViewBuilder
    private func overview(_ snapshot: WorkspaceSnapshot) -> some View {
        let parts = [AOMWorkspaceLayout.Part.today, .thisMac].filter(layout.shows)
        if parts.count == 2 && contentWidth >= 600 {
            HStack(alignment: .top, spacing: AOMSpace.tileGap) {
                ForEach(parts) { part in
                    overviewCard(part, snapshot).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        } else if !parts.isEmpty {
            VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                ForEach(parts) { part in overviewCard(part, snapshot) }
            }
        }
    }

    @ViewBuilder
    private func overviewCard(_ part: AOMWorkspaceLayout.Part, _ snapshot: WorkspaceSnapshot) -> some View {
        switch part {
        case .recent: recentActivity(snapshot.recent)
        case .today: todayCard
        case .thisMac: thisMacCard
        default: EmptyView()
        }
    }

    private func recentActivity(_ events: [WorkspaceActivity]) -> some View {
        AOMSection("Recent Activity", accessory: {
            AOMCardLink("View All") { appState.selectedMainTab = .insights }
        }) {
            if events.isEmpty {
                AOMEmptyState("Start with a tool", systemImage: "clock.arrow.circlepath",
                              message: "Runs, captures and copies appear here.") {
                    Button("Browse All Tools") { showsOverview = false }
                        .buttonStyle(AOMSoftButtonStyle())
                }
                .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(events.enumerated()), id: \.element.id) { index, event in
                        WorkspaceActivityRow(event: event, showsDivider: index > 0)
                    }
                }
                .padding(.vertical, AOMSpace.x1)
            }
        }
        .accessibilityLabel("Recent activity")
    }

    // MARK: Today

    /// Counts from the logs AOM already keeps: fired automations
    /// (GestureStatistics), captures (CaptureHistory) and copies
    /// (ClipboardStore), for today and each of the last seven days.
    fileprivate func week(now: Date = Date()) -> [WorkspaceDay] {
        weekCache.days(actions: activity.value.map(\.timestamp),
                       captures: captureSummary.value.recent,
                       copies: clipboardSummary.value.copied, now: now)
    }

    private var todayCard: some View {
        let today = week().last ?? WorkspaceDay(date: Date(), actions: 0, captures: 0, copies: 0)
        return AOMSection(usesRail ? "Activity" : "Today", padding: AOMSpace.cardPadding, fillsHeight: true, accessory: {
            AOMCardLink("Insights") { appState.selectedMainTab = .insights }
        }) {
            // 7.67 (redesign P1): today's counts beside the recent list; the
            // week's chart is Insights', where it can be read properly.
            HStack(alignment: .top, spacing: AOMSpace.x3) {
                ForEach(WorkspaceDay.Kind.allCases) { kind in
                    WorkspaceFigure(value: today.count(kind), label: kind.title, hue: kind.hue)
                }
            }
        }
    }

    // MARK: This Mac

    private var thisMacCard: some View {
        WorkspaceSystemCard { appState.selectedMainTab = .tools }
    }

    // MARK: Recent activity

    fileprivate func recentEvents() -> [WorkspaceActivity] {
        var events: [WorkspaceActivity] = []
        let byID = Dictionary(triggers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let byInput = Dictionary(grouping: triggers, by: \.input.displayName)
        // 7.36 (Codex Workspace P2): runs of one automation in a row are
        // one line with a count, so read further back than the list shows.
        // 7.62 (Ghidra report N15/U14): a run's line is known by its automation
        // and time, not its place in the log, so a new run doesn't re-identify
        // every line below it (the list flickered).
        var seen: [String: Int] = [:]
        for event in activity.value.suffix(Self.recentLimit * Self.runLookback).reversed() {
            let attribution = WorkspaceRunAttribution.resolve(event, byID: byID, byInput: byInput)
            let base = "\(attribution.groupKey).\(event.timestamp.timeIntervalSince1970)"
            let repeats = seen[base, default: 0]
            seen[base] = repeats + 1
            let trigger = attribution.trigger
            // 7.40.2: an automation deleted since keeps the name it ran under,
            // or says it was deleted, instead of only its input ("Ran ⌘K").
            let title = WorkspaceRunAttribution.title(event, trigger: trigger)
            var menu: [(String, () -> Void)] = []
            if let trigger { menu.append(("Open in Automation", { open(trigger) })) }
            events.append(WorkspaceActivity(id: repeats == 0 ? base : "\(base).\(repeats)", module: .automation,
                                            title: title, date: event.timestamp,
                                            open: { if let trigger { open(trigger) } else { appState.selectedMainTab = .gestures } },
                                            menu: menu, groupKey: attribution.groupKey))
        }
        for entry in history.entries.prefix(Self.recentLimit) {
            let verb = entry.kind == .videoRecording ? "Recorded" : "Captured"
            events.append(WorkspaceActivity(id: "capture.\(entry.id)", module: .capture,
                                            title: "\(verb) \(entry.displayName)", date: entry.capturedAt,
                                            open: { CaptureItemActions.edit(entry) },
                                            menu: [("Copy", { CaptureItemActions.copy(entry); toast.show("Copied capture") }),
                                                   ("Edit", { CaptureItemActions.edit(entry) }),
                                                   ("Show in Capture", { appState.selectedMainTab = .capture })],
                                            openLabel: "Edit", groupKey: "capture.\(entry.id)"))
        }
        for entry in clipboardSummary.value.head.prefix(Self.recentLimit) {
            let source = entry.sourceName.map { " from \($0)" } ?? ""
            // 7.40.1: a hidden secret's title is the start of its value; the
            // activity line names it by the lock label, as Clipboard's list does.
            events.append(WorkspaceActivity(id: "clip.\(entry.id)", module: .clipboard,
                                            title: "Copied “\(ClipboardSecretDisplay.title(entry).prefix(48))”\(source)", date: entry.lastCopiedAt,
                                            open: { copy(entry) },
                                            menu: [("Copy Again", { copy(entry) }),
                                                   ("Show in Clipboard", { appState.selectedMainTab = .clipboard })],
                                            openLabel: "Copy", groupKey: "clip.\(entry.id)"))
        }
        return Array(WorkspaceActivity.grouped(events.sorted { $0.date > $1.date }).prefix(Self.recentLimit))
    }

    /// How many automation runs per listed line are read for grouping.
    static let runLookback = 8

    private func copy(_ entry: ClipboardEntry) {
        Task {
            do {
                _ = try await clipboard.writeAsync(entryIDs: [entry.id], plainText: false, playSound: true)
                toast.show("Copied “\(ClipboardSecretDisplay.title(entry).prefix(40))”")
            } catch {
                toast.show("Could not copy: \(error.localizedDescription)", tone: .danger)
            }
        }
    }

    // MARK: Snapshot inputs

    fileprivate var permissionStatuses: [(AOMPermission, AOMPermissionStatus)] { permissions }
    fileprivate var isPaused: Bool { !appState.globalEnabled || suppressionPaused }
    fileprivate var pauseDetail: String? { suppressionDescription }
    fileprivate var isFreshSetup: Bool {
        !setupSkipped && triggers.isEmpty && captureSummary.value.count == 0 && !hasFired
    }
    fileprivate var moduleOnCount: Int {
        toolsOnCount + AOMModuleStatusBoard.all.filter { $0.isOn == true }.count
    }
    /// The six Tools modules that are on (System Tools is always available).
    fileprivate var toolsOnCount: Int {
        let enabled = appState.globalEnabled
        var count = 0
        if enabled && triggers.contains(where: \.isEnabled) { count += 1 }
        // 7.53.7 (A02): a switch with no area or no monitor isn't running.
        if enabled && (appState.snapIsWorking || titleBarSnapOn) { count += 1 }
        if permissions.first(where: { $0.0 == .screenRecording })?.1 == .granted { count += 1 }
        if enabled && storeStatus.value.clipboardEnabled && !storeStatus.value.clipboardPaused { count += 1 }
        if audio.soundEnabled { count += 1 }
        count += 1 // System Tools are always available.
        return count
    }
    fileprivate var automationsOnCount: Int { triggers.filter(\.isEnabled).count }
    fileprivate var lastActionDate: Date? {
        [lastRuns.values.max(), history.entries.first?.capturedAt, clipboardSummary.value.head.first?.lastCopiedAt]
            .compactMap { $0 }.max()
    }
}

// MARK: - Snapshot

struct WorkspaceSnapshot {
    let hero: WorkspaceHeroState
    /// First-run setup strip (under the status line, not instead of it).
    let showsSetup: Bool
    let chips: [(AOMPermission, AOMPermissionStatus)]
    let attention: [WorkspaceAttention]
    let suggestions: [WorkspaceAttention]
    let lastRun: Date?
    private let home: AOMHomeView
    /// 7.62 (Ghidra report V12): built when a Recent Activity card is drawn,
    /// not on every redraw of Home (All Tools and most layouts show none).
    @MainActor var recent: [WorkspaceActivity] { home.recentEvents() }
    private let statuses: [AOMPermission: AOMPermissionStatus]

    @MainActor
    init(home: AOMHomeView) {
        let permissions = home.permissionStatuses
        statuses = Dictionary(permissions.map { ($0.0, $0.1) }, uniquingKeysWith: { first, _ in first })
        chips = permissions
        let blocking = permissions
            .filter { ($0.0 == .accessibility || $0.0 == .inputMonitoring) && ($0.1 == .denied || $0.1 == .notDetermined) }
            .map(\.0)
        let state: WorkspaceHeroState
        if let first = blocking.first {
            // Count what the chips under the title and the sidebar badge count
            // (every required permission still missing), not only the blocking two.
            let missing = permissions.filter { $0.1 == .denied || $0.1 == .notDetermined }.count
            state = .blocked(first, count: max(missing, blocking.count))
        } else if home.isPaused {
            state = .paused(detail: home.pauseDetail)
        } else {
            state = .running(on: home.moduleOnCount, total: AOMModule.allCases.count,
                             automations: home.automationsOnCount, last: home.lastActionDate)
        }
        hero = state
        showsSetup = home.isFreshSetup
        let notices = home.attentionItems(hero: state, setup: showsSetup)
        attention = notices.filter { $0.kind == .fixNow }
        suggestions = notices.filter { $0.kind == .suggestion }
        self.home = home
        lastRun = home.lastActionDateForAutomation
    }

    func status(_ permission: AOMPermission) -> AOMPermissionStatus? { statuses[permission] }
}

extension AOMHomeView {
    fileprivate var lastActionDateForAutomation: Date? { lastRuns.values.max() }
}

/// The status line's states (d.2; there is no observable "helper stopped"
/// state). First-run setup is a separate strip since 3.3.5.
enum WorkspaceHeroState: Equatable {
    case running(on: Int, total: Int, automations: Int, last: Date?)
    case paused(detail: String?)
    case blocked(AOMPermission, count: Int)

    var canUseInlineSummary: Bool {
        if case .running = self { return true }
        return false
    }

    var tone: AOMTone {
        switch self {
        case .running: return .success
        case .paused: return .neutral
        case .blocked: return .warning
        }
    }

    var sentence: String {
        switch self {
        case .running: return "AOM is running"
        case .paused: return "AOM is paused"
        case .blocked(_, let count): return count == 1 ? "AOM needs 1 permission" : "AOM needs \(count) permissions"
        }
    }

    func detail(now: Date = Date()) -> String {
        switch self {
        case .running(let on, let total, let automations, let last):
            let counts = "\(on) of \(total) modules and \(automations) automation\(automations == 1 ? "" : "s") on"
            return last.map { "\(counts) · last action \(AOMRelativeTime.string($0, now: now).lowercased())" } ?? counts
        case .paused(let detail):
            return detail ?? "Gestures, shortcuts and snapping are off until you resume."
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
                .aomText(AOMFont.body, AOMColor.text)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(item.actionTitle, action: item.action)
                .buttonStyle(AOMSoftButtonStyle())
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
                .help("Hide this suggestion. Restore it in View.")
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
    let featured: Bool
    var opensPanel = false
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ title: String, symbol: String, active: Bool = true, keys: String? = nil, running: Bool = false,
         failed: Bool = false, live: Bool = false, help: String? = nil, pinned: Bool = false, featured: Bool,
         opensPanel: Bool = false, action: @escaping () -> Void) {
        self.failed = failed
        self.pinned = pinned
        self.featured = featured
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
        let base = help.map { keys == nil ? $0 : "\($0) (\(keys!))" } ?? (keys.map { "\(title) (\($0))" } ?? title)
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
            if !active {
                Text("Open").font(AOMFont.callout).foregroundStyle(AOMColor.textGuide).fixedSize()
            } else if let keys {
                AOMKeycap(text: keys)
            }
            destinationMark
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.rowPadding)
        .frame(minHeight: pinned ? AOMSize.rowDetail : AOMSize.rowStandard)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var prominentCommand: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            HStack(spacing: AOMSpace.x2) {
                if running {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: symbol)
                        .font(AOMFont.hero)
                        .symbolRenderingMode(.hierarchical)
                        // 7.67 (redesign P1): one accent for every quick
                        // action; the tool's colour stays in the sidebar.
                        .foregroundStyle(active ? (live ? AOMColor.recording : Color.accentColor) : AOMColor.textGuide)
                        .symbolEffect(.pulse, options: .repeating, isActive: live && !reduceMotion)
                }
                Spacer(minLength: AOMSpace.x1)
                if failed {
                    Image(systemName: AOMTone.danger.symbol).foregroundStyle(AOMColor.danger)
                } else if !active {
                    Label("Open", systemImage: "arrow.up.forward").font(AOMFont.callout)
                } else if let keys {
                    AOMKeycap(text: keys)
                }
                destinationMark
            }
            .frame(minHeight: AOMIcon.hitArea)
            Text(title)
                .aomText(AOMFont.section, titleColor)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, AOMSpace.x4)
        .padding(.vertical, AOMSpace.x3)
        .frame(maxWidth: .infinity, minHeight: AOMSpace.x10 * 2, alignment: .leading)
        .contentShape(Rectangle())
    }

    var body: some View {
        Group {
            if featured {
                Button(action: action) { prominentCommand }
                    .buttonStyle(AOMRowButtonStyle(radius: AOMRadius.object))
                    .aomObjectCard()
            } else {
                Button(action: action) { row }
                    .buttonStyle(AOMRowButtonStyle())
            }
        }
        .help(tooltip)
        .accessibilityLabel(actionLabel)
        .accessibilityHint(keys.map { "Shortcut \($0)" } ?? "")
        .accessibilityAddTraits(.aomIf(live, .updatesFrequently))
    }

    /// Only a recording turns red and pulses; a running automation shows progress.
    private var badge: some View {
        ZStack {
            if running {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: symbol)
                    .font(AOMFont.section.weight(.medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(live ? AOMColor.recording : AOMColor.textGuide)
                    .symbolEffect(.pulse, options: .repeating, isActive: live && !reduceMotion)
            }
        }
        .frame(width: AOMIcon.identityRow, height: AOMIcon.identityRow)
        .accessibilityHidden(true)
    }
}

/// A built-in action uses the same verb on its tile, menu and accessibility label.
private struct WorkspaceQuickActionCell: View {
    let command: WorkspaceCommand
    let featured: Bool
    let accepts: (WorkspaceQuickActionKind) -> Bool
    let drop: (WorkspaceQuickActionKind) -> Void
    let action: () -> Void
    @State private var targeted = false

    var body: some View {
        let kind = command.kind
        WorkspaceQuickAction(command.title, symbol: command.symbol,
                             keys: kind.shortcut, live: command.endsRecording,
                             help: command.help, featured: featured,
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
    static func copy(_ entry: CaptureHistoryEntry) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if let fileURL = entry.fileURL {
            pasteboard.writeObjects([fileURL as NSURL])
        }
        let rep = NSBitmapImageRep(cgImage: entry.image)
        if let png = rep.representation(using: .png, properties: [:]) {
            pasteboard.setData(png, forType: .png)
        }
    }

    static func edit(_ entry: CaptureHistoryEntry) {
        AnnotationEditorController.shared.open(capture: entry, url: entry.fileURL)
    }

    /// Drag out the saved file when there is one, else the image itself.
    static func dragProvider(_ entry: CaptureHistoryEntry) -> NSItemProvider {
        if let url = entry.fileURL, FileManager.default.fileExists(atPath: url.path) {
            return NSItemProvider(contentsOf: url) ?? NSItemProvider(object: url as NSURL)
        }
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
