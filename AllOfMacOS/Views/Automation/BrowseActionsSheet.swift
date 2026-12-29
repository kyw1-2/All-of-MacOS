import AOMCore
import SwiftUI

/// The one action picker: categories in a sidebar, action names in the list,
/// and the selected action's one-line description plus Add (or Create
/// Automation) at the bottom. It serves the editor (Add Action, Change Action,
/// Add Inside) and the Automation toolbar's Browse Actions….
///
/// Configuration creates a disabled draft when no automation is selected, so
/// opening a feature never executes a destructive or input-producing action in
/// the currently focused app.
///
/// 9.2: it looks into the automations when it adds something, and doesn't
/// follow them: every change anywhere in them drew the whole list again.
struct BrowseActionsSheet: View {
    let appState: AppState
    @Environment(\.dismiss) private var dismiss
    var parentID: UUID? = nil
    var toElse = false
    var replaceActionID: UUID? = nil

    /// "Favorites & Recent" first, then the categories, like BTT's selector.
    private enum Section: Hashable {
        case quick
        case category(ActionCategory)
    }

    private let store: ActionPickerStore
    /// As the store has them; a change shows at once.
    @State private var favorites: [ActionType]
    private let recents: [ActionType]
    @State private var section: Section
    @State private var query = ""
    /// Search every category while typing (on by default, 6.1).
    @State private var searchAll = true
    @State private var selection: ActionType?

    private static let hidden: Set<ActionType> = [.toggleDoNotDisturb]

    init(appState: AppState, parentID: UUID? = nil, toElse: Bool = false, replaceActionID: UUID? = nil) {
        self.appState = appState
        self.parentID = parentID
        self.toElse = toElse
        self.replaceActionID = replaceActionID
        store = ActionPickerStore()
        let favorites = store.favorites
        recents = store.recents
        _favorites = State(initialValue: favorites)
        _section = State(initialValue: favorites.isEmpty && recents.isEmpty ? .category(.windowManagement) : .quick)
    }

    private var title: String {
        if replaceActionID != nil { return "Change Action" }
        if parentID != nil { return "Add Action Inside" }
        return "Browse Actions"
    }

    /// Actions in the current sidebar section, filtered by the search field.
    private var visible: [ActionType] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        func matches(_ type: ActionType) -> Bool {
            words.allSatisfy { type.searchText.localizedStandardContains($0) }
        }
        switch section {
        case .quick:
            if !words.isEmpty { return ActionSearch.results(for: query, in: ActionType.allCases.filter { !Self.hidden.contains($0) }) }
            return favorites + recents.filter { !favorites.contains($0) }
        case .category(let category):
            let types = ActionType.actionsForCategory(category).filter { !Self.hidden.contains($0) }
            if words.isEmpty || !searchAll { return words.isEmpty ? types : types.filter(matches) }
            // 6.1 (Codex review): while typing, every category is searched;
            // the chosen category's matches come first.
            let all = ActionSearch.results(for: query, in: ActionType.allCases.filter { !Self.hidden.contains($0) })
            let inCategory = all.filter { types.contains($0) }
            return inCategory + all.filter { !types.contains($0) }
        }
    }

    private func toggleFavorite(_ type: ActionType) {
        store.toggleFavorite(type)
        favorites = store.favorites
        let shown = visible
        if let selection, !shown.contains(selection) { self.selection = shown.first }
    }

    private func step(_ offset: Int) -> KeyPress.Result {
        // While a Korean syllable is being typed the arrows are the input method's.
        guard (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true,
              let next = Self.neighbour(of: selection, in: visible, by: offset) else { return .ignored }
        selection = next
        return .handled
    }

    /// Pure: the action above or below, the first when none of them is chosen.
    static func neighbour(of type: ActionType?, in list: [ActionType], by offset: Int) -> ActionType? {
        guard let at = type.flatMap({ list.firstIndex(of: $0) }) else { return list.first }
        return list[min(max(at + offset, 0), list.count - 1)]
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            HSplitView {
                sidebar
                actionList(visible)
            }
            .frame(height: AOMEditorSize.actionPicker.height)
            AOMDivider()
            footer
        }
        .frame(width: AOMEditorSize.actionPicker.width)
        .onAppear { selection = visible.first }
        // The query survives a category change (6.1).
        .onChange(of: section) { _, _ in selection = visible.first }
        .onChange(of: query) { _, _ in selection = visible.first }
    }

    private var header: some View {
        VStack(spacing: AOMSpace.x3) {
            HStack {
                Text(title)
                    .aomText(AOMFont.title, AOMColor.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(AOMFont.title.weight(.regular))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(AOMColor.textSecondary)
                        .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close without adding")
                .accessibilityLabel("Close")
            }
            HStack(spacing: AOMSpace.x2) {
                Image(systemName: "magnifyingglass").foregroundStyle(AOMColor.textSecondary).accessibilityHidden(true)
                TextField("Search actions", text: $query)
                    .textFieldStyle(.plain).focusEffectDisabled()
                    // 9.3.1: ↑ and ↓ go through the list while the keys are here, as in
                    // the launcher; Return adds what is chosen.
                    .onKeyPress(.downArrow) { step(1) }
                    .onKeyPress(.upArrow) { step(-1) }
                    .accessibilityLabel("Search actions")
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(AOMColor.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .help("Clear search")
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, AOMSpace.x3)
            .frame(height: AOMSize.rowStandard)
            .background(AOMColor.sunken, in: Capsule())
        }
        .padding(.horizontal, AOMSpace.x5)
        .padding(.top, AOMSpace.x4)
        .padding(.bottom, AOMSpace.x3)
    }

    private var sidebar: some View {
        List(selection: Binding<Section?>(get: { section }, set: { if let value = $0 { section = value } })) {
            Label { Text("Favorites & Recent") } icon: { AOMIconTile("star.fill", tint: .amber, size: AOMIcon.listBadge) }
                .tag(Section.quick)
                .aomRowPlate(section == .quick, tint: .amber)
            ForEach(ActionCategory.allCases) { category in
                Label { Text(category.rawValue) } icon: { AOMIconTile(category.iconName, tint: category.tint, size: AOMIcon.listBadge) }
                    .tag(Section.category(category))
                    .aomRowPlate(section == .category(category), tint: category.tint)
            }
        }
        .listStyle(.sidebar)
        .aomSoftSelection()
        .frame(width: AOMEditorSize.actionPickerSidebar)
    }

    private func actionList(_ visible: [ActionType]) -> some View {
        Group {
            if visible.isEmpty {
                AOMEmptyState(query.isEmpty ? "No Actions" : "No Matches", systemImage: "magnifyingglass", message: "")
            } else {
                ScrollViewReader { proxy in
                    List(selection: Binding<ActionType?>(get: { selection }, set: { selection = $0 })) {
                        ForEach(visible, id: \.self) { type in
                            // 6.1: mark, name and one line on what it does, so the
                            // list answers "which one?" without selecting each.
                            HStack(spacing: AOMSpace.x2 + AOMSpace.x0_5) {
                                AOMIconTile(type.iconName, tint: type.category.tint, size: AOMIcon.launcherTile)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(type.rawValue)
                                        .font(AOMFont.body.weight(.medium))
                                        .lineLimit(1)
                                    Text(type.description)
                                        .aomText(AOMFont.caption, .aomGuide)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                }
                            }
                            .padding(.vertical, 2)
                                .tag(type)
                                .listRowSeparator(.hidden)
                                .aomRowPlate(selection == type)
                                .contextMenu {
                                    Button(favorites.contains(type) ? "Remove from Favorites" : "Add to Favorites") { toggleFavorite(type) }
                                }
                        }
                    }
                    .listStyle(.inset(alternatesRowBackgrounds: false))
                    .aomSoftSelection()
                    .contextMenu(forSelectionType: ActionType.self) { _ in
                        EmptyView()
                    } primaryAction: { types in
                        if let type = types.first { commit(type) }
                    }
                    .accessibilityLabel("Actions")
                    .onChange(of: selection) { _, chosen in
                        if let chosen { proxy.scrollTo(chosen) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: AOMSpace.x3) {
            Text(selection?.description ?? "")
                .aomText(AOMFont.callout, AOMColor.textGuide)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button(commitTitle) {
                if let selection { commit(selection) }
            }
            .keyboardShortcut(.defaultAction).aomPrimaryButton()
            .disabled(selection == nil)
        }
        .padding(.horizontal, AOMSpace.x5)
        .padding(.vertical, AOMSpace.x4)
    }

    /// "Add" with an automation in front, otherwise a draft automation.
    private var commitTitle: String {
        if appState.selectedTrigger == nil { return "Create Automation" }
        return replaceActionID == nil ? "Add" : "Change"
    }

    private func commit(_ type: ActionType) {
        store.recordUse(type)
        guard let trigger = appState.selectedTrigger else {
            appState.createDraft(for: type)
            dismiss()
            return
        }
        if let replaceActionID {
            if let step = ActionTree.rows(trigger.actions).first(where: { $0.id == replaceActionID })?.action, step.actionType != type {
                appState.updateAction(in: trigger, action: step.changed(to: type))
            }
        } else {
            let action = TriggerAction(actionType: type, parameters: type.defaultParameters)
            appState.addAction(to: trigger, action: action, parentID: parentID, toElse: toElse)
        }
        dismiss()
    }
}

extension AppState {
    /// A disabled draft automation that holds `type`, ready to configure.
    @MainActor func createDraft(for type: ActionType) {
        var trigger = Trigger(name: type.rawValue, input: .namedTrigger("draft-" + UUID().uuidString))
        var action = TriggerAction(actionType: type)
        action.parameters = type.defaultParameters
        trigger.actions = [action]
        trigger.isEnabled = false
        selectedActivationGroupID = nil
        selectedAppTarget = .allApps
        selectedTriggerCategory = .all
        addTrigger(trigger)
        selectedAction = action
        selectedMainTab = .gestures
    }
}
