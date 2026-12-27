import AOMCore
import AppKit
import SwiftUI

// AOM 6.0 note: the bar is now *contextual* (both 5.0 reviews: "a page sign,
// not a context tool"). A page publishes what is selected and what can be
// done to it with `aomBarContext`; the bar shows that title and its actions
// as buttons with their shortcuts, and keeps the page-wide Actions panel and
// Search on the right. Related-tool marks left the bar (they are in Actions).
//
// AOM 5.0 action bar, after Raycast's bottom bar ("A fresh look and feel",
// 2022): the left half says where you are — the page's identity mark, its
// name and what it is for — and the right half says what you can do now,
// each with its shortcut, so shortcuts are learned by being seen. It
// replaces 4.0's "Related tools" strip: related tools are still one click
// away, now as identity marks, beside an Actions panel (the page's quick
// actions, navigation and AOM-wide commands) and the way into ⌘K.

/// One thing that can be done: a row of the Actions panel, a button of the
/// bar, an item of the right-click menu.
struct AOMBarAction: Identifiable {
    let id: String
    let title: String
    let identity: AOMIdentity
    var shortcut: String?
    var run: @MainActor () -> Void
    /// The key that does it, shown beside it.
    var key: SwiftUI.KeyboardShortcut? = nil
    /// The bar listens for the key itself, wherever the keys are in the window.
    var isBound = false
    var role: ButtonRole? = nil
    /// Its place in the one order (`AOMVerb`).
    var verb: AOMVerb? = nil
    /// Has a mark in the menu while it is on.
    var isOn: Bool? = nil
    var isEnabled = true
    /// A line above it in a menu, where the verb doesn't say so.
    var startsGroup = false
    /// At the top of the menu, in a row of symbols.
    var inRow = false
    var help: String? = nil
    /// In a menu in place of the symbol: the dot of a pinboard.
    var image: NSImage? = nil
    /// A short list of its own.
    var choices: [AOMBarAction] = []
    /// The same for a list that is read when it opens (AppKit's menus only).
    var fill: (@MainActor (NSMenu) -> Void)? = nil

    var buttonRole: ButtonRole? { role }
    /// Can stand in the bar as a button.
    var isPlain: Bool { choices.isEmpty && fill == nil && isOn == nil }

    /// The keys as text ("⌘↩"), from `key` when it is set.
    var keysText: String? {
        guard let key else { return shortcut }
        var text = ""
        if key.modifiers.contains(.control) { text += "⌃" }
        if key.modifiers.contains(.option) { text += "⌥" }
        if key.modifiers.contains(.shift) { text += "⇧" }
        if key.modifiers.contains(.command) { text += "⌘" }
        switch key.key {
        case .return: text += "↩"
        case .delete: text += "⌫"
        case .space: text += "Space"
        default: text += String(key.key.character).uppercased()
        }
        return text
    }
}

/// What a page says about its current selection: a title ("Trackpad: 4
/// Finger Tap") and what can be done to it, the first being the primary.
struct AOMBarContext {
    var title: String?
    /// Beside the title: "1440 × 900", "Not saved". Those at the end go first
    /// where there is no room for all of them.
    var details: [String] = []
    /// Whose actions they are, for the help of "…": "Clip".
    var target: String? = nil
    var actions: [AOMBarAction] = []
    /// Chooses nothing any more, for several or while picking.
    var end: (@MainActor () -> Void)? = nil

    /// While picking the bar is there before anything is chosen.
    var isShown: Bool { !actions.isEmpty || end != nil }
}

extension View {
    /// The bar's place in a window: under the page, which scrolls beneath it
    /// where macOS has glass.
    @ViewBuilder
    func aomBarPlace<Bar: View>(@ViewBuilder _ bar: (_ nativeEdge: Bool) -> Bar) -> some View {
        if #available(macOS 26.0, *) {
            safeAreaBar(edge: .bottom, spacing: 0) { bar(true) }
        } else {
            safeAreaInset(edge: .bottom, spacing: 0) { bar(false) }
        }
    }
}

/// Each live page's context, written by the page itself.
@MainActor
final class AOMBarContexts: ObservableObject {
    static let shared = AOMBarContexts()
    private struct Snapshot {
        var contexts: [AOMMainTab: AOMBarContext] = [:]
        var revision = 0
    }

    // Publish the selected target and its generation together, once per
    // change. An old button still checks the latest revision on execution.
    @Published private var snapshot = Snapshot()
    var contexts: [AOMMainTab: AOMBarContext] { snapshot.contexts }
    var revision: Int { snapshot.revision }

    /// 7.16 (GPT V04): which writer owns each page's context. A page torn
    /// down and rebuilt quickly (LRU eviction, reopen) must not have its new
    /// context cleared by the old writer's late `onDisappear`.
    private var owners: [AOMMainTab: UUID] = [:]

    func set(_ context: AOMBarContext?, for tab: AOMMainTab, writer: UUID? = nil) {
        if let writer { owners[tab] = writer }
        guard context != nil || snapshot.contexts[tab] != nil else { return }
        var next = snapshot
        next.contexts[tab] = context
        next.revision &+= 1
        snapshot = next
    }

    /// Clears the page's context only if `writer` still owns it.
    func clear(_ tab: AOMMainTab, writer: UUID) {
        guard owners[tab] == writer else { return }
        owners[tab] = nil
        set(nil, for: tab)
    }
}

extension View {
    /// Publishes the page's selection context to the action bar whenever
    /// `id` changes (pass what the context depends on: the selected item's
    /// id and the states its actions show). In a window that is not the main
    /// one the bar stands at the foot of what this is put on.
    func aomBarContext<ID: Equatable>(id: ID, _ make: @escaping () -> AOMBarContext?) -> some View {
        modifier(AOMBarContextWriter(id: id, make: make))
    }
}

private struct AOMBarContextWriter<ID: Equatable>: ViewModifier {
    let id: ID
    let make: () -> AOMBarContext?
    @Environment(\.aomPageTab) private var tab
    @State private var writer = UUID()
    /// Outside the main window, and how often it was written.
    @State private var own: (context: AOMBarContext?, revision: Int) = (nil, 0)

    func body(content: Content) -> some View {
        let written = content
            .aomPageLifecycle(onActivate: { publish() }, onDeactivate: { clear() })
            .onChange(of: id) { _, _ in publish() }
        if tab == nil {
            written.aomBarPlace { nativeEdge in
                if let context = own.context, context.isShown {
                    let revision = own.revision
                    AOMBarStrip(context: context, nativeEdge: nativeEdge) { action in
                        if own.revision == revision { action.run() }
                    }
                }
            }
        } else {
            written
        }
    }

    private func publish() {
        guard let tab else {
            let context = make()
            DispatchQueue.main.async { own = (context, own.revision &+ 1) }
            return
        }
        guard AOMNavigation.shared.selected == tab else { return }
        let context = make()
        let writer = writer
        DispatchQueue.main.async {
            guard AOMNavigation.shared.selected == tab else { return }
            AOMBarContexts.shared.set(context, for: tab, writer: writer)
        }
    }

    private func clear() {
        guard let tab else { return own = (nil, own.revision &+ 1) }
        let writer = writer
        DispatchQueue.main.async { AOMBarContexts.shared.clear(tab, writer: writer) }
    }
}

/// A titled group of rows in the Actions panel.
struct AOMBarActionSection: Identifiable {
    let title: String
    let actions: [AOMBarAction]
    var id: String { title }
}

enum AOMActionBarModel {
    /// Keep the selected item's name and primary action readable as the
    /// diagnostics drawer/window width changes. Reflow only at these widths.
    nonisolated static func directLimit(width: CGFloat) -> Int {
        if width < 475 { return 1 }
        if width < 630 { return 2 }
        return width < 820 ? 3 : 4
    }

    /// The quick actions that belong to a page, in their Workspace order.
    static func quickActions(for tab: AOMMainTab) -> [WorkspaceQuickActionKind] {
        WorkspaceQuickActionKind.allCases.filter { $0.module.tab == tab }
    }

    /// Tools in the same task family, in sidebar order.
    static func related(to tab: AOMMainTab) -> [AOMMainTab] {
        // Today: the first tool of every other family (9.0: Today sits in Now).
        if tab == .home { return AOMFeatureGroup.allCases.filter { $0 != .now }.compactMap(\.tabs.first) }
        guard let group = AOMFeatureGroup.allCases.first(where: { $0.tabs.contains(tab) }) else { return [] }
        return group.tabs.filter { $0 != tab }
    }

    @MainActor
    static func sections(for tab: AOMMainTab, appState: AppState, paletteKeys: String,
                         openPalette: @escaping () -> Void,
                         openSettings: @escaping () -> Void) -> [AOMBarActionSection] {
        var sections: [AOMBarActionSection] = []
        let quick = quickActions(for: tab).map { kind in
            AOMBarAction(id: kind.layoutID, title: kind.title,
                         identity: AOMIdentity(symbol: kind.symbol, color: kind.module.hue),
                         shortcut: kind.shortcut, run: { kind.run() })
        }
        if !quick.isEmpty { sections.append(AOMBarActionSection(title: "Run", actions: quick)) }
        let go = related(to: tab).map { other in
            AOMBarAction(id: "go." + other.rawValue, title: "Open \(other.title)", identity: other.identity,
                         shortcut: other.pageShortcutLabel,
                         run: { appState.selectedMainTab = other })
        }
        if !go.isEmpty { sections.append(AOMBarActionSection(title: "Go to", actions: go)) }
        let engineOn = appState.globalEnabled
        sections.append(AOMBarActionSection(title: "All of MacOS", actions: [
            AOMBarAction(id: "aom.search", title: "Search Everything", identity: .neutral("magnifyingglass"),
                         shortcut: paletteKeys, run: openPalette),
            AOMBarAction(id: "aom.pause", title: engineOn ? "Pause AOM" : "Resume AOM",
                         identity: engineOn ? .neutral("pause.fill") : AOMIdentity(symbol: "play.fill", color: AOMColor.success),
                         run: { appState.toggleGlobalEnabled() }),
            AOMBarAction(id: "aom.settings", title: "Settings", identity: .neutral("gearshape.fill"),
                         shortcut: "⌘,", run: openSettings)
        ]))
        return sections
    }
}

/// The selected item's action dock. The target stays identified when the
/// secondary actions move into More.
struct AOMActionBar: View {
    var nativeEdge = false
    @ObservedObject private var navigation = AOMNavigation.shared
    @ObservedObject private var contexts = AOMBarContexts.shared

    var body: some View {
        let tab = navigation.selected
        if let context = contexts.contexts[tab], context.isShown {
            let revision = contexts.revision
            AOMBarStrip(context: context, nativeEdge: nativeEdge) { run($0, tab: tab, revision: revision) }
        }
    }

    private func run(_ action: AOMBarAction, tab: AOMMainTab, revision: Int) {
        guard navigation.selected == tab, contexts.revision == revision else { return }
        action.run()
    }
}

/// The bar as a strip across the foot of a window.
struct AOMBarStrip: View {
    let context: AOMBarContext
    let nativeEdge: Bool
    let run: @MainActor (AOMBarAction) -> Void
    @State private var directLimit = 3
    /// 9.3 (U8): F6 puts the keys here: ← and → go from button to button, Return
    /// presses it and Esc goes back to the list. Clicks take no keys away.
    @State private var takesKeys = false
    @State private var cursor: String?
    @FocusState private var focused: Bool

    var body: some View {
        AOMSelectionBar(context: context, limit: directLimit, run: run)
            .environment(\.aomBarCursor, focused ? cursor : nil)
            .focusable(takesKeys)
            .focusEffectDisabled()
            .focused($focused)
            .onKeyPress(phases: .down) { answer($0) }
            .onChange(of: focused) { _, now in if !now { takesKeys = false } }
            .aomWindowPart(.bar) {
                cursor = buttons.first?.id
                takesKeys = true
                DispatchQueue.main.async { focused = true }
            }
            .padding(.horizontal, AOMSpace.x3)
            .frame(height: AOMSize.actionBarHeight)
            .background { if !nativeEdge { AOMColor.surface } }
            .overlay(alignment: .top) { if !nativeEdge { AOMDivider() } }
            .onGeometryChange(for: Int.self, of: { AOMActionBarModel.directLimit(width: $0.size.width) }) {
                directLimit = $0
            }
    }

    private var buttons: [AOMBarAction] { AOMActionBarModel.direct(context.actions, limit: directLimit).filter(\.isEnabled) }

    private func answer(_ press: KeyPress) -> KeyPress.Result {
        let ids = buttons.map(\.id)
        guard focused, press.modifiers.intersection([.command, .option, .control]).isEmpty, !ids.isEmpty else { return .ignored }
        switch press.key {
        case .leftArrow, .rightArrow:
            cursor = Self.next(cursor, in: ids, by: press.key == .rightArrow ? 1 : -1)
        case .return, .space:
            guard let action = buttons.first(where: { $0.id == cursor }) else { return .ignored }
            run(action)
        case .escape:
            if let window = NSApp.keyWindow { AOMWindowParts.take(.list, in: window) }
        default: return .ignored
        }
        return .handled
    }

    /// Pure: the button beside, or the last one there is.
    static func next(_ id: String?, in ids: [String], by step: Int) -> String? {
        guard let id, let at = ids.firstIndex(of: id) else { return ids.first }
        return ids[min(max(at + step, 0), ids.count - 1)]
    }
}

private struct AOMBarCursorKey: EnvironmentKey { static let defaultValue: String? = nil }

extension EnvironmentValues {
    /// The action whose button has the keys.
    var aomBarCursor: String? {
        get { self[AOMBarCursorKey.self] }
        set { self[AOMBarCursorKey.self] = newValue }
    }
}

/// Keep the subscription here, so changing a row's selection doesn't rebuild
/// the shell. Omit the toolbar item itself when there's no selection context.
struct AOMSelectionToolbarItem: ToolbarContent {
    let appState: AppState
    let paletteKeys: String
    @Binding var showingCommandPalette: Bool
    @ObservedObject private var navigation = AOMNavigation.shared
    @ObservedObject private var contexts = AOMBarContexts.shared

    var body: some ToolbarContent {
        let hasSelection = contexts.contexts[navigation.selected]?.actions.isEmpty == false
        if #available(macOS 15.0, *) {
            item.hidden(!hasSelection)
        } else if hasSelection {
            item
        }
    }

    private var item: some ToolbarContent {
        ToolbarItem(placement: .automatic) {
            AOMToolbarActions(appState: appState, paletteKeys: paletteKeys,
                              showingCommandPalette: $showingCommandPalette)
                .id(navigation.selected)
        }
    }
}

/// The selected item's action panel, reachable with the sidebar hidden.
struct AOMToolbarActions: View {
    let appState: AppState
    let paletteKeys: String
    @Binding var showingCommandPalette: Bool
    @ObservedObject private var navigation = AOMNavigation.shared
    @ObservedObject private var contexts = AOMBarContexts.shared
    @Environment(\.openSettings) private var openSettings
    @State private var showsActions = false

    var body: some View {
        let tab = navigation.selected
        let context = contexts.contexts[tab]
        Button { showsActions.toggle() } label: {
            Label("Actions", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
        }
            .help("Every action for \(tab.title)")
            // Changing page closes the panel instead of showing another page's actions (V01/V04).
            .onChange(of: tab) { _, _ in showsActions = false }
            // Even identical titles can represent different selected items.
            // Never carry a highlighted command over to a new target.
            .onChange(of: contexts.revision) { _, _ in
                if showsActions { showsActions = false }
#if DEBUG || AOM_INTERNAL_PREVIEWS
                openForPreview()
#endif
            }
            .aomPopover(isPresented: $showsActions, arrowEdge: .bottom) {
                AOMActionPanel(title: context?.title ?? tab.title,
                               sections: panelSections(tab: tab, context: context),
                               dismiss: { showsActions = false },
                               canRun: { [revision = contexts.revision] action in
                                   guard navigation.selected == tab else { return false }
                                   if context?.actions.contains(where: { $0.id == action.id || $0.choices.contains { $0.id == action.id } }) == true {
                                       return contexts.revision == revision
                                   }
                                   return panelSections(tab: tab, context: nil).flatMap(\.actions)
                                       .contains { $0.id == action.id && $0.title == action.title }
                               })
            }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .onAppear { openForPreview() }
#endif
    }

#if DEBUG || AOM_INTERNAL_PREVIEWS
    /// Isolated previews can open the panel for review
    /// (`--aom-preview-actions`): once the page has said what is selected and
    /// has said nothing new for a moment, since every new word closes it.
    private func openForPreview() {
        guard PresetManager.isUIPreview, ProcessInfo.processInfo.arguments.contains("--aom-preview-actions"),
              contexts.contexts[navigation.selected]?.actions.isEmpty == false else { return }
        let revision = contexts.revision
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            if contexts.revision == revision { showsActions = true }
        }
    }
#endif

    private func panelSections(tab: AOMMainTab, context: AOMBarContext?) -> [AOMBarActionSection] {
        var sections = AOMActionBarModel.sections(for: tab, appState: appState, paletteKeys: paletteKeys,
                                                  openPalette: { AOMLauncherController.shared.show() },
                                                  openSettings: { openSettings() })
        if let context, !context.actions.isEmpty {
            // The header already names the target. A selected clip titled
            // "Run" or "Go to" must not collide with a section's identity.
            sections.insert(AOMBarActionSection(title: "Selection", actions: context.actions), at: 0)
        }
        return sections
    }
}

/// A button in the bar: a word and its keys, the primary one tinted.
struct AOMBarButton: View {
    let title: String
    let symbol: String
    let keys: String?
    let primary: Bool
    var key: SwiftUI.KeyboardShortcut? = nil
    var role: ButtonRole? = nil
    /// The keys are on it (F6, then the arrows).
    var hasKeys = false
    let run: () -> Void
    @State private var hovering = false

    private var ink: Color {
        if role == .destructive { return AOMColor.dangerText }
        return primary || hovering ? AOMColor.text : AOMColor.textGuide
    }

    private var label: some View {
        Text(title)
            .font(AOMFont.callout.weight(primary ? .semibold : .medium))
            .foregroundStyle(ink)
            .lineLimit(1)
            .fixedSize()
    }

    var body: some View {
        // Fit the translated label itself, not a guessed character count.
        // Only the label changes: a single Button owns the shortcut and
        // selected-item generation even while the drawer is resizing.
        Button(role: role, action: run) {
            ViewThatFits(in: .horizontal) {
                if let keys, !keys.isEmpty {
                    HStack(spacing: AOMSpace.x1 + AOMSpace.x0_5) {
                        label
                        AOMKeycap(text: keys)
                    }
                    .fixedSize()
                }
                label
                Image(systemName: symbol)
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(ink)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, AOMSpace.x2)
            .frame(height: AOMIcon.hitArea)
            .background(hovering ? AOMColor.rowHover : (primary ? AOMFill.accent(.rest) : Color.clear),
                        in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
            .overlay {
                if hasKeys { RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous).strokeBorder(AOMColor.focusRing, lineWidth: 2) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(key)
        .accessibilityLabel(title)
        .help(keys.map { "\(title)  \($0)" } ?? title)
        .onHover { hovering = $0 }
        .aomAnimation(.quick, value: hovering)
    }
}

/// The Actions popover: grouped rows with identity marks and shortcut
/// keycaps; ↑↓ move, ↩ runs, Esc closes (Raycast's Action Panel).
struct AOMActionPanel: View {
    let title: String
    let sections: [AOMBarActionSection]
    let dismiss: () -> Void
    let canRun: @MainActor (AOMBarAction) -> Bool
    /// 7.16 (GPT V01): the selection is an action's id, not an index, so a
    /// list that shrinks while the panel is open can't run the wrong action
    /// or index past the end.
    @State private var selectedID: String?
    @State private var hovered: String?
    /// 9.3: the action whose own short list is shown in place of the others.
    @State private var inside: String?
    @Environment(\.controlActiveState) private var controlActiveState
    @FocusState private var focused: Bool

    private var opened: AOMBarAction? {
        inside.flatMap { id in sections.lazy.flatMap(\.actions).first { $0.id == id } }
    }

    private var shown: [AOMBarActionSection] {
        opened.map { [AOMBarActionSection(title: $0.title, actions: $0.choices)] } ?? sections
    }

    /// The panel's actions in order, built once per render (V08: rows no
    /// longer search the whole list for their own index).
    private var flat: [AOMBarAction] { shown.flatMap(\.actions) }

    var body: some View {
        let actions = flat
        let current = AOMActionPanelSelection.resolve(selectedID, in: actions.map(\.id))
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            HStack(spacing: AOMSpace.x1) {
                if opened != nil {
                    AOMIconButton("chevron.backward", label: "All Actions") { leave() }
                }
                Text("Actions for \(title)")
                    .aomText(AOMFont.headline, AOMColor.text)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .help(title)
                    .accessibilityAddTraits(.isHeader)
            }
                .frame(minHeight: AOMSize.rowStandard)
                .padding(.horizontal, AOMSpace.x2)
                .padding(.top, AOMSpace.x1)
#if DEBUG || AOM_INTERNAL_PREVIEWS
                .aomPreviewSection("selection.panel", [
                    "copy": current == AOMVerb.copy.rawValue,
                    "deleteIsDestructive": actions.contains { $0.verb == .delete && $0.buttonRole == .destructive },
                    "unique": Set(actions.map(\.id)).count == actions.count
                ])
#endif
            // V08: a long list scrolls inside a bounded panel, and the
            // keyboard selection is scrolled into view.
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: AOMSpace.x1) {
                        ForEach(shown) { section in
                            if section.id != shown.first?.id { Divider().padding(.vertical, AOMSpace.x1) }
                            Text(section.title)
                                .aomText(AOMFont.callout.weight(.medium), AOMColor.textGuide)
                                .accessibilityAddTraits(.isHeader)
                                .padding(.horizontal, AOMSpace.x2)
                            ForEach(section.actions) { action in
                                row(action, isSelected: action.id == current).id(action.id)
                            }
                        }
                    }
                }
                .frame(maxHeight: 420)
                .onChange(of: selectedID) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
        }
        .padding(AOMSpace.x2)
        .frame(width: 300)
        .fixedSize(horizontal: false, vertical: true)
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        // 7.40.2: the keys act here, so the ring shows where they go.
        .aomFocusRing(focused, radius: AOMRadius.panel)
        .onAppear { focused = true; selectedID = actions.first?.id }
        .onKeyPress(.downArrow) { step(1, in: actions, from: current); return .handled }
        .onKeyPress(.upArrow) { step(-1, in: actions, from: current); return .handled }
        .onKeyPress(.return) {
            // Resolved again at the moment of the key, by id.
            let live = flat
            guard let id = AOMActionPanelSelection.resolve(selectedID, in: live.map(\.id)),
                  let action = live.first(where: { $0.id == id }) else { return .ignored }
            run(action)
            return .handled
        }
        .onKeyPress(.rightArrow) {
            guard let action = flat.first(where: { $0.id == current }), !action.choices.isEmpty else { return .ignored }
            run(action)
            return .handled
        }
        .onKeyPress(.leftArrow) { leave() ? .handled : .ignored }
        .onKeyPress(.escape) {
            if !leave() { dismiss() }
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Actions for \(title)")
    }

    private func step(_ offset: Int, in actions: [AOMBarAction], from current: String?) {
        selectedID = AOMActionPanelSelection.step(current, by: offset, in: actions.map(\.id))
    }

    private func row(_ action: AOMBarAction, isSelected: Bool) -> some View {
        let active = controlActiveState != .inactive
        let label = action.buttonRole == .destructive ? AOMColor.dangerText : AOMColor.text
        let ink = label
        let fill = isSelected ? (active ? AOMColor.chromeSelection : AOMColor.rowHover) : (hovered == action.id ? AOMColor.rowHover : .clear)
        return Button(role: action.buttonRole) { run(action) } label: {
            HStack(spacing: AOMSpace.x2) {
                Group {
                    if !action.identity.symbol.isEmpty { Image(systemName: action.identity.symbol).symbolRenderingMode(.monochrome) }
                }
                .foregroundStyle(ink)
                .frame(width: AOMIcon.identityRow)
                .accessibilityHidden(true)
                Text(action.title)
                    .aomText(AOMFont.body.weight(isSelected ? .semibold : .regular), ink)
                    .lineLimit(1)
                Spacer(minLength: AOMSpace.x2)
                if action.isOn == true {
                    Image(systemName: "checkmark").foregroundStyle(ink).accessibilityLabel("On")
                }
                if let keys = action.keysText, !keys.isEmpty {
                    AOMKeycap(text: keys).fixedSize()
                } else if !action.choices.isEmpty {
                    Image(systemName: "chevron.forward").foregroundStyle(ink).accessibilityHidden(true)
                }
            }
            .padding(.horizontal, AOMSpace.x2)
            .frame(height: AOMSize.rowStandard)
            .background(fill, in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!action.isEnabled)
        .opacity(action.isEnabled ? 1 : AOMDim.off)
        .help(action.help ?? action.title)
        .accessibilityAddTraits(.aomSelected(isSelected))
        .onHover { inside in
            hovered = inside ? action.id : (hovered == action.id ? nil : hovered)
        }
    }

    /// Back from a short list to all the actions.
    @discardableResult
    private func leave() -> Bool {
        guard let inside else { return false }
        (selectedID, self.inside) = (inside, nil)
        return true
    }

    private func run(_ action: AOMBarAction) {
        guard action.isEnabled else { return }
        guard action.choices.isEmpty else {
            (inside, selectedID) = (action.id, action.choices.first?.id)
            return
        }
        dismiss()
        // After the popover closes, so a capture never includes it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            guard canRun(action) else { return }
            action.run()
        }
    }
}

/// 7.16 (GPT V01): pure selection rules for the action panel.
enum AOMActionPanelSelection {
    /// A vanished explicit selection must never silently become another action.
    static func resolve(_ id: String?, in ids: [String]) -> String? {
        guard let target = id ?? ids.first, let first = ids.firstIndex(of: target),
              first == ids.lastIndex(of: target) else { return nil }
        return target
    }

    /// One step up or down, clamped at the ends.
    static func step(_ id: String?, by offset: Int, in ids: [String]) -> String? {
        // A duplicated ID must neither execute nor trap keyboard navigation
        // on the same ambiguous entry. There are normally no duplicates.
        var seen = Set<String>(), ambiguous = Set<String>()
        for value in ids where !seen.insert(value).inserted { ambiguous.insert(value) }
        let choices = ambiguous.isEmpty ? ids : ids.filter { !ambiguous.contains($0) }
        guard let id, let index = choices.firstIndex(of: id) else { return choices.first }
        return choices[min(max(index + offset, 0), choices.count - 1)]
    }
}

