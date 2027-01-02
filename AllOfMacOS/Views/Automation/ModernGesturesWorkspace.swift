import AOMCore
import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

extension Trigger {
    /// The editor may test an ordinary disabled draft, but must never expose
    /// dormant steps as a fallback for an unrecognized value mapping.
    var canRunEditorSteps: Bool {
        valueBindingIssue == nil && !actions.isEmpty && stepsProblem == nil
    }

    /// Why the steps can't run: what is wrong in them, or (9.3.1) what the
    /// first that would run still lacks.
    var stepsProblem: String? { ActionTree.problem(actions) ?? ActionTree.missing(actions) }
}

/// Automation: find → select → edit, left to right.
///
/// The list column (or a sortable table) shows each automation once: its
/// title, what it does with the key value, its keys, pin and switch. The
/// editor takes the rest of the window and reads top to bottom in the order
/// you think about a workflow — Name, App scope and Enabled; When; Do;
/// Options — after Apple Shortcuts. Scope, view and search sit in the
/// toolbar; the input filter heads the list it filters. Narrow windows show
/// the list or the editor, never three cramped columns.
struct ModernGesturesWorkspace: View {
    @EnvironmentObject var appState: AppState
    @AppStorage("AOMAutomationViewMode") private var viewMode = ViewMode.list
    /// 6.2: a new key, so the wider default reaches people who had the old one.
    @AOMStoredWidth("AOMAutomationListWidth.v2") private var listWidth: Double = AOMSize.listColumnIdeal
    @AOMStoredWidth("AOMAutomationTableWidth") private var tableWidth: Double = 560
    @State private var showingGroupsEditor = false
    @State private var showingBrowseActions = false
    @State private var checkingShortcut = false
    /// 9.5.9: "Run to Here" that would do again what was done.
    @State private var repeating: AOMStepReview.Request?
    @State private var selectedDeviceCategory: TriggerCategory = .all
    @State private var searchQuery = ""
    @State private var expandedFolders: Set<String> = []
    /// A folder that just got something: the list shows its line.
    @State private var folderToShow: String?
    /// The folder that is being named.
    @State private var naming: FolderNaming?
    @State private var folderName = ""
    @State private var searchPresented = false
    @FocusState private var listFocused: Bool
    @FocusState private var tableFocused: Bool
    @State private var runStates: [AutomationEditorID: AOMRunState] = [:]
    @State private var runningInvocations: [ActionExecutor.VisibleRun] = []
    /// 7.0: the steps drawn as a recipe (kept per Mac).
    @AppStorage("AOMAutomationShowsRecipe") private var showsRecipe = false
    @Environment(\.aomPageActivity) private var pageActivity
    /// 9.3 (U2): what is chosen, by the rules every list has. Each knows its
    /// preset: another one can have automations with the same names.
    @State private var selection = AOMListSelection<AutomationEditorID>()
    @State private var editorMemory: [AutomationEditorID: AutomationEditorDraft] = [:]
    @State private var stepDragSession = UUID()
    @State private var sortOrder: [KeyPathComparator<Trigger>] = []
    @State private var parentID: UUID?
    @State private var toElse = false
    @State private var replaceActionID: UUID?
    @State private var addCategory: TriggerCategory = .trackpad
    @Environment(\.undoManager) private var undoManager
    /// Confirmations with Undo (design-3.4.0 b.5): delete, duplicate, test failures.
    @StateObject private var toast = AOMToastModel()
    /// 9.3.1: "Ran 3 min ago" in the list and the editor stayed as it was
    /// while the automation ran. Read again once its runs pause.
    @StateObject private var runs = AOMPageObservation([
        GestureStatistics.shared.firedEventsChanged.debounce(for: .milliseconds(500), scheduler: DispatchQueue.main).eraseToAnyPublisher()
    ])
    /// Narrow windows: whether the editor replaces the list.
    @State private var compactShowsEditor = false
    @AppStorage("AOMAutomationShowsSentence") private var showsSentence = false
    /// Workbench 2 (D02, D03): the arrangement, from the shared resolver with
    /// the measured width and 20 pt of hysteresis.
    @State private var arrangement: AOMWorkbenchArrangement = .listDetail
    /// D12: list | When → Then | the selected step's options. On by default;
    /// the step inspector only appears where list, editor and inspector fit.
    @AppStorage("AOMAutomationStepInspector") private var showsStepInspector = true
    @AOMStoredWidth("AOMAutomationStepInspectorWidth") private var stepInspectorWidth = Double(AOMSize.inspectorIdeal)
    private static var stepInspectorRange: ClosedRange<Double> {
        Double(AOMSize.inspectorWidth.lowerBound)...Double(AOMSize.inspectorWidth.upperBound)
    }

    @FocusState private var nameFieldFocused: Bool

    enum ViewMode: String { case list, table }

    static let tableWidthRange: ClosedRange<Double> = 420...760
    // Keeping 440 pt for the editor still leaves 288 pt for a list in
    // the smaller window. A table retains its larger minimum.
    private static let compactListRange: ClosedRange<Double> = 288...AOMSize.listColumnRange.upperBound
    private static let choiceBadge: CGFloat = AOMIcon.tileBadge

    // MARK: Data

    /// 6.1: the list shows every automation by default. "All Applications"
    /// used to mean "only the ones without an app or group" — app-specific
    /// and group automations vanished from the list while the label said
    /// "All". The view filter and the automation's own "Applies to" are now
    /// two different, labelled things.
    @AppStorage("AOMAutomationShowsAll") private var showsAllScopes = true

    /// Triggers in the current view: all of them, or those that apply
    /// everywhere, to one app, or to one group.
    private var scopedTriggers: [Trigger] {
        if showsAllScopes { return appState.currentPreset.triggers }
        return appState.currentPreset.triggers.filter { trigger in
            if let targetGroupID = appState.selectedActivationGroupID {
                return trigger.activationGroupID == targetGroupID
            }
            if appState.selectedAppTarget.isGlobal {
                return trigger.activationGroupID == nil && (trigger.appBundleID?.isEmpty ?? true)
            }
            return trigger.activationGroupID == nil && trigger.appBundleID == appState.selectedAppTarget.bundleID
        }
    }

    /// Match words across the input, scope and actions, including nested
    /// branches. Never index action payloads such as passwords or scripts.
    static func matches(_ trigger: Trigger, words: [String], scope: String?) -> Bool {
        guard !words.isEmpty else { return true }
        let fields = [trigger.displayName, trigger.input.displayName, trigger.input.category.rawValue,
                      AutomationFolders.folder(of: trigger) ?? "", scope ?? "",
                      trigger.requiredModifiers == nil ? "" : trigger.modifierLabel]
        func contains(_ actions: [TriggerAction], word: String) -> Bool {
            for action in actions {
                if action.displayName.localizedStandardContains(word) || (!action.isRetired && (action.actionType.rawValue.localizedStandardContains(word) || action.actionType.isCalled(word))) { return true }
                if let children = action.parameters.children, contains(children, word: word) { return true }
                if let children = action.parameters.elseChildren, contains(children, word: word) { return true }
            }
            return false
        }
        return words.allSatisfy { word in
            if fields.contains(where: { $0.localizedStandardContains(word) }) || contains(trigger.actions, word: word) { return true }
            if case .trackpadGesture(let gesture) = trigger.input { return gesture.has(word.lowercased()) }
            return false
        }
    }

    /// Only callbacks recalculate the live filter. The rendered list, editor,
    /// toolbar, inspector and summary all consume the same short-lived value.
    private var filteredTriggers: [Trigger] { filtered(in: scopedTriggers) }

    private func filtered(in scoped: [Trigger]) -> [Trigger] {
        let words = searchQuery.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        var appNames: [String: String] = [:]
        var groupNames: [UUID: String] = [:]
        if !words.isEmpty {
            for target in appState.currentPreset.appTargets {
                if let bundle = target.bundleID { appNames[bundle] = target.name }
            }
            for group in appState.currentPreset.activationGroups { groupNames[group.id] = group.name }
        }
        var pinned: [Trigger] = []
        var others: [Trigger] = []
        for trigger in scoped {
            guard selectedDeviceCategory == .all || trigger.input.category == selectedDeviceCategory else { continue }
            if !words.isEmpty {
                let scope: String?
                if let group = trigger.activationGroupID {
                    scope = groupNames[group]
                } else if let bundle = trigger.appBundleID, !bundle.isEmpty {
                    scope = appNames[bundle] ?? AOMAppDisplayName.name(bundle)
                } else { scope = "Every app" }
                guard Self.matches(trigger, words: words, scope: scope) else { continue }
            }
            if trigger.isFavorite { pinned.append(trigger) } else { others.append(trigger) }
        }
        if pinned.isEmpty { return others }
        return pinned + others
    }

    private var scopeGroupName: String? {
        appState.selectedActivationGroupID.flatMap { id in appState.currentPreset.activationGroups.first { $0.id == id }?.name }
    }

    private var scopeTitle: String {
        if showsAllScopes { return "All automations" }
        if let group = scopeGroupName { return "Group: " + group }
        return appState.selectedAppTarget.isGlobal ? "Only those for every app" : "Only in " + appState.selectedAppTarget.name
    }

    /// The filter's label is the choice it holds, as on any pop-up button:
    /// the app's or group's own name, not "App" for a group. A long name is
    /// cut here only; the line below and the tooltip say it whole.
    static func scopeFilterTitle(showsAll: Bool, group: String?, app: String?) -> String {
        if showsAll { return "All apps" }
        guard let name = group ?? app else { return "For every app" }
        return name.count > 20 ? name.prefix(19).trimmingCharacters(in: .whitespaces) + "…" : name
    }

    /// The view tabs over the list: All, Every app, then each app and group
    /// that has automations, with counts.
    private enum ScopeTab: Hashable {
        case all, everywhere, app(UUID), group(UUID)
    }

    private var scopeTab: ScopeTab {
        if showsAllScopes { return .all }
        if let id = appState.selectedActivationGroupID { return .group(id) }
        return appState.selectedAppTarget.isGlobal ? .everywhere : .app(appState.selectedAppTarget.id)
    }

    private func selectScope(_ tab: ScopeTab) {
        switch tab {
        case .all:
            showsAllScopes = true
            appState.selectedActivationGroupID = nil
            appState.selectedAppTarget = .allApps
        case .everywhere:
            showsAllScopes = false
            appState.selectedActivationGroupID = nil
            appState.selectedAppTarget = .allApps
        case .app(let id):
            guard let target = appState.currentPreset.appTargets.first(where: { $0.id == id }) else { return }
            showsAllScopes = false
            appState.selectedActivationGroupID = nil
            appState.selectedAppTarget = target
        case .group(let id):
            showsAllScopes = false
            appState.selectedActivationGroupID = id
        }
    }

    // In a 288-point split the two pickers used to truncate "All autom…",
    // hiding the distinction between filtering the list and editing a rule.
    // Keep short menu labels fixed; spell out any active filters beneath.
    private func inputFilter(_ scoped: [Trigger]) -> some View {
        var counts: [TriggerCategory: Int] = [.all: scoped.count]
        for trigger in scoped { counts[trigger.input.category, default: 0] += 1 }
        return Menu {
            Picker("Filter by input", selection: $selectedDeviceCategory) {
                ForEach(TriggerCategory.allCases) { category in
                    Label(category == .all ? "All Inputs (\(scoped.count))" : "\(Self.shortTitle(category)) (\(counts[category, default: 0]))",
                          systemImage: category.iconName)
                        .tag(category)
                    if category == .all { Divider() }
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Text(selectedDeviceCategory == .all ? "All inputs" : Self.shortTitle(selectedDeviceCategory))
        }
        .accessibilityLabel("Filter by input")
        .aomCoachAnchor("automation.inputs")
        .accessibilityValue(selectedDeviceCategory == .all ? "All inputs" : Self.shortTitle(selectedDeviceCategory))
        .help("Filter the list by input. The automation itself won't change.")
    }

    private var rows: [Trigger] {
        let base = filteredTriggers
        return sortOrder.isEmpty ? base : base.sorted(using: sortOrder)
    }

    // MARK: Selection

    /// The one that is chosen by itself: the editor shows it, and Run and the
    /// keys are about it. While several are picked there is none.
    private var explicitSelection: AutomationEditorID? { selection.isPicking ? nil : selection.single }
    private var choosesSeveral: Bool { selection.isPicking || selection.chosen.count > 1 }

    private func select(_ id: UUID?) {
        let trigger = id.flatMap { id in filteredTriggers.first { $0.id == id } }
        selection = AOMListSelection(trigger.map(identity))
        selectionChanged(opens: true)
    }

    /// The editor and the sheets that add a step follow the one that is chosen.
    /// `opens`: in a narrow window its editor takes the list's place.
    private func selectionChanged(opens: Bool) {
        let one = explicitTrigger
        appState.selectedAction = nil
        guard opens || arrangement != .drillIn else {
            appState.selectedTrigger = nil
            return
        }
        appState.selectedTrigger = one
        if one != nil { compactShowsEditor = true }
    }

    /// Several are picked from here on, one after the other: `trigger` is the
    /// first of them, or none yet. While they are being picked it is taken or
    /// left like by a click.
    private func choose(_ trigger: Trigger? = nil) {
        if let trigger, selection.isPicking {
            selection.click(identity(trigger), in: order)
        } else {
            selection.startPicking(with: trigger.map(identity))
        }
        selectionChanged(opens: false)
        listFocused = true
    }

    private func click(_ trigger: Trigger) {
        let held = NSApp.currentEvent?.modifierFlags ?? []
        let command = held.contains(.command), shift = held.contains(.shift)
        selection.click(identity(trigger), command: command, shift: shift, in: order)
        selectionChanged(opens: !command && !shift)
        listFocused = true
    }

    /// From the first to the last as they are listed now.
    private var order: [AutomationEditorID] {
        (viewMode == .table ? rows : listed(rows)).map(identity)
    }

    /// The folders that are open first, then the rest.
    private func listed(_ triggers: [Trigger]) -> [Trigger] {
        let folders = Dictionary(grouping: triggers, by: { AutomationFolders.folder(of: $0) ?? "" })
        return AutomationFolders.names(Set(folders.keys)).flatMap { folder -> [Trigger] in
            isSearching || expandedFolders.contains(folder) ? folders[folder] ?? [] : []
        } + (folders[""] ?? [])
    }

    private var isSearching: Bool { !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var chosenTriggers: [Trigger] { chosen(in: rows) }

    private func chosen(in visible: [Trigger]) -> [Trigger] {
        selection.chosen.isEmpty ? [] : visible.filter { selection.contains(identity($0)) }
    }

    /// The table reads this many times over: it filters nothing again.
    private func tableSelection(_ page: Presentation) -> Binding<Set<UUID>> {
        Binding(get: { page.chosen }, set: { ids in
            let preset = appState.currentPreset.id
            selection.adopt(Set(ids.map { AutomationEditorID(preset: preset, trigger: $0) }), in: order)
            selectionChanged(opens: true)
        })
    }

    private var explicitTrigger: Trigger? { explicit(in: filteredTriggers) }

    private func explicit(in visible: [Trigger]) -> Trigger? {
        guard let explicitSelection, explicitSelection.preset == appState.currentPreset.id else { return nil }
        return visible.first { $0.id == explicitSelection.trigger }
    }

    /// A preview can follow an external Reveal request or the first visible row,
    /// but never supplies the Delete/Run shortcut's actionable selection.
    private var selectedTrigger: Trigger? {
        guard !choosesSeveral else { return nil }
        let visible = rows
        return preview(in: visible, chosen: explicit(in: visible))
    }

    private func preview(in visible: [Trigger], chosen: Trigger?) -> Trigger? {
        if let chosen { return chosen }
        if let requested = appState.selectedTrigger?.id,
           let trigger = visible.first(where: { $0.id == requested }) { return trigger }
        guard searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        if viewMode == .list {
            return visible.first { trigger in
                AutomationFolders.folder(of: trigger).map { expandedFolders.contains($0) } ?? true
            }
        }
        return visible.first
    }

    private struct Presentation {
        let scoped: [Trigger]
        let filteredIDs: [UUID]
        let ordered: [Trigger]
        let chosen: Set<UUID>
        let explicit: Trigger?
        let selected: Trigger?
        /// The selected automation's steps, containers opened up.
        let steps: [ActionTree.Row]
        /// The inspector only opens on an explicit step selection.
        let inspectedStep: UUID?
        let inputs: AutomationInputIndex
        var stepIDs: [UUID] { steps.map(\.id) }
    }

    /// No cross-frame storage: a preset edit, scope change, text edit or
    /// replacement of nested actions is always visible on the next render.
    /// 9.2 (re-review 08-16): the list, the editor and its steps read this one.
    /// Dragging the window's edge filtered the list again for every width, and
    /// every step's card opened up all steps for itself.
    private func presentation() -> Presentation {
        let scoped = scopedTriggers
        let matches = filtered(in: scoped)
        let ordered = sortOrder.isEmpty ? matches : matches.sorted(using: sortOrder)
        let explicit = explicit(in: ordered)
        let selected = choosesSeveral ? nil : preview(in: ordered, chosen: explicit)
        let steps = selected.map { ActionTree.rows($0.actions) } ?? []
        let step = selected.flatMap { trigger -> UUID? in
            guard let memory = editorMemory[identity(trigger)] else { return nil }
            return memory.area.visibleStep(memory.inspectedStep)
        }
        return Presentation(scoped: scoped, filteredIDs: matches.map(\.id), ordered: ordered,
                            chosen: Set(chosen(in: ordered).map(\.id)), explicit: explicit, selected: selected, steps: steps,
                            inspectedStep: step.flatMap { id in steps.contains { $0.id == id } ? id : nil },
                            inputs: AutomationInputIndex(appState.currentPreset.triggers))
    }

    private func identity(_ trigger: Trigger) -> AutomationEditorID {
        AutomationEditorID(preset: appState.currentPreset.id, trigger: trigger.id)
    }

    private func draft(_ trigger: Trigger) -> Binding<AutomationEditorDraft> {
        let id = identity(trigger)
        return Binding(get: { editorMemory[id] ?? .opening(trigger.actions) }, set: { editorMemory[id] = $0 })
    }

    private var subtitle: String {
        scopeTitle
    }

    // MARK: Body

    var body: some View {
        let page = presentation()
        return GeometryReader { geometry in
            VStack(spacing: 0) {
                // The permission/master-pause state belongs to the whole
                // workspace, including the compact editor (formerly hidden
                // with the list). Only one watcher/view is mounted.
                AutomationStatusNotice(shell: appState.shell) { appState.toggleGlobalEnabled() }
                Group {
                    if appState.currentPreset.triggers.isEmpty {
                        onboardingView
                    } else {
                        panes(totalWidth: geometry.size.width, page: page)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .onAppear { updateArrangement(geometry.size.width, page) }
            .onChange(of: geometry.size.width) { _, width in updateArrangement(width, page) }
            // The table needs more room than the list (420 vs 300 pt).
            .onChange(of: viewMode) { _, _ in updateArrangement(geometry.size.width, page) }
            .onChange(of: showsStepInspector) { _, _ in updateArrangement(geometry.size.width, page) }
            .onChange(of: page.inspectedStep) { _, _ in updateArrangement(geometry.size.width, page) }
            .onChange(of: listWidth) { _, _ in updateArrangement(geometry.size.width, page) }
            .onChange(of: tableWidth) { _, _ in updateArrangement(geometry.size.width, page) }
        }
        .aomPageGround()
        .aomToolbarSubtitle(subtitle)
        .aomKeepsPage(.gestures, searching: searchQuery)
        .aomPageToolbar {
            toolbarContent
            AOMToolbarSearchItem(text: $searchQuery, prompt: "Search automations", focusRequest: $searchPresented)
        }
        // File ▸ New Automation (⌘N) and Edit ▸ Search Automations (⌘F) act on
        // this page while it is selected; the toolbar help promises ⌘N.
        .aomPageFocusedSceneValue(\.pageFind, AOMPageFind { searchPresented = true })
        .aomPageFocusedSceneValue(\.pageNewItem, AOMPageNewItem(title: "New Automation") { presentAddTrigger(selectedDeviceCategory) })
        // AppState's sheet flags present only on the selected page.
        .aomPageSheet(isPresented: $appState.showingAddTrigger) {
            AddTriggerSheet(keyboardMonitor: appState.keyboardMonitor, category: addCategory) { trigger in
                // The sheet can switch inputs. Reveal the new row even when
                // an old selection or a filter would keep it out of view.
                searchQuery = ""
                if selectedDeviceCategory != .all { selectedDeviceCategory = trigger.input.category }
                selection = AOMListSelection(identity(trigger))
                appState.selectedAction = nil
                compactShowsEditor = true
            }
        }
        .aomSheet(item: $repeating) { request in
            AOMStepReview(request: request, cancel: { repeating = nil }) {
                repeating = nil
                runToHere(request.step, in: request.automation, reviewed: request.actions)
            }
        }
        .alert(naming?.title ?? "", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } }),
               presenting: naming) { request in
            TextField("Name", text: $folderName)
            Button(request.button) { finishNaming(request) }
                .keyboardShortcut(.defaultAction)
                .disabled(folderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) { naming = nil }
        } message: { request in
            Text(request.message)
        }
        .aomSheet(isPresented: $showingGroupsEditor) {
            ActivationGroupsEditor(appState: appState)
        }
        .aomPageSheet(isPresented: $appState.showingAddAction) {
            BrowseActionsSheet(appState: appState, parentID: parentID, toElse: toElse, replaceActionID: replaceActionID)
        }
        .aomSheet(isPresented: $showingBrowseActions) {
            BrowseActionsSheet(appState: appState)
        }
        .aomToast(toast)
        .aomObserving(runs)
        // Automations can change while the page is hidden.
        .aomPageLifecycle(onActivate: reconcileSelection)
        .onAppear {
            seedPreviewAutomations()
            applyPreviewEditorHook()
            let args = ProcessInfo.processInfo.arguments
            if PresetManager.isUIPreview, args.contains("--aom-preview-add-midi-trigger") {
                presentAddTrigger(.otherTriggers)
            }
            // `--aom-preview-add-trigger <trackpad|keyboard|mouse|drawing|other>`
            // opens the New Automation sheet on that input (isolated previews only).
            if PresetManager.isUIPreview, let index = args.firstIndex(of: "--aom-preview-add-trigger"),
               args.indices.contains(index + 1) {
                let categories: [String: TriggerCategory] = ["trackpad": .trackpad, "keyboard": .keyboard,
                                                             "mouse": .normalMouse, "drawing": .drawings, "other": .otherTriggers]
                presentAddTrigger(categories[args[index + 1]] ?? .trackpad)
            }
        }
        .onChange(of: page.filteredIDs) { _, _ in reconcileSelection() }
        .onChange(of: appState.currentPreset.id) { _, _ in reconcileSelection() }
        .onChange(of: appState.selectedTrigger?.id) { _, id in
            if id != nil { compactShowsEditor = true }
            applyPreviewEditorHook()
        }
        .onChange(of: page.selected.map(identity), initial: true) { _, id in
            runningInvocations = id.map { ActionExecutor.runningRuns(for: $0.trigger) } ?? []
        }
        .onReceive(NotificationCenter.default.publisher(for: ActionExecutor.runsChanged)) { note in
            guard let trigger = selectedTrigger, note.object as? UUID == trigger.id else { return }
            runningInvocations = ActionExecutor.runningRuns(for: trigger.id)
        }
        .onChange(of: page.stepIDs) { _, ids in
            guard let trigger = selectedTrigger else { return }
            let key = identity(trigger)
            editorMemory[key]?.reconcileSteps(Set(ids))
        }
        .onChange(of: viewMode) { _, _ in
            // The table has macOS's own way to choose several.
            if selection.isPicking { selection = AOMListSelection(selection.chosen, cursor: selection.cursor) }
        }
        .aomPageDeleteCommand { delete(chosenTriggers) }
        .aomBarContext(id: barKey(page)) { barContext() }
    }

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .automatic) {
            Menu {
                Button(showsStepInspector ? "Hide Step Inspector" : "Show Step Inspector", systemImage: "sidebar.trailing") {
                    withAnimation(AOMMotion.panel) { showsStepInspector.toggle() }
                }
                .keyboardShortcut("i", modifiers: [.command, .option])
                Divider()
                Button("Browse Actions…", systemImage: "square.grid.3x3") { showingBrowseActions = true }
                Button("Floating Menus & Widgets…", systemImage: "menubar.rectangle") {
                    FloatingMenuController.shared.edit()
                }
                Divider()
                Button("Edit Activation Groups…", systemImage: "square.stack.3d.up") { showingGroupsEditor = true }
                Divider()
                Button("Import Preset…", systemImage: "square.and.arrow.down") { appState.presentPresetImport() }
                Button("Export Preset…", systemImage: "square.and.arrow.up") { appState.presentPresetExport() }
            } label: {
                Label("View", systemImage: "slider.horizontal.3")
            }
            .help("Automation inspector, actions and presets")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button("New Automation", systemImage: "plus") { presentAddTrigger(selectedDeviceCategory) }
                .help("New Automation (⌘N)")
            AOMToolbarMoreMenu("New Automation by Input") {
                ForEach(TriggerCategory.inputCategories) { category in
                    Button { presentAddTrigger(category) } label: { Label(category.rawValue, systemImage: category.iconName) }
                }
            }
        }
    }

    private func listControls(_ page: Presentation) -> some View {
        let activeScope = !showsAllScopes
        let activeInput = selectedDeviceCategory != .all
        let caption = [activeScope ? scopeTitle : nil, activeInput ? Self.shortTitle(selectedDeviceCategory) : nil]
            .compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: AOMSpace.x2) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AOMSpace.x2) {
                    scopeFilter
                    inputFilter(page.scoped)
                    layoutPicker
                }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: AOMSpace.x1) {
                    HStack(spacing: AOMSpace.x2) {
                        scopeFilter
                        inputFilter(page.scoped)
                    }
                    HStack {
                        Text("Layout").aomText(AOMFont.callout, AOMColor.textGuide)
                        Spacer(minLength: 0)
                        layoutPicker
                    }
                }
            }
            if activeScope || activeInput {
                HStack(alignment: .top, spacing: AOMSpace.x2) {
                    Label(caption, systemImage: "line.3.horizontal.decrease.circle.fill")
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Clear Filters") {
                        if activeScope { selectScope(.all) }
                        selectedDeviceCategory = .all
                    }
                    .buttonStyle(AOMSoftButtonStyle())
                    .fixedSize()
                    .accessibilityLabel("Clear scope and input filters")
                    .help("Clear scope and input filters. Keep the current search.")
                }
                .font(AOMFont.body)
            }
        }
        .padding(.horizontal, AOMSpace.x3)
        .padding(.vertical, AOMSpace.x2)
        .overlay(alignment: .bottom) { AOMDivider() }
        #if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("automation.filters", [
            "scope": activeScope, "input": activeInput, "results": page.ordered.count,
            "selected": page.explicit != nil, "preview": page.selected != nil
        ])
        #endif
    }

    private var layoutPicker: some View {
        AOMSegmented("Layout", selection: $viewMode) {
            Label("List", systemImage: "list.bullet").tag(ViewMode.list)
            Label("Table", systemImage: "tablecells").tag(ViewMode.table)
        }
        .labelStyle(.iconOnly)
        .labelsHidden()
        .fixedSize()
        .accessibilityLabel("Automation layout")
    }

    private var scopeFilter: some View {
        Menu {
            Picker("Filter by app or group", selection: Binding(get: { scopeTab }, set: selectScope)) {
                Text("All apps and groups").tag(ScopeTab.all)
                Text("Only those for every app").tag(ScopeTab.everywhere)
                ForEach(appState.currentPreset.appTargets.filter { !$0.isGlobal }) { target in
                    Text(target.name).tag(ScopeTab.app(target.id))
                }
                ForEach(appState.currentPreset.activationGroups) { group in
                    Text("Group: " + group.name).tag(ScopeTab.group(group.id))
                }
            }.pickerStyle(.inline).labelsHidden()
        } label: {
            Text(Self.scopeFilterTitle(showsAll: showsAllScopes, group: scopeGroupName,
                                      app: appState.selectedAppTarget.isGlobal ? nil : appState.selectedAppTarget.name))
        }
        .accessibilityLabel("Filter by app or group")
        .accessibilityValue(scopeTitle)
        .help("Filter the list without changing where an automation applies. Now: " + scopeTitle)
    }

    /// A step inspector can borrow unused list width when opened. Keep
    /// the user's stored width intact, and honour the layout hysteresis.
    static func reservedWidth(for available: CGFloat, minimumList: CGFloat, inspecting: Bool) -> CGFloat {
        let editor = AOMSize.editorMinimum + AOMWorkbenchPolicy.dividerAllowance
        let three = editor + AOMSize.inspectorWidth.lowerBound + AOMWorkbenchPolicy.dividerAllowance
            + AOMWorkbenchPolicy.hysteresis
        return inspecting && available >= minimumList + three ? three : editor
    }

    private func reservedWidth(_ total: CGFloat, inspecting: Bool) -> CGFloat {
        Self.reservedWidth(for: total, minimumList: CGFloat(listRange.lowerBound),
                           inspecting: showsStepInspector && inspecting)
    }

    /// The list column's range and minimum in the current view mode.
    private var listRange: ClosedRange<Double> { viewMode == .table ? Self.tableWidthRange : Self.compactListRange }

    /// The list's width as drawn beside the editor.
    private func splitListWidth(_ totalWidth: CGFloat, inspecting: Bool) -> CGFloat {
        let stored = viewMode == .table ? tableWidth : listWidth
        let fallback = viewMode == .table ? Self.tableWidthRange.lowerBound : AOMSize.listColumnIdeal
        // D04: the stored width checked and drawn narrower while the editor
        // needs the room; it is only written by dragging, so it comes back.
        return AOMPaneWidth.effective(stored: stored, range: listRange, fallback: fallback, available: totalWidth,
                                      reserved: reservedWidth(totalWidth, inspecting: inspecting))
    }

    /// List and editor side by side while both minimums and the divider fit
    /// (the shared resolver, D02), one at a time below that; the step
    /// inspector beside the editor only while all three fit. Each threshold
    /// needs 20 pt to spare to come back.
    private func updateArrangement(_ width: CGFloat, _ page: Presentation) {
        guard width > 0 else { return }
        let next = AOMWorkbenchArrangement.resolve(
            available: width, listMinimum: CGFloat(listRange.lowerBound), detailMinimum: AOMSize.editorMinimum,
            inspectorMinimum: AOMSize.inspectorWidth.lowerBound, inspectorRequested: showsStepInspector,
            current: arrangement, list: splitListWidth(width, inspecting: page.inspectedStep != nil))
        if next != arrangement { arrangement = next }
    }

    /// List, editor and selected step are mounted once. A narrow window stacks
    /// an already open inspector below the editor without replacing its form.
    private func panes(totalWidth: CGFloat, page: Presentation) -> some View {
        let selectedTrigger = page.selected
        let inspectedStepID = page.inspectedStep
        let stepInspectorShown = showsStepInspector && arrangement.showsInspectorBeside && selectedTrigger != nil
        let compact = arrangement == .drillIn
        let showsEditor = !compact || (compactShowsEditor && selectedTrigger != nil)
        let showsList = !compact || !showsEditor
        let splitWidth = splitListWidth(totalWidth, inspecting: inspectedStepID != nil)
        let listShown: CGFloat = compact ? (showsList ? totalWidth : 0) : splitWidth
        let inspectorRoom = AOMWorkbenchPolicy.inspectorRoom(available: totalWidth, list: splitWidth,
                                                             detailMinimum: AOMSize.editorMinimum)
        let inspectorShown = AOMPaneWidth.effective(stored: stepInspectorWidth, range: Self.stepInspectorRange,
                                                    fallback: Double(AOMSize.inspectorIdeal),
                                                    available: inspectorRoom, reserved: 0)
        // 7.37 (D6): the preview snapshot's report of the wide layout.
        AOMPreviewLayoutReport.record("Automation", width: totalWidth, arrangement: arrangement, panes: [
            "list": showsList, "steps": showsEditor,
            "inspector": showsEditor && showsStepInspector && selectedTrigger != nil && inspectedStepID != nil,
            "inspectorBeside": stepInspectorShown && inspectedStepID != nil])
        return HStack(spacing: 0) {
            listPane(page)
                .frame(width: listShown)
                .clipped()
                .opacity(showsList ? 1 : 0)
                .allowsHitTesting(showsList)
                .accessibilityHidden(!showsList)
            if !compact {
                AOMResizeDivider(width: viewMode == .table ? $tableWidth : $listWidth, range: listRange, paneEdge: .leading,
                                 displayed: splitWidth,
                                 maximum: totalWidth - reservedWidth(totalWidth, inspecting: inspectedStepID != nil))
            }
            let editorLayout = stepInspectorShown ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            editorLayout {
                if !compact && page.ordered.isEmpty {
                    // No visible automation to select. Offer one way out of
                    // the empty state, not a second instruction to select it.
                    filterRecovery(page)
                } else {
                    editorPane(compact: compact, visible: showsEditor, page: page)
                        .frame(maxWidth: .infinity)
                }
                Group {
                    if stepInspectorShown, inspectedStepID != nil {
                        AOMResizeDivider(width: $stepInspectorWidth, range: Self.stepInspectorRange, paneEdge: .trailing,
                                         displayed: inspectorShown, maximum: inspectorRoom)
                    } else if showsStepInspector, inspectedStepID != nil {
                        AOMDivider()
                    }
                }
                if showsStepInspector, let trigger = selectedTrigger, let step = inspectedStepID {
                    stepInspector(trigger, selectedStep: step, rows: page.steps)
                        .id(AutomationEditorID(preset: trigger.id, trigger: step))
                        .frame(width: stepInspectorShown ? inspectorShown : nil)
                        .frame(maxHeight: stepInspectorShown ? .infinity : 220)
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel("Step Inspector")
                }
            }
            .frame(width: compact ? totalWidth : nil)
            .frame(width: showsEditor ? nil : 0, alignment: .leading)
            .clipped()
            .opacity(showsEditor ? 1 : 0)
            .allowsHitTesting(showsEditor)
            .accessibilityHidden(!showsEditor)
            .disabled(!showsEditor)
        }
    }

    /// 7.67 (redesign P1): where a nested step sits, outermost first —
    /// "If / Else › Else › Repeat › Then". Rows are in tree order, so a
    /// step's container is the nearest row above it one level out. Pure.
    static func stepPath(_ rows: [ActionTree.Row], at position: Int) -> String {
        var parts: [String] = []
        var child = rows[position]
        var index = position
        while child.depth > 0, index > 0 {
            index -= 1
            guard rows[index].depth == child.depth - 1 else { continue }
            // 9.3.1: a Toggle's two lists are On and Off, as in the step list.
            let names = rows[index].action.actionType == .toggleOnOff ? (then: "On", otherwise: "Off") : (then: "Then", otherwise: "Else")
            if let branch = child.branch { parts.insert(branch == .then ? names.then : names.otherwise, at: 0) }
            else if child.isElse { parts.insert(names.otherwise, at: 0) }
            parts.insert(rows[index].action.displayName, at: 0)
            child = rows[index]
        }
        return parts.joined(separator: " › ")
    }

    /// D12: the selected step's options, the same `ActionConfigView` the
    /// card expands to, with what the step is and whether it can run above.
    private func stepInspector(_ trigger: Trigger, selectedStep: UUID, rows: [ActionTree.Row]) -> some View {
        AOMInspector {
            if let position = rows.firstIndex(where: { $0.id == selectedStep }) {
                let action = rows[position].action
                AOMInspectorSection("Step \(position + 1) of \(rows.count)", showsDivider: false) {
                    HStack(spacing: AOMSpace.x2) {
                        Label(action.displayName, systemImage: action.isRetired ? "minus.circle" : action.actionType.iconName)
                            .font(AOMFont.section)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        AOMIconButton("xmark", label: "Close Step Inspector") { draft(trigger).inspectedStep.wrappedValue = nil }
                    }
                    if !action.isRetired && !action.isEnabled {
                        Label("Off, skipped when the automation runs", systemImage: "pause.circle")
                            .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                    }
                    if rows[position].depth > 0 {
                        AOMInspectorRow("In", text: Self.stepPath(rows, at: position))
                    }
                    if let problem = ActionTree.problem([action]) ?? ActionTree.missing([action]) {
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .aomText(AOMFont.callout, AOMColor.warningText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !action.isRetired {
                    AOMInspectorSection("Options") {
                        ActionConfigView(keyboardMonitor: appState.keyboardMonitor, trigger: trigger, action: action,
                                         runStep: stepCommand(trigger, action))
                            // Its fields are seeded from the step: a new step, new state.
                            .id(action.id)
                            .padding(.horizontal, -AOMSpace.x3)
                    }
                }
            } else {
                AOMInspectorSection("Step", showsDivider: false) {
                    Text(rows.isEmpty ? "Add a step to set its options here."
                                      : "Select a step's chevron to set its options here.")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func presentAddTrigger(_ category: TriggerCategory) {
        addCategory = category == .all ? .trackpad : category
        appState.showingAddTrigger = true
    }

    private func reconcileSelection() {
        if !selection.chosen.isEmpty || selection.isPicking {
            let before = selection
            selection.reconcile(with: rows.map(identity))
            if selection != before {
                if let id = before.single, selection.chosen.isEmpty {
                    if appState.selectedTrigger?.id == id.trigger { appState.selectedTrigger = nil }
                    appState.selectedAction = nil
                    if arrangement == .drillIn { compactShowsEditor = false }
                } else {
                    selectionChanged(opens: false)
                }
            }
        }
        let preset = appState.currentPreset
        let live = Set(preset.triggers.map(\.id))
        editorMemory = editorMemory.filter { $0.key.preset == preset.id && live.contains($0.key.trigger) }
    }

    private func actionable(_ id: AutomationEditorID) -> Trigger? {
        guard pageActivity.isActive, id.preset == appState.currentPreset.id else { return nil }
        return filteredTriggers.first { $0.id == id.trigger }
    }

    /// A direct edit is a deliberate selection. The keys that run or delete
    /// are about what is chosen and never act on a passive preview.
    private func beginEditing(_ id: AutomationEditorID) -> Trigger? {
        if explicitSelection == id { return actionable(id) }
        guard pageActivity.isActive, let visible = selectedTrigger, identity(visible) == id else { return nil }
        select(visible.id)
        return visible
    }

    // MARK: - List column

    enum EmptyFilter: Equatable { case scope, input, search }

    /// Called only after filtering produced no rows. Clear the first
    /// empty stage, not all the user's constraints. In particular, don't
    /// erase a useful search when the chosen input doesn't exist here.
    static func emptyFilter(in scoped: [Trigger], input: TriggerCategory) -> EmptyFilter {
        if scoped.isEmpty { return .scope }
        if input != .all && !scoped.contains(where: { $0.input.category == input }) { return .input }
        return .search
    }

    @ViewBuilder private func filterRecovery(_ page: Presentation) -> some View {
        switch Self.emptyFilter(in: page.scoped, input: selectedDeviceCategory) {
        case .scope:
            AOMEmptyState("No Automations in This Scope", systemImage: "app.dashed", message: scopeTitle) {
                Button("Show All Scopes") { selectScope(.all) }
            }
        case .input:
            AOMEmptyState("No \(Self.shortTitle(selectedDeviceCategory)) Automations",
                          systemImage: selectedDeviceCategory.iconName,
                          message: "Look across other inputs in this scope.") {
                Button("Show All Inputs") { selectedDeviceCategory = .all }
            }
        case .search:
            let restricted = selectedDeviceCategory != .all || !showsAllScopes
            AOMEmptyState("No Matching Automations", systemImage: "magnifyingglass",
                          message: restricted ? "Clear the search to see automations with the current filters."
                                              : "Try another name, input, app or action.") {
                Button("Clear Search") {
                    searchQuery = ""
                    searchPresented = true
                }
                #if DEBUG || AOM_INTERNAL_PREVIEWS
                .aomPreviewSection("automation.recovery", [
                    "input": selectedDeviceCategory != .all, "search": !searchQuery.isEmpty,
                    "results": page.ordered.count, "selected": page.explicit != nil, "preview": page.selected != nil
                ])
                #endif
            }
        }
    }

    private func listPane(_ page: Presentation) -> some View {
        let current = page.ordered
        return VStack(spacing: 0) {
            listControls(page)
            if current.isEmpty {
                if arrangement == .drillIn {
                    filterRecovery(page)
                } else {
                    Text("0 of \(appState.currentPreset.triggers.count) automations")
                        .aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
                        .padding(AOMSpace.x3)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            } else if viewMode == .table {
                table(current, page: page, previewID: arrangement != .drillIn && page.explicit == nil ? page.selected?.id : nil)
            } else {
                list(current, page: page)
            }
            if !current.isEmpty { listSummary(current) }
            // The list's + − ⋯ bar (design-3.4.0 b.2, System Settings #230).
            AOMAddRemoveBar(addLabel: "New Automation", add: { presentAddTrigger(selectedDeviceCategory) },
                            removeLabel: AutomationWords.delete(max(1, page.chosen.count)),
                            remove: page.chosen.isEmpty ? nil : { delete(chosenTriggers) },
                            beside: AOMActionsButton("Move to Folder", symbol: "folder.badge.plus") { folderChoices }) {
                if viewMode == .list {
                    Button(selection.isPicking ? "Done Selecting" : "Select Automations") {
                        if selection.isPicking { endPicking() } else { choose() }
                    }
                    Divider()
                }
                Button("Import Preset…") { appState.presentPresetImport() }
                Button("Export Preset…") { appState.presentPresetExport() }
                Divider()
                Button("Edit Activation Groups…") { showingGroupsEditor = true }
                Button("Add Storage Shortcuts (⌥T / ⌥Y)") { appState.installStorageShortcuts() }
            }
        }
    }

    private static func shortTitle(_ category: TriggerCategory) -> String {
        switch category {
        case .all: return "All"
        case .normalMouse: return "Mouse"
        case .drawings: return "Drawing"
        case .otherTriggers: return "Other"
        default: return category.rawValue
        }
    }

    /// Only this footer observes run events. Selecting or editing another
    /// step must not rescan the retained history.
    private func listSummary(_ rows: [Trigger]) -> some View {
        AutomationRunSummary(enabled: rows.lazy.filter(\.isEnabled).count,
                             membership: .init(visible: rows, all: appState.currentPreset.triggers))
    }

    nonisolated static let deviceGroups = ["Ulanzi Deck", "UGREEN Mouse"]

    // Presentation only: never combine, rewrite or re-order the underlying triggers.
    nonisolated static func deviceGroup(for trigger: Trigger) -> String? {
        let name = trigger.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let folder = trigger.folder?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        if name.hasPrefix("ulanzi ") || name == "ulanzi" || ["ulanzi", "ulanzi deck"].contains(folder) { return "Ulanzi Deck" }
        // 9.26: the D200 is Ulanzi's as well; its dials' automations are named after the model.
        if name.hasPrefix("d200 ") || name == "d200" || folder == "d200" { return "Ulanzi Deck" }
        if name.hasPrefix("ugreen ") || name == "ugreen" || ["ugreen", "ugreen mouse"].contains(folder) { return "UGREEN Mouse" }
        return nil
    }

    private func list(_ current: [Trigger], page: Presentation) -> some View {
        let inputs = page.inputs
        let selectedID = page.explicit?.id
        let previewID = arrangement != .drillIn && selectedID == nil ? page.selected?.id : nil
        let marks = choosesSeveral
        let stats = GestureStatistics.shared
        let appNames = Dictionary(appState.currentPreset.appTargets.compactMap { target in
            target.bundleID.map { ($0, target.name) } }, uniquingKeysWith: { first, _ in first })
        let groupNames = Dictionary(appState.currentPreset.activationGroups.map { ($0.id, $0.name) },
                                    uniquingKeysWith: { first, _ in first })
        func scope(_ trigger: Trigger) -> String? {
            if let group = trigger.activationGroupID { return groupNames[group].map { "Group: " + $0 } }
            if let id = trigger.appBundleID, !id.isEmpty { return appNames[id] ?? AOMAppDisplayName.name(id) }
            return nil
        }
        // 6.2: a custom list — readable rows that never cut the name, a
        // raised selection card, the switch on hover — with ↑↓ and Delete.
        let folders = Dictionary(grouping: current, by: { AutomationFolders.folder(of: $0) ?? "" })
        let names = AutomationFolders.names(Set(folders.keys))
        let loose = folders[""] ?? []
        let searching = isSearching
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(names, id: \.self) { folder in
                        if let members = folders[folder] {
                            let expanded = searching || expandedFolders.contains(folder)
                            folderHeader(folder, members: members, expanded: expanded, searching: searching)
                                .id(Self.headerID(folder))
                            if expanded {
                                ForEach(members) { trigger in
                                    automationListRow(trigger, chosen: page.chosen, marks: marks, previewID: previewID, scope: scope(trigger), stats: stats, inputs: inputs)
                                        .padding(.leading, AOMSpace.x3)
                                }
                            }
                        }
                    }
                    ForEach(loose) { trigger in
                        automationListRow(trigger, chosen: page.chosen, marks: marks, previewID: previewID, scope: scope(trigger), stats: stats, inputs: inputs)
                    }
                }
                .padding(.horizontal, AOMSpace.x2)
                .padding(.vertical, AOMSpace.x1)
            }
            .scrollIndicators(.automatic)
            .focusable()
            .focusEffectDisabled()
            .focused($listFocused)
            // 7.40.2: the keys act here, so the ring shows where they go.
            .aomFocusRing(listFocused, radius: AOMRadius.control)
            .onKeyPress(phases: [.down, .repeat]) { press in
                handleKey(press, focused: listFocused) { proxy.scrollTo($0.trigger, anchor: nil) }
            }
            .onChange(of: selectedID ?? appState.selectedTrigger?.id) { _, id in
                if let id {
                    if let trigger = current.first(where: { $0.id == id }), let folder = AutomationFolders.folder(of: trigger) {
                        expandedFolders.insert(folder)
                    }
                    DispatchQueue.main.async { proxy.scrollTo(id, anchor: nil) } // arrow keys: no motion (7.30)
                }
            }
            .onChange(of: folderToShow) { _, folder in
                guard let folder else { return }
                DispatchQueue.main.async {
                    proxy.scrollTo(Self.headerID(folder), anchor: nil)
                    folderToShow = nil
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Automations")
    }

    private static func headerID(_ folder: String) -> String { "folder:" + folder }

    // 7.38: the header is a method of its own; inside the list it made
    // the list take 0.33 s to type-check.
    private func folderHeader(_ folder: String, members: [Trigger], expanded: Bool, searching: Bool) -> some View {
        Button {
            if searching { return }
            if expanded {
                expandedFolders.remove(folder)
                // What isn't listed isn't chosen.
                let hidden = Set(members.map(identity))
                if !selection.chosen.isDisjoint(with: hidden) {
                    selection.reconcile(with: order.filter { !hidden.contains($0) })
                    selectionChanged(opens: false)
                }
            } else { expandedFolders.insert(folder) }
        } label: {
            HStack(spacing: AOMSpace.x2) {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(AOMFont.caption).frame(width: 12)
                Image(systemName: AutomationFolders.symbol(folder))
                Text(folder).font(AOMFont.callout.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text("\(members.filter(\.isEnabled).count)/\(members.count)")
                    .font(AOMFont.caption.monospacedDigit()).foregroundStyle(.aomGuide)
            }
            .padding(.horizontal, AOMSpace.x2).frame(height: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .aomActionMenu(ring: AOMRadius.control) { folderActions(folder) }
        .help(expanded ? "Collapse “\(folder)”" : "Expand “\(folder)”")
        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
    }

    /// `marks`: several are chosen, or being picked.
    private func automationListRow(_ trigger: Trigger, chosen: Set<UUID>, marks: Bool, previewID: UUID?, scope: String?,
                                   stats: GestureStatistics, inputs: AutomationInputIndex) -> some View {
        let isChosen = chosen.contains(trigger.id)
        return AutomationListRow(trigger: trigger, isSelected: isChosen,
                          mark: marks && (isChosen || selection.isPicking) ? isChosen : nil,
                          isAtCursor: selection.isPicking && selection.cursor == identity(trigger),
                          isPreviewed: previewID == trigger.id, sharedInput: inputs.shared(trigger),
                          lastRun: stats.lastRun(of: trigger.id, input: trigger.input.displayName,
                                                 sharedInput: inputs.sharedNames.contains(trigger.input.displayName)),
                          outcome: AutomationRunsSection.runs(of: trigger).first?.outcome,
                          scope: scope ?? "Every app",
                          setEnabled: { appState.setTriggerEnabled($0, triggerID: trigger.id) },
                          actions: { actions(on: trigger) })
            .equatable()
            .modifier(FiredFlash(triggerID: trigger.id))
            .id(trigger.id)
            .aomTapTarget(isSelected: isChosen) { click(trigger) }
    }

    /// The arrows move, Space picks (⇧ takes all up to it), Return opens the
    /// editor, Esc goes out one level. Every other key belongs to an action,
    /// and is looked up in the list the bar and the menu are made from; what
    /// is left filters. `scroll`: nil for the table, which moves by itself.
    private func handleKey(_ press: KeyPress, focused: Bool, scroll: ((AutomationEditorID) -> Void)? = nil) -> KeyPress.Result {
        guard pageActivity.isActive, focused, !nameFieldFocused, !checkingShortcut else { return .ignored }
        let modifiers = press.modifiers.intersection([.command, .option, .control, .shift])
        let key = press.shortcutKey
        if let scroll, [.upArrow, .downArrow, .home, .end].contains(key), modifiers.isEmpty || modifiers == .shift {
            let ids = order
            let from = selection.cursor ?? selectedTrigger.map(identity)
            guard let index = ClipboardBoardCursor.destination(key, from: from.flatMap(ids.firstIndex(of:)), count: ids.count,
                                                               columns: 1, rtl: false) else { return .ignored }
            selection.move(to: ids[index], extending: modifiers == .shift, in: ids)
            selectionChanged(opens: false)
            scroll(ids[index])
            return .handled
        }
        // Held down, the rest would be done over and over.
        guard press.phase == .down else { return .ignored }
        switch key {
        case .escape:
            guard modifiers.isEmpty, choosesSeveral else { return .ignored }
            endPicking()
            return .handled
        case .space:
            guard scroll != nil, modifiers.isEmpty || modifiers == .shift else { return .ignored }
            selection.pick(extending: modifiers == .shift, in: order)
            selectionChanged(opens: false)
            return .handled
        case .return:
            guard modifiers.isEmpty, let one = explicitTrigger else { break }
            select(one.id)
            return .handled
        default:
            break
        }
        if scroll != nil, modifiers == .command, key == "a" {
            selection.chooseAll(in: order)
            selectionChanged(opens: false)
            return .handled
        }
        if actionList(chosenTriggers)?.actions.answer(press) == true { return .handled }
        return filterFromCollection(press, focused: focused)
    }

    private func endPicking() {
        selection.end()
        selectionChanged(opens: false)
        if viewMode == .list { listFocused = true }
    }

    private func table(_ rows: [Trigger], page: Presentation, previewID: UUID?) -> some View {
        Table(rows, selection: tableSelection(page), sortOrder: $sortOrder.endingInOwnOrder()) {
            TableColumn("On") { trigger in
                Toggle(trigger.displayName, isOn: Binding(get: { trigger.isEnabled },
                                                          set: { appState.setTriggerEnabled($0, triggerID: trigger.id) }))
                    .labelsHidden()
                    .toggleStyle(.checkbox)
                    .disabled(trigger.valueBindingIssue != nil)
                    .help(trigger.valueBindingIssue ?? (trigger.isEnabled ? "Turn off" : "Turn on"))
            }
            .width(28)
            TableColumn("Name", value: \.displayName) { trigger in
                HStack(spacing: AOMSpace.x2) {
                    Image(systemName: AOMTriggerGlyph.symbol(name: trigger.input.displayName, category: trigger.input.category))
                        .foregroundStyle(trigger.isEnabled ? .primary : .secondary)
                        .frame(width: 16)
                        .help(trigger.input.category.rawValue)
                        .accessibilityLabel(trigger.input.category.rawValue)
                    Text(trigger.aomListTitle).foregroundStyle(.aomInk(quiet: !trigger.isEnabled))
                    if trigger.isFavorite {
                        Image(systemName: "pin.fill").font(AOMFont.badge).foregroundStyle(.secondary).accessibilityLabel("Pinned")
                    }
                    if trigger.id == previewID { AutomationPreviewIndicator() }
                }
                .modifier(FiredFlash(triggerID: trigger.id))
            }
            .width(min: 140, ideal: 180)
            // An unnamed automation is titled by its input; don't repeat it.
            TableColumn("Folder") { trigger in
                Text(AutomationFolders.folder(of: trigger) ?? "—").foregroundStyle(.aomGuide).lineLimit(1)
            }
            .width(min: 76, ideal: 100)
            TableColumn("Input", value: \.input.displayName) { trigger in
                Text(trigger.aomHasCustomName
                     ? (trigger.requiredModifiers != nil ? "\(trigger.modifierLabel) \(trigger.input.displayName)" : trigger.input.displayName)
                     : "—")
                    .foregroundStyle(.aomGuide)
            }
            .width(min: 80, ideal: 120)
            TableColumn("Does", value: \.aomActionSummary) { trigger in
                Text(trigger.aomActionSummary).foregroundStyle(.aomGuide)
            }
            .width(min: 140, ideal: 220)
            // 9.16.0: where it works and how the last run went, as in the list.
            TableColumn("Works In") { trigger in
                Text(recipeScope(trigger)).foregroundStyle(.aomGuide).lineLimit(1)
            }
            .width(min: 76, ideal: 110)
            TableColumn("Last Run") { trigger in
                Text(AOMAutomationRun.text(GestureStatistics.shared.lastRun(of: trigger.id, input: trigger.input.displayName,
                                                                            sharedInput: page.inputs.sharedNames.contains(trigger.input.displayName)),
                                           outcome: AutomationRunsSection.runs(of: trigger).first?.outcome) ?? "Hasn’t run")
                    .foregroundStyle(.aomGuide).lineLimit(1)
            }
            .width(min: 90, ideal: 130)
        }
        .tableStyle(.inset(alternatesRowBackgrounds: false))
        .focused($tableFocused)
        .onKeyPress(phases: .down) { press in handleKey(press, focused: tableFocused) }
        .scrollContentBackground(.hidden)
        .contextMenu(forSelectionType: UUID.self) { ids in
            // macOS says which: the one that was clicked, or all that are
            // chosen when it is one of them.
            AOMActionLines(actions: actionList(rows.filter { ids.contains($0.id) })?.actions ?? [])
        } primaryAction: { ids in
            if ids.first != nil { compactShowsEditor = true }
        }
        .accessibilityLabel("Automations")
    }

    private func filterFromCollection(_ press: KeyPress, focused: Bool) -> KeyPress.Result {
        guard pageActivity.isActive, !nameFieldFocused, !checkingShortcut,
              let seed = AOMListTypeToFilter.seed(press, listFocused: focused,
                                                 recording: appState.keyboardMonitor.isMonitoring) else { return .ignored }
        if searchPresented { searchQuery += seed } else { searchQuery = seed }
        searchPresented = true
        return .handled
    }

    // MARK: - Actions (9.3: one list for the bar, the menus and the keys)

    /// What the bar's words and its buttons depend on.
    private struct BarKey: Equatable {
        let automations: AutomationSelectionSnapshot?
        let isPicking: Bool
        let folders: [String]
    }

    private func barKey(_ page: Presentation) -> BarKey {
        BarKey(automations: snapshot(page.chosen.isEmpty ? [] : page.ordered.filter { page.chosen.contains($0.id) }),
               isPicking: selection.isPicking, folders: AutomationFolders.all(in: appState.currentPreset.triggers))
    }

    private func snapshot(_ triggers: [Trigger]) -> AutomationSelectionSnapshot? {
        AutomationSelectionSnapshot(triggers, preset: appState.currentPreset.id) { runStates[$0] == .running }
    }

    /// What a right-click on `trigger` or its "…" offers: about all the chosen
    /// ones when it is one of several.
    private func actions(on trigger: Trigger) -> [AOMBarAction] {
        let isOneOfSeveral = selection.chosen.count > 1 && selection.contains(identity(trigger))
        return actionList(isOneOfSeveral ? chosenTriggers : [trigger])?.actions ?? []
    }

    /// Each action looks at them again: a menu can stay open over an edit, a
    /// search or a deletion.
    private func actionList(_ triggers: [Trigger]) -> AutomationActionList? {
        guard let automations = snapshot(triggers) else { return nil }
        let choose: @MainActor (Trigger) -> Void = { choose($0) }
        return AutomationActionList(
            automations: automations,
            isPicked: selection.isPicking && selection.chosen.isSuperset(of: automations.ids),
            page: AutomationActionList.Page(
                run: { run(identity($0)) },
                turn: { triggers, on in for trigger in triggers { appState.setTriggerEnabled(on, triggerID: trigger.id) } },
                pin: { triggers, on in for trigger in triggers where trigger.isFavorite != on { appState.toggleFavorite(trigger) } },
                rename: { rename($0) },
                duplicate: { duplicate($0) },
                choose: viewMode == .list ? choose : nil,
                folders: AutomationFolders.all(in: appState.currentPreset.triggers),
                move: { move($0, to: $1) },
                newFolder: { nameFolder(for: $0) },
                delete: { delete($0) }),
            live: {
                guard pageActivity.isActive else { return nil }
                return automations.current(in: filteredTriggers, preset: appState.currentPreset.id)
            })
    }

    private func barContext() -> AOMBarContext? {
        let list = actionList(chosenTriggers)
        guard list != nil || selection.isPicking else { return nil }
        let end: @MainActor () -> Void = { endPicking() }
        return AOMBarContext(title: list?.automations.title ?? "Select automations", details: list?.automations.details ?? [],
                             target: "Automation", actions: list?.actions ?? [], end: choosesSeveral ? end : nil)
    }

    private func latest(_ id: UUID, presetID: UUID) -> Trigger? {
        AutomationEditorID(preset: presetID, trigger: id).latest(in: appState.currentPreset)
    }

    /// In its editor, where the name is.
    private func rename(_ trigger: Trigger) {
        select(trigger.id)
        let memory = draft(trigger)
        memory.name.wrappedValue = trigger.name
        memory.restoreNameFocus.wrappedValue = true
    }

    private func duplicate(_ triggers: [Trigger]) {
        guard !triggers.isEmpty else { return }
        let copies = triggers.map(TriggerClipboard.duplicate)
        copies.forEach(appState.addTrigger)
        selection = AOMListSelection(Set(copies.map(identity)), cursor: copies.last.map(identity))
        selectionChanged(opens: true)
        toast.show(AutomationWords.done("Duplicated", triggers))
    }

    // MARK: Folders

    /// What is being named: a new folder for some automations, or one there is.
    private struct FolderNaming {
        let ids: [AutomationEditorID]
        var renamed: String?
        var title: String { renamed == nil ? "New Folder" : "Rename Folder" }
        var button: String { renamed == nil ? "Create" : "Rename" }
        var message: String {
            renamed == nil ? "\(AutomationWords.automations(ids.count)) \(ids.count == 1 ? "goes" : "go") in. What \(ids.count == 1 ? "it does" : "they do") stays the same." : ""
        }
    }

    /// For what is chosen: "Move to Folder" under the list and in the middle.
    private var folderChoices: [AOMBarAction] {
        actionList(chosenTriggers)?.actions(only: [.moveTo]).first?.choices ?? []
    }

    /// A right-click on a folder the person made. Those for a device are AOM's own.
    private func folderActions(_ folder: String) -> [AOMBarAction] {
        guard !Self.deviceGroups.contains(folder) else { return [] }
        return [.choice("Rename Folder…", symbol: "pencil") {
                    folderName = folder
                    naming = FolderNaming(ids: members(of: folder).map(identity), renamed: folder)
                },
                .choice("Remove Folder, Keep Automations", symbol: "folder.badge.minus") { move(members(of: folder), to: nil) }]
    }

    /// All of them, whatever the list is filtered by.
    private func members(of folder: String) -> [Trigger] {
        appState.currentPreset.triggers.filter { AutomationFolders.folder(of: $0) == folder }
    }

    private func nameFolder(for triggers: [Trigger]) {
        folderName = ""
        naming = FolderNaming(ids: triggers.map(identity))
    }

    private func finishNaming(_ request: FolderNaming) {
        naming = nil
        let all = appState.currentPreset.triggers, ids = Set(request.ids)
        guard let name = AutomationFolders.resolved(folderName, in: all.filter {
            request.renamed == nil || AutomationFolders.folder(of: $0) != request.renamed
        }) else { return }
        if let old = request.renamed, expandedFolders.contains(old) { expandedFolders.insert(name) }
        move(all.filter { ids.contains(identity($0)) }, to: name, renaming: request.renamed)
    }

    /// Puts them into a folder, or out of theirs (nil): only where they are
    /// listed. Their order, their names and when they run stay. One Undo takes
    /// it all back.
    private func move(_ triggers: [Trigger], to folder: String?, renaming old: String? = nil) {
        guard pageActivity.isActive else { return }
        let state = appState, preset = state.currentPreset.id
        let moved = triggers.filter { AutomationFolders.folder(of: $0) != folder }
        guard !moved.isEmpty else { return }
        let before = Dictionary(moved.map { ($0.id, $0.folder) }, uniquingKeysWith: { first, _ in first })
        let after = Dictionary(moved.map { ($0.id, AutomationFolders.stored(folder, for: $0)) }, uniquingKeysWith: { first, _ in first })
        let count = AutomationWords.automations(moved.count)
        let name = old != nil && folder != nil ? "Rename Folder" : folder == nil ? "Remove from Folder" : "Move to Folder"
        let change = AOMUndo.change(name, undoManager: undoManager, perform: {
            guard state.currentPreset.id == preset else { return }
            state.setFolders(after)
        }, revert: {
            guard state.currentPreset.id == preset else { return }
            state.setFolders(before)
        })
        if viewMode == .list, old == nil {
            if choosesSeveral {
                // Done with them: a folder that is shut stays shut.
                endPicking()
            } else if let folder, let one = explicitSelection, moved.contains(where: { identity($0) == one }) {
                // The one in the editor stays in sight.
                expandedFolders.insert(folder)
            }
        }
        if viewMode == .list { folderToShow = folder }
        let said = old.flatMap { old in folder.map { "Renamed “\(old)” to “\($0)”" } }
            ?? folder.map { "Moved \(count) to “\($0)”" } ?? "Took \(count) out of \(moved.count == 1 ? "its folder" : "their folders")"
        toast.show(said, undoRegistered: undoManager != nil, action: { change.undo() })
    }

    /// Deletes without asking; Undo puts the automations back where they were
    /// (same position and order), from the toast or Edit › Undo (#103–#105).
    private func delete(_ triggers: [Trigger]) {
        let ids = Set(triggers.map(\.id)), state = appState, preset = state.currentPreset.id
        let saved = Array(state.currentPreset.triggers.enumerated()).filter { ids.contains($0.element.id) }
        guard pageActivity.isActive, !saved.isEmpty else { return }
        let listed = order.map(\.trigger)
        let next = listed.lastIndex(where: ids.contains).flatMap { last in
            listed[last...].first { !ids.contains($0) } ?? listed[..<last].last { !ids.contains($0) }
        }
        let wasShown = choosesSeveral || selectedTrigger.map { ids.contains($0.id) } == true
        let revert: @MainActor () -> Void = {
            guard state.currentPreset.id == preset else { return }
            for (index, trigger) in saved where !state.currentPreset.triggers.contains(where: { $0.id == trigger.id }) {
                state.currentPreset.triggers.insert(trigger, at: min(index, state.currentPreset.triggers.count))
            }
            state.save()
        }
        let name = AutomationWords.delete(saved.count)
        let change = AOMUndo.change(name, undoManager: undoManager, perform: {
            guard state.currentPreset.id == preset else { return }
            selection.reconcile(with: rows.filter { !ids.contains($0.id) }.map(identity))
            state.removeTriggers(ids)
            // The neighbouring row is a preview only, never actionable.
            if wasShown, let next { state.selectedTrigger = state.currentPreset.triggers.first { $0.id == next } }
        }, revert: revert)
        // 9.3.1: this deletion, not the last change of the window that has its name.
        toast.show(AutomationWords.done("Deleted", saved.map(\.element)), undoRegistered: undoManager != nil, action: { change.undo() })
    }

    // MARK: - Editor

    @ViewBuilder private func editorPane(compact: Bool, visible: Bool, page: Presentation) -> some View {
        if let current = page.selected {
            let memory = draft(current)
            VStack(spacing: 0) {
                if compact {
                    Button {
                        memory.restoreNameFocus.wrappedValue = nameFieldFocused
                        compactShowsEditor = false
                    } label: {
                        Label("All Automations", systemImage: "chevron.left")
                    }
                    .buttonStyle(AOMSoftButtonStyle())
                    .aomShortcut("[")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, AOMSpace.pageMargin)
                    .padding(.top, AOMSpace.x2)
                }
                // 9.23: the name, Run and the parts stay in place while the steps scroll.
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    editorHeader(current, visible: visible, inputs: page.inputs)
                    editorStatus(current)
                    if let state = runStates[identity(current)], state != .idle {
                        AOMRunStatusView(state: state)
                    }
                    if !runningInvocations.isEmpty, memory.area.wrappedValue != .runs {
                        Button(runningInvocations.count == 1 ? "1 run going" : "\(runningInvocations.count) runs going", systemImage: "clock") {
                            memory.area.wrappedValue = .runs
                        }.buttonStyle(AOMSoftButtonStyle()).accessibilityHint("Shows it, with Stop beside it")
                    }
                    AOMScopeBar(items: AutomationEditorArea.allCases.map { AOMScopeItem(id: $0, title: $0.rawValue) },
                                selection: memory.area, accessibilityLabel: "Part of this automation")
                }
                .padding(.horizontal, AOMSpace.pageMargin)
                .padding(.vertical, AOMSpace.x2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .bottom) { AOMDivider() }
                if memory.area.wrappedValue == .workflow {
                    ScrollView {
                        VStack(alignment: .leading, spacing: AOMSpace.x4) {
                            whenSection(current, inputs: page.inputs).id("when")
                            doSection(current, rows: page.steps).id("then")
                        }
                        .scrollTargetLayout()
                        .frame(maxWidth: AOMSize.readableWidth, alignment: .leading)
                        .padding(.horizontal, AOMSpace.pageMargin)
                        .padding(.vertical, AOMSpace.pageTop)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollPosition(id: memory.scrollAnchor)
                    .scrollIndicators(.aomQuiet)
                    .defaultScrollAnchor(AOMPreviewHooks.scrollAnchor)
                } else {
                    AOMPage(maxWidth: AOMSize.readableWidth) {
                        if memory.area.wrappedValue == .runs {
                            AutomationRunsSection(trigger: current).id("runs")
                        } else {
                            optionsSection(current).id("options")
                        }
                    }.id(memory.area.wrappedValue)
                }
            }
            .id(identity(current))
        } else if choosesSeveral {
            // What else can be done to them is in the bar below.
            let automations = snapshot(page.ordered.filter { page.chosen.contains($0.id) })
            AOMEmptyState(automations.map { "\(AutomationWords.automations($0.ids.count)) selected" } ?? "Select automations",
                          systemImage: "checkmark.circle",
                          message: automations?.isSingle == false ? automations?.details.aomMetaLine() ?? ""
                              : "Click automations, or press Space on them. Esc ends it.") {
                if automations != nil {
                    Menu("Move to Folder") { AOMActionLines(actions: folderChoices) }.fixedSize()
                }
            }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            AOMEmptyState("No Automation Selected", systemImage: "bolt",
                          message: "Select an automation to edit what starts it and what it does.")
        }
    }

    /// The header already shows On. Reserve this line for a reason
    /// the automation cannot start or run.
    @ViewBuilder
    private func editorStatus(_ trigger: Trigger) -> some View {
        let status = AOMAutomationEditorStatus.resolve(
            isEnabled: trigger.isEnabled, stepCount: trigger.actions.count,
            inputProblem: TriggerValidation.problem(for: trigger),
            stepsProblem: trigger.stepsProblem)
        if status != .ready {
            Label(status.text, systemImage: status.symbol)
                .aomText(AOMFont.callout, status.tone == .warning ? AOMColor.warningText : AOMColor.textGuide)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("Status: \(status.text)")
        }
    }

    /// The automation as its page would open: the name, where and when it last
    /// ran, then Run and the switch. What starts it is drawn under When.
    private func editorHeader(_ trigger: Trigger, visible: Bool, inputs: AutomationInputIndex) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: AOMSpace.x3) {
                editorName(trigger, visible: visible, inputs: inputs).frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)
                editorControls(trigger)
            }
            VStack(alignment: .leading, spacing: AOMSpace.x3) {
                editorName(trigger, visible: visible, inputs: inputs).frame(maxWidth: .infinity, alignment: .leading)
                editorControls(trigger)
            }
        }
    }

    private func editorSubtitle(_ trigger: Trigger, inputs: AutomationInputIndex) -> String? {
        let last = GestureStatistics.shared.lastRun(of: trigger.id, input: trigger.input.displayName,
                                                    sharedInput: inputs.sharedNames.contains(trigger.input.displayName))
        return AOMAutomationRun.text(last)
    }

    @ViewBuilder private func editorName(_ trigger: Trigger, visible: Bool, inputs: AutomationInputIndex) -> some View {
        let id = identity(trigger)
        let memory = draft(trigger)
        if memory.name.wrappedValue != nil {
            TextField("Name", text: Binding(get: { memory.name.wrappedValue ?? "" },
                                            set: { memory.name.wrappedValue = $0 }),
                      prompt: Text(trigger.input.displayName))
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .font(AOMFont.pageTitle)
                .focused($nameFieldFocused)
                .task(id: visible) {
                    guard visible, memory.restoreNameFocus.wrappedValue else { return }
                    await Task.yield()
                    guard !Task.isCancelled, pageActivity.isActive, selectedTrigger.map(identity) == id,
                          memory.name.wrappedValue != nil else { return }
                    nameFieldFocused = true
                }
                .onSubmit {
                    guard let name = memory.name.wrappedValue, var live = id.latest(in: appState.currentPreset) else { return }
                    memory.name.wrappedValue = nil
                    memory.restoreNameFocus.wrappedValue = false
                    live.name = name
                    appState.updateTrigger(live)
                }
                .onExitCommand {
                    memory.name.wrappedValue = nil
                    memory.restoreNameFocus.wrappedValue = false
                }
                .help("Press Return to save the name, or Escape to cancel.")
                .accessibilityLabel("Name")
        } else {
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Button {
                    guard beginEditing(id) != nil else { return }
                    memory.name.wrappedValue = trigger.name
                    memory.restoreNameFocus.wrappedValue = true
                } label: {
                    HStack(spacing: AOMSpace.x2) {
                        Text(trigger.aomListTitle)
                            .aomText(AOMFont.toolTitle, AOMColor.text)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Image(systemName: "pencil").aomText(AOMFont.body.weight(.semibold), AOMColor.textGuide)
                        if trigger.isFavorite {
                            Image(systemName: "pin.fill").aomText(AOMFont.body, AOMColor.textGuide).accessibilityLabel("Pinned")
                        }
                    }
                }
                .buttonStyle(.plain)
                .help("Rename automation")
                .accessibilityLabel("Rename \(trigger.displayName)")
                if let last = editorSubtitle(trigger, inputs: inputs) {
                    Text(last).aomText(AOMFont.body, AOMColor.textGuide).lineLimit(1)
                }
            }
        }
    }

    private func editorControls(_ trigger: Trigger) -> some View {
        let id = identity(trigger)
        let canRun = runStates[id] != .running && trigger.canRunEditorSteps
        return HStack(spacing: AOMSpace.x3) {
            if !trigger.actions.isEmpty {
                Button {
                    if beginEditing(id) != nil { run(id) }
                } label: {
                    Label("Run Now", systemImage: "play.fill")
                }
                .disabled(!canRun)
                .help(trigger.valueBindingIssue ?? trigger.stepsProblem ?? "Does these steps now, for real (⌘↩). Check Keys compares the keys and does nothing.")
            }
            AOMActionsButton("Automation Actions") { actionList([trigger])?.actions ?? [] }
            Toggle("Enabled", isOn: Binding(get: { trigger.isEnabled }, set: { enabled in
                guard beginEditing(id) != nil else { return }
                appState.setTriggerEnabled(enabled, triggerID: trigger.id)
            }))
            .toggleStyle(.switch)
            .controlSize(.large)
            .labelsHidden()
            .fixedSize()
            .disabled(trigger.valueBindingIssue != nil)
            .help(trigger.valueBindingIssue ?? (trigger.isEnabled ? "Turn this automation off" : "Turn this automation on"))
        }
        .fixedSize()
    }

    /// Where this automation works. Changing it moves the list's scope along,
    /// so the automation stays selected.
    private func appScopePicker(_ trigger: Trigger) -> some View {
        AOMPopUp("Applies to", selection: Binding<String>(
            get: {
                if let id = trigger.activationGroupID { return "group:" + id.uuidString }
                return trigger.appBundleID.flatMap { $0.isEmpty ? nil : "app:" + $0 } ?? "global"
            },
            set: { value in
                guard var latest = beginEditing(identity(trigger)) else { return }
                if value.hasPrefix("group:"), let id = UUID(uuidString: String(value.dropFirst(6))) {
                    latest.activationGroupID = id
                    latest.appBundleID = nil
                    if !showsAllScopes { appState.selectedActivationGroupID = id }
                } else {
                    latest.activationGroupID = nil
                    latest.appBundleID = value == "global" ? nil : String(value.dropFirst(4))
                    if !showsAllScopes {
                        appState.selectedActivationGroupID = nil
                        appState.selectedAppTarget = value == "global" ? .allApps
                            : appState.currentPreset.appTargets.first { $0.bundleID == latest.appBundleID } ?? .allApps
                    }
                }
                appState.updateTrigger(latest)
                appState.selectedTrigger = latest
            })) {
            Text("Every app").tag("global")
            ForEach(appState.currentPreset.appTargets.filter { !$0.isGlobal }) { target in
                if let bundleID = target.bundleID { Text("Only in " + target.name).tag("app:" + bundleID) }
            }
            // 9.3.1: an app that isn't in the preset's list (an import, an AI
            // tool) left the pop-up blank.
            if let bundleID = unlistedApp(trigger) { Text("Only in " + AOMAppDisplayName.name(bundleID)).tag("app:" + bundleID) }
            ForEach(appState.currentPreset.activationGroups) { group in
                Text("Group: " + group.name).tag("group:" + group.id.uuidString)
            }
        }
        .accessibilityLabel("Applies to")
        .help("Where this automation runs; app rules beat groups, groups beat all")
    }

    private func unlistedApp(_ trigger: Trigger) -> String? {
        guard trigger.activationGroupID == nil, let id = trigger.appBundleID, !id.isEmpty,
              !appState.currentPreset.appTargets.contains(where: { $0.bundleID == id }) else { return nil }
        return id
    }

    private func whenSection(_ trigger: Trigger, inputs: AutomationInputIndex) -> some View {
        let input = draft(trigger).showsInput
        let peers = inputs.others(trigger)
        return VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
            AOMSectionTitle("When", help: "What starts it, and the apps it works in.") {
                sentenceButton
            }
            VStack(alignment: .leading, spacing: AOMSpace.x3) {
                inputLabel(trigger)
                ViewThatFits(in: .horizontal) {
                    HStack {
                        Text("Works in").aomText(AOMFont.body, AOMColor.textGuide)
                        appScopePicker(trigger).labelsHidden()
                        Spacer(minLength: 0)
                    }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: AOMSpace.x1) {
                        Text("Works in").aomText(AOMFont.body, AOMColor.textGuide)
                        appScopePicker(trigger).labelsHidden()
                    }
                }
                whenControls(trigger, input: input)
                if !peers.isEmpty { sharedInputs(peers) }
                if showsSentence {
                    Divider()
                    AutomationSentenceView(parts: AutomationSentence.parts(trigger, scope: recipeScope(trigger).aomInSentence),
                                           editInput: { toggleInput(trigger, input, to: true) },
                                           open: { openStep($0, of: trigger) },
                                           scopes: { appScopePicker(trigger).pickerStyle(.inline) })
                        .id(trigger.id)
                }
                if input.wrappedValue, trigger.input.category != .normalMouse {
                    TriggerConfigView(trigger: trigger, part: .input).id(trigger.id)
                }
            }
            .padding(AOMSpace.x3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .aomCardBackground()
        }
    }

    private var sentenceButton: some View {
        AOMFoldButton("Read as Sentence", isExpanded: $showsSentence)
            .fixedSize()
            .help("Read the whole automation as one sentence")
    }

    private func inputLabel(_ trigger: Trigger) -> some View {
        HStack(spacing: AOMSpace.x2) {
            Text("When").aomText(AOMFont.headline, AOMColor.textGuide)
            Text(trigger.input.displayName).aomText(AOMFont.headline, AOMColor.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func toggleInput(_ trigger: Trigger, _ input: Binding<Bool>, to shown: Bool? = nil) {
        guard beginEditing(identity(trigger)) != nil else { return }
        withAnimation(AOMMotion.panel) { input.wrappedValue = shown ?? !input.wrappedValue }
    }

    /// A step's word in the sentence.
    private func openStep(_ step: UUID, of trigger: Trigger) {
        let memory = draft(trigger)
        guard beginEditing(identity(trigger)) != nil else { return }
        showsRecipe = false
        memory.area.wrappedValue = .workflow
        withAnimation(AOMMotion.panel) {
            if showsStepInspector { memory.inspectedStep.wrappedValue = step } else { memory.expandedSteps.wrappedValue.insert(step) }
        }
    }

    /// Where it applies and what starts it.
    private func whenControls(_ trigger: Trigger, input: Binding<Bool>) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: AOMSpace.x2) { inputButtons(trigger, input: input) }.fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: AOMSpace.x2) { inputButtons(trigger, input: input) }
        }
        .buttonStyle(AOMSoftButtonStyle())
    }

    @ViewBuilder private func inputButtons(_ trigger: Trigger, input: Binding<Bool>) -> some View {
        if let mouse = MouseInputDraft(trigger: trigger) {
            Button("Edit Input…") {
                guard beginEditing(identity(trigger)) != nil else { return }
                input.wrappedValue = true
            }
            .aomSheet(isPresented: input) {
                EditMouseInputSheet(id: identity(trigger), trigger: trigger, draft: mouse)
            }
        } else {
            Button(input.wrappedValue ? "Hide Input Settings" : "Edit Input") { toggleInput(trigger, input) }
                .help(input.wrappedValue ? "Hide input settings" : "Change the input and its settings")
        }
        if case .keyboardShortcut(let shortcut) = trigger.input {
            Button("Check Keys…") { checkingShortcut = true }
                .help("Compare the keys without running any steps")
                .aomSheet(isPresented: $checkingShortcut) {
                    AutomationShortcutCheck(monitor: appState.keyboardMonitor, expected: shortcut)
                }
        }
    }

    private func sharedInputs(_ peers: [Trigger]) -> some View {
        Menu {
            ForEach(peers) { peer in
                Button(peer.displayName) {
                    searchQuery = ""
                    select(peer.id)
                }
            }
        } label: {
            Label(peers.count == 1 ? "Also used by “\(peers[0].displayName)”" : "Also used by \(peers.count) automations",
                  systemImage: "exclamationmark.triangle")
                .lineLimit(2)
                .foregroundStyle(AOMColor.warningText)
        }
        .menuStyle(.borderlessButton)
        .help("Other enabled automations with this input in the same scope")
    }

    /// Then: the steps in order on one card; Run is in the header, its result here.
    private func doSection(_ trigger: Trigger, rows: [ActionTree.Row]) -> some View {
        let id = identity(trigger)
        let runState = runStates[id] ?? .idle
        let canRun = runState != .running && trigger.canRunEditorSteps
        return VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
            AOMSectionTitle("Then", detail: rows.isEmpty ? nil : (rows.count == 1 ? "1 step" : "\(rows.count) steps"),
                            help: "Steps run from top to bottom. Select a step to edit it.") {
                // 7.0: the same steps as a WHEN → IF → DO recipe (Shortcuts, Hazel).
                if !rows.isEmpty {
                    AOMSegmented("View", selection: $showsRecipe) {
                        Text("Steps").tag(false)
                        Text("Recipe").tag(true)
                    }
                    .labelsHidden()
                    .fixedSize()
                    .help("Recipe: when, if and then on one spine, with branches and the last run")
                }
            }
            if trigger.valueBinding != nil, ContinuousValueBinding.supports(trigger.input) {
                valueBindingNotice(trigger)
            }
            if rows.isEmpty {
                AOMSection {
                    Button { addAction(for: id) } label: {
                        HStack(spacing: AOMSpace.x3) {
                            Image(systemName: "plus.circle.fill")
                                .aomText(AOMFont.title, .tint)
                                .frame(width: Self.choiceBadge)
                                .accessibilityHidden(true)
                            Text("Add Action").font(AOMFont.headline).foregroundStyle(AOMColor.text)
                            Spacer(minLength: AOMSpace.x2)
                            Image(systemName: "chevron.right")
                                .aomText(AOMFont.caption.weight(.semibold), AOMColor.textTertiary)
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, AOMSpace.rowInset)
                        .padding(.vertical, AOMSpace.x2)
                        .frame(minHeight: AOMSize.rowDetail + AOMSpace.x2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(AOMRowButtonStyle(radius: AOMRadius.card))
                    .accessibilityLabel("Add Action")
                }
                recordButton(for: id)
            } else if showsRecipe {
                AOMAutomationRecipeCanvas(
                    triggerName: trigger.input.displayName,
                    triggerSymbol: AOMTriggerGlyph.symbol(name: trigger.input.displayName, category: trigger.input.category),
                    scopeLabel: recipeScope(trigger),
                    conditionChips: recipeConditions(trigger),
                    steps: Self.recipeSteps(trigger.actions, runState: runState),
                    onRun: { if beginEditing(id) != nil { run(id) } },
                    onAddStep: { addAction(for: id) },
                    onRecord: { recordSteps(for: id) },
                    scrolls: false,
                    canRun: canRun && !trigger.actions.isEmpty,
                    runSummary: Self.recipeRunSummary(runState),
                    runProblem: trigger.valueBindingIssue ?? trigger.stepsProblem)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        AutomationStepDropTarget(payload: stepPayload(id, step: row.id), onDrop: { payload, after in
                            dropStep(payload, onto: row.id, after: after, in: id)
                        }) {
                            actionCard(row: row, index: index, total: rows.count, trigger: trigger)
                                .overlay(alignment: .top) {
                                    if index > 0 {
                                        AOMRowDivider(inset: AOMSpace.x2 + CGFloat(min(row.depth, 5)) * AOMSpace.x5,
                                                      trailingInset: AOMSpace.x2)
                                    }
                                }
                        }
                    }
                }
                .padding(AOMSpace.x2)
                .aomCardBackground()
                HStack(spacing: AOMSpace.x2) {
                    Button { addAction(for: id) } label: {
                        Label("Add Action", systemImage: "plus")
                    }
                    .buttonStyle(AOMTintedButtonStyle())
                    .help("Add a step at the end")
                    recordButton(for: id)
                }
            }
        }
    }

    /// Where the recipe runs: everywhere, one app or a group.
    private func recipeScope(_ trigger: Trigger) -> String {
        if let id = trigger.appBundleID, !id.isEmpty {
            return AOMAppDisplayName.name(id)
        }
        if let id = trigger.activationGroupID {
            return appState.currentPreset.activationGroups.first { $0.id == id }?.name ?? "App group"
        }
        return "Every app"
    }

    /// The IF strip: what has to hold before the steps run.
    private func recipeConditions(_ trigger: Trigger) -> [String] {
        var chips: [String] = []
        if let modifiers = trigger.requiredModifiers, modifiers != 0 {
            let flags = NSEvent.ModifierFlags(rawValue: modifiers)
            let keys = [(NSEvent.ModifierFlags.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
                .filter { flags.contains($0.0) }.map(\.1).joined()
            chips.append(keys.isEmpty ? "With modifiers" : "Holding \(keys)")
        }
        if trigger.delayBeforeTriggeringMs > 0 { chips.append("After \(trigger.delayBeforeTriggeringMs) ms") }
        if trigger.pressCount > 1 { chips.append("Pressed twice") }
        if trigger.repeatWhileHeld { chips.append("Repeats while held") }
        if trigger.runsWhenMissed { chips.append("Later if missed") }
        return chips
    }

    /// Pure: the steps as the recipe's cards, every container's steps nested
    /// (7.53.7, A26: Repeat, Cycle and Toggle as well as If and Group, from
    /// the same tree the Steps list uses), numbered in order.
    ///
    /// 7.53.7 (A25): a run reports one result for the whole automation, not
    /// which steps ran — an If runs one list, a failure stops the rest. So
    /// no step claims a result it can't prove: the cards keep their numbers
    /// and the run's result is said once, by `recipeRunSummary`.
    static func recipeSteps(_ actions: [TriggerAction], runState: AOMRunState) -> [AOMRecipeStepViewModel] {
        var counter = 0
        func build(_ list: [TriggerAction]) -> [AOMRecipeStepViewModel] {
            list.map { action in
                counter += 1
                let index = counter
                let type = action.actionType
                let summary = action.parameters.notes?.trimmingCharacters(in: .whitespacesAndNewlines)
                let lists = recipeListTitles(action)
                return AOMRecipeStepViewModel(
                    id: action.id, index: index, title: action.displayName,
                    subtitle: (summary?.isEmpty == false ? summary : nil) ?? (action.isEnabled || action.isRetired ? nil : "Off"),
                    symbol: action.isRetired ? "minus.circle" : type.iconName, isEnabled: action.isEnabled, runStatus: .idle,
                    isBranchContainer: type.canContainChildren,
                    thenChildren: build(action.parameters.children ?? []),
                    elseChildren: build(action.parameters.elseChildren ?? []),
                    thenTitle: lists.then, elseTitle: lists.otherwise)
            }
        }
        return build(actions)
    }

    /// 7.53.7 (A26): what each list of a container means, in its own words.
    static func recipeListTitles(_ action: TriggerAction) -> (then: String, otherwise: String) {
        switch action.actionType {
        case .ifElse: return ("THEN", "OTHERWISE")
        case .toggleOnOff: return ("TURNING ON", "TURNING OFF")
        case .repeatLoop:
            let times = max(0, action.parameters.loopCount ?? 2)
            return ("REPEAT \(times)×", "")
        case .cycleActions: return ("ONE PER RUN, IN TURN", "")
        default: return ("STEPS", "")
        }
    }

    /// 7.53.7 (A25): the whole run's result, the only one there is evidence for.
    static func recipeRunSummary(_ runState: AOMRunState) -> String? {
        switch runState {
        case .idle: return nil
        case .running: return "Running…"
        case .succeeded: return "Last run finished"
        case .failed: return "Last run stopped with an error"
        }
    }

    private func actionCard(row: ActionTree.Row, index: Int, total: Int, trigger: Trigger) -> some View {
        let id = identity(trigger)
        let memory = draft(trigger)
        let inspected = showsStepInspector && memory.inspectedStep.wrappedValue == row.id
        func step(_ action: (Trigger, TriggerAction) -> Void) {
            guard let live = beginEditing(id), let step = ActionTree.rows(live.actions).first(where: { $0.id == row.id }) else { return }
            action(live, step.action)
        }
        func browse(parent: UUID? = nil, alternate: Bool = false, replace: UUID? = nil) {
            step { live, _ in
                appState.selectedTrigger = live
                parentID = parent
                toElse = alternate
                replaceActionID = replace
                appState.showingAddAction = true
            }
        }
        return ActionCardView(
            action: row.action, index: index + 1, depth: row.depth, isElse: row.isElse,
            isExpanded: !showsStepInspector && memory.expandedSteps.wrappedValue.contains(row.id),
            trigger: trigger, keyboardMonitor: appState.keyboardMonitor,
            onRunStep: stepCommand(trigger, row.action),
            onRunToHere: row.depth == 0 && index > 0 ? { runToHere(row.id, in: id) } : nil,
            onToggleExpand: {
                step { _, _ in
                    if showsStepInspector {
                        memory.inspectedStep.wrappedValue = inspected ? nil : row.id
                    } else if memory.expandedSteps.wrappedValue.contains(row.id) {
                        memory.expandedSteps.wrappedValue.remove(row.id)
                    } else {
                        memory.expandedSteps.wrappedValue.insert(row.id)
                    }
                }
            },
            onChangeAction: { browse(replace: row.id) },
            onMoveUp: { reorderSteps(in: id) { AutomationStepOrder.move($0, source: row.id, offset: -1) } },
            onMoveDown: { reorderSteps(in: id) { AutomationStepOrder.move($0, source: row.id, offset: 1) } },
            onDuplicate: { step { appState.duplicateAction(in: $0, action: $1) } },
            onDelete: { step { appState.removeAction(from: $0, action: $1) } },
            onToggleEnable: {
                step { live, action in
                    var changed = action
                    changed.isEnabled.toggle()
                    appState.updateAction(in: live, action: changed)
                }
            },
            onCopy: { step { _, action in ActionClipboard.copied = action } },
            onAddInside: { browse(parent: row.id) },
            onAddElse: { browse(parent: row.id, alternate: true) },
            branch: row.branch,
            onMoveToOtherBranch: { reorderSteps(in: id) { ActionTree.movedToOtherBranch($0, step: row.id) } },
            onMoveOut: { reorderSteps(in: id) { ActionTree.movedOutOfContainer($0, step: row.id) } },
            isInspected: inspected, total: total
        )
    }

    private func stepPayload(_ id: AutomationEditorID, step: UUID) -> String {
        "\(stepDragSession.uuidString):\(id.preset.uuidString):\(id.trigger.uuidString):\(step.uuidString)"
    }

    private func dropStep(_ payload: String, onto target: UUID, after: Bool, in id: AutomationEditorID) -> Bool {
        let parts = payload.split(separator: ":")
        guard parts.count == 4, let source = UUID(uuidString: String(parts[3])),
              payload == stepPayload(id, step: source) else { return false }
        return reorderSteps(in: id) { AutomationStepOrder.move($0, source: source, target: target, after: after) }
    }

    @discardableResult
    private func reorderSteps(in id: AutomationEditorID, move: ([TriggerAction]) -> [TriggerAction]?) -> Bool {
        guard let current = beginEditing(id), let reordered = move(current.actions) else { return false }
        let state = appState
        let original = current.actions
        func apply(_ steps: [TriggerAction], replacing expected: [TriggerAction]) {
            guard var latest = id.latest(in: state.currentPreset), latest.actions == expected else { return }
            latest.actions = steps
            // Do not change another automation's selection while undoing.
            state.currentPreset.updateTrigger(latest)
            if state.selectedTrigger?.id == latest.id { state.selectedTrigger = latest }
            state.save()
        }
        AOMUndo.perform("Reorder Steps", undoManager: undoManager,
                        perform: { apply(reordered, replacing: original) },
                        revert: { apply(original, replacing: reordered) })
        return true
    }

    /// A value-bound trigger drives its value and never runs its steps
    /// (SystemTriggerMonitor / TrackpadMonitor), so the steps say so.
    private func valueBindingNotice(_ trigger: Trigger) -> some View {
        let options = draft(trigger).showsOptions
        return AOMNotice(.info, "Actions don't run while a value binding is on.") {
            Button("Show Binding") { withAnimation(AOMMotion.panel) { options.wrappedValue = true } }
        }
    }

    /// Options: one disclosure row in its own section (e.1 "Advanced"), naming
    /// what is inside for this input; the groups open in the same card.
    private func optionsSection(_ trigger: Trigger) -> some View {
        AOMSection("Options", detail: Self.optionsSummary(trigger),
                   help: "How this automation runs. Only the settings that apply to its input are shown.") {
            TriggerConfigView(trigger: trigger, part: .options).id(trigger.id)
        }
    }

    /// "Execution, modifiers, sensitivity and value binding" for what applies.
    static func optionsSummary(_ trigger: Trigger) -> String {
        let category = trigger.input.category
        var parts = ["Execution"]
        if category == .trackpad { parts += ["modifiers", "sensitivity"] }
        if ContinuousValueBinding.supports(trigger.input) { parts.append("value binding") }
        guard parts.count > 1, let last = parts.popLast() else { return parts.joined() }
        return parts.joined(separator: ", ") + " and " + last
    }

    /// Isolated UI previews can open the editor's input settings, options and
    /// first step (`--aom-preview-editor-open`), so the inner editors can be
    /// reviewed in screenshots.
    private func applyPreviewEditorHook() {
        guard PresetManager.isUIPreview, ProcessInfo.processInfo.arguments.contains("--aom-preview-editor-open"),
              let trigger = selectedTrigger else { return }
        let memory = draft(trigger)
        memory.showsInput.wrappedValue = trigger.input.category != .normalMouse
        memory.showsOptions.wrappedValue = true
        if let first = ActionTree.rows(trigger.actions).first { memory.expandedSteps.wrappedValue = [first.id] }
        // 7.32: `--aom-preview-step-inspector` also inspects that step, so the
        // three-pane layout (D12: list | When→Then | step) shows in snapshots.
        if ProcessInfo.processInfo.arguments.contains("--aom-preview-step-inspector"),
           let first = ActionTree.rows(trigger.actions).first { memory.inspectedStep.wrappedValue = first.id }
    }

    private func seedPreviewAutomations() {
#if DEBUG || AOM_INTERNAL_PREVIEWS
        guard AOMWorkbenchPreviewData.enabled else { return }
        // Workspace may have seeded them already (7.36); the editor still opens.
        AOMWorkbenchPreviewData.seedAutomations(into: appState)
        if ProcessInfo.processInfo.arguments.contains("--aom-preview-automation-filter") {
            selectedDeviceCategory = .keyboard
            selectScope(.all)
            if ProcessInfo.processInfo.arguments.contains("--aom-preview-automation-no-match") {
                searchQuery = "Invoice reminder"
            }
        }
        // 9.27: a folder of the person's own, and three that are being picked.
        if ProcessInfo.processInfo.arguments.contains("--aom-preview-automation-folders") {
            let all = appState.currentPreset.triggers
            appState.setFolders(Dictionary(uniqueKeysWithValues: [1, 4].map { (all[$0].id, "Study") }))
            expandedFolders = ["Study"]
            selection = AOMListSelection(Set([2, 3, 5].map { identity(all[$0]) }), cursor: identity(all[5]))
            selection.startPicking()
            selectionChanged(opens: false)
        }
        // Keep the actual page layout and selection policy in the snapshot.
        // An optional explicit recipe preview gives nested steps coverage too.
        if ProcessInfo.processInfo.arguments.contains("--aom-preview-editor-open"), explicitTrigger == nil,
           let first = appState.currentPreset.triggers.first { select(first.id) }
#endif
    }

    static func runnableStep(_ displayed: TriggerAction, for owner: Trigger, current: Trigger?) -> TriggerAction? {
        guard let current, current == owner, current.canRunEditorSteps,
              displayed.isEnabled, let step = ActionTree.rows(current.actions).first(where: { $0.id == displayed.id }),
              step.action == displayed, ActionTree.problem([step.action]) == nil, ActionTree.missing([step.action]) == nil else { return nil }
        return step.action
    }

    /// Both the expanded row and the step inspector use this command. Check
    /// the preset, current selection, full action tree and rendered step again;
    /// a passive preview remains ineligible for keyboard Run and Delete.
    private func stepCommand(_ trigger: Trigger, _ step: TriggerAction) -> () -> Void {
        let id = identity(trigger)
        return {
            guard !PresetManager.isUIPreview, pageActivity.isActive, runStates[id] != .running else { return }
            guard let live = beginEditing(id),
                  let action = Self.runnableStep(step, for: trigger, current: live) else {
                toast.show("This step changed. Review it before running.")
                return
            }
            appState.applyEdits()
            ActionExecutor.executeActions([action], fromTrackpad: live.input.category == .trackpad, triggerID: live.id)
        }
    }

    /// All Run entry points validate the current preset and the latest saved
    /// actions at execution, never the value captured by an older menu.
    private func run(_ id: AutomationEditorID) {
        guard !PresetManager.isUIPreview, actionable(id) != nil,
              runStates[id] != .running, let trigger = latest(id.trigger, presetID: id.preset),
              trigger.canRunEditorSteps else { return }
        runStates[id] = .running
        let name = trigger.displayName
        appState.applyEdits()
        ActionExecutor.executeActions(trigger.actions, fromTrackpad: trigger.input.category == .trackpad,
                                      triggerID: trigger.id) { ok in
            DispatchQueue.main.async {
                runStates[id] = ok ? .succeeded(Date()) : .failed(Date())
                if !ok, pageActivity.isActive, latest(id.trigger, presetID: id.preset) != nil {
                    // 9.4 (U13): which step, and why.
                    let last = AutomationRuns.shared.runs(of: id.trigger).first.flatMap { $0.isMiss ? nil : $0.line }
                    toast.show("“\(name)” didn't finish. \(last ?? "A step failed or was stopped.")", tone: .danger)
                }
            }
        }
    }

    /// 9.4 (U13): this step and those before it that didn't run well the last
    /// time. A file that was moved isn't moved again to try the step after it.
    /// `reviewed`: the steps as the person saw them; asked again if they changed.
    private func runToHere(_ step: UUID, in id: AutomationEditorID, reviewed: [TriggerAction]? = nil) {
        guard !PresetManager.isUIPreview, runStates[id] != .running, let live = beginEditing(id), live.canRunEditorSteps,
              let index = live.actions.firstIndex(where: { $0.id == step }) else { return }
        guard AutomationRuns.shared.isReady else {
            AutomationRuns.shared.whenReady { runToHere(step, in: id, reviewed: reviewed) }
            return
        }
        let kept = AutomationRuns.shared.stepsToKeep(before: step, in: live.actions, of: live.id)
        let steps = live.actions[...index].filter { !kept.contains($0.id) }
        guard ActionTree.problem(Array(steps)) == nil, ActionTree.missing(Array(steps)) == nil else { return }
        let again = AutomationRuns.shared.stepsToRepeat(before: step, in: live.actions, of: live.id)
        if !again.isEmpty, reviewed != Array(steps) {
            repeating = .init(automation: id, step: step, actions: Array(steps), again: Set(again), keptCount: kept.count)
            return
        }
        runStates[id] = .running
        appState.applyEdits()
        ActionExecutor.executeActions(Array(steps), fromTrackpad: live.input.category == .trackpad, triggerID: live.id, kept: kept) { ok in
            DispatchQueue.main.async { runStates[id] = ok ? .succeeded(Date()) : .failed(Date()) }
        }
    }

    /// 7.25: record clicks, keys, typing and app switches as steps.
    private func recordButton(for id: AutomationEditorID) -> some View {
        Button { recordSteps(for: id) } label: {
            Label("Record Steps", systemImage: "record.circle")
        }
        .buttonStyle(AOMSoftButtonStyle())
        .help("Record clicks, keys, typing and app switches; Esc stops")
    }

    private func recordSteps(for id: AutomationEditorID) {
        guard let live = beginEditing(id) else { return }
        draft(live).area.wrappedValue = .workflow
        do {
            try MacroRecorder.shared.start { [appState] steps in
                if steps.isEmpty {
                    GestureHUD.shared.show(title: "No steps recorded", icon: "record.circle")
                } else if appState.appendActions(steps, to: id) {
                    GestureHUD.shared.show(title: "Recording added", detail: MacroRecording.summary(steps), icon: "record.circle")
                } else {
                    let reason = id.latest(in: appState.currentPreset).map {
                        ActionTree.problem($0.actions + steps) ?? "Check the automation and record again."
                    } ?? "The preset changed or the automation was removed. Select it and record again."
                    GestureHUD.shared.show(title: "Recording not added", detail: reason, icon: "exclamationmark.triangle.fill")
                }
            }
        } catch MacroRecorder.StartError.alreadyRecording {
            GestureHUD.shared.show(title: "Already recording", detail: "Stop the current recording first.", icon: "record.circle")
        } catch {
            GestureHUD.shared.show(title: "Can't record",
                                   detail: "Recording needs Accessibility and Input Monitoring for All of MacOS (System Settings › Privacy & Security).",
                                   icon: "exclamationmark.triangle.fill")
        }
    }

    private func addAction(for id: AutomationEditorID) {
        guard let live = beginEditing(id) else { return }
        draft(live).area.wrappedValue = .workflow
        appState.selectedTrigger = live
        parentID = nil
        toElse = false
        replaceActionID = nil
        appState.showingAddAction = true
    }

    // MARK: - Onboarding (no automations in this scope)

    /// Start from the input the user has in mind, not an introduction or
    /// five equally decorated cards. The toolbar's New command stays where
    /// it will be after the first automation is created.
    private var onboardingView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AOMSpace.x4) {
                VStack(alignment: .leading, spacing: AOMSpace.x1) {
                    Text("Start with an Input").font(AOMFont.pageTitle)
                        .accessibilityAddTraits(.isHeader)
                    Text("Choose what starts the automation. Add what it should do next.")
                        .aomText(AOMFont.body, AOMColor.textGuide)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(TriggerCategory.inputCategories) { category in
                        AutomationInputRow(category: category, title: Self.shortTitle(category)) {
                            presentAddTrigger(category)
                        }
                        if category != TriggerCategory.inputCategories.last { AOMDivider() }
                    }
                }
            }
            .frame(maxWidth: AOMSize.readableWidth, alignment: .leading)
            .padding(AOMSpace.pageMargin)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// One choice for the first automation. Its explanation is short enough to
/// scan as a list and still reads as part of the named action.
private struct AutomationInputRow: View {
    let category: TriggerCategory
    let title: String
    let action: () -> Void

    private var detail: String {
        switch category {
        case .trackpad: return "Taps, swipes, pinches and clicks"
        case .keyboard: return "Shortcuts and key sequences"
        case .normalMouse: return "Buttons on any mouse"
        case .drawings: return "Shapes you draw with the pointer"
        case .otherTriggers: return "Schedules, apps, power and sleep"
        case .all: return ""
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: AOMSpace.x3) {
                Image(systemName: AddTriggerSheet.railSymbol(category))
                    .aomText(AOMFont.body, AOMColor.textSecondary)
                    .frame(width: AOMIcon.identityRow)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    Text(title).font(AOMFont.headline)
                    Text(detail).aomText(AOMFont.callout, AOMColor.textGuide)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: AOMSpace.x2)
                Image(systemName: "chevron.right")
                    .aomText(AOMFont.caption, AOMColor.textSecondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, AOMSpace.x2)
            .padding(.vertical, AOMSpace.x2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(AOMRowButtonStyle())
        .help("New \(title) automation")
        .accessibilityLabel("New \(title) automation")
        .accessibilityHint(detail)
    }
}

/// Briefly highlights a row when its automation fires.
private struct FiredFlash: ViewModifier {
    let triggerID: UUID
    @State private var flashing = false
    /// A hidden page does not flash (read, not observed).
    @Environment(\.aomPageActivity) private var pageActivity
    func body(content: Content) -> some View {
        content
            .background(AOMColor.success.opacity(flashing ? 0.18 : 0), in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
            .onReceive(LiveTouchState.shared.$lastFiredTriggerID.removeDuplicates()) { id in
                let value = pageActivity.isActive && id == triggerID
                if flashing != value { flashing = value }
            }
            .animation(AOMMotion.resolve(.easeOut(duration: 0.3)), value: flashing)
    }
}


/// "N runs today" over the list (6.5): counted once per change of the event
/// log, the day or the listed inputs instead of on every render of the list.
enum AutomationRunsToday {
    struct Membership: Equatable {
        let ids: Set<UUID>
        let names: Set<String>

        init(visible: [Trigger], all: [Trigger]) {
            let visibleIDs = Set(visible.map(\.id))
            ids = visibleIDs
            // Before IDs were recorded an event only named the input. Never
            // credit it to a scope if another possible owner is filtered out.
            var unambiguous = Set(visible.map(\.input.displayName))
            for trigger in all where !visibleIDs.contains(trigger.id) {
                unambiguous.remove(trigger.input.displayName)
            }
            names = unambiguous
        }
    }

    static func count(_ events: [GestureEvent], since start: Date, names: Set<String>,
                      ids: Set<UUID>? = nil, before end: Date = .distantFuture) -> Int {
        events.reduce(into: 0) { count, event in
            guard event.fired, event.timestamp >= start, event.timestamp < end else { return }
            if let id = event.triggerID, let ids {
                if ids.contains(id) { count += 1 }
            } else if names.contains(event.gesture) { count += 1 }
        }
    }

    @MainActor final class Projection {
        private weak var source: GestureStatistics?
        private var cached: (revision: UInt64, day: DateInterval, matches: Membership, count: Int)?

        func read(_ stats: GestureStatistics, matches: Membership, day: DateInterval) -> Int {
            if let cached, source === stats, cached.revision == stats.eventRevision,
               cached.day == day, cached.matches == matches { return cached.count }
            let result = AutomationRunsToday.count(stats.events, since: day.start, names: matches.names,
                                                  ids: matches.ids, before: day.end)
            source = stats
            cached = (stats.eventRevision, day, matches, result)
            return result
        }
    }
}

private struct AutomationRunSummary: View {
    let enabled: Int
    let membership: AutomationRunsToday.Membership
    @State private var projection = AutomationRunsToday.Projection()
    @StateObject private var observation = AOMPageObservation([
        GestureStatistics.shared.firedEventsChanged.eraseToAnyPublisher(),
        NotificationCenter.default.publisher(for: .NSCalendarDayChanged).map { _ in () }.eraseToAnyPublisher(),
        NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange).map { _ in () }.eraseToAnyPublisher()
    ])

    var body: some View {
        let stats = GestureStatistics.shared
        let today = Calendar.current.dateInterval(of: .day, for: Date())
        let runs = today.map { projection.read(stats, matches: membership, day: $0) }
        let enabledLabel = "\(enabled) of \(membership.ids.count) on"
        let activity = runs.map { $0 == 1 ? "1 run today" : "\($0) runs today" }
        HStack(spacing: AOMSpace.x2) {
            Text(enabledLabel)
            Spacer(minLength: 0)
            if let activity { Text(activity) }
        }
        .aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
        .padding(.top, AOMSpace.x2)
        .padding(.horizontal, AOMSpace.rowInset + AOMSpace.x0_5)
        .padding(.bottom, AOMSpace.x1 + AOMSpace.x0_5)
        .accessibilityElement(children: .combine)
        .help("Runs in today’s retained history for the automations shown. Shared inputs without a recorded owner count only when all matching rules are in view.")
        .aomObserving(observation)
    }
}
