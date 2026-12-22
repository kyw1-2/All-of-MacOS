import AOMCore
import AppKit
import SwiftUI

/// The home page. Today says what is on, what is next and what waits for the
/// person; All Tools lists every page and utility. Every value comes from
/// state the app already publishes, and every control calls the same code as
/// its own page.
///
/// 9.0: the page behind Today (tool tiles, a rail, week charts, a second
/// system card) is gone with the code that fed it. Nothing here reads the
/// gesture log or counts a week again on a redraw.
struct AOMHomeView: View {
    @EnvironmentObject private var appState: AppState
    private let clipboard = ClipboardStore.shared
    private let recording = ScreenRecordingService.shared
    /// 7.53: the stores are read in actions, not observed. The page redraws
    /// from these summaries, which change only when what it shows changes.
    @StateObject private var stores = WorkspaceValueProjection(clipboard: ClipboardStore.shared,
                                                               recorder: ScreenRecordingService.shared)
    @ObservedObject private var keepAwake = KeepAwakeService.shared
    /// What Today shows and in which order (Customize Today).
    @ObservedObject private var layout = AOMWorkspaceLayout.shared
    @StateObject private var toast = AOMToastModel()

    // Polled while the page is on screen: nothing publishes these.
    /// When the status was last polled: coming back within a poll interval
    /// waits for the rest of it instead of polling at once.
    @State private var statusClock = AOMRefreshClock()
    @State private var permissions: [(AOMPermission, AOMPermissionStatus)] = []
    @State private var shortcutConflict: ShortcutConflicts.Conflict?
    @State private var automationPause: TriggerSuppression.GlobalPause?
    @State private var titleBarSnapOn = false
    @State private var micMuted = false
    @State private var moduleAttention: [AOMModule: String] = [:]

    @State private var hasFired = GestureStatistics.shared.totalFired > 0
    @State private var runStates: [UUID: AOMRunState] = [:]
    @State private var showsCustomize = false
    @SceneStorage("workspace.showAllCommands") private var showsAllActions = false
    @State private var directoryQuery = ""
    @State private var directoryScope: AOMDirectoryScope = .all
    @State private var focusDirectorySearch = false
    /// Measured width of the content column.
    @State private var contentWidth: CGFloat = 1000
    /// Today or All Tools; remembered.
    @AppStorage("AOMWorkspaceShowsNow") private var savedToday = true
#if DEBUG || AOM_INTERNAL_PREVIEWS
    // A preview must not write its choice into the user's preferences or the
    // next window's fixture.
    @State private var previewToday = true
#endif

    @Environment(\.undoManager) private var undoManager
    @Environment(\.openSettings) private var openSettings
    /// Read in actions, not observed: the page body never depends on it.
    @Environment(\.aomPageActivity) private var pageActivity

    static let statusInterval: TimeInterval = 4

    private var triggers: [Trigger] { appState.currentPreset.triggers }

    private var showsToday: Bool {
        get {
#if DEBUG || AOM_INTERNAL_PREVIEWS
            if PresetManager.isUIPreview { return previewToday }
#endif
            return savedToday
        }
        nonmutating set {
#if DEBUG || AOM_INTERNAL_PREVIEWS
            if PresetManager.isUIPreview { previewToday = newValue; return }
#endif
            savedToday = newValue
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                if showsToday { today(hero) } else { allTools }
            }
            .frame(maxWidth: AOMSize.contentMaxWidth, alignment: .leading)
            // 7.37 (B1 profile): the width is read where it is measured; as a
            // preference it was combined through the whole page on every update.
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
        .aomPageGround()
        .aomPageToolbar {
            // 7.21 (HIG Segmented controls: "use a segmented control to switch
            // views in a toolbar"): where Finder keeps its own.
            ToolbarItem(placement: .primaryAction) {
                Picker("Today view", selection: Binding(get: { showsToday }, set: { showsToday = $0 })) {
                    Text("Today").tag(true)
                    Text("All Tools").tag(false)
                }
                .aomToolbarSegments().labelsHidden().fixedSize()
                .help("Today: what is on, next and waiting. All Tools: every page and utility.")
            }
            ToolbarItem(placement: .primaryAction) {
                Button { showsCustomize = true } label: {
                    Label("Customize Today", systemImage: "slider.horizontal.3")
                }
                .help("Choose what Today shows and the order of its quick actions")
            }
            ToolbarItem(placement: .primaryAction) {
                Button(action: newAutomation) { Label("New Automation", systemImage: "plus") }
                    .help("New Automation (⌘N)")
            }
        }
        .onReceive(AOMGuideRequest.shared.$pending) { pending in
            guard pending else { return }
            AOMGuideRequest.shared.taken()
            showGuide()
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .onAppear(perform: applyPreviewArguments)
#endif
        .aomSheet(isPresented: $showsCustomize) { WorkspaceCustomizeSheet(layout: layout) }
        .aomPageLifecycle(onActivate: openRequestedCustomize)
        .onChange(of: layout.customizeRequested) { _, _ in openRequestedCustomize() }
        .aomPageFocusedSceneValue(\.pageFind, AOMPageFind {
            if showsToday { AOMLauncherController.shared.show() } else { focusDirectorySearch = true }
        })
        .aomPageFocusedSceneValue(\.pageNewItem, AOMPageNewItem(title: "New Automation", run: newAutomation))
        .onReceive(GestureStatistics.shared.hasFiredPublisher) { hasFired = $0 }
        .aomVisibleTask {
#if DEBUG || AOM_INTERNAL_PREVIEWS
            // Isolated previews only (`--aom-preview-panel-appearance`).
            AOMFeaturePreview.applyPanelAppearance()
#endif
            while !Task.isCancelled {
                let wait = statusClock.remaining(of: Self.statusInterval)
                if wait > 0 { do { try await Task.sleep(for: .seconds(wait)) } catch { break } }
                statusClock.mark()
                await refreshStatus()
                do { try await Task.sleep(for: .seconds(Self.statusInterval)) } catch { break }
            }
        }
        .aomToast(toast)
    }

#if DEBUG || AOM_INTERNAL_PREVIEWS
    private func applyPreviewArguments() {
        AOMWorkbenchPreviewData.seedAutomations(into: appState)
        guard PresetManager.isUIPreview else { return }
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--aom-preview-setup-guide") { showGuide() }
        guard AOMPreviewSection.enabled else { return }
        if args.contains("--aom-preview-workspace-tools") { showsToday = false }
        // Isolated in-memory state; no engine command runs or is saved.
        if args.contains("--aom-preview-workspace-paused") { appState.globalEnabled = false }
        if args.contains("--aom-preview-workspace-customize") { showsCustomize = true }
        // Every card a person can turn on, in memory only.
        if args.contains("--aom-preview-today-cards") { layout.preview(.init(hidden: [])) }
    }
#endif

    // MARK: Status

    private func refreshStatus() async {
        let current = AOMPermission.required.map { ($0, AOMPermissionCache.status($0)) }
        if current.map(\.0) != permissions.map(\.0) || current.map(\.1) != permissions.map(\.1) { permissions = current }
        let shortcut = ClipboardShortcuts.shared.shortcut(for: .history)
        let conflict = await Task.detached(priority: .utility) {
            ShortcutConflicts.clipboardHistoryConflict(shortcut: shortcut)
        }.value
        guard !Task.isCancelled else { return }
        if conflict != shortcutConflict { shortcutConflict = conflict }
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

    private var hero: WorkspaceHeroState {
        let missing = permissions.filter { $0.1 == .denied || $0.1 == .notDetermined }.map(\.0)
        // Match the sidebar badge: count every missing permission, not just
        // the two that stop the engine.
        if let first = missing.first(where: { $0 == .accessibility || $0 == .inputMonitoring }) {
            return .blocked(first, count: missing.count)
        }
        if !appState.globalEnabled {
            return .paused(detail: automationPause == nil ? nil : "Automations have a separate pause.")
        }
        if let automationPause { return .automationsPaused(automationPause) }
        return .running
    }

    private var needsFirstAutomation: Bool {
        WorkspaceEntryPolicy.needsFirstAutomation(hasTriggers: !triggers.isEmpty, hasFired: hasFired)
    }

    // MARK: Today

    private func today(_ hero: WorkspaceHeroState) -> some View {
        let running = sessions
        return AOMTodaySection(width: contentWidth, hasLive: stores.value.recording || !running.isEmpty,
                               blocker: blocker(hero), fixes: fixes(hero), customizeTitle: layout.customizeTitle,
                               openPage: { appState.selectedMainTab = $0 }, customize: { showsCustomize = true }) {
            if stores.value.recording { AOMTodayRecordingLine(stop: stopRecording) }
            ForEach(running) { AOMTodayLiveLine(note: $0) }
        } folded: {
            cards
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        // The snapshot receipt for the engine's state.
        .aomPreviewSection("workspace.status", ["state": hero.previewName, "overview": true])
#endif
    }

    /// What Customize Today turned on, in the order it lists them.
    @ViewBuilder private var cards: some View {
        if layout.shows(.day) { AOMTodayDayCard() }
        if layout.shows(.quickActions) { quickActions }
        focusAndMac
        if layout.shows(.recent) {
            AOMTodayRecentCard(openPage: { appState.selectedMainTab = $0 }) { toast.show($0, tone: $1) }
        }
        if layout.shows(.suggestions) { suggestionCard }
        if layout.shows(.ready) { AOMTodayReadyCard { appState.selectedMainTab = .insights } }
    }

    @ViewBuilder private var focusAndMac: some View {
        let focus = layout.shows(.focus), mac = layout.shows(.thisMac)
        if focus, mac, AOMTodayLayout.cardsSideBySide(width: contentWidth) {
            // Cards in one row share its height.
            HStack(alignment: .top, spacing: AOMSpace.x4) { focusCard; macCard }.fixedSize(horizontal: false, vertical: true)
        } else {
            if focus { focusCard }
            if mac { macCard }
        }
    }

    private var focusCard: some View { AOMTodayFocusCard { appState.selectedMainTab = .focus } }
    private var macCard: some View { AOMTodayMacCard { appState.selectedMainTab = .tools } }

    @ViewBuilder private var suggestionCard: some View {
        let ideas = suggestions.filter { !layout.hidden.contains($0.id) }
        if !ideas.isEmpty {
            AOMBentoCard("Suggestions") {
                VStack(spacing: AOMSpace.x1) { ForEach(ideas) { AOMTodayNoteRow(note: $0) } }
            }
        }
    }

    // MARK: Waiting for you

    /// Why AOM isn't doing its work, and the one button that fixes it.
    private func blocker(_ hero: WorkspaceHeroState) -> AOMTodayNote? {
        func note(_ symbol: String, _ tint: AOMTint, _ button: String, prominent: Bool = true, _ run: @escaping () -> Void) -> AOMTodayNote {
            AOMTodayNote(id: "state", symbol: symbol, tint: tint, title: hero.sentence, detail: hero.detail, button: button, prominent: prominent, run: run)
        }
        switch hero {
        case .running: return nil
        case .paused:
            return note("pause.fill", .graphite, "Resume AOM") { if !appState.globalEnabled { appState.toggleGlobalEnabled() } }
        case .automationsPaused(let pause) where pause.recordingMacro:
            return note("record.circle.fill", .red, "Open", prominent: false) { appState.selectedMainTab = .gestures }
        case .automationsPaused(let pause):
            return note("pause.fill", .graphite, "Resume") {
                guard appState.globalEnabled else { return }
                TriggerSuppression.shared.resumeGlobalPause(matching: pause)
                automationPause = TriggerSuppression.shared.globalPause
            }
        case .blocked(let permission, _):
            return note("hand.raised.fill", .orange, "Allow…") { _ = permission.openSettings() }
        }
    }

    /// What to fix. A tool that is off is not a fault, and the permission the
    /// line above asks for is not repeated. On a new Mac these are the setup:
    /// the permissions, then the first automation.
    private func fixes(_ hero: WorkspaceHeroState) -> [AOMTodayNote] {
        var found: [AOMTodayNote] = []
        if let notice = WorkspaceStorageNotice(status: stores.value.history.storage, loading: stores.value.history.loading) {
            // First: a failure to save history must not hide below Show All.
            found.append(AOMTodayNote(id: "clipboard.storage", symbol: "externaldrive.badge.exclamationmark", tint: .red,
                                      title: notice.message, detail: notice.detail, button: notice.actionTitle) {
                notice.perform(openClipboard: { appState.selectedMainTab = .clipboard },
                               retry: { Task { await clipboard.retrySavingNow() } })
            })
        }
        if !hero.isBlocked {
            for permission in permissions where permission.1 == .denied || permission.1 == .notDetermined {
                found.append(AOMTodayNote(id: "permission.\(permission.0.rawValue)", symbol: "hand.raised.fill", tint: .orange,
                                          title: "\(permission.0.shortTitle) is off", detail: permission.0.attentionReason,
                                          button: "Allow…") { _ = permission.0.openSettings() })
            }
        }
        for module in AOMModule.allCases {
            guard let text = moduleAttention[module] else { continue }
            found.append(AOMTodayNote(id: "module.\(module.rawValue)", symbol: module.identity.symbol, tint: module.tint,
                                      title: module.title, detail: text, button: "Open") { appState.selectedMainTab = module.tab })
        }
        if let conflict = shortcutConflict {
            let alternative = ShortcutConflicts.alternativeHistoryShortcut
            found.append(AOMTodayNote(id: "conflict.history", symbol: "keyboard.fill", tint: .orange,
                                      title: "\(conflict.shortcut.displayString) is also used by \(conflict.appName)",
                                      detail: "Clipboard History may not open with it.",
                                      button: "Use \(alternative.displayString)") {
                ClipboardShortcuts.shared.setShortcut(alternative, for: .history)
                shortcutConflict = nil
            })
        }
        if needsFirstAutomation, !layout.hidden.contains(Self.firstAutomation) {
            found.append(AOMTodayNote(id: Self.firstAutomation, symbol: "bolt.fill", tint: .amber, title: "Make your first automation",
                                      detail: "Connect a gesture, key or mouse button to an action.", button: "New…",
                                      run: newAutomation) { hide(Self.firstAutomation, name: "Suggestion", title: "First automation") })
        }
        return found
    }

    private static let firstAutomation = "suggest.automation"

    /// What to try; shown once Suggestions is turned on.
    private var suggestions: [AOMTodayNote] {
        guard let offer = WorkspaceEntryPolicy.tilingOffer(engine: appState.globalEnabled,
                                                          drag: appState.currentPreset.snappingEnabled,
                                                          swipe: titleBarSnapOn, zones: appState.effectiveSnapZones) else { return [] }
        let id = "suggest.tiling"
        return [AOMTodayNote(id: id, symbol: AOMModule.tiling.identity.symbol, tint: AOMModule.tiling.tint, title: "Snap windows by dragging them",
                             detail: offer == .enable ? "Your saved snap zones are ready to use."
                                 : "Choose where to drop windows and preview the layout first.",
                             button: offer == .enable ? "Turn On" : "Set Up", run: tilingOffer(offer)) {
            hide(id, name: "Suggestion", title: "Suggestion")
        }]
    }

    /// The offer runs on the layout it was made for: displays that changed in
    /// the meantime send people to the page instead of switching it on.
    private func tilingOffer(_ offer: WorkspaceEntryPolicy.TilingOffer) -> () -> Void {
        let draft = SnapProfileDraft(preset: appState.currentPreset, displays: appState.displayIDs)
        return {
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
        }
    }

    // MARK: Running now

    /// One line per session, with its remaining time and the way to end it.
    /// The automation pause has one owner: the blocker, among what waits.
    private var sessions: [AOMTodayNote] {
        var rows: [AOMTodayNote] = []
        if keepAwake.isActive {
            rows.append(AOMTodayNote(id: "awake", symbol: "cup.and.saucer.fill", tint: .orange, title: "Keep Awake",
                                     detail: "The Mac stays awake \(keepAwake.remainingDescription ?? "until you turn this off")",
                                     button: "Turn Off") { keepAwake.stop() })
        }
        if micMuted {
            rows.append(AOMTodayNote(id: "mic", symbol: "mic.slash.fill", tint: .red, title: "Microphone muted",
                                     detail: "Apps hear silence until you unmute", button: "Unmute") {
                if MicMuteController.shared.isMuted { MicMuteModule.toggleMute() }
                micMuted = MicMuteController.shared.isMuted
            })
        }
        if stores.value.history.allowsCollection(true, engineOn: appState.globalEnabled) {
            let minutes = stores.value.clipboardPauseMinutes
            rows.append(AOMTodayNote(id: "clipboard", symbol: "pause.fill", tint: AOMModule.clipboard.tint,
                                     title: "Clipboard history paused",
                                     detail: minutes > 0 ? "The pause ends in \(minutes) min" : "New copies aren't saved",
                                     button: "Resume") {
                WorkspaceHistoryState.setCollection(true, in: clipboard, engineOn: appState.globalEnabled)
            })
        }
        return rows
    }

    /// 7.40.2: a take that couldn't be finished says so in red with the
    /// reason, instead of "saved" over an empty history.
    private func stopRecording() {
        Task {
            do {
                if try await recording.stopRecording() != nil { toast.show("Added to Capture history") }
            } catch {
                toast.show("Couldn't save the recording because \(error.localizedDescription)", tone: .danger)
            }
        }
    }

    // MARK: Quick actions

    /// The user's pinned automations, then the built-in actions in their
    /// order; one row until Show All.
    private var quickActions: some View {
        let pins = triggers.filter(\.isFavorite)
        let kinds = layout.visibleQuickActions
        let total = pins.count + kinds.count
        let columns = AOMTodayActionGrid.columns(width: contentWidth)
        let folded = AOMTodayActionGrid.foldedCount(columns: columns)
        let shown = showsAllActions ? total : min(total, folded)
        return AOMTodayActions(total: total, columns: columns, expanded: total > folded ? $showsAllActions : nil) {
            ForEach(pins.prefix(shown)) { pinTile($0) }
            ForEach(kinds.prefix(max(0, shown - pins.count))) { actionTile($0) }
        }
    }

    private func pinTile(_ trigger: Trigger) -> some View {
        let command = WorkspacePinnedCommand(trigger)
        let category = trigger.actions.first?.actionType.category
        return AOMTodayActionTile(title: trigger.displayName, symbol: trigger.actions.first?.actionType.iconName ?? "bolt.fill",
                                  tint: category?.tint ?? .amber, active: command.canRun,
                                  note: command.shortcut ?? (command.canRun ? "Run" : "Open to edit"),
                                  state: runStates[trigger.id] ?? .idle, help: command.label) {
            if command.canRun { run(trigger) } else { open(trigger) }
        }
        .contextMenu {
            if command.canRun { Button("Run") { run(trigger) } }
            Button("Open in Automation") { open(trigger) }
            Divider()
            Button("Unpin from Today") { if validate(trigger) { appState.toggleFavorite(trigger) } }
        }
    }

    private func actionTile(_ kind: WorkspaceQuickActionKind) -> some View {
        let command = WorkspaceCommand(kind, recording: stores.value.recording, muted: micMuted)
        let perform = {
            // Never restart a session (or mute a mic) from a stale Stop or
            // Unmute while the four-second poll catches up.
            guard command.matches(recording: recording.isRecording, muted: MicMuteController.shared.isMuted) else {
                micMuted = MicMuteController.shared.isMuted
                toast.show("The state changed. Check the updated action and try again.")
                return
            }
            if kind == .recordScreen && recording.isRecording { stopRecording() } else { kind.run() }
            if kind == .muteMicrophone { micMuted = MicMuteController.shared.isMuted }
        }
        return AOMTodayActionTile(title: command.title, symbol: command.symbol,
                                  tint: command.endsRecording ? .red : kind.module.tint,
                                  note: kind.shortcut ?? kind.module.title, help: command.help, action: perform)
            .modifier(AOMQuickActionReorder(kind: kind) { move($0, before: kind) })
            .contextMenu {
                Button(command.title, action: perform)
                Button("Open \(kind.module.title)") { appState.selectedMainTab = kind.module.tab }
                Divider()
                if layout.canMove(kind, by: -1) { Button("Move Earlier") { move(kind, by: -1) } }
                if layout.canMove(kind, by: 1) { Button("Move Later") { move(kind, by: 1) } }
                Button("Remove from Quick Actions", role: .destructive) { hide(kind.layoutID, name: "Quick Action", title: kind.title) }
                Button("Customize Today…") { showsCustomize = true }
            }
    }

    private func move(_ kind: WorkspaceQuickActionKind, by offset: Int) {
        layout.change("Move Quick Action", undoManager: undoManager) { $0.move(kind, by: offset) }
    }

    private func move(_ kind: WorkspaceQuickActionKind, before target: WorkspaceQuickActionKind) {
        layout.change("Move Quick Action", undoManager: undoManager) { $0.move(kind, before: target) }
    }

    /// ⌘Z stays on the native undo stack. The toast targets only this hide
    /// and never runs another editor's most recent undo operation.
    private func hide(_ id: String, name: String, title: String) {
        guard let receipt = layout.hide(id, name: name, undoManager: undoManager) else { return }
        toast.show("\(title) hidden from Today", actionTitle: "Show", undoRegistered: undoManager != nil) {
            [weak layout, weak undoManager, weak toast] in
            guard let layout else { return }
            let shown = layout.show(receipt, undoManager: undoManager)
            if !shown, layout.hidden.contains(id) {
                toast?.show("Today changed. Choose what to show in Customize Today.", tone: .neutral)
            }
        }
    }

    // MARK: Automations

    private func newAutomation() {
        appState.selectedMainTab = .gestures
        appState.showingAddTrigger = true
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
                // tile keeps its failed state after the toast is gone.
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
            let target = trigger.appBundleID.flatMap { bundle in appState.currentPreset.appTargets.first { $0.bundleID == bundle } }
            appState.selectedAppTarget = target ?? .allApps
        }
        appState.selectedMainTab = .gestures
    }

    // MARK: All Tools

    @ViewBuilder private var allTools: some View {
        AOMFeatureDirectory(query: $directoryQuery, scope: $directoryScope, focusSearch: $focusDirectorySearch)
        if directoryScope == .all, directoryQuery.trimmingCharacters(in: .whitespaces).isEmpty {
            VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
                AOMSectionTitle("Utilities")
                AOMDirectoryGrid { ForEach(AOMUtilityLink.all) { AOMDirectoryRow(link: $0, open: openUtility) } }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Utilities")
        }
    }

    private func openUtility(_ link: AOMUtilityLink) {
        switch link.target {
        case .settings(let pane):
            openSettings()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                NotificationCenter.default.post(name: .aomShowSettingsCategory, object: pane)
            }
        case .page(let tab): appState.selectedMainTab = tab
        case .run(let action): action()
        }
    }

    /// 7.65: the Setup Guide is All Tools' last scope, its search focused.
    private func showGuide() {
        showsToday = false
        directoryScope = .setup
        focusDirectorySearch = true
    }

    /// View › Customize Today… asks while selecting the page; a page that was
    /// hidden answers when it is selected.
    private func openRequestedCustomize() {
        guard pageActivity.isActive, layout.customizeRequested else { return }
        layout.customizeRequested = false
        showsCustomize = true
    }
}

// MARK: - The engine's state

/// What the engine is doing: working, paused, its automations paused on their
/// own, or stopped by a missing permission.
enum WorkspaceHeroState: Equatable {
    case running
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

    var isBlocked: Bool { if case .blocked = self { return true }; return false }

    var sentence: String {
        switch self {
        case .running: return "AOM is running"
        case .paused: return "AOM is paused"
        case .automationsPaused: return "Automations are paused"
        case .blocked(_, let count): return count == 1 ? "AOM needs 1 permission" : "AOM needs \(count) permissions"
        }
    }

    var detail: String {
        switch self {
        case .running: return ""
        case .paused(let detail): return detail ?? "Gestures, shortcuts and snapping are off until you resume."
        case .automationsPaused(let pause): return pause.detail
        case .blocked(let permission, let count):
            let first = permission == .accessibility
                ? "Gestures, shortcuts and window actions can't run until Accessibility is allowed."
                : "Keyboard shortcuts can't be detected until Input Monitoring is allowed."
            return count > 1 ? first + " Then \(count - 1) more." : first
        }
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

    /// What can't happen without it.
    var attentionReason: String {
        switch self {
        case .accessibility: return "Gestures, shortcuts and window actions can't run."
        case .inputMonitoring: return "Keyboard shortcuts can't be detected."
        case .screenRecording: return "Capture and Record can't start."
        case .microphone: return "Recordings can't include your voice."
        default: return "Some actions may not run."
        }
    }

    /// One sentence: the problem and its consequence (d.3).
    var attentionSentence: String { "\(shortTitle) is off. \(attentionReason)" }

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
