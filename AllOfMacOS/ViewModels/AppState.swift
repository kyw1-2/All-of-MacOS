import AOMCore
import Foundation
import SwiftUI
import Combine
import os

enum AccentColorChoice: String, CaseIterable, Identifiable {
    case blue, purple, pink, red, orange, yellow, green, cyan
    var color: Color {
        switch self {
        case .blue: return Color(red: 0.192, green: 0.510, blue: 0.965)
        case .purple: return Color(red: 0.68, green: 0.32, blue: 0.88)
        case .pink: return Color(red: 1.0, green: 0.18, blue: 0.47)
        case .red: return Color(red: 1.0, green: 0.23, blue: 0.19)
        case .orange: return Color(red: 1.0, green: 0.58, blue: 0.0)
        case .yellow: return Color(red: 1.0, green: 0.80, blue: 0.0)
        case .green: return Color(red: 0.20, green: 0.78, blue: 0.35)
        case .cyan: return Color(red: 0.20, green: 0.68, blue: 0.90)
        }
    }
}

@MainActor
class AppState: ObservableObject {
    @Published var currentPreset: Preset
    @Published var selectedAppTarget: AppTarget
    @Published var selectedActivationGroupID: UUID?
    @Published var selectedTriggerCategory: TriggerCategory = .all
    @Published var selectedTrigger: Trigger?
    @Published var selectedAction: TriggerAction?
    @Published var showingAddTrigger: Bool = false
    @Published var showingAddAction: Bool = false
    /// The command palette over the main window (View ▸ Search…, sidebar search).
    /// The app's one AppState, for code that runs before (or without) the
    /// main window (6.5: the delegate only learnt it from the window's .task,
    /// so the menu bar panel and the launcher had none after a hidden launch).
    static weak var current: AppState?

    /// Asking for ⌘K opens the launcher panel (6.5); isolated previews keep
    /// the in-window palette for screenshots (`--aom-preview-palette`).
    @Published var showingCommandPalette = false {
        didSet {
            guard showingCommandPalette, !PresetManager.isUIPreview else { return }
            showingCommandPalette = false
            AOMLauncherController.shared.show()
        }
    }
    /// The selected page lives in `AOMNavigation`, so a page change does not
    /// re-render every view that observes AppState.
    var selectedMainTab: AOMMainTab {
        get { navigation.selected }
        set { if navigation.selected != newValue { navigation.selected = newValue } }
    }
    let navigation: AOMNavigation
    @Published var showTutorialRequested: Bool = false
    @Published var globalEnabled: Bool = AutomationGate.isOn
    @Published var accentColorChoice = UserDefaults.standard.string(forKey: AppState.accentKey)
        .flatMap(AccentColorChoice.init(rawValue:)) ?? .blue
    nonisolated static let accentKey = "AOMAccentColor"

    /// The highlight color a person chose, kept for the next start. Until 9.2
    /// nothing stored it: AOM opened with the one from before again.
    func chooseAccent(_ choice: AccentColorChoice) {
        accentColorChoice = choice
        UserDefaults.standard.set(choice.rawValue, forKey: Self.accentKey)
        NotificationCenter.default.post(name: .aomSettingChanged, object: nil)
    }

    /// What the window's frame, its commands and the highlight color show.
    private(set) lazy var shell = AOMShellModel(of: self)
    /// What Today shows, made when Today is first opened.
    private(set) lazy var today = AOMTodayState(of: self)

    @Published private(set) var displayIDs = DisplayTopology.currentIDs
    @Published private(set) var snapMonitoring = false
    private var screenObserver: NSObjectProtocol?
    private var shortcutObservers: [NSObjectProtocol] = []
    private var screenRefresh: DispatchWorkItem?
    private var monitorBook = MonitorBook()
    private var monitorRefresh: DispatchWorkItem?
    private var snapSettings: SnapMonitorSettings?
    var activeSnapProfile: SnapLayoutProfile? {
        currentPreset.automaticSnapProfiles ? DisplayTopology.matching(currentPreset.snapProfiles, ids: displayIDs) : nil
    }
    var effectiveSnapZones: [CustomSnapZone] { activeSnapProfile?.zones ?? currentPreset.customSnapZones }
    /// 7.53.7 (A02): Drag to Snap works only with its switch on, a layout
    /// enabled and the monitor listening; Workspace and the menu bar panel
    /// read this instead of the switch alone.
    var snapIsWorking: Bool {
        globalEnabled && currentPreset.snappingEnabled && snapMonitoring && effectiveSnapZones.contains(where: \.isEnabled)
    }
    var snapStatus: String {
        // 7.32.3 (design systems for agents: no "Word — fragment" labels or
        // middle-dot meta strings): each state is one plain phrase.
        if !globalEnabled { return "Paused while AOM is off" }
        if !currentPreset.snappingEnabled { return "Off, with your layouts saved" }
        if effectiveSnapZones.allSatisfy({ !$0.isEnabled }) { return "On, but no layout is enabled" }
        let active = effectiveSnapZones.filter(\.isEnabled).count
        return snapMonitoring ? "Listening with \(active) active layout\(active == 1 ? "" : "s")" : "Not listening until Accessibility is allowed"
    }
    private let presetManager = PresetManager()
    let keyboardMonitor = KeyboardMonitor()
    private let trackpadMonitor = TrackpadMonitor()
    private let mouseButtonMonitor = MouseButtonMonitor()
    private let snapZoneMonitor = CustomSnapZoneMonitor()
    private let drawingMonitor = DrawingGestureMonitor()
    private let systemTriggerMonitor = SystemTriggerMonitor()
    private let permissionWatchdog = PermissionWatchdog()

    init(navigation: AOMNavigation? = nil) {
        self.navigation = navigation ?? .shared
        let preset = PresetManager.loadPreset() ?? Preset(name: "Master Preset", isMaster: true)
        self.currentPreset = preset
        self.selectedAppTarget = preset.appTargets.first ?? .allApps
        AppState.log.info("Loaded preset with \(preset.triggers.count) triggers")
        // 3.4.0 audit: a preset file AOM could not read used to open as an
        // empty or older set of automations without a word.
        if let unreadable = PresetManager.takeUnreadablePresetReport() {
            let opened = preset.triggers.count
            AOMMain.async { [weak self] in
                self?.presetOperationReporter("Automations Could Not Be Read",
                                              Self.unreadablePresetDetail(kept: unreadable.kept, opened: opened), .failure)
            }
        }
        // Create a backup on startup so there's always a recent copy
        if !preset.triggers.isEmpty {
            presetManager.saveInBackground(preset, createBackup: PresetManager.backupsEnabled)
        }
        #if DEBUG || AOM_INTERNAL_PREVIEWS
        if WindowTilingPreview.enabled {
            // Only in memory, after the startup backup. Preview mode below
            // still suppresses monitoring; never set snapMonitoring here.
            let profile = WindowTilingPreview.profile
            displayIDs = profile.displayIDs
            currentPreset.snapProfiles = [profile]
            currentPreset.automaticSnapProfiles = true
            currentPreset.snappingEnabled = true
            globalEnabled = true
        }
        #endif
        // Isolated UI previews can open on a given page (`--aom-preview-tab <1-12>`,
        // sidebar order), so screens are reviewed without driving the window with key events.
        if PresetManager.isUIPreview, let index = ProcessInfo.processInfo.arguments.firstIndex(of: "--aom-preview-tab"),
           ProcessInfo.processInfo.arguments.indices.contains(index + 1),
           let number = Int(ProcessInfo.processInfo.arguments[index + 1]), AOMMainTab.allCases.indices.contains(number - 1) {
            selectedMainTab = AOMMainTab.allCases[number - 1]
        }
        AppState.current = self
        if PresetManager.isUIPreview, ProcessInfo.processInfo.arguments.contains("--aom-preview-palette") {
            showingCommandPalette = true
        }
        // The global callback fixture starts after Workspace activation in AppDelegate.
        if PresetManager.isUIPreview, ProcessInfo.processInfo.arguments.contains("--aom-preview-launcher"),
           !ProcessInfo.processInfo.arguments.contains("--aom-preview-launcher-global") {
            let open: @MainActor () -> Void = { AOMLauncherController.shared.show() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { open() }
            // 7.11: `--aom-preview-launcher-reopen` closes it as a focus change
            // would and opens it again, to check the screen comes back as it was.
            if ProcessInfo.processInfo.arguments.contains("--aom-preview-launcher-reopen") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { AOMLauncherController.shared.dismiss(restoringFocus: false) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { open() }
            }
        }
        // 7.12: `--aom-preview-shelf` — named shelves with Korean names, one file missing.
        if PresetManager.isUIPreview, ProcessInfo.processInfo.arguments.contains("--aom-preview-shelf") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { FilesShelfPanelController.previewSample() }
        }
        // 7.5: `--aom-preview-file-tool zip:<path> | pdfs:<a>|<b> | folders:<a>|<b> | storageMap:<path>`.
        if PresetManager.isUIPreview, let index = ProcessInfo.processInfo.arguments.firstIndex(of: "--aom-preview-file-tool"),
           ProcessInfo.processInfo.arguments.indices.contains(index + 1) {
            let value = ProcessInfo.processInfo.arguments[index + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { AOMFileToolsLauncher.preview(value) }
        }
        // The delegate learns this AppState even if the main window never shows.
        DispatchQueue.main.async { [weak self] in
            if let self, let delegate = AppDelegate.current, delegate.appState == nil { delegate.appState = self }
        }
        // Schedule monitor start for next runloop iteration (self must be fully initialized first)
        // Skip automatic monitoring when running inside the unit-test host
        guard !AOMSupportDirectory.isRunningTests, !PresetManager.isUIPreview else { return }
        // Re-register every event tap once Accessibility is granted again, so gestures
        // resume without an app restart.
        permissionWatchdog.onRecovered = { [weak self] in
            self?.refreshMonitors(force: true)
        }
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.screenRefresh?.cancel()
                let item = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    let ids = DisplayTopology.currentIDs
                    if self.displayIDs != ids { self.displayIDs = ids }
                    self.refreshMonitors()
                }
                self.screenRefresh = item
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
            }
        }
        for name in [ClipboardShortcuts.didChange, CaptureShortcuts.didChange,
                     TitleBarWindowSnap.hotkeysDidChange] {
            shortcutObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.keyboardMonitor.registerTriggers(self.globalEnabled ? self.currentPreset.triggers.filter(\.isEnabled) : [], groups: self.currentPreset.activationGroups)
                }
            })
        }
        // The title-bar snap, top-bar Space swipe and Dock pinch read the
        // trackpad stream even with no trackpad trigger. When a setting flips
        // whether anything needs that stream, re-register so the hardware
        // starts or stops now rather than at the next launch.
        shortcutObservers.append(NotificationCenter.default.addObserver(forName: .aomSettingChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshTrackpadLayersIfNeeded() }
        })
        shortcutObservers.append(NotificationCenter.default.addObserver(forName: .aomSetTriggerEnabled, object: nil, queue: .main) { [weak self] note in
            guard let selector = note.userInfo?["selector"] as? String,
                  let enabled = note.userInfo?["enabled"] as? Bool else { return }
            MainActor.assumeIsolated { _ = self?.applyTriggerSelector(selector, enabled: enabled) }
        })
        DispatchQueue.main.async {
            self.permissionWatchdog.start()
            self.startMonitoring()
        }
    }

    nonisolated static let log = AOMApp.log("app-state")

    func startMonitoring() {
        AppState.log.debug("Start monitoring")
        refreshMonitors()
    }

    /// Last known answer to "does anything besides trackpad triggers need the
    /// trackpad stream?", so unrelated setting changes cost nothing.
    private var trackpadLayersNeeded: Bool?

    func refreshTrackpadLayersIfNeeded() {
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests else { return }
        let needed = TrackpadUtilityGestures.shared.anyLayerEnabled
        guard needed != trackpadLayersNeeded else { return }
        trackpadLayersNeeded = needed
        trackpadMonitor.registerTriggers(globalEnabled ? currentPreset.triggers.filter(\.isEnabled) : [],
                                         groups: currentPreset.activationGroups)
    }

    func toggleFavorite(_ trigger: Trigger) {
        guard var latest = currentPreset.triggers.first(where: { $0.id == trigger.id }) else { return }
        latest.isFavorite.toggle(); updateTrigger(latest)
    }
    func presentPresetExport() {
        let panel = NSSavePanel(); panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = currentPreset.name + ".json"
        AOMOverlayActivation.begin(panel) { [weak self] response in
            if response == .OK, let url = panel.url { self?.exportPreset(to: url) }
        }
    }
    func presentPresetImport() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.json]
        AOMOverlayActivation.begin(panel) { [weak self] response in
            if response == .OK, let url = panel.url { _ = self?.importPreset(from: url) }
        }
    }

// MARK: - Conditional Activation Groups

    func addActivationGroup(name: String) -> UUID {
        let group = ActivationGroup(name: name)
        currentPreset.activationGroups.append(group)
        save()
        return group.id
    }

    func updateActivationGroup(_ group: ActivationGroup) {
        guard let index = currentPreset.activationGroups.firstIndex(where: { $0.id == group.id }) else { return }
        currentPreset.activationGroups[index] = group
        save()
    }

    func removeActivationGroup(_ id: UUID) {
        currentPreset.activationGroups.removeAll { $0.id == id }
        // Never promote group-only shortcuts into global shortcuts on deletion.
        // Delete their group membership by deleting the bound triggers, explicitly.
        currentPreset.triggers.removeAll { $0.activationGroupID == id }
        if selectedActivationGroupID == id { selectedActivationGroupID = nil }
        selectedTrigger = nil; selectedAction = nil
        save()
    }

    // MARK: - Custom Snap Zones

    func setSnappingEnabled(_ enabled: Bool) {
        if enabled && activeSnapProfile == nil && currentPreset.customSnapZones.isEmpty {
            currentPreset.customSnapZones = CustomSnapZone.Collection.complete.addingMissing(to: [])
        }
        currentPreset.snappingEnabled = enabled
        save()
    }
    /// False when nothing was saved: the zones are invalid, `presetID` isn't
    /// the active preset (7.61, line audit W20) or the profile is gone.
    @discardableResult
    func updateSnapSettings(zones: [CustomSnapZone], enabled: Bool, requiresOption: Bool, showsPreview: Bool,
                            profileID: UUID? = nil, presetID: UUID? = nil) -> Bool {
        guard zones.count <= 32, Set(zones.map(\.id)).count == zones.count, zones.allSatisfy(\.isValid),
              presetID == nil || presetID == currentPreset.id else { return false }
        if let profileID {
            guard let index = currentPreset.snapProfiles.firstIndex(where: { $0.id == profileID }) else { return false }
            currentPreset.snapProfiles[index].zones = zones
            currentPreset.snapProfiles[index].requiresOption = requiresOption
            currentPreset.snapProfiles[index].showsPreview = showsPreview
        } else {
            currentPreset.customSnapZones = zones
            currentPreset.snappingRequiresOption = requiresOption
            currentPreset.snappingShowsPreview = showsPreview
        }
        currentPreset.snappingEnabled = enabled
        save()
        return true
    }

    @discardableResult
    func saveDisplayProfile(name: String, draft: SnapProfileDraft, confirming replacement: SnapLayoutProfile?) -> Bool {
        let current = SnapProfileDraft(preset: currentPreset, displays: displayIDs)
        let screens = NSScreen.screens
        guard let profiles = draft.saving(name, confirming: replacement, current: current,
                                           liveIDs: screens.compactMap(DisplayTopology.identifier),
                                           screenCount: screens.count) else { return false }
        currentPreset.snapProfiles = profiles
        save()
        return true
    }
    func removeDisplayProfile(_ id: UUID) { currentPreset.snapProfiles.removeAll { $0.id == id }; save() }
    func setAutomaticSnapProfiles(_ enabled: Bool) { currentPreset.automaticSnapProfiles = enabled; save() }

    // MARK: - Storage shortcuts
    /// Explicit user action, not a global default: never take another shortcut.
    static func storageShortcutTemplates() -> [Trigger] {
        var empty = Trigger(name: "Empty Trash", input: .keyboardShortcut(KeyboardShortcut(keyCode: 17, modifiers: .option)))
        var safety = ActionParameters()
        safety.requiresConfirmation = true
        empty.actions = [TriggerAction(actionType: .emptyTrash, parameters: safety)]
        var cleanup = Trigger(name: "Disk Cleanup", input: .keyboardShortcut(KeyboardShortcut(keyCode: 16, modifiers: .option)))
        var link = ActionParameters()
        link.url = "aom://open-free-up-space"
        cleanup.actions = [TriggerAction(actionType: .openURL, parameters: link)]
        return [empty, cleanup]
    }

    func installStorageShortcuts() {
        var added: [String] = []
        var skipped: [String] = []
        for trigger in Self.storageShortcutTemplates() {
            guard case .keyboardShortcut(let key) = trigger.input else { continue }
            if currentPreset.triggers.contains(where: { existing in
                guard case .keyboardShortcut(let used) = existing.input else { return false }
                return PaletteHotkeyRules.same(used, key)
            }) {
                skipped.append(key.displayString + " — existing automation")
                continue
            }
            if let owner = PaletteHotkeyStore.shared.owner(of: key, triggers: currentPreset.triggers) {
                skipped.append(key.displayString + " — " + owner)
                continue
            }
            currentPreset.addTrigger(trigger)
            added.append(key.displayString + " " + trigger.name)
        }
        if !added.isEmpty { save() }
        let message = (added.map { "Added " + $0 } + skipped.map { "Skipped " + $0 }).joined(separator: "\n")
        presetOperationReporter("Storage Shortcuts", message, skipped.isEmpty ? .success : .actionNeeded)
    }

    // MARK: - Trigger Management

    func addTrigger(_ trigger: Trigger) {
        currentPreset.addTrigger(trigger)
        selectedTrigger = currentPreset.triggers.first { $0.id == trigger.id }
        save()
    }

    func removeTrigger(_ trigger: Trigger) { removeTriggers([trigger.id]) }

    func removeTriggers(_ ids: Set<UUID>) {
        for id in ids { currentPreset.removeTrigger(id: id) }
        if let shown = selectedTrigger?.id, ids.contains(shown) {
            selectedTrigger = nil
            selectedAction = nil
        }
        save()
    }

    /// 9.2: the automation shown stays the one that was chosen. An editor that
    /// saved as it was left put the selection back on the old automation, with
    /// the new one on screen, and the next step went into the old one.
    func updateTrigger(_ trigger: Trigger) {
        currentPreset.updateTrigger(trigger)
        if selectedTrigger?.id == trigger.id { selectedTrigger = trigger }
        save()
    }

    func toggleTrigger(_ trigger: Trigger) {
        setTriggerEnabled(!trigger.isEnabled, triggerID: trigger.id)
    }

    /// Sets a trigger's enabled state by id, for callers that hold the id rather
    /// than the value — the status menu is rebuilt per open, so it cannot keep a
    /// `Trigger` across clicks. An unknown id is ignored rather than creating a
    /// trigger, since the menu may have been built before a preset change.
    func setTriggerEnabled(_ enabled: Bool, triggerID: UUID) {
        guard var trigger = currentPreset.triggers.first(where: { $0.id == triggerID }),
              trigger.isEnabled != enabled, !enabled || trigger.valueBindingIssue == nil else { return }
        trigger.isEnabled = enabled
        updateTrigger(trigger)
    }

    /// Enable Trigger / Disable Trigger actions: every trigger the selector
    /// names (a UUID, or a name). Until 6.4.0 nothing listened for the
    /// action's request, so it reported success and changed nothing (Codex
    /// audit 2026-11-18). The editor's selection is left alone. Returns how
    /// many triggers changed.
    @discardableResult
    func applyTriggerSelector(_ selector: String, enabled: Bool) -> Int {
        var changed = 0
        for var trigger in currentPreset.triggers
        where trigger.isEnabled != enabled && (!enabled || trigger.valueBindingIssue == nil) &&
            TriggerSelector.matches(selector, trigger: trigger) {
            trigger.isEnabled = enabled
            currentPreset.updateTrigger(trigger)
            if selectedTrigger?.id == trigger.id { selectedTrigger = trigger }
            changed += 1
        }
        if changed > 0 { save(); applyEdits() }
        return changed
    }

    // MARK: - Action Management

    private func latest(_ trigger: Trigger) -> Trigger { currentPreset.triggers.first { $0.id == trigger.id } ?? trigger }

    func addAction(to trigger: Trigger, action: TriggerAction, parentID: UUID? = nil, toElse: Bool = false) {
        var updated = latest(trigger)
        if let parentID {
            guard ActionTree.edit(&updated.actions, id: parentID, change: { list, i in
                guard list[i].actionType.canContainChildren else { return }
                if toElse && list[i].actionType.canContainElseChildren {
                    list[i].parameters.elseChildren = (list[i].parameters.elseChildren ?? []) + [action]
                } else {
                    list[i].parameters.children = (list[i].parameters.children ?? []) + [action]
                }
            }) else { return }
        } else { updated.actions.append(action) }
        guard ActionTree.problem(updated.actions) == nil else { return }
        updateTrigger(updated); selectedAction = action
    }

    /// 7.25: a recording's steps, appended in order at the end.
    func appendActions(_ actions: [TriggerAction], to target: AutomationEditorID) -> Bool {
        guard let updated = target.appendingRecording(actions, in: currentPreset) else { return false }
        currentPreset.updateTrigger(updated)
        if selectedTrigger?.id == updated.id {
            selectedTrigger = updated
            selectedAction = actions.last
        }
        save()
        return true
    }

    func removeAction(from trigger: Trigger, action: TriggerAction) {
        var updated = latest(trigger)
        _ = ActionTree.edit(&updated.actions, id: action.id) { list, i in list.remove(at: i) }
        updateTrigger(updated)
        if let selected = selectedAction, !ActionTree.rows(updated.actions).contains(where: { $0.id == selected.id }) { selectedAction = nil }
    }

    func updateAction(in trigger: Trigger, action: TriggerAction) {
        var updated = latest(trigger)
        _ = ActionTree.edit(&updated.actions, id: action.id) { list, i in list[i] = action }
        updateTrigger(updated); selectedAction = action
    }

    func duplicateAction(in trigger: Trigger, action: TriggerAction) {
        var updated = latest(trigger); let copy = ActionTree.duplicate(action)
        _ = ActionTree.edit(&updated.actions, id: action.id) { list, i in list.insert(copy, at: i + 1) }
        guard ActionTree.problem(updated.actions) == nil else { return }
        updateTrigger(updated); selectedAction = copy
    }

    // MARK: - Monitor Registration

    func toggleGlobalEnabled() {
        globalEnabled.toggle()
        if !globalEnabled { ActionExecutor.cancelAllSequences() }
        UserDefaults.standard.set(globalEnabled, forKey: AutomationGate.masterSwitchKey)
        refreshMonitors()
        // With no trackpad triggers the bindings above do not change, but the
        // gesture layers must still release (or re-acquire) the hardware.
        refreshTrackpadLayersIfNeeded()
        TitleBarWindowSnap.shared.refreshEnabled()
    }

    /// An edit reaches the monitors a moment after the last one: a word typed
    /// into a step is one of them, not one for each letter.
    private func refreshMonitorsSoon() {
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests else { return }
        monitorRefresh?.cancel()
        let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.refreshMonitors() } }
        monitorRefresh = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: item)
    }

    /// Edits that still wait for that moment take effect now. A test run asks
    /// for it: an automation that changes is stopped where it is.
    func applyEdits() {
        AOMTypingSave.allNow()
        if monitorRefresh != nil { refreshMonitors() }
    }

    func refreshMonitors(force: Bool = false) {
        monitorRefresh?.cancel()
        monitorRefresh = nil
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests else { return }
        if globalEnabled { ClipboardStore.shared.start() } else { ClipboardStore.shared.stop() }
        let all = globalEnabled ? currentPreset.triggers.filter(\.isEnabled) : []
        let groups = currentPreset.activationGroups
        ActivationConditionsContext.follow(globalEnabled ? groups.filter(\.isEnabled).compactMap(\.conditions) : [])
        if let changed = monitorBook.changes(all, groups: groups, force: force) {
            ActionExecutor.registerTriggers(all, groups: groups)
            if changed.contains(.keyboard) { keyboardMonitor.registerTriggers(all, groups: groups) }
            if changed.contains(.trackpad) {
                trackpadMonitor.registerTriggers(all, groups: groups)
                trackpadLayersNeeded = TrackpadUtilityGestures.shared.anyLayerEnabled
            }
            if changed.contains(.normalMouse) { mouseButtonMonitor.registerTriggers(all, groups: groups) }
            if changed.contains(.drawings) { drawingMonitor.registerTriggers(all, groups: groups) }
            if changed.contains(.otherTriggers) { systemTriggerMonitor.registerTriggers(all, groups: groups) }
        }
        refreshSnapping(force: force)
    }

    /// Drag to Snap says at once whether it listens.
    private func refreshSnapping(force: Bool = false) {
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests else { return }
        let snap = SnapMonitorSettings(zones: globalEnabled && currentPreset.snappingEnabled ? effectiveSnapZones : [],
            requiresOption: activeSnapProfile?.requiresOption ?? currentPreset.snappingRequiresOption,
            showsPreview: activeSnapProfile?.showsPreview ?? currentPreset.snappingShowsPreview, displayIDs: displayIDs)
        if force || snapSettings != snap {
            snapZoneMonitor.registerZones(snap.zones, requiresOption: snap.requiresOption, showsPreview: snap.showsPreview)
            snapSettings = snap
        }
        // Asked after every edit; the same answer is no news for the window (9.2).
        if snapMonitoring != snapZoneMonitor.isMonitoring { snapMonitoring = snapZoneMonitor.isMonitoring }
    }

    deinit {
        for observer in shortcutObservers { NotificationCenter.default.removeObserver(observer) }
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenRefresh?.cancel()
        monitorRefresh?.cancel()
        saveCheck?.cancel()
        // A debounced save must not outlive its state: it would land later
        // and overwrite whatever another owner wrote since (seen between test
        // cases sharing the isolated preset file).
        presetManager.flushPendingWrites()
    }

    // MARK: - Persistence

    func save() {
        refreshSnapping()
        refreshMonitorsSoon()
        presetManager.scheduleSave(currentPreset)
        sayIfNotSaved()
    }

    private var saveCheck: DispatchWorkItem?
    private var saidSaveError: String?

    /// 9.3.1: an edit that can't be written (a full disk) works until AOM quits
    /// and is gone then. Only the log knew. Said once for each reason, a moment
    /// after the last edit, when its write is done.
    private func sayIfNotSaved() {
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests else { return }
        saveCheck?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let error = self.presetManager.lastPersistError
                if let error, error != self.saidSaveError {
                    GestureHUD.shared.show(title: "Automations Not Saved", detail: "\(error) Your changes last until AOM quits.",
                                           kind: .failure)
                }
                self.saidSaveError = error
            }
        }
        saveCheck = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: item)
    }

    func flushPendingWrites() {
        applyEdits()
        presetManager.flushPendingWrites()
    }

    /// The last preset save failure, nil once a save succeeds.
    var lastPresetSaveError: String? { presetManager.lastPersistError }

    /// How an export, import or restore went.
    enum PresetOperationStyle: Equatable {
        case success
        /// It worked, and the user has to do something (relaunch).
        case actionNeeded
        case failure
    }

    /// Export, import and restore report their outcome; until 3.3.1 a
    /// failure only reached the console (audit 2026-10-28 F07). A failure or
    /// an instruction is an alert; a plain success is a HUD notice long
    /// enough to read.
    var presetOperationReporter: (_ title: String, _ detail: String, _ style: PresetOperationStyle) -> Void = { title, detail, style in
        guard !PresetManager.isRunningTests else { return }
        guard style != .success else {
            GestureHUD.shared.show(title: title, detail: detail)
            return
        }
        let alert = NSAlert()
        alert.alertStyle = style == .failure ? .warning : .informational
        alert.messageText = title
        alert.informativeText = detail
        AOMOverlayActivation.runModal(alert)
    }

    /// What launch says about a preset file it could not read (3.4.0 audit).
    static func unreadablePresetDetail(kept: URL?, opened: Int) -> String {
        let source = opened == 0 ? "AOM started with no automations"
            : "AOM opened \(opened) automation\(opened == 1 ? "" : "s") from the last copy it could read"
        guard let kept else {
            return "The file may come from a newer version of AOM or be damaged, and no copy of it could be made. "
                + "\(source) and will not save automation changes until it is reopened, so the file stays as it is."
        }
        return "The file may come from a newer version of AOM or be damaged. \(source). "
            + "The original is kept as \(kept.lastPathComponent) in \(kept.deletingLastPathComponent().path)."
    }

    @discardableResult
    func exportPreset(to url: URL) -> Bool {
        do {
            try presetManager.exportPreset(currentPreset, to: url)
            presetOperationReporter("Preset Exported", url.lastPathComponent, .success)
            return true
        } catch {
            presetOperationReporter("Could Not Export the Preset", error.localizedDescription, .failure)
            return false
        }
    }

    @discardableResult
    func importPreset(from url: URL) -> Bool {
        let failure = "Could Not Import the Preset"
        let preset: Preset
        do { preset = try presetManager.importPreset(from: url) }
        catch {
            presetOperationReporter(failure, error.localizedDescription, .failure)
            return false
        }
        guard let kept = replaceCurrentPreset(with: preset, reason: "before-import", rollingBackup: true, failure: failure) else {
            return false
        }
        let removed = preset.triggers.reduce(0) { $0 + TriggerAction.removedCount(in: $1.actions) }
        let note = removed == 0 ? "" : "\n\n\(removed) action\(removed == 1 ? " uses a feature" : "s use features") "
            + "All of MacOS no longer has. Each is kept as a notice that names it; change or remove it in Automations."
        presetOperationReporter("Preset Imported",
                                "What it replaced is kept in Settings › Backups as \(kept.lastPathComponent)." + note,
                                removed == 0 ? .success : .actionNeeded)
        return true
    }

    /// Restores a rolling backup or a safety snapshot as the current preset,
    /// optionally with the settings saved alongside it.
    ///
    /// Everything is read before anything changes: until the review of
    /// 3.3.1 the restored preset was saved first, which wrote a rolling
    /// backup that pruned the oldest one, so restoring the oldest backup of a
    /// full set deleted it, and its settings, before they were read. Now the
    /// preset and settings are read into memory, the current automations and
    /// settings are kept as a `-before-restore` snapshot (nothing is replaced
    /// if that fails, and the chosen backup is never pruned to make room),
    /// and the restored preset is saved without a rolling backup of its own.
    @discardableResult
    func restorePresetBackup(_ url: URL, includeSettings: Bool = false, defaults: UserDefaults = .standard) -> Bool {
        let failure = "Could Not Restore the Backup"
        do {
            let source = try PresetManager.prepareRestore(of: url, readSidecar: includeSettings)
            guard !includeSettings || source.settings != nil else {
                presetOperationReporter(failure, "This backup has no readable settings file. Nothing was changed.", .failure)
                return false
            }
            return restorePresetBackup(source, defaults: defaults)
        } catch {
            presetOperationReporter(failure, "\(error.localizedDescription) Nothing was changed.", .failure)
            return false
        }
    }

    /// A confirmed restore never reopens the source files. The URL protects
    /// the chosen backup from pruning; only its reviewed values are applied.
    @discardableResult
    func restorePresetBackup(_ confirmed: PresetManager.PreparedRestore, defaults: UserDefaults = .standard) -> Bool {
        guard let kept = replaceCurrentPreset(with: confirmed.preset, reason: "before-restore", rollingBackup: false,
                                              failure: "Could Not Restore the Backup", settings: defaults,
                                              protecting: confirmed.url) else { return false }
        guard let settings = confirmed.settings else {
            presetOperationReporter("Backup Restored",
                                    "What it replaced is kept in Settings › Backups as \(kept.lastPathComponent).", .success)
            return true
        }
        let applied = settings.apply(to: defaults)
        NotificationCenter.default.post(name: .aomSettingChanged, object: nil)
        let count = applied.set + applied.removed
        presetOperationReporter("Backup Restored",
                                "Automations and \(count) setting\(count == 1 ? "" : "s") restored. What they replaced, "
                                + "automations and settings, is kept in Settings › Backups as \(kept.lastPathComponent).\n\n"
                                + "Quit and reopen All of MacOS so every part uses the restored settings. "
                                + "Whether automation is paused is not part of a backup and did not change.", .actionNeeded)
        return true
    }

    /// Keeps the current preset and settings as a safety snapshot, then makes
    /// `preset` current. Returns the snapshot; nothing is replaced, and nil
    /// is returned, when the snapshot cannot be written.
    private func replaceCurrentPreset(with preset: Preset, reason: String, rollingBackup: Bool, failure: String,
                                      settings defaults: UserDefaults = .standard, protecting: URL? = nil) -> URL? {
        // What is being typed belongs to the preset that goes.
        AOMTypingSave.allNow()
        guard let kept = presetManager.snapshotBeforeReplacing(currentPreset, reason: reason, settings: defaults,
                                                               protecting: protecting) else {
            presetOperationReporter(failure, "A copy of the current automations could not be kept in the backup folder "
                                    + "(\(PresetManager.backupDirectory.path)), so nothing was changed.", .failure)
            return nil
        }
        ActionExecutor.cancelAllSequences()
        currentPreset = preset
        presetManager.save(preset, createBackup: rollingBackup && PresetManager.backupsEnabled)
        refreshMonitors()
        selectedAppTarget = preset.appTargets.first ?? .allApps
        selectedTrigger = nil
        selectedAction = nil
        selectedActivationGroupID = nil
        if let error = presetManager.lastPersistError {
            presetOperationReporter(failure, "The preset is active but could not be saved: \(error)", .failure)
            return nil
        }
        return kept
    }
}
