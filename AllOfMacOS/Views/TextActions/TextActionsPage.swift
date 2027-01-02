import AOMCore
import AppKit
import SwiftUI

/// What the Text Actions list shows.
enum TextActionsPageItem: Hashable {
    case bar, excludedApps, clickHints, action(TextActionID)

    /// For `--aom-preview-text-actions-item <bar|excluded|actionID>`.
    init?(previewName: String) {
        switch previewName {
        case "bar": self = .bar
        case "excluded": self = .excludedApps
        case "clickHints": self = .clickHints
        default:
            guard let id = TextActionID(rawValue: previewName) else { return nil }
            self = .action(id)
        }
    }
}

/// The Text Actions page (design-3.4.0 b.2, list + detail): the list holds
/// the bar itself, the excluded apps and every action with its switch, in
/// the bar's order (drag, Move Up and Move Down reorder it; all undoable);
/// the detail edits the selected one, with a live preview of the bar.
struct TextActionsPage: View {
    @ObservedObject private var preferences = TextActionsPreferences.shared
    @AOMStoredWidth("AOMTextActionsListWidth") private var listWidth = AOMSize.moduleListIdeal
    @State private var selection: TextActionsPageItem? = Self.initialSelection()
    @State private var sample: TextActionsPreviewSample = .text
    @State private var readOnlySample = false
    @State private var showsPreview = true
    @State private var actionQuery = ""
    @FocusState private var actionSearchFocused: Bool
    /// 7.36: a sample picked on the stage wins over the one that suits the
    /// selected action, until another item is selected.
    @State private var sampleChosen = false
    @State private var dragScope = UUID()
    @State private var dropTarget: TextActionID?
    @Environment(\.undoManager) private var undoManager

    private var settings: TextActionsSettings { preferences.settings }
    private var previewAvailable: Bool { selection == nil || selection == .bar || selectedAction != nil }
    private var isFiltering: Bool { !actionQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var visibleActions: [TextActionsSettings.Action] {
        settings.actions.filter { Self.matches($0.id, query: actionQuery) }
    }

    static func matches(_ id: TextActionID, query: String) -> Bool {
        let text = "\(id.title) \(id.detail) \(id.rawValue)"
        return query.split(whereSeparator: \.isWhitespace).allSatisfy { text.localizedStandardContains(String($0)) }
    }

    var body: some View {
        // 7.36 (docs/AOM-7.33-Redesign-Spec-KO.md §10): the sample sentence
        // and its floating bar lead the detail, large and always there; the
        // chosen item's settings open under it. The list keeps the actions,
        // their order and the excluded apps.
        AOMListDetail(listWidth: $listWidth, showsInspector: .constant(false), narrowInspector: .inDetail) {
            AOMListColumn(header: { actionSearch }, rows: { list }, footer: { barSettings })
        } detail: {
            // 7.36 (frontend-design: hierarchy): the page's title and band
            // first, the stage right under it — not above the band.
            detail
        } inspector: {
            EmptyView()
        }
        .aomListDetailSelection(selection)
        .aomPageGround()
        .aomPage("Text Actions")
        .aomPageToolbar {
            ToolbarItem(placement: .automatic) {
                Menu {
                    Button("Turn On Every Action") { setAll(on: true) }
                    Button("Restore the Default Actions") { restoreDefaults() }
                } label: {
                    Label("Manage Actions", systemImage: "slider.horizontal.3")
                }
                .help("Enable every action or restore the default action order and choices")
            }
        }
        .task { previewSetup() }
        .aomPageFocusedSceneValue(\.pageFind, AOMPageFind { actionSearchFocused = true })
        .onChange(of: selection) { _, _ in
            sampleChosen = false
            if let id = selectedAction, !Self.matches(id, query: actionQuery) { actionQuery = "" }
        }
        .onChange(of: isFiltering) { _, filtering in
            if filtering { dropTarget = nil }
        }
    }

    private var previewPane: some View {
        let previewSettings = TextActionsStage.preview(settings, editing: selectedAction)
        let effective = sampleChosen ? sample : (selectedAction.map(TextActionsPreviewSample.best(for:)) ?? sample)
        return TextActionsPreviewPane(settings: previewSettings, selectedAction: selectedAction,
                                      actionIsOn: selectedAction.map { settings.isOn($0) } ?? true,
                                      sample: Binding(get: { effective }, set: { sample = $0; sampleChosen = true }),
                                      readOnly: $readOnlySample,
                                      edit: { selection = .action($0) })
    }

    /// The stage for the details that show the bar (the bar and each action).
    private var shownStage: AnyView? {
        showsPreview && previewAvailable ? AnyView(previewPane) : nil
    }

    // MARK: List

    private var actionSearch: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            TextField("Find an action", text: $actionQuery)
                .aomSearchBox($actionQuery)
                .focused($actionSearchFocused)
                .accessibilityLabel("Find a Text Action by name or function")
                .onSubmit {
                    if visibleActions.count == 1 {
                        selection = .action(visibleActions[0].id)
                        actionSearchFocused = false
                    }
                }
            if isFiltering {
                Text("\(visibleActions.count) of \(settings.actions.count) actions · clear search to reorder")
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            actionList
                .onChange(of: selection) { _, item in
                    if let item, case .action = item { proxy.scrollTo(item) }
                }
        }
    }

    /// The two native lists share a selection. A list losing focus or
    /// clearing its old row must never undo the other list’s selection.
    private func listSelection(actions: Bool) -> Binding<TextActionsPageItem?> {
        Binding(get: { (selectedAction != nil) == actions ? selection : nil },
                set: { if let item = $0 { selection = item } })
    }

    private var actionList: some View {
        List(selection: listSelection(actions: true)) {
            // 7.46: the actions are the content, so they lead; the bar's
            // settings, the excluded apps and the click hints are secondary.
            Section("Actions") {
                if visibleActions.isEmpty {
                    AOMInlineEmpty(symbol: "magnifyingglass", message: "No matching actions.",
                                   actionTitle: "Clear Search") { actionQuery = ""; actionSearchFocused = true }
                }
                ForEach(visibleActions) { action in
                    AOMListRow(action.id.title, dimmed: !action.isOn) {
                        AOMToolGlyph(action.id.symbol, active: action.isOn)
                    } trailing: {
                        // 9.5.2: also while the bar is off; the choice is kept for it.
                        Toggle(action.id.title, isOn: switchBinding(action.id))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .accessibilityLabel("Include \(action.id.title) on the Selection Bar")
                            .help(action.isOn ? "Leave \(action.id.title) off the bar" : "Put \(action.id.title) on the bar")
                        if !isFiltering {
                            Image(systemName: "line.3.horizontal")
                                .foregroundStyle(AOMColor.textSecondary)
                                .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                                .contentShape(Rectangle())
                                .draggable("\(dragScope.uuidString):\(action.id.rawValue)")
                                .help("Drag to reorder; Option–Up or Option–Down also moves the selected action")
                                .accessibilityHidden(true)
                        }
                    }
                    .help(Self.rowDetail(action) ?? action.id.detail)
                    .accessibilityHint(action.id.detail)
                    .accessibilityActions {
                        if canMove(action.id, by: -1) {
                            Button("Move \(action.id.title) up") { move(action.id, by: -1) }
                        }
                        if canMove(action.id, by: 1) {
                            Button("Move \(action.id.title) down") { move(action.id, by: 1) }
                        }
                    }
                    .aomDropTarget(dropTarget == action.id, radius: AOMRadius.well)
                    .dropDestination(for: String.self) { values, location in
                        guard !isFiltering, values.count == 1, let payload = values.first else { return false }
                        return drop(payload, at: action.id, after: location.y > AOMSize.rowSingle / 2)
                    } isTargeted: { targeted in
                        if targeted && !isFiltering { dropTarget = action.id }
                        else if dropTarget == action.id { dropTarget = nil }
                    }
                    .tag(TextActionsPageItem.action(action.id))
                    .id(TextActionsPageItem.action(action.id))
                    .listRowSeparator(.hidden)
                    .aomRowPlate(selection == .action(action.id))
                    .contextMenu {
                        Button(action.isOn ? "Turn Off" : "Turn On") { setAction(action.id, isOn: !action.isOn) }
                        Button("Move Up") { move(action.id, by: -1) }.disabled(!canMove(action.id, by: -1))
                        Button("Move Down") { move(action.id, by: 1) }.disabled(!canMove(action.id, by: 1))
                    }
                }
            }
        }
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            guard let offset = Self.reorderStep(press.key, modifiers: press.modifiers),
                  canMoveSelected(by: offset) else { return .ignored }
            moveSelected(by: offset)
            return .handled
        }
        .listStyle(.inset(alternatesRowBackgrounds: false))
        .scrollContentBackground(.hidden)
        .aomSoftSelection()
        .accessibilityLabel("Text Actions")
    }

    /// Arrow keys can carry keypad flags. Don't swallow regular list
    /// navigation or modified shortcuts such as VoiceOver's Control-Option.
    static func reorderStep(_ key: KeyEquivalent, modifiers: EventModifiers) -> Int? {
        guard modifiers.intersection([.command, .option, .control, .shift]) == .option else { return nil }
        if key == .upArrow { return -1 }
        if key == .downArrow { return 1 }
        return nil
    }

    /// Keep the bar controls in reach even with all actions enabled.
    private var barSettings: some View {
        VStack(spacing: 0) {
            footer
            AOMDivider()
            List(selection: listSelection(actions: false)) {
                Section("Bar and Apps") {
                    AOMListRow("Selection Bar", detail: settings.isOn ? "On" : "Off") {
                        AOMToolGlyph("character.cursor.ibeam", active: settings.isOn)
                    }
                    .tag(TextActionsPageItem.bar)
                    .listRowSeparator(.hidden)
                    .aomRowPlate(selection == .bar)
                    AOMListRow("Excluded Apps", detail: settings.excludedApps.isEmpty ? "None"
                                                         : TextActionsExcludedAppsDetail.count(settings.excludedApps.count)) {
                        AOMToolGlyph("hand.raised")
                    }
                    .tag(TextActionsPageItem.excludedApps)
                    .listRowSeparator(.hidden)
                    .aomRowPlate(selection == .excludedApps)
                    ClickHintsListRow()
                        .tag(TextActionsPageItem.clickHints)
                        .listRowSeparator(.hidden)
                        .aomRowPlate(selection == .clickHints)
                        #if DEBUG || AOM_INTERNAL_PREVIEWS
                        .aomPreviewSection("textActions.clickHints", [:])
                        #endif
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: false))
            .scrollContentBackground(.hidden)
            .aomSoftSelection()
            // Three two-line rows, including Click Hints' shortcut. Native
            // section chrome and the list's insets also need room.
            .frame(height: 3 * (AOMSize.rowDetail + 2 * AOMSpace.rowPadding) + AOMSpace.x12)
            .accessibilityLabel("Bar and Apps")
            .aomCoachAnchor("textActions.bar")
        }
    }

    private var footer: some View {
        VStack(spacing: 0) {
            AOMDivider()
            HStack(spacing: AOMSpace.x0_5) {
                AOMIconButton("arrow.up", label: "Move Up") { moveSelected(by: -1) }
                    .disabled(!canMoveSelected(by: -1))
                AOMIconButton("arrow.down", label: "Move Down") { moveSelected(by: 1) }
                    .disabled(!canMoveSelected(by: 1))
                Spacer(minLength: 0)
                if isFiltering {
                    Button("Clear Search") { actionQuery = ""; actionSearchFocused = true }
                        .buttonStyle(AOMSoftButtonStyle())
                } else if selectedAction != nil {
                    Text("Reorder  ⌥↑  ⌥↓")
                        .help("Move the selected action up or down")
                } else {
                    Text(Self.actionCount(enabled: settings.enabledActions.count,
                                          total: settings.actions.count, barOn: settings.isOn))
                        .help(settings.isOn ? "Enabled actions appear when they apply to the selected text."
                              : "The Selection Bar is off. These actions appear once it is on.")
                }
            }
            .aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
            .padding(.trailing, AOMSpace.x2)
            .padding(.horizontal, AOMSpace.x1)
            .padding(.vertical, AOMSpace.x0_5)
        }
    }

    /// The switches can be chosen while the bar is off, but nothing is on
    /// until the Selection Bar itself is on.
    static func actionCount(enabled: Int, total: Int, barOn: Bool) -> String {
        "\(enabled) of \(total) \(barOn ? "on" : "chosen")"
    }

    /// What the action applies to; nothing when the switch beside it already
    /// says all there is (7.33: no "On"/"Off" next to the switch).
    static func rowDetail(_ action: TextActionsSettings.Action) -> String? {
        switch action.id {
        case .cut, .paste: return "In text you can edit"
        case .openLink: return "For web addresses"
        case .newEmail: return "For email addresses"
        case .calculate: return "For sums and amounts"
        case .formatJSON: return "For JSON"
        case .askChatGPT: return "With the ChatGPT app"
        case .lookUp: return "For words"
        default: return nil
        }
    }

    // MARK: Detail

    @ViewBuilder
    private var detail: some View {
        switch selection ?? .bar {
        case .bar:
            TextActionsBarDetail(settings: $preferences.settings, stage: shownStage, showsPreview: $showsPreview)
        case .excludedApps:
            TextActionsExcludedAppsDetail(settings: $preferences.settings)
        case .clickHints:
            ClickHintsDetail()
        case .action(let id):
            TextActionDetail(id: id, settings: $preferences.settings, stage: shownStage, showsPreview: $showsPreview)
                .id(id)
        }
    }

    // MARK: Editing (undoable)

    private func switchBinding(_ id: TextActionID) -> Binding<Bool> {
        Binding(get: { preferences.settings.isOn(id) }, set: { setAction(id, isOn: $0) })
    }

    private func change(_ name: String, _ edit: (inout TextActionsSettings) -> Void) {
        let before = preferences.settings
        var after = before
        edit(&after)
        guard after != before else { return }
        AOMUndo.perform(name, undoManager: undoManager,
                        perform: { preferences.settings = after }, revert: { preferences.settings = before })
    }

    private func setAction(_ id: TextActionID, isOn: Bool) {
        change(isOn ? "Turn On \(id.title)" : "Turn Off \(id.title)") { $0.setAction(id, isOn: isOn) }
    }

    private func setAll(on: Bool) {
        change("Turn On Every Action") { settings in
            for id in TextActionID.allCases { settings.setAction(id, isOn: on) }
        }
    }

    private func restoreDefaults() {
        change("Restore the Default Actions") { $0.actions = TextActionsSettings.defaultActions }
    }

    private func drop(_ payload: String, at target: TextActionID, after: Bool) -> Bool {
        let prefix = dragScope.uuidString + ":"
        guard payload.hasPrefix(prefix), let source = TextActionID(rawValue: String(payload.dropFirst(prefix.count))),
              source != target,
              let from = settings.actions.firstIndex(where: { $0.id == source }),
              let to = settings.actions.firstIndex(where: { $0.id == target }) else { return false }
        change("Move Action") { $0.actions.move(fromOffsets: IndexSet(integer: from), toOffset: to + (after ? 1 : 0)) }
        selection = .action(source)
        return true
    }

    private func canMove(_ id: TextActionID, by offset: Int) -> Bool {
        guard !isFiltering, let index = settings.actions.firstIndex(where: { $0.id == id }) else { return false }
        return settings.actions.indices.contains(index + offset)
    }

    private func move(_ id: TextActionID, by offset: Int) {
        guard canMove(id, by: offset) else { return }
        change("Move Action") { $0.moveAction(id, by: offset) }
    }

    private var selectedAction: TextActionID? {
        if case .action(let id) = selection { return id }
        return nil
    }

    private func canMoveSelected(by offset: Int) -> Bool {
        selectedAction.map { canMove($0, by: offset) } ?? false
    }

    private func moveSelected(by offset: Int) {
        if let id = selectedAction { move(id, by: offset) }
    }

    // MARK: Isolated UI previews

    /// The item the page opens on: Selection Bar, or in an isolated UI
    /// preview the one `--aom-preview-text-actions-item <bar|excluded|actionID>` names.
    static func initialSelection(arguments: [String] = ProcessInfo.processInfo.arguments) -> TextActionsPageItem {
        guard PresetManager.isUIPreview, let index = arguments.firstIndex(of: "--aom-preview-text-actions-item"),
              arguments.indices.contains(index + 1),
              let item = TextActionsPageItem(previewName: arguments[index + 1]) else { return .bar }
        return item
    }

    /// `--aom-preview-text-actions-on` turns the bar on (in memory: previews
    /// never save), `--aom-preview-text-actions-names` shows names and
    /// `--aom-preview-text-actions-bar` also shows the real floating bar.
    private func previewSetup() {
        guard PresetManager.isUIPreview else { return }
        let args = ProcessInfo.processInfo.arguments
        #if DEBUG || AOM_INTERNAL_PREVIEWS
        if args.contains("--aom-preview-text-read-only") { readOnlySample = true }
        #endif
        if args.contains("--aom-preview-sample-data") { preferences.settings.actions = TextActionsSettings.defaultActions }
        if args.contains("--aom-preview-text-actions-on") { preferences.settings.isOn = true }
        if args.contains("--aom-preview-text-actions-names") { preferences.settings.showsNames = true }
        if args.contains("--aom-preview-text-actions-bar") {
            TextActionsController.shared.showPreviewBar(sample: TextActionsPreviewSample.text.text)
        }
    }
}
