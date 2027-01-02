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
    /// Read in actions, not observed; what Today shows of it is in `state`.
    let appState: AppState
    private let state: AOMTodayState
    private let keepAwake = KeepAwakeService.shared
    private let access = AOMAccessWatch.shared
    /// What Today shows and in which order (Customize Today).
    private let layout = AOMWorkspaceLayout.shared
    /// The four above, followed only while Today is on screen (9.2): a page
    /// that was opened once stays alive behind the others.
    @StateObject private var observation: AOMPageObservation
    private let clipboard = ClipboardStore.shared
    private let recording = ScreenRecordingService.shared
    /// 7.53: the stores are read in actions, not observed. The page redraws
    /// from these summaries, which change only when what it shows changes.
    @StateObject private var stores = WorkspaceValueProjection(clipboard: ClipboardStore.shared,
                                                               recorder: ScreenRecordingService.shared)
    @StateObject private var toast = AOMToastModel()
    @AppStorage(TitleBarWindowSnap.enabledKey) private var titleBarSnapOn = false
    @State private var runStates: [UUID: AOMRunState] = [:]
    @State private var showsCustomize = false
    @SceneStorage("workspace.showAllCommands") private var showsAllActions = false
    @State private var directoryQuery = ""
    @State private var directoryScope: AOMDirectoryScope = .all
    @State private var focusDirectorySearch = false
    /// What the measured width of the content column allows.
    @State private var fit = AOMTodayLayout(width: 1000)
    /// Today or All Tools, until AOM starts anew (`AOMWorkspaceDestination.startOnToday`).
    @AppStorage(AOMWorkspaceDestination.key) private var savedToday = true
#if DEBUG || AOM_INTERNAL_PREVIEWS
    // A preview must not write its choice into the user's preferences or the
    // next window's fixture.
    @State private var previewToday = true
#endif

    @Environment(\.undoManager) private var undoManager
    /// Read in actions, not observed: the page body never depends on it.
    @Environment(\.aomPageActivity) private var pageActivity

    init(appState: AppState) {
        self.appState = appState
        state = appState.today
        _observation = StateObject(wrappedValue: AOMPageObservation([
            appState.today.aomChanges, KeepAwakeService.shared.aomChanges,
            AOMAccessWatch.shared.aomChanges, AOMWorkspaceLayout.shared.aomChanges]))
    }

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
            // Only what the width decides (9.2, re-review 15-19): as a number
            // it drew the page again for every point of a window resize.
            .onGeometryChange(for: AOMTodayLayout.self, of: { AOMTodayLayout(width: $0.size.width) }) { fit = $0 }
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
            // 9.24 (HIG Toolbars: "choose items deliberately to avoid
            // overcrowding"): two. All Tools is a row of the sidebar and of the
            // View menu, and what can be started is one menu.
            if showsToday {
                ToolbarItem(placement: .primaryAction) { startMenu }
                ToolbarItem(placement: .primaryAction) {
                    Button { showsCustomize = true } label: {
                        Label("Customize", systemImage: "slider.horizontal.3").aomToolbarName(true)
                    }
                    .help("Choose what Today shows and the order of its quick actions")
                    .accessibilityLabel("Customize Today")
                    .aomCoachAnchor("home.customize")
                }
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
        .aomObserving(observation)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if pageActivity.isActive { state.lookForConflict() }
        }
        .aomVisibleTask {
#if DEBUG || AOM_INTERNAL_PREVIEWS
            // Isolated previews only (`--aom-preview-panel-appearance`).
            AOMFeaturePreview.applyPanelAppearance()
#endif
            state.lookForConflict()
            await access.follow()
        }
        .aomToast(toast)
    }

#if DEBUG || AOM_INTERNAL_PREVIEWS
    private func applyPreviewArguments() {
        AOMWorkbenchPreviewData.seedAutomations(into: appState)
        guard PresetManager.isUIPreview else { return }
        // Today shows what was made, so its pictures need something that was.
        if AOMWorkbenchPreviewData.enabled {
            CapturePreviewSamples.seedIfRequested(into: .shared)
            Task {
                await ClipboardStore.shared.ready()
                let samples = AOMWorkbenchPreviewData.clipboard()
                ClipboardStore.shared.seedWorkbenchPreview(entries: samples.entries, boards: samples.boards)
            }
        }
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

    private var hero: WorkspaceHeroState {
        // Match the sidebar badge: count every missing permission, not just
        // the two that stop the engine.
        if let first = access.blocking { return .blocked(first, count: access.missing.count) }
        if !state.engineOn {
            return .paused(detail: state.pause == nil ? nil : "Automations have a separate pause.")
        }
        if let pause = state.pause { return .automationsPaused(pause) }
        return .running
    }

    private var needsFirstAutomation: Bool {
        WorkspaceEntryPolicy.needsFirstAutomation(hasTriggers: !state.automations.isEmpty, hasFired: state.hasFired)
    }

    // MARK: Today

    private func today(_ hero: WorkspaceHeroState) -> some View {
        let running = sessions
        return AOMTodaySection(fit: fit, shows: layout.shows, hasLive: stores.value.recording || !running.isEmpty,
                               blocker: blocker(hero), statusText: hero.sentence, fixes: fixes(hero), customizeTitle: layout.customizeTitle, showsInvitation: layout.invites,
                               openPage: { appState.selectedMainTab = $0 }, newAutomation: newAutomation,
                               customize: { showsCustomize = true }, say: { toast.show($0, tone: $1) }) {
            if stores.value.recording { AOMTodayRecordingLine(stop: stopRecording) }
            ForEach(running) { AOMTodayLiveLine(note: $0) }
        } actions: {
            quickActions
        } folded: {
            cards
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        // The snapshot receipt for the engine's state.
        .aomPreviewSection("workspace.status", ["state": hero.previewName, "overview": true])
#endif
    }

    /// What Customize Today turned on beyond what the page starts with, in the
    /// order it lists them.
    @ViewBuilder private var cards: some View {
        focusAndRecent
        if layout.shows(.suggestions) { suggestionCard }
        if layout.shows(.ready) { AOMTodayReadyCard { appState.selectedMainTab = .insights } }
    }

    @ViewBuilder private var focusAndRecent: some View {
        let focus = layout.shows(.focus), recent = layout.shows(.recent)
        if focus, recent, fit.listsSideBySide {
            // Cards in one row share its height.
            HStack(alignment: .top, spacing: AOMSpace.x4) { focusCard.frame(maxWidth: AOMSize.todayFocus); recentCard }
                .fixedSize(horizontal: false, vertical: true)
        } else {
            if focus { focusCard }
            if recent { recentCard }
        }
    }

    private var focusCard: some View { AOMTodayFocusCard { appState.selectedMainTab = .focus } }
    private var recentCard: some View {
        AOMTodayRecentCard(openPage: { appState.selectedMainTab = $0 }) { toast.show($0, tone: $1) }
    }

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
        for permission in hero.additionalPermissions(access.missing) {
            found.append(AOMTodayNote(id: "permission.\(permission.rawValue)", symbol: "hand.raised.fill", tint: .orange,
                                      title: "\(permission.shortTitle) is off", detail: permission.attentionReason,
                                      button: "Allow…") { _ = permission.openSettings() })
        }
        for module in AOMModule.allCases {
            guard let text = state.attention[module] else { continue }
            found.append(AOMTodayNote(id: "module.\(module.rawValue)", symbol: module.identity.symbol, tint: module.tint,
                                      title: module.title, detail: text, button: "Open") { appState.selectedMainTab = module.tab })
        }
        if let conflict = state.conflict {
            let alternative = ShortcutConflicts.alternativeHistoryShortcut
            found.append(AOMTodayNote(id: "conflict.history", symbol: "keyboard.fill", tint: .orange,
                                      title: "\(conflict.shortcut.displayString) is also used by \(conflict.appName)",
                                      detail: "Clipboard History may not open with it.",
                                      button: "Use \(alternative.displayString)") {
                ClipboardShortcuts.shared.setShortcut(alternative, for: .history)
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
        let snapping = state.snapping
        guard let offer = WorkspaceEntryPolicy.tilingOffer(engine: state.engineOn, drag: snapping.isOn,
                                                          swipe: titleBarSnapOn, zones: snapping.draft.zones) else { return [] }
        let id = "suggest.tiling"
        return [AOMTodayNote(id: id, symbol: AOMModule.tiling.identity.symbol, tint: AOMModule.tiling.tint, title: "Snap windows by dragging them",
                             detail: offer == .enable ? "Your saved snap zones are ready to use."
                                 : "Choose where to drop windows and preview the layout first.",
                             button: offer == .enable ? "Turn On" : "Set Up", run: tilingOffer(offer, for: snapping.draft)) {
            hide(id, name: "Suggestion", title: "Suggestion")
        }]
    }

    /// The offer runs on the layout it was made for: displays that changed in
    /// the meantime send people to the page instead of switching it on.
    private func tilingOffer(_ offer: WorkspaceEntryPolicy.TilingOffer, for draft: SnapProfileDraft) -> () -> Void {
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
        if state.micMuted {
            rows.append(AOMTodayNote(id: "mic", symbol: "mic.slash.fill", tint: .red, title: "Microphone muted",
                                     detail: "Apps hear silence until you unmute", button: "Unmute") {
                if MicMuteController.shared.isMuted { MicMuteController.shared.setMuted(false) }
            })
        }
        if stores.value.history.allowsCollection(true, engineOn: state.engineOn) {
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

    // MARK: Start

    /// Everything that can be started from here, in one place: a Focus round,
    /// Keep Awake, the pinned automations, then the quick actions in their own
    /// order with their keys.
    private var startMenu: some View {
        let pins = state.automations.pinned
        return Menu {
            Button { startFocus() } label: { Label("Focus for \(FocusSession.plan.focusMinutes) Minutes", systemImage: "timer") }
            Button {
                if keepAwake.isActive { keepAwake.stop() } else { keepAwake.start(minutes: nil, keepDisplay: false) }
            } label: {
                Label(keepAwake.isActive ? "Turn Off Keep Awake" : "Keep Awake", systemImage: "cup.and.saucer")
            }
            if !pins.isEmpty {
                Section("Pinned Automations") {
                    ForEach(pins) { trigger in
                        let canRun = WorkspacePinnedCommand(trigger).canRun
                        Button { if canRun { run(trigger) } else { open(trigger) } } label: {
                            Label(canRun ? trigger.displayName : "Edit \(trigger.displayName)", systemImage: trigger.actions.first?.actionType.iconName ?? "bolt.fill")
                        }
                    }
                }
            }
            Section("Quick Actions") {
                ForEach(layout.visibleQuickActions) { kind in
                    let command = WorkspaceCommand(kind, recording: stores.value.recording, muted: state.micMuted)
                    Button { start(kind, as: command) } label: {
                        Label([command.title, kind.shortcut].compactMap { $0 }.joined(separator: "   "), systemImage: command.symbol)
                    }
                }
            }
            Divider()
            Button(action: newAutomation) { Label("New Automation…", systemImage: "plus") }
        } label: {
            Label("Start", systemImage: "play").aomToolbarName(true)
        }
        .help("Start a Focus round, a capture, an automation and more")
        .accessibilityLabel("Start Something")
    }

    /// A round that runs is never begun anew: its page shows it.
    private func startFocus() {
        if FocusSession.shared.run == nil { FocusSession.shared.startPlan() } else { appState.selectedMainTab = .focus }
    }

    /// Never restart a session (or mute a mic) from a Stop or Unmute whose
    /// state changed since it was drawn.
    private func start(_ kind: WorkspaceQuickActionKind, as command: WorkspaceCommand) {
        guard command.matches(recording: recording.isRecording, muted: MicMuteController.shared.isMuted) else {
            toast.show("The state changed. Check the updated action and try again.")
            return
        }
        if kind == .recordScreen && recording.isRecording { stopRecording() } else { kind.run() }
    }

    // MARK: Quick actions

    /// The user's pinned automations, then the built-in actions in their
    /// order; one row until Show All.
    private var quickActions: some View {
        let pins = state.automations.pinned
        let kinds = layout.visibleQuickActions
        let total = pins.count + kinds.count
        let columns = fit.actionColumns
        let folded = AOMTodayActionGrid.foldedCount(columns: columns)
        let shown = showsAllActions ? total : min(total, folded)
        return AOMTodayActions(total: total, columns: columns, expanded: total > folded ? $showsAllActions : nil) {
            ForEach(pins.prefix(shown)) { pinTile($0) }
            ForEach(kinds.prefix(max(0, shown - pins.count))) { actionTile($0) }
        }
    }

    private func pinTile(_ trigger: Trigger) -> some View {
        let command = WorkspacePinnedCommand(trigger)
        return AOMTodayActionTile(title: trigger.displayName, symbol: trigger.actions.first?.actionType.iconName ?? "bolt.fill",
                                  tint: AOMColor.text, active: command.canRun, verb: command.canRun ? "Run" : "Open",
                                  note: command.shortcut ?? (command.canRun ? "Run" : "Open to edit"),
                                  state: runStates[trigger.id] ?? .idle,
                                  // A long name takes the line the keys stand on: they are here as well.
                                  help: [command.label, command.shortcut].compactMap { $0 }.joined(separator: ", ")) {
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
        let command = WorkspaceCommand(kind, recording: stores.value.recording, muted: state.micMuted)
        let perform = { start(kind, as: command) }
        return AOMTodayActionTile(title: command.title, symbol: command.symbol,
                                  tint: command.endsRecording ? AOMColor.recording : AOMColor.text,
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
        guard WorkspaceEntryPolicy.stillCurrent(trigger, in: appState.currentPreset.triggers) else {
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

    private var allTools: some View {
        AOMFeatureDirectory(open: { appState.selectedMainTab = $0 }, query: $directoryQuery, scope: $directoryScope,
                            focusSearch: $focusDirectorySearch, openUtility: openUtility)
    }

    private func openUtility(_ link: AOMUtilityLink) {
        switch link.target {
        case .settings(let pane): AOMSettingsLink.open(pane)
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

    /// The top blocker already exposes its own permission action. Other
    /// missing permissions remain visible and actionable without another visit.
    func additionalPermissions(_ missing: [AOMPermission]) -> [AOMPermission] {
        if case .blocked(let first, _) = self { return missing.filter { $0 != first } }
        return missing
    }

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
            else if let failure { GestureHUD.shared.show(title: "Couldn't Copy", detail: failure) }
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
        // 9.3.1: the file the gallery drags, when it is written already: Finder
        // takes a file and no bare picture, and nothing is unpacked here.
        if let file = CaptureDragFiles.shared.readyFile(for: entry) {
            return NSItemProvider(contentsOf: file) ?? NSItemProvider(object: file as NSURL)
        }
        CaptureDragFiles.shared.prefetch(entry)
        return NSItemProvider(object: NSImage(cgImage: entry.image, size: .zero))
    }

}
