import AOMCore
import AppKit
import SwiftUI

struct FloatingVariableValue: View {
    let name: String
    @State private var value: String?
    var body: some View {
        Text(value ?? "—").font(AOMFont.body).textSelection(.enabled)
            .onAppear { value = WorkflowVariables.value(name) }
            .onReceive(NotificationCenter.default.publisher(for: WorkflowVariables.changed).receive(on: RunLoop.main)) { _ in
                value = WorkflowVariables.value(name)
            }
    }
}

struct FloatingMenuView: View {
    let menu: FloatingMenuDefinition
    let run: (FloatingMenuItem) -> Void
    var body: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AOMSpace.x2), count: min(6, max(1, menu.columns))),
                      spacing: AOMSpace.x2) {
                ForEach(menu.items) { item in
                    switch item.kind {
                    // It shows minutes (9.2, re-review 15-13: it woke every second).
                    case "clock": TimelineView(.everyMinute) { context in
                        VStack(spacing: AOMSpace.x0_5) {
                            Text(item.title).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                            Text(context.date.aomTime).font(AOMFont.metric)
                        }
                        .frame(maxWidth: .infinity, minHeight: AOMSize.rowDetail)
                        .padding(AOMSpace.x2)
                    }
                    case "variable":
                        // 7.27: redrawn when a variable changes, not polled twice a second.
                        VStack(spacing: AOMSpace.x0_5) {
                            Text(item.title).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                            FloatingVariableValue(name: item.variableName)
                        }
                        .frame(maxWidth: .infinity, minHeight: AOMSize.rowDetail)
                        .padding(AOMSpace.x2)
                    case "slider": FloatingValueSlider(item: item)
                    default:
                        let retired = !item.actions.isEmpty && item.actions.allSatisfy(\.isRetired)
                        Button { run(item) } label: {
                            Label(retired ? "No longer in AOM" : item.title, systemImage: item.symbol)
                                .font(AOMFont.body)
                                .frame(maxWidth: .infinity, minHeight: AOMSize.rowDetail - AOMSpace.x1)
                        }
                        .buttonStyle(AOMSoftButtonStyle())
                        .disabled(retired || item.actions.isEmpty)
                        .help(retired ? "No longer in AOM" : item.actions.isEmpty ? "\(item.title) has no actions yet" : item.title)
                    }
                }
            }
            .padding(AOMSpace.x3)
        }
        .frame(minWidth: FloatingMenuMetrics.panelMinWidth, minHeight: FloatingMenuMetrics.panelMinHeight)
    }
}

/// The floating menus editor (design-3.4.0 b.2 list + detail): the menus as
/// a list with + − ⋯, the selected menu as sections (menu, items, JSON),
/// Save with ⌘S, and a warning before an edited menu is left unsaved. JSON
/// stays the explicit import/export surface and is validated before it
/// replaces the draft.
struct FloatingMenuEditor: View {
    @ObservedObject private var store: FloatingMenuStore
    @State private var draft: FloatingMenuDefinition
    @State private var selectedMenuID: UUID?
    @State private var json = ""
    @State private var error = ""
    /// Why the JSON wasn't applied, said beside its buttons (9.3.1): it stood
    /// at the top as "Couldn't save this menu", with a button that saved.
    @State private var jsonError = ""
    @State private var pendingSelection: UUID??
    @Environment(\.undoManager) private var undoManager
    @StateObject private var toast = AOMToastModel()

    init(store: FloatingMenuStore = .shared) {
        self.store = store
        let first = store.menus.first
        _draft = State(initialValue: first ?? FloatingMenuDefinition())
        _selectedMenuID = State(initialValue: first?.id)
    }

    /// The saved copy of the menu being edited, if it has been saved.
    private var stored: FloatingMenuDefinition? { store.menus.first { $0.id == draft.id } }
    private var isEdited: Bool { stored.map { $0 != draft } ?? true }
    /// A new menu nobody has touched yet (its item ids are random, so it is
    /// compared by content).
    private var isPristineNew: Bool {
        stored == nil && draft.name == store.uniqueName(FloatingMenuDefinition().name, excluding: draft.id) && draft.columns == 2 && !draft.staysOpen
            && draft.items.count == 1 && draft.items[0].title == FloatingMenuItem().title && draft.items[0].actions.isEmpty
    }
    /// Leaving it now would lose something.
    private var holdsUnsaved: Bool { isEdited && !isPristineNew }

    var body: some View {
        HStack(spacing: 0) {
            AOMListColumn(rows: {
                List(selection: Binding<UUID?>(get: { selectedMenuID }, set: { select($0) })) {
                    ForEach(store.menus) { menu in
                        VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                            Text(menu.name).font(AOMFont.body).lineLimit(1)
                            Text("\(menu.items.count) item\(menu.items.count == 1 ? "" : "s") · \(Self.placementTitle(menu.placement))")
                                .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide).lineLimit(1)
                        }
                        .padding(.vertical, AOMSpace.x0_5)
                        .tag(menu.id)
                        .listRowSeparator(.hidden)
                        .aomRowPlate(selectedMenuID == menu.id)
                        .contextMenu {
                            Button("Show Menu") { FloatingMenuController.shared.show(menu.id.uuidString) }
                            Button("Duplicate") { duplicate(menu) }
                            Divider()
                            Button("Delete Menu", role: .destructive) { delete(menu) }
                        }
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: false))
                .scrollContentBackground(.hidden)
                .aomSoftSelection()
                .environment(\.defaultMinListRowHeight, AOMSize.listRowDouble)
                .overlay {
                    if store.menus.isEmpty {
                        // 7.40: an invitation with its action, not a grey line.
                        AOMEmptyState("No menus yet", systemImage: "filemenu.and.selection",
                                      message: "A menu of your actions that opens anywhere.") {
                            Button("New Menu") { select(nil, makingNew: true) }
                        }
                    }
                }
            }, footer: {
                AOMAddRemoveBar(addLabel: "New Menu", add: { select(nil, makingNew: true) },
                                removeLabel: "Delete Menu", remove: stored.map { menu in { delete(menu) } }) {
                    if let stored {
                        Button("Duplicate") { duplicate(stored) }
                        Button("Show Menu") { FloatingMenuController.shared.show(stored.id.uuidString) }
                    }
                }
            })
            .frame(width: CGFloat(AOMSize.moduleListIdeal))
            AOMDivider(axis: .vertical)
            detail
                .frame(minWidth: AOMSize.detailMinimum + AOMSpace.x10 * 2, maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(AOMColor.canvas)
        .onAppear {
            FloatingMenuController.shared.draft = FloatingMenuEditorDraft(
                unsaved: { holdsUnsaved ? (draft.name.isEmpty ? "Untitled Menu" : draft.name) : nil },
                save: { save() })
        }
        .aomToast(toast)
        .confirmationDialog("Save changes to “\(draft.name)”?", isPresented: Binding(
            get: { pendingSelection != nil }, set: { if !$0 { pendingSelection = nil } })) {
            Button("Save") {
                let next = pendingSelection ?? nil
                pendingSelection = nil
                if save() { load(next) }
            }
            Button("Don't Save", role: .destructive) {
                let next = pendingSelection ?? nil
                pendingSelection = nil
                load(next)
            }
            Button("Cancel", role: .cancel) { pendingSelection = nil }
        } message: {
            Text("This menu has changes that aren't saved yet.")
        }
    }

    private func delete(_ menu: FloatingMenuDefinition) {
        guard let index = store.menus.firstIndex(where: { $0.id == menu.id }) else { return }
        AOMDelete.now("Delete Menu", said: "Deleted “\(menu.name)”. Automations that show it by name don't find it.",
                      undoManager: undoManager, toast: toast, perform: {
            store.remove(menu.id)
            if selectedMenuID == menu.id { load(store.menus.first?.id) }
        }, revert: {
            guard store.restore(menu, at: index) else { toast.show("Another menu has its name now.", tone: .warning); return }
            // It is back in the list; a draft that isn't saved stays on screen.
            if !holdsUnsaved { load(menu.id) }
        })
    }

    // MARK: Detail

    @ViewBuilder private var detail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x2) {
                    Text(draft.name.isEmpty ? "Untitled Menu" : draft.name)
                        .font(AOMFont.title).foregroundStyle(AOMColor.text).lineLimit(1)
                    if isEdited { AOMStatusPill(stored == nil ? "Not Saved" : "Edited", tone: .neutral) }
                    Spacer(minLength: AOMSpace.x2)
                    Button("Show") { if save() { FloatingMenuController.shared.show(draft.id.uuidString) } }
                        .help("Save and show this menu over the current app")
                    Button("Save") { if save() { toast.show("Saved “\(draft.name)”") } }
                        .aomPrimaryButton()
                        .keyboardShortcut("s", modifiers: .command)
                        .disabled(!isEdited)
                        .help("Save (⌘S)")
                }
                if !error.isEmpty {
                    AOMNotice(.error, "Couldn't save this menu", detail: error) {
                        Button("Try Again") { if save() { toast.show("Saved “\(draft.name)”") } }
                    }
                }
                AOMSection("Menu") {
                    AOMSettingRow("Name") {
                        TextField("Menu name", text: $draft.name).textFieldStyle(.roundedBorder)
                            .frame(maxWidth: AOMRowControlMetrics.fieldWidth)
                    }
                    AOMSettingRow("Columns") {
                        // The row hides control labels, so the value sits beside the stepper.
                        HStack(spacing: AOMSpace.x2) {
                            Text(draft.columns.formatted()).monospacedDigit().foregroundStyle(AOMColor.textGuide)
                            Stepper("Columns", value: $draft.columns, in: 1...6).labelsHidden()
                                .accessibilityValue(draft.columns.formatted())
                        }
                        .fixedSize()
                    }
                    AOMToggleRow("Keep open after an action", isOn: $draft.staysOpen)
                    AOMSettingRow("Placement") {
                        AOMPopUp("Placement", selection: Binding(get: { draft.placement ?? "pointer" }, set: { draft.placement = $0 })) {
                            Text("At the Pointer").tag("pointer"); Text("Display Center").tag("center"); Text("Below the Menu Bar").tag("notch")
                        }
                        .labelsHidden().fixedSize()
                    }
                }
                AOMSection("Items", detail: "\(draft.items.count) of 100", accessory: {
                    Button { draft.items.append(FloatingMenuItem()) } label: { Label("Add Item", systemImage: "plus") }
                        .disabled(draft.items.count >= 100)
                }) {
                    if draft.items.isEmpty {
                        AOMInlineEmpty(symbol: "square.grid.2x2", message: "No items. A menu shows its items as buttons, clocks, values or sliders.",
                                       actionTitle: "Add Item") { draft.items.append(FloatingMenuItem()) }
                    }
                    ForEach($draft.items) { $item in
                        itemRows($item)
                    }
                }
                DisclosureGroup("Menu as JSON (import and export)") {
                    VStack(alignment: .leading, spacing: AOMSpace.x2) {
                        TextEditor(text: $json).font(AOMFont.mono).frame(height: FloatingMenuMetrics.jsonHeight)
                            .scrollContentBackground(.hidden)
                            .background(AOMColor.field, in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
                            .accessibilityLabel("Menu JSON")
                        HStack {
                            Button("Export Draft") {
                                let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                                json = (try? encoder.encode(draft)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
                            }
                            Button("Apply JSON") {
                                do {
                                    jsonError = ""
                                    guard json.utf8.count <= 1_048_576 else { throw FloatingMenuDefinition.MenuError.invalid }
                                    let imported = try JSONDecoder().decode(FloatingMenuDefinition.self, from: Data(json.utf8))
                                    try imported.validate(); draft = imported; error = ""
                                    toast.show("Applied the JSON to the draft; Save keeps it")
                                } catch { jsonError = error.localizedDescription }
                            }
                            .disabled(json.isEmpty)
                            .help(json.isEmpty ? "Paste a menu's JSON, or choose Export Draft first" : "Replace the draft with this JSON; Save keeps it")
                        }
                        if !jsonError.isEmpty {
                            Text(jsonError).font(AOMFont.callout).foregroundStyle(AOMColor.dangerText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.top, AOMSpace.x2)
                }
                .font(AOMFont.body)
            }
            .padding(AOMSpace.pageMargin)
            .frame(maxWidth: AOMSize.readableWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// One item: its kind, title and symbol, then what it does.
    @ViewBuilder private func itemRows(_ item: Binding<FloatingMenuItem>) -> some View {
        let value = item.wrappedValue
        AOMSettingRow(value.title.isEmpty ? "Untitled item" : value.title, symbol: value.kind == "button" ? value.symbol : Self.kindSymbol(value.kind)) {
            HStack(spacing: AOMSpace.x2) {
                AOMPopUp("Kind", selection: item.kind) {
                    Text("Action Button").tag("button"); Text("Clock").tag("clock"); Text("Variable").tag("variable")
                    Text("Slider").tag("slider")
                }
                .labelsHidden().fixedSize()
                .onChange(of: value.kind) { _, kind in
                    if kind == "slider", item.wrappedValue.valueBinding == nil { item.wrappedValue.valueBinding = ContinuousValueBinding() }
                }
                AOMIconButton("trash", label: "Remove Item", role: .destructive) {
                    draft.items.removeAll { $0.id == value.id }
                }
            }
        }
        AOMSettingRow("Title", indent: true) {
            TextField("Item title", text: item.title).textFieldStyle(.roundedBorder).frame(maxWidth: AOMRowControlMetrics.fieldWidth)
        }
        if value.kind == "button" {
            AOMSettingRow("Symbol", indent: true, help: "An SF Symbols name, for example bolt, star or keyboard") {
                HStack(spacing: AOMSpace.x2) {
                    Image(systemName: NSImage(systemSymbolName: value.symbol, accessibilityDescription: nil) == nil ? "questionmark.square.dashed" : value.symbol)
                        .font(AOMFont.body).foregroundStyle(AOMColor.textSecondary)
                        .help(NSImage(systemSymbolName: value.symbol, accessibilityDescription: nil) == nil ? "No symbol has this name" : value.symbol)
                    TextField("SF Symbol", text: item.symbol).textFieldStyle(.roundedBorder).frame(width: AOMRowControlMetrics.fieldWidth * 0.6)
                }
            }
            ForEach(value.actions) { action in
                AOMSettingRow(action.displayName, indent: true) {
                    AOMIconButton("minus.circle", label: "Remove \(action.displayName)") {
                        item.wrappedValue.actions.removeAll { $0.id == action.id }
                    }
                }
                if !action.isRetired {
                    ActionParameterForm(action: action, triggers: ActionExecutor.registeredTriggers) { mutate in
                        if let i = item.wrappedValue.actions.firstIndex(where: { $0.id == action.id }) { mutate(&item.wrappedValue.actions[i]) }
                    }
                    .padding(.horizontal, AOMSpace.rowInset)
                    if !ActionParameterForm.handles(action.actionType) {
                        Text("This action's other settings are edited in the menu's JSON below.")
                            .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                            .padding(.horizontal, AOMSpace.rowInset).padding(.bottom, AOMSpace.x2)
                    }
                }
            }
            AOMSettingRow(value.actions.isEmpty ? "No actions yet" : "Then", indent: true) {
                Menu("Add Action") {
                    ForEach(ActionCategory.allCases) { category in
                        Menu(category.rawValue) {
                            ForEach(ActionType.actionsForCategory(category)) { type in
                                Button(type.rawValue) { item.wrappedValue.actions.append(TriggerAction(actionType: type)) }
                            }
                        }
                    }
                }
                .fixedSize()
            }
        } else if value.kind == "variable" {
            AOMSettingRow("Variable", indent: true) {
                TextField("Variable name", text: item.variableName).textFieldStyle(.roundedBorder).frame(maxWidth: AOMRowControlMetrics.fieldWidth)
            }
        } else if value.kind == "slider" {
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                FloatingSliderBindingFields(binding: item.valueBinding)
            }
            .padding(.horizontal, AOMSpace.rowInset).padding(.vertical, AOMSpace.x2)
        }
    }

    private static func kindSymbol(_ kind: String) -> String {
        switch kind {
        case "clock": return "clock"
        case "variable": return "textformat.abc"
        case "slider": return "slider.horizontal.3"
        default: return "bolt"
        }
    }

    private static func placementTitle(_ placement: String?) -> String {
        switch placement {
        case "center": return "display center"
        case "notch": return "below the menu bar"
        default: return "at the pointer"
        }
    }

    // MARK: Actions

    /// Selecting another menu (or New Menu) asks first when the draft has
    /// unsaved changes, so nothing is dropped without a word.
    private func select(_ id: UUID?, makingNew: Bool = false) {
        guard makingNew || id != selectedMenuID else { return }
        if holdsUnsaved {
            pendingSelection = .some(makingNew ? nil : id)
            return
        }
        load(makingNew ? nil : id)
    }

    private func load(_ id: UUID?) {
        if let id, let menu = store.menus.first(where: { $0.id == id }) {
            draft = menu
            selectedMenuID = id
        } else {
            draft = FloatingMenuDefinition()
            draft.name = store.uniqueName(draft.name)
            selectedMenuID = nil
        }
        error = ""
        jsonError = ""
    }

    private func duplicate(_ menu: FloatingMenuDefinition) {
        var copy = menu
        copy.id = UUID()
        copy.name = store.uniqueName(menu.name + " Copy")
        copy.items = menu.items.map { var item = $0; item.id = UUID(); return item }
        do {
            try store.save(copy)
            toast.show("Duplicated “\(menu.name)”")
            // It asks first when the draft on screen isn't saved (9.3.1).
            select(copy.id)
        } catch { toast.show(error.localizedDescription, tone: .warning) }
    }

    @discardableResult private func save() -> Bool {
        do {
            try store.save(draft)
            selectedMenuID = draft.id
            error = ""
            return true
        } catch { self.error = error.localizedDescription; return false }
    }
}

/// A floating-menu slider bound to a continuous action. It starts at the
/// target's current level and writes through the same rate-limited sink as
/// MIDI and scroll bindings, so dragging never floods the output.
struct FloatingValueSlider: View {
    let item: FloatingMenuItem
    var engine: ContinuousValueEngine = .shared
    @State private var value: Double = 0
    @State private var level: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label(item.title, systemImage: item.symbol).font(AOMFont.caption)
                Spacer()
                Text(level.map { "\(Int(($0 * 100).rounded()))%" } ?? "—").font(AOMFont.caption).monospacedDigit()
            }
            Slider(value: Binding(get: { value }, set: { newValue in
                value = newValue
                guard let binding = item.valueBinding else { return }
                level = engine.drive(binding, input: newValue, from: item.id) ?? level
            }), in: 0...1)
            .disabled(item.valueBinding == nil)
        }
        .padding(8)
        .onAppear(perform: syncWithTarget)
    }

    private func syncWithTarget() {
        guard let binding = item.valueBinding, let target = ContinuousTargetIO.resolve(binding),
              let current = ContinuousTargetIO.currentLevel(target) else { return }
        level = current
        value = binding.input(forOutput: current)
    }
}

/// Editor fields for a slider item: what it drives and how.
struct FloatingSliderBindingFields: View {
    @Binding var binding: ContinuousValueBinding?

    var body: some View {
        AOMPopUp("Drives", selection: field(\.target), ContinuousValueBinding.Target.allCases) { Text($0.title).tag($0) }
        Text((binding ?? ContinuousValueBinding()).target.help).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
        if binding?.target == .appVolume {
            AOMAppField(none: "App in Front", bundleID: field(\.appBundleID))
        }
        HStack {
            Text("Range")
            Slider(value: field(\.outputMinimum), in: 0...1)
            Slider(value: field(\.outputMaximum), in: 0...1)
        }
        AOMPopUp("Curve", selection: field(\.curve), ContinuousValueBinding.Curve.allCases) { Text($0.title).tag($0) }
        Toggle("Invert", isOn: field(\.inverted))
        if let problem = binding?.mappingProblem { Text(problem).font(AOMFont.caption).foregroundStyle(AOMColor.dangerText) }
    }

    private func field<T>(_ keyPath: WritableKeyPath<ContinuousValueBinding, T>) -> Binding<T> {
        Binding(get: { (binding ?? ContinuousValueBinding())[keyPath: keyPath] },
                set: { newValue in
                    var next = binding ?? ContinuousValueBinding()
                    next[keyPath: keyPath] = newValue
                    binding = next
                })
    }
}
