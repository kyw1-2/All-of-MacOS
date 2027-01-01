import AOMCore
import AppKit
import SwiftUI

// 7.8 (Codex spec ME-01…03): the editor for AOM's menu bar icon. One editor,
// three ways in — the icon's menu › Edit Menu…, the panel's pencil, and
// Menu Bar › AOM menu. Left: commands to add; middle: the order; right: the
// selected row's name and a preview. Clicking the preview only selects;
// nothing runs until Apply, which saves the whole draft at once.

/// Pure edits of a menu draft (one level of groups), for tests.
enum AOMMenuDraftOps {
    typealias Entry = AOMStatusMenuLayout.Entry

    struct Position: Equatable {
        let id: UUID
        let top: Int
        let child: Int?
    }

    /// Where an entry is: its index at the top, and in a group if it's inside one.
    static func locate(_ id: UUID, in entries: [Entry]) -> Position? {
        for (top, entry) in entries.enumerated() {
            if entry.id == id { return Position(id: id, top: top, child: nil) }
            if let child = entry.children?.firstIndex(where: { $0.id == id }) {
                return Position(id: id, top: top, child: child)
            }
        }
        return nil
    }

    /// Snapshot what the inspector is showing. A delayed Picker getter must
    /// not re-use a position from before Restore Defaults, a move or Cancel.
    struct Inspection: Equatable {
        let entry: Entry
        let parentID: UUID?
    }

    static func inspect(_ id: UUID, in entries: [Entry]) -> Inspection? {
        guard let place = locate(id, in: entries) else { return nil }
        let top = entries[place.top]
        guard let child = place.child else { return Inspection(entry: top, parentID: nil) }
        guard let children = top.children, children.indices.contains(child) else { return nil }
        return Inspection(entry: children[child], parentID: top.id)
    }

    /// Adds after the selection — inside its group when the selection is a
    /// group or in one — or at the end.
    static func insert(_ new: Entry, after selection: UUID?, in entries: [Entry]) -> [Entry] {
        var entries = entries
        guard let selection, let place = locate(selection, in: entries) else { entries.append(new); return entries }
        if new.kind != .group, let child = place.child {
            entries[place.top].children?.insert(new, at: child + 1)
        } else if new.kind != .group, entries[place.top].kind == .group {
            entries[place.top].children = (entries[place.top].children ?? []) + [new]
        } else {
            entries.insert(new, at: place.top + 1)
        }
        return entries
    }

    static func remove(_ id: UUID, from entries: [Entry]) -> [Entry] {
        var entries = entries
        guard let place = locate(id, in: entries) else { return entries }
        if let child = place.child { entries[place.top].children?.remove(at: child) } else { entries.remove(at: place.top) }
        return entries
    }

    /// Disabled buttons and the edit itself use the same sibling bounds.
    private static func destination(_ id: UUID?, by offset: Int, in entries: [Entry])
        -> (top: Int, child: Int?, destination: Int)? {
        guard let id, let place = locate(id, in: entries) else { return nil }
        let count = place.child == nil ? entries.count : (entries[place.top].children?.count ?? 0)
        let (target, overflow) = (place.child ?? place.top).addingReportingOverflow(offset)
        guard !overflow, offset != 0, (0..<count).contains(target) else { return nil }
        return (place.top, place.child, target)
    }

    static func canMove(_ id: UUID?, by offset: Int, in entries: [Entry]) -> Bool {
        destination(id, by: offset, in: entries) != nil
    }

    static func move(_ id: UUID, by offset: Int, in entries: [Entry]) -> [Entry] {
        var entries = entries
        guard let place = destination(id, by: offset, in: entries) else { return entries }
        if let child = place.child {
            entries[place.top].children?.swapAt(child, place.destination)
        } else {
            entries.swapAt(place.top, place.destination)
        }
        return entries
    }

    /// Into a group (at its end), or out to the top level after its group (nil).
    static func regroup(_ id: UUID, into group: UUID?, in entries: [Entry]) -> [Entry] {
        guard let source = inspect(id, in: entries), source.entry.kind != .group,
              source.parentID != group else { return entries }
        var out = remove(id, from: entries)
        if let group {
            guard let index = out.firstIndex(where: { $0.id == group && $0.kind == .group }) else { return entries }
            out[index].children = (out[index].children ?? []) + [source.entry]
        } else {
            guard let parent = out.firstIndex(where: { $0.id == source.parentID }) else { return entries }
            out.insert(source.entry, at: parent + 1)
        }
        return out
    }

    static func rename(_ id: UUID, to title: String, in entries: [Entry]) -> [Entry] {
        var entries = entries
        guard let place = locate(id, in: entries) else { return entries }
        let value = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if let child = place.child { entries[place.top].children?[child].title = value.isEmpty ? nil : value }
        else { entries[place.top].title = value.isEmpty ? nil : value }
        return entries
    }
}

/// Changes only the panel draft, never a live module or the workspace.
enum AOMPanelDraftOps {
    static func including(_ id: String, _ included: Bool, in draft: [String]?, restoring index: Int? = nil) -> [String]? {
        guard var draft else { return nil }
        if included, !draft.contains(id) {
            draft.insert(id, at: min(draft.count, max(0, index ?? draft.count)))
        } else if !included {
            draft.removeAll { $0 == id }
        }
        return draft
    }

    static func dragValue(_ id: String, editor: UUID) -> String { "aom-panel:\(editor.uuidString):\(id)" }

    static func reorder(_ payload: [String], editor: UUID, onto target: String, in draft: [String]?) -> (id: String, order: [String])? {
        guard var draft, payload.count == 1, let value = payload.first,
              let source = draft.first(where: { dragValue($0, editor: editor) == value }),
              source != target, let from = draft.firstIndex(of: source), let to = draft.firstIndex(of: target),
              from == draft.lastIndex(of: source), to == draft.lastIndex(of: target) else { return nil }
        draft.remove(at: from)
        draft.insert(source, at: to)
        return (source, draft)
    }
}

/// Index commands only when the catalog changes, not for every order edit.
/// A category match keeps the entire group and its original order.
struct AOMMenuEditorLibrary {
    struct Section: Identifiable {
        let id: String
        var commands: [AOMMenuCommand]
    }

    let sections: [Section]
    let index: [String: AOMMenuCommand]

    init(_ commands: [AOMMenuCommand] = []) {
        var groups: [Section] = []
        var offsets: [String: Int] = [:]
        var byID: [String: AOMMenuCommand] = [:]
        for command in commands where byID[command.id] == nil {
            byID[command.id] = command
            if let offset = offsets[command.category] {
                groups[offset].commands.append(command)
            } else {
                offsets[command.category] = groups.count
                groups.append(Section(id: command.category, commands: [command]))
            }
        }
        sections = groups
        index = byID
    }

    func matching(_ search: String) -> [Section] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return sections }
        return HangulLayoutConverter.found(query) { query in
            sections.compactMap { group in
                if group.id.localizedStandardContains(query) || KoreanWords.have(AOMMenuCommandCatalog.korean(category: group.id), query) { return group }
                let found = group.commands.filter {
                    $0.title.localizedStandardContains(query) || KoreanWords.have("\($0.title), \(AOMMenuCommandCatalog.korean[$0.id] ?? "")", query)
                }
                return found.isEmpty ? nil : Section(id: group.id, commands: found)
            }
        }
    }
}

/// Opens the editor in a window of its own (from the icon's menu or panel).
@MainActor
enum AOMMenuEditorNavigation {
    private static var window: NSWindow?
    private static var closing: NSObjectProtocol?

    static let selectTarget = Notification.Name("AOMMenuEditorSelectTarget")

    static func open(target: AOMMenuEditorView.Target = .menu) {
        // 9.3.1: in the Dock it isn't visible either, and a second editor opened
        // beside the one with the changes.
        if let window {
            // Switch only the editor pane, never reload an unapplied draft.
            NotificationCenter.default.post(name: selectTarget, object: target.rawValue)
            if window.isMiniaturized { window.deminiaturize(nil) }
            AOMOverlayActivation.present(window)
            return
        }
        let host = NSHostingController(rootView: AOMMenuEditorView(inWindow: true, target: target)
            .aomButtonDefaults()
            .padding(16)
            .frame(minWidth: 900, minHeight: 560))
        let window = NSWindow(contentViewController: host)
        window.title = "Edit AOM Menu"
        window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 960, height: 600))
        window.center()
        self.window = window
        closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
            MainActor.assumeIsolated { Self.letGo() }
        }
        AOMOverlayActivation.present(window)
    }

    /// 9.2: a closed editor stayed in memory with all its views.
    private static func letGo() {
        if let closing { NotificationCenter.default.removeObserver(closing) }
        closing = nil
        let closed = window
        window = nil
        // Once AppKit is done closing it.
        DispatchQueue.main.async { closed?.contentViewController = nil }
    }
}

private enum AOMMenuEditorField: Hashable { case search, title }

struct AOMMenuEditorView: View {
    var inWindow: Bool
    @ObservedObject private var store = AOMStatusMenuStore.shared
    @ObservedObject private var aliases = AOMMenuBarAliasStore.shared
    @ObservedObject private var workspace = AOMWorkspaceLayout.shared
    @Environment(\.controlActiveState) private var windowState

    enum Target: String, CaseIterable, Identifiable {
        case menu, panel
        var title: String { self == .menu ? "Right-click menu" : "Click panel" }
    }

    init(inWindow: Bool, target: Target = .menu) {
        self.inWindow = inWindow
#if DEBUG || AOM_INTERNAL_PREVIEWS
        _target = State(initialValue: inWindow && Self.showsContextDraftFixture ? .menu : target)
#else
        _target = State(initialValue: target)
#endif
    }

#if DEBUG || AOM_INTERNAL_PREVIEWS
    static var showsPanelDraftFixture: Bool {
        PresetManager.isUIPreview && ProcessInfo.processInfo.arguments.contains("--aom-preview-menu-editor")
    }

    /// Reuse the isolated, non-saving editor window and all its controls.
    private static var showsContextDraftFixture: Bool {
        showsPanelDraftFixture && ProcessInfo.processInfo.arguments.contains("--aom-preview-menu-context-draft")
    }
#endif

    @State private var target: Target
    @State private var previewRunning = false
    @FocusState private var field: AOMMenuEditorField?
    @State private var draft = AOMStatusMenuLayout()
    @State private var baseRevision = -1
    @State private var restoringDefaults = false
    @State private var selection: UUID?
    @State private var panelSelection: String?
    @State private var panelEditorID = UUID()
    @State private var panelDropTarget: String?
    @State private var hiddenPanelPositions: [String: Int] = [:]
    @State private var search = ""
    @State private var message: String?
    /// The first menu (ME-03), made once per load so its rows keep their ids.
    @State private var starter: [AOMStatusMenuLayout.Entry] = []

    /// Read once per load (and when a menu bar item is renamed), not per row.
    @State private var library = AOMMenuEditorLibrary()
    private var index: [String: AOMMenuCommand] { library.index }

    private var menuEntries: [AOMStatusMenuLayout.Entry] {
        draft.menu ?? starter
    }

    private var followsWorkspace: Bool { draft.panel == nil }

    private var panelIDs: [String] {
        if let custom = draft.panel { return custom }
        return AOMStatusMenuStore.resolvedIDs(custom: nil, workspace: workspace.visibleQuickActions.map(\.layoutID))
    }

    /// What Apply would save differs from what is saved.
    private var isDirty: Bool {
        guard baseRevision >= 0 else { return false }
        var saved = store.layout
        saved.revision = 0
        var mine = draft
        mine.revision = 0
        return saved != mine
    }

    var body: some View {
        let plan = target == .panel ? previewPlan : nil
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            HStack(spacing: AOMSpace.x3) {
                AOMSegmented("Edit", selection: $target, Target.allCases) { Text($0.title).tag($0) }
                    .labelsHidden()
                    .fixedSize()
                if store.layout.revision != baseRevision, baseRevision >= 0 {
                    Spacer()
                    Label("Changed in another editor", systemImage: "exclamationmark.triangle")
                        .aomText(AOMFont.callout, AOMColor.warningText)
                    Button("Reload") { load() }.controlSize(.small)
                } else {
                    Text(target == .menu
                        ? "Right-click or ⌥-click the AOM icon. System commands stay at the end."
                        : "Quick actions fill one row. Find the rest in Search. Previewing never runs a command.")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Divider()
            HStack(alignment: .top, spacing: AOMSpace.x4) {
                commandList
                    .frame(width: 244)
                Group {
                    if let plan { panelOrder(plan) } else { menuOrder }
                }
                .frame(minWidth: 260, maxWidth: .infinity)
                inspector(plan)
                    .frame(width: 274)
            }
            // In the page (itself a scroll view) the columns get a height of
            // their own and scroll inside it; the window lets them grow.
            .frame(minHeight: 330, idealHeight: 420, maxHeight: inWindow ? .infinity : 420)
            footer
        }
        .onAppear { if baseRevision < 0 { load() } }
        .focusedSceneValue(\.pageFind, AOMPageFind { field = .search })
        // 9.3.1: once the names have changed. Told of a change as it began, the
        // list was made with the names from before it.
        .onChange(of: aliases.aliases) { loadCatalog() }
        .onReceive(NotificationCenter.default.publisher(for: AOMMenuEditorNavigation.selectTarget)) { request in
            guard inWindow, let name = request.object as? String, let next = Target(rawValue: name) else { return }
            target = next
        }
    }

    // MARK: Columns

    private var commandList: some View {
        let groups = library.matching(search)
        let included: Set<String> = target == .panel ? Set(panelIDs) : []
        return VStack(alignment: .leading, spacing: AOMSpace.x2) {
            columnTitle("Commands")
            TextField("Find a command", text: $search)
                .textFieldStyle(.roundedBorder)
                .focused($field, equals: .search)
                .onSubmit { field = nil }
                .onExitCommand { search = "" }
                .accessibilityLabel("Search commands")
            ScrollView {
                LazyVStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    if groups.isEmpty && !search.isEmpty {
                        AOMEmptyState.noResults(for: search) { search = "" }
                    }
                    ForEach(groups) { group in
                        Text(group.id)
                            .aomText(AOMFont.caption.weight(.semibold), AOMColor.textGuide)
                            .padding(.top, AOMSpace.x2)
                            .padding(.horizontal, AOMSpace.x2)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(group.commands) { command in
                            commandRow(command, included: included.contains(command.id))
                        }
                    }
                    if aliases.aliases.isEmpty && search.isEmpty {
                        Text("Name an icon in Menu Bar › By App to add it here.")
                            .aomText(AOMFont.caption, AOMColor.textGuide)
                            .padding(AOMSpace.x2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxHeight: .infinity)
            .background(AOMColor.sunken.opacity(0.5), in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
        }
    }

    private func columnTitle(_ text: String) -> some View {
        Text(text)
            .aomText(AOMFont.headline, AOMColor.text)
            .accessibilityAddTraits(.isHeader)
    }

    /// A command already in the panel is a direct link to its position.
    /// Selecting an existing one works even while following Workspace.
    private func commandRow(_ command: AOMMenuCommand, included: Bool) -> some View {
        let locked = target == .panel && followsWorkspace && !included
        let action = included ? "Select \(command.title)" : "Add \(command.title)"
        return HStack(spacing: AOMSpace.x2) {
            Image(systemName: command.symbol)
                .frame(width: AOMIcon.row)
                .foregroundStyle(AOMColor.textGuide)
                .accessibilityHidden(true)
            Text(command.title).lineLimit(1).help(command.title)
            Spacer(minLength: AOMSpace.x1)
            Button { choose(command) } label: {
                Label(action, systemImage: included ? "checkmark.circle" : "plus.circle")
                    .labelStyle(.iconOnly)
                    .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(locked)
            .help(locked ? "Turn off Follow Today to add actions" : action)
        }
        .padding(.horizontal, AOMSpace.x2)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { choose(command) }
    }

    private var menuOrder: some View {
        let position = selection.flatMap { AOMMenuDraftOps.locate($0, in: menuEntries) }
        return VStack(alignment: .leading, spacing: AOMSpace.x2) {
            columnTitle("Menu order")
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                        ForEach(menuEntries) { entry in
                            orderRow(entry, indent: false)
                            if entry.kind == .group {
                                ForEach(entry.children ?? []) { child in orderRow(child, indent: true) }
                            }
                        }
                        if menuEntries.isEmpty {
                            Text("Add a command on the left. All Commands, Edit Menu and Quit always remain.")
                                .aomText(AOMFont.callout, AOMColor.textGuide).padding(AOMSpace.x2)
                        }
                    }
                    .padding(AOMSpace.x1)
                }
                .onChange(of: position) { _, next in
                    if let next { proxy.scrollTo(next.id) }
                }
            }
            .frame(maxHeight: .infinity)
            .background(AOMColor.sunken.opacity(0.5), in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
            menuDraftControls(position)
        }
    }

    private func menuDraftControls(_ position: AOMMenuDraftOps.Position?) -> some View {
        let earlier = AOMMenuDraftOps.canMove(selection, by: -1, in: menuEntries)
        let later = AOMMenuDraftOps.canMove(selection, by: 1, in: menuEntries)
        return HStack(spacing: AOMSpace.x2) {
            Button { insert(.group("New Group")) } label: { Label("Group", systemImage: "folder.badge.plus") }
            Button { insert(.separator) } label: { Label("Separator", systemImage: "minus") }
            Spacer()
            Button { move(-1) } label: { Label("Move up", systemImage: "arrow.up").labelStyle(.iconOnly) }
                .disabled(!earlier).help("Move up")
            Button { move(1) } label: { Label("Move down", systemImage: "arrow.down").labelStyle(.iconOnly) }
                .disabled(!later).help("Move down")
            Button(role: .destructive) { removeSelected() } label: {
                Label("Remove from menu", systemImage: "trash").labelStyle(.iconOnly)
            }
            .disabled(position == nil).help("Remove from menu")
        }
        .controlSize(.small)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("menu.editor.context.selection", [
            "selected": previewCommand(position), "inGroup": position?.child != nil,
            "canMoveUp": earlier, "canMoveDown": later, "draftOnly": store.layout.menu != draft.menu
        ])
#endif
    }

#if DEBUG || AOM_INTERNAL_PREVIEWS
    private func previewCommand(_ position: AOMMenuDraftOps.Position?) -> String {
        guard Self.showsContextDraftFixture, let position else { return "" }
        let top = menuEntries[position.top]
        if let child = position.child { return top.children?[child].command ?? "" }
        return top.command ?? ""
    }
#endif

    private func orderRow(_ entry: AOMStatusMenuLayout.Entry, indent: Bool) -> some View {
        let selected = selection == entry.id
        return HStack(spacing: 8) {
            switch entry.kind {
            case .separator:
                Rectangle().fill(AOMColor.hairline).frame(height: 1).frame(maxWidth: .infinity)
                Text("Separator").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            case .group:
                Image(systemName: "folder").frame(width: 18)
                Text(entry.title ?? "Group").fontWeight(.medium)
                Text("\(entry.children?.count ?? 0)").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                Spacer()
            case .command:
                let command = entry.command.flatMap { index[$0] }
                Image(systemName: command?.symbol ?? "questionmark.circle").frame(width: 18)
                    .foregroundStyle(command == nil ? AOMColor.warningText : AOMColor.textSecondary)
                Text(entry.title ?? command?.title ?? "Missing command").lineLimit(1)
                    .foregroundStyle(command == nil ? AOMColor.textGuide : AOMColor.text)
                if entry.title != nil, let command { Text(command.title).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide).lineLimit(1) }
                Spacer()
            }
        }
        .padding(.vertical, 5).padding(.horizontal, 8)
        .padding(.leading, indent ? 22 : 0)
        .background(selectionFill(selected), in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
        .accessibilityElement(children: .combine)
        .aomTapTarget(cornerRadius: AOMRadius.control, isSelected: selected) { selection = entry.id }
        .id(entry.id)
    }

    private func selectionFill(_ selected: Bool) -> Color {
        let active = windowState != .inactive
        return selected ? AOMColor.selectionFill(active: active).opacity(active ? AOMDim.wash : AOMDim.behind) : .clear
    }

    private var previewPlan: AOMPanelPreviewPlan {
        AOMPanelPreviewPlan(ids: panelIDs.filter { index[$0] != nil }, columns: draft.effectivePanelColumns,
                            running: previewRunning)
    }

    private func panelOrder(_ plan: AOMPanelPreviewPlan) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            columnTitle("Panel order")
            Toggle("Follow Today", isOn: Binding(get: { followsWorkspace }, set: { on in
                let ids = panelIDs
                let columns = draft.effectivePanelColumns
                draft.panel = on ? nil : ids
                if !on { draft.panelPerRow = columns }
                resetPanelDrag()
                hiddenPanelPositions = [:]
                panelSelection = nil
            }))
            HStack {
                Text("Actions per row").aomText(AOMFont.callout, AOMColor.textGuide)
                AOMSegmented("Actions per row", selection: Binding(get: { AOMPanelCommands.columns(draft.effectivePanelColumns) },
                                                      set: { draft.panelPerRow = $0 })) {
                    ForEach(3...4, id: \.self) { Text("\($0)").tag($0) }
                }
                .labelsHidden().fixedSize().disabled(followsWorkspace)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    panelRows(plan)
                }
                .onChange(of: panelSelection) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
            .frame(maxHeight: .infinity)
            .background(AOMColor.sunken.opacity(0.5), in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
            if followsWorkspace {
                Text("Turn off Follow Today to edit this order.")
                    .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            }
        }
    }

    private func panelRows(_ plan: AOMPanelPreviewPlan) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(panelIDs, id: \.self) { id in
                let command = index[id]
                HStack(spacing: 8) {
                    Image(systemName: command?.symbol ?? "questionmark.circle").frame(width: 18).foregroundStyle(AOMColor.textSecondary)
                    Text(command?.title ?? id).lineLimit(1)
                    Spacer()
                    Text(plan.location(of: id))
                        .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                }
                .padding(.vertical, 5).padding(.horizontal, 8)
                .background(selectionFill(panelSelection == id),
                            in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
                .accessibilityElement(children: .combine)
                .aomTapTarget(cornerRadius: AOMRadius.control, isSelected: panelSelection == id) { panelSelection = id }
                .id(id)
            }
        }
        .padding(4)
    }

    private func inspector(_ plan: AOMPanelPreviewPlan?) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            if let plan {
                columnTitle("Panel preview")
                panelPreview(plan)
            } else {
                columnTitle("Selection")
                if let id = selection, let inspected = AOMMenuDraftOps.inspect(id, in: menuEntries) {
                    let entry = inspected.entry
                    if entry.kind == .separator {
                        Text("A line between items").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    } else {
                        AOMMenuTitleField(placeholder: entry.kind == .group ? "Group name" : (entry.command.flatMap { index[$0]?.title } ?? "Name"),
                                          title: entry.title ?? "", field: $field) { value in
                            guard target == .menu, selection == id else { return }
                            edit { AOMMenuDraftOps.rename(id, to: value, in: $0) }
                        }
                        .id(id)
                        if entry.kind == .command {
                            let groups = menuEntries.filter { $0.kind == .group }
                            AOMPopUp("In group", selection: Binding(get: { inspected.parentID }, set: { group in
                                guard target == .menu, selection == id,
                                      let current = AOMMenuDraftOps.inspect(id, in: menuEntries),
                                      current.parentID == inspected.parentID else { return }
                                edit { AOMMenuDraftOps.regroup(id, into: group, in: $0) }
                            })) {
                                Text("None").tag(UUID?.none)
                                ForEach(groups) { group in Text(group.title ?? "Group").tag(UUID?.some(group.id)) }
                            }
                            .disabled(groups.isEmpty)
                        }
                    }
                } else {
                    Text("Select a row to rename it or put it in a group.").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Divider().padding(.vertical, 4)
                columnTitle("Menu preview")
                ScrollView { menuPreview }
            }
            Spacer(minLength: 0)
        }
    }

    /// The menu as it will be drawn; a click selects the row it came from.
    private var menuPreview: some View {
        let shown = AOMStatusMenuLayout.normalized(menuEntries, known: Set(index.keys))
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(shown) { entry in
                switch entry.kind {
                case .separator: Divider().padding(.vertical, 3)
                case .group:
                    previewLine(entry.title ?? "Group", symbol: "folder", trailing: "chevron.right")
                        .aomTapTarget(isSelected: selection == entry.id) { selection = entry.id }
                case .command:
                    let command = entry.command.flatMap { index[$0] }
                    previewLine(entry.title ?? command?.title ?? "", symbol: command?.symbol ?? "circle", trailing: nil)
                        .aomTapTarget(isSelected: selection == entry.id) { selection = entry.id }
                }
            }
            if !shown.isEmpty { Divider().padding(.vertical, 3) }
            previewLine("All Commands", symbol: "ellipsis.circle", trailing: "chevron.right").opacity(0.6)
            previewLine("Edit Menu…", symbol: "slider.horizontal.below.rectangle", trailing: nil).opacity(0.6)
            Divider().padding(.vertical, 3)
            previewLine("Quit All of MacOS", symbol: "power", trailing: nil).opacity(0.6)
        }
        .padding(6)
        .background(AOMColor.overlaySurface, in: RoundedRectangle(cornerRadius: AOMRadius.control + 2, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: AOMRadius.control + 2, style: .continuous).strokeBorder(AOMColor.hairline, lineWidth: 0.5))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Menu preview")
    }

    private func previewLine(_ title: String, symbol: String, trailing: String?) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(AOMFont.caption).frame(width: 16)
            Text(title).font(AOMFont.callout).lineLimit(1)
            Spacer(minLength: 0)
            if let trailing { Image(systemName: trailing).font(AOMFont.badge.weight(.semibold)).foregroundStyle(AOMColor.textTertiary) }
        }
        .padding(.vertical, 3).padding(.horizontal, 4)
        .contentShape(Rectangle())
    }

    /// An interactive draft of the keys under the Tools page's tiles, not
    /// another menu. A command a tile already is, or that runs now with a row
    /// of its own, takes no place.
    private func panelPreview(_ plan: AOMPanelPreviewPlan) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            AOMSegmented("Preview state", selection: $previewRunning) {
                Text("Idle").tag(false)
                Text("Keep Awake").tag(true)
            }
            .labelsHidden()
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                if previewRunning {
                    Label("Keep Awake · In session", systemImage: "cup.and.saucer")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AOMSpace.x1),
                                         count: plan.columns), spacing: AOMSpace.x1) {
                    ForEach(plan.ids, id: \.self) { id in
                        if let command = index[id] { panelDraftCard(command) }
                    }
                }
            }
            .padding(AOMSpace.x2)
            .background(AOMColor.sunken, in: RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous))
            if let note = plan.note { Text(note).aomText(AOMFont.caption, AOMColor.textGuide) }
            Divider().padding(.vertical, AOMSpace.x1)
            if let id = panelSelection, let command = index[id] {
                panelDraftControls(command)
            } else {
                Text("Select an action to edit its placement in this draft.")
                    .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func panelDraftCard(_ command: AOMMenuCommand) -> some View {
        let id = command.id
        return VStack(spacing: 0) {
            Button { panelSelection = id } label: {
                previewCell(AOMMenuBarPanel.shortTitle(command), symbol: command.symbol, selected: id == panelSelection)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Select \(command.title)")
            .accessibilityAddTraits(id == panelSelection ? .isSelected : [])
            .help(command.title)
            if !followsWorkspace {
                Image(systemName: "line.3.horizontal")
                    .aomText(AOMFont.caption, AOMColor.textGuide)
                    .frame(maxWidth: .infinity, minHeight: AOMSpace.x5)
                    .contentShape(Rectangle())
                    .draggable(AOMPanelDraftOps.dragValue(id, editor: panelEditorID))
                    .help("Drag to reorder \(command.title)")
                    .accessibilityHidden(true) // The selected action has Move buttons.
#if DEBUG || AOM_INTERNAL_PREVIEWS
                    .aomPreviewSection("menu.editor.panel.drag." + id, ["command": id])
#endif
            }
        }
        .aomDropTarget(panelDropTarget == id && !followsWorkspace, radius: AOMRadius.control)
        .dropDestination(for: String.self) { items, _ in
            guard let change = AOMPanelDraftOps.reorder(items, editor: panelEditorID, onto: id, in: draft.panel) else { return false }
            draft.panel = change.order
            panelSelection = change.id
            return true
        } isTargeted: { inside in
            panelDropTarget = inside ? id : (panelDropTarget == id ? nil : panelDropTarget)
        }
    }

    /// This changes the draft's list, not whether the feature runs. Keep an
    /// unpinned selection here so the same switch can put it back.
    private func panelDraftControls(_ command: AOMMenuCommand) -> some View {
        let id = command.id
        let list = panelIDs
        return VStack(alignment: .leading, spacing: AOMSpace.x1) {
            Text(command.title).font(AOMFont.callout.weight(.semibold))
                .lineLimit(2).accessibilityAddTraits(.isHeader)
            Toggle("Include in quick actions", isOn: Binding(get: { panelIDs.contains(id) },
                                                              set: { setPanelInclusion(id, included: $0) }))
                .toggleStyle(.switch)
                .help("Applies only to the panel layout after Apply")
            HStack(spacing: AOMSpace.x1) {
                Button { movePanel(-1) } label: { Label("Earlier", systemImage: "arrow.up") }
                    .help("Move earlier").disabled(!list.contains(id) || id == list.first)
                Button { movePanel(1) } label: { Label("Later", systemImage: "arrow.down") }
                    .help("Move later").disabled(!list.contains(id) || id == list.last)
            }
        }
        .controlSize(.small)
        .disabled(followsWorkspace)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("menu.editor.panel.controls", [
            "selected": id, "included": list.contains(id),
            "inclusionEnabled": !followsWorkspace,
            "moveEarlierEnabled": !followsWorkspace && list.contains(id) && id != list.first,
            "moveLaterEnabled": !followsWorkspace && list.contains(id) && id != list.last,
            "draftOrder": list, "draftOnly": store.layout.panel != draft.panel,
        ])
#endif
    }

    private func resetPanelDrag() {
        panelEditorID = UUID()
        panelDropTarget = nil
    }

    private func setPanelInclusion(_ id: String, included: Bool) {
        guard let current = draft.panel,
              let next = AOMPanelDraftOps.including(id, included, in: current, restoring: hiddenPanelPositions[id]) else { return }
        if !included, let position = current.firstIndex(of: id) { hiddenPanelPositions[id] = position }
        if included { hiddenPanelPositions[id] = nil }
        draft.panel = next
    }

    private func previewCell(_ title: String, symbol: String, selected: Bool = false) -> some View {
        AOMPanelCommandKey(title: title, symbol: symbol, selected: selected)
    }

    private var footer: some View {
        HStack {
            Button("Restore Default") {
                draft = AOMStatusMenuLayout()
                restoringDefaults = true
                selection = nil
                panelSelection = nil
                resetPanelDrag()
                hiddenPanelPositions = [:]
                message = isDirty ? "Apply to restore both menus, or Cancel to keep your changes." : nil
            }
            if let message { Text(message).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide).lineLimit(1) }
            Spacer()
            if isDirty { Text("Not applied").font(AOMFont.caption).foregroundStyle(AOMColor.warningText) }
            Button("Cancel") { load(); message = nil }.disabled(!isDirty)
            Button("Apply") { apply() }.aomPrimaryButton()
                // Return belongs to Find and Rename while editing text. A click
                // still explicitly applies the draft even if a field has focus.
                .keyboardShortcut(field == nil ? SwiftUI.KeyboardShortcut.defaultAction : nil)
                .disabled(!isDirty && (target == .panel || draft.menu != nil || restoringDefaults))
        }
    }

    // MARK: Edits

    private func loadCatalog() {
        library = AOMMenuEditorLibrary(AOMMenuCommandCatalog.all(editing: true))
    }

    private func load() {
        loadCatalog()
        restoringDefaults = false
        draft = store.layout
        starter = AOMStatusMenuLayout.starter(quickActions: workspace.visibleQuickActions)
        baseRevision = store.layout.revision
        selection = nil
        panelSelection = nil
        resetPanelDrag()
        hiddenPanelPositions = [:]
#if DEBUG || AOM_INTERNAL_PREVIEWS
        if inWindow && Self.showsContextDraftFixture {
            let item = AOMStatusMenuLayout.Entry.command("clip.stack", title: "Research Stack")
            draft.menu = [.command("aom.launcher"), .group("Clipboard", [item, .command("clip.pause")]),
                          .separator, .command("focus.awake")]
            selection = item.id
        } else if inWindow && target == .panel && Self.showsPanelDraftFixture {
            draft.panel = ["aom.launcher", "clip.stack", "focus.awake"]
            panelSelection = "clip.stack"
        }
#endif
    }

    private func edit(_ change: ([AOMStatusMenuLayout.Entry]) -> [AOMStatusMenuLayout.Entry]) {
        let previous = menuEntries
        let next = change(previous)
        if previous != next { draft.menu = next }
    }

    private func insert(_ entry: AOMStatusMenuLayout.Entry) {
        edit { AOMMenuDraftOps.insert(entry, after: selection, in: $0) }
        selection = entry.id
    }

    private func choose(_ command: AOMMenuCommand) {
        if target == .menu {
            insert(.command(command.id))
        } else if panelIDs.contains(command.id) {
            panelSelection = command.id
        } else if !followsWorkspace {
            setPanelInclusion(command.id, included: true)
            panelSelection = command.id
        }
    }

    private func move(_ offset: Int) {
        guard let id = selection else { return }
        edit { AOMMenuDraftOps.move(id, by: offset, in: $0) }
    }

    private func removeSelected() {
        guard let id = selection else { return }
        edit { AOMMenuDraftOps.remove(id, from: $0) }
        selection = nil
    }

    private func movePanel(_ offset: Int) {
        guard let id = panelSelection, var list = draft.panel, let at = list.firstIndex(of: id) else { return }
        let to = at + offset
        guard list.indices.contains(to) else { return }
        list.swapAt(at, to)
        draft.panel = list
    }

    private func apply() {
#if DEBUG || AOM_INTERNAL_PREVIEWS
        // The fixture may be inspected and adjusted, but can never save.
        if Self.showsPanelDraftFixture { return }
#endif
        var next = draft
        // Editing panel pins must not silently replace the default right-click menu.
        if target == .menu && !isDirty && next.menu == nil && !restoringDefaults { next.menu = menuEntries }
        switch store.save(next, basedOn: baseRevision) {
        case .saved:
            load()
            message = target == .panel ? "Applied. Click AOM's icon to see the panel." : "Applied. Right-click AOM's icon to see the menu."
        case .conflict:
            message = "Another editor applied changes first — Reload, then edit again."
        case .failed:
            message = "Couldn't save; the previous menu stays."
        }
    }
}

/// Preserve the edit buffer (including a trailing space in a multi-word
/// title). The actual draft and preview use the normalized value throughout.
private struct AOMMenuTitleField: View {
    let placeholder: String
    let title: String
    let field: FocusState<AOMMenuEditorField?>.Binding
    let rename: (String) -> Void
    @State private var input: String?

    var body: some View {
        TextField(placeholder, text: Binding(get: { input ?? title }, set: { value in
            input = value
            rename(value)
        }))
        .textFieldStyle(.roundedBorder)
        .focused(field, equals: .title)
        .accessibilityLabel("Menu item name")
        .onSubmit { input = nil; field.wrappedValue = nil }
        .onChange(of: field.wrappedValue) { _, active in if active != .title { input = nil } }
        .onChange(of: title) { _, value in
            if input?.trimmingCharacters(in: .whitespacesAndNewlines) != value { input = nil }
        }
    }
}

/// What the Tools page draws for this order, by the live panel's own rule.
/// No commands, permission requests or side effects.
@MainActor
struct AOMPanelPreviewPlan {
    let columns: Int
    /// The commands drawn as round keys, in order.
    let ids: [String]
    /// How many of the chosen commands a tile on the page already is.
    let tiled: Int
    private let tiles: AOMTileLayout
    private let sessions: Set<String>

    init(ids: [String], columns: Int, running: Bool, tiles: AOMTileLayout = .load()) {
        self.columns = AOMPanelCommands.columns(columns)
        self.tiles = tiles
        sessions = running ? ["awake"] : []
        self.ids = AOMPanelCommands.shown(ids, tiles: tiles, sessionIDs: sessions)
        tiled = ids.filter { tiles.covers(command: $0) }.count
    }

    func location(of id: String) -> String {
        if tiles.covers(command: id) { return "A tile" }
        if AOMPanelCommands.hasSessionRow(id, sessionIDs: sessions) { return "Session row" }
        return ids.contains(id) ? "Shown" : "Unavailable"
    }

    /// Why the count under the preview may be smaller than the list.
    var note: String? {
        tiled == 0 ? nil : tiled == 1 ? "1 more is a tile on the page already" : "\(tiled) more are tiles on the page already"
    }
}
