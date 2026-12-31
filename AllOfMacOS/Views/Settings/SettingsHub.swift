import AOMCore
import AppKit
import ServiceManagement
import SwiftUI
import os

let settingsLog = AOMApp.log("settings")

// MARK: - Categories

enum SettingsCategory: String, CaseIterable, Identifiable {
    // 7.42 (U-06): General held 48 of 103 rows. Window tiling and the
    // trackpad's window gestures, and typing (input sources, dictation),
    // have panes of their own; the raw values of the rest stay.
    // 9.0-g: Appearance, Contexts and Modules join (System Settings' layout).
    // 9.4: Changed, what differs from its default, is the first.
    case changed
    case general, appearance, menuBar, windows, input, capture, clipboard, automation, ai, shortcuts, contexts, modules
    case permissions, data, about

    var title: String { aomTitleMetadata.title }

    private var aomTitleMetadata: (title: String, symbol: String) {
        switch self {
        case .changed: return ("Changed", "arrow.uturn.backward")
        case .general: return ("General", "slider.horizontal.3")
        case .appearance: return ("Appearance", "paintpalette")
        case .contexts: return ("Contexts", "circle.hexagongrid")
        case .modules: return ("Modules", "square.grid.3x3")
        case .menuBar: return ("Menu Bar", "menubar.rectangle")
        case .windows: return ("Windows & Gestures", "rectangle.split.2x2")
        case .input: return ("Typing & Input", "keyboard")
        case .capture: return ("Capture", "camera.viewfinder")
        case .clipboard: return ("Clipboard", "doc.on.clipboard")
        case .automation: return ("Automation", "hand.draw")
        case .ai: return ("AI", AOMSymbol.ask)
        case .shortcuts: return ("Shortcuts", "command")
        case .permissions: return ("Privacy", "checkmark.shield")
        case .data: return ("Advanced", "externaldrive")
        case .about: return ("About", "info.circle")
        }
    }

    /// 7.42.1 (startup report U04): the sidebar's name. In a 900 pt window
    /// the sidebar showed "Windows &…" and "Typing & In…"; the two new panes
    /// take one word there, and the pane's title, the tooltip, VoiceOver
    /// and search keep the full name.
    var sidebarTitle: String {
        switch self {
        case .windows: "Windows"
        case .input: "Typing"
        default: title
        }
    }

    var symbol: String { aomTitleMetadata.symbol }


    /// Panes that are a complete view of their own (live status, recorders)
    /// rather than a list of rows; their rows still answer search.
    var isDashboard: Bool { self == .shortcuts || self == .permissions || self == .ai || self == .changed }

}

/// Quiet live summary beside the permission dashboard's Review action, so a
/// search hit shows the state without opening the sheet.
struct PermissionSummaryBadge: View {
    /// The sidebar form: only a warning dot while something is missing.
    var compact = false
    /// Drawn on the selected (accent) sidebar row.
    var onAccent = false
    @State private var review: PermissionSetupProgress?

    var body: some View {
        Group {
            if let review, !review.isChecking {
                let complete = review.complete
                if compact {
                    if !complete {
                        Image(systemName: "exclamationmark.circle.fill")
                            .aomText(AOMFont.caption.weight(.semibold), onAccent ? Color.white : AOMColor.warning)
                            .help("\(review.unresolved.count) permission(s) need attention")
                            .accessibilityLabel("Permissions need attention")
                    }
                } else {
                    // A text style rather than a fixed 10.5 pt, so it stays
                    // readable and follows the system text size.
                    Label(complete ? "All allowed" : review.summary,
                          systemImage: complete ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .aomText(AOMFont.badge, complete ? AOMColor.success : AOMColor.warning)
                        .fixedSize()
                }
            }
        }
        // Keep the sidebar and search result aligned with Settings after
        // a visit to Privacy & Security. Never inspect optional access here.
        .task { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .aomSettingChanged)) { _ in
            if review?.required != AOMPermission.required { refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
    }

    private func refresh() {
        review = PermissionSetupProgress(required: AOMPermission.required, statuses: PermissionSetupProgress.check(.core))
    }
}

// MARK: - Hub

/// Category history stays in this window. A search has its own return
/// position and takes precedence over pane navigation until it is dismissed.
struct SettingsPaneHistory {
    private(set) var previous: [SettingsCategory] = []
    private(set) var next: [SettingsCategory] = []
    private(set) var current: SettingsCategory

    init(_ first: SettingsCategory = .general) { current = first }

    mutating func visit(_ category: SettingsCategory) {
        guard category != current else { return }
        previous.append(current)
        if previous.count > 32 { previous.removeFirst() }
        current = category
        next.removeAll()
    }

    mutating func back() -> SettingsCategory {
        guard let category = previous.popLast() else { return current }
        next.append(current)
        current = category
        return current
    }

    mutating func forward() -> SettingsCategory {
        guard let category = next.popLast() else { return current }
        previous.append(current)
        current = category
        return current
    }
}

/// 9.0-g (System Settings, Raycast 2.0's own window): General, Appearance,
/// Shortcuts, Contexts; Modules with each tool's pane under it; then
/// Privacy, AI, Advanced and About.
enum SettingsPaneGroup: String, CaseIterable {
    case essentials = "Essentials"
    case modules = "Modules"
    case system = "System"

    var categories: [SettingsCategory] {
        switch self {
        case .essentials: [.changed, .general, .appearance, .shortcuts, .contexts]
        case .modules: [.modules, .menuBar, .windows, .input, .capture, .clipboard, .automation]
        case .system: [.permissions, .ai, .data, .about]
        }
    }

    /// Only the tools' group is titled; the other two read as System
    /// Settings' untitled runs.
    var header: String? { self == .modules ? rawValue : nil }
}

/// This strip shares the pane controls' fixed position. The actual query
/// remains in the native sidebar field (and its field editor) throughout.
private struct SettingsSearchStrip: View {
    let results: SettingsSearch.Results
    let choose: (SettingsCategory?) -> Void

    private var countLabel: String {
        if results.scope != nil { return "\(results.count) of \(results.total) results" }
        return results.total == 1 ? "1 result" : "\(results.total) results"
    }

    var body: some View {
        HStack(spacing: AOMSpace.x2) {
            if results.offersFilter { filter }
            Text(countLabel).aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
                .fixedSize()
            Spacer(minLength: AOMSpace.x1)
            if results.count > 0 { hints }
        }
        .frame(maxWidth: AOMSize.settingsColumn, minHeight: AOMSize.rowStandard, alignment: .leading)
        .padding(.horizontal, AOMSpace.pageMargin)
        .padding(.top, AOMSpace.x2)
        .frame(maxWidth: .infinity, alignment: .center)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("settings.scope", [
            "scope": results.scope?.rawValue ?? "all", "hasAlternatives": results.counts.count > 1,
            "narrowed": results.count > 0 && results.count < results.total,
            "inPane": !results.sections.isEmpty && results.sections.allSatisfy { $0.category == results.scope }
        ])
#endif
    }

    private var filter: some View {
        Menu {
            Picker("Filter by Pane", selection: Binding(get: { results.scope }, set: choose)) {
                Text("All Settings (\(results.total))").tag(SettingsCategory?.none)
                ForEach(SettingsPaneGroup.allCases.flatMap(\.categories)) { category in
                    if let count = results.counts[category] {
                        Text("\(category.title) (\(count))").tag(Optional(category))
                    } else if category == results.scope {
                        Text("\(category.title) (0)").tag(Optional(category))
                    }
                }
            }
            .pickerStyle(.inline)
        } label: {
            Label(results.scope?.sidebarTitle ?? "All Settings", systemImage: "line.3.horizontal.decrease.circle")
        }
        .fixedSize()
        .help("Show matching settings in one pane")
        .accessibilityLabel("Filter by pane")
        .accessibilityValue(results.scope?.title ?? "All Settings")
    }

    private var hints: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: AOMSpace.x3) {
                if results.count > 1 { hint("↑↓", "Select") }
                hint("↩", "Open")
                hint("esc", "Clear")
            }.fixedSize()
            hint("↩", "Open").fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("In the search field, use the arrow keys to select, Return to open, Escape to clear")
    }

    private func hint(_ key: String, _ verb: String) -> some View {
        HStack(spacing: AOMSpace.x1) {
            AOMKeycap(text: key)
            Text(verb).aomText(AOMFont.caption, AOMColor.textGuide)
        }
    }
}

/// 9.3.1: lets the page of a closed Settings window go after a minute; its
/// switches, sliders and lists stayed in memory until AOM quit. The sidebar, the
/// pane it was at and a search stay, and the page is made again as the window
/// comes back.
@MainActor
final class SettingsPageRest: ObservableObject {
    @Published private(set) var isResting = false
    private var timer: Task<Void, Never>?
    private let delay: Duration

    init(after delay: Duration = .seconds(60)) { self.delay = delay }

    func windowClosed() {
        timer?.cancel()
        timer = Task { [weak self, delay] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard !Task.isCancelled else { return }
            self?.isResting = true
        }
    }

    func windowShown() {
        timer?.cancel()
        timer = nil
        if isResting { isResting = false }
    }
}

/// Tells of its window closing and coming back.
private struct SettingsWindowWatch: NSViewRepresentable {
    let rest: SettingsPageRest

    final class Probe: NSView {
        weak var rest: SettingsPageRest?
        private weak var watched: NSWindow?
        private static let shownNames = [NSWindow.didBecomeKeyNotification, NSWindow.didExposeNotification,
                                         NSWindow.didChangeOcclusionStateNotification]

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window !== watched else { return }
            let center = NotificationCenter.default
            if let watched {
                for name in Self.shownNames + [NSWindow.willCloseNotification] { center.removeObserver(self, name: name, object: watched) }
            }
            watched = window
            guard let window else { return }
            center.addObserver(self, selector: #selector(closed), name: NSWindow.willCloseNotification, object: window)
            for name in Self.shownNames { center.addObserver(self, selector: #selector(shown), name: name, object: window) }
        }

        @objc private func closed() { rest?.windowClosed() }
        /// Closing changes the occlusion too; the window isn't there then.
        @objc private func shown() { if window?.isVisible == true { rest?.windowShown() } }
    }

    func makeNSView(context: Context) -> Probe { Probe(frame: .zero) }
    func updateNSView(_ view: Probe, context: Context) { view.rest = rest }
}

struct SettingsHubView: View {
    /// For the sheets and in actions; not observed.
    let appState: AppState
    @StateObject private var rows = SettingsRows()
    @StateObject private var rest = SettingsPageRest()
    @StateObject private var changed = SettingsChangedModel()
    @State private var query = ""
    @State private var category: SettingsCategory = .general
    @State private var history = SettingsPaneHistory()
    @State private var groupJump: GroupJump?

    private struct GroupJump: Equatable {
        let category: SettingsCategory
        let row: String
        let token = UUID()
    }
    private var sheet: AdvancedSheet? {
        get { rows.sheet }
        nonmutating set { rows.sheet = newValue }
    }
    /// D31: the row a search result was revealed at, marked for a moment.
    @State private var revealedRowID: String?
    @State private var revealTask: Task<Void, Never>?
    /// Bumped on each reveal: the revealed row focuses its control.
    @State private var revealFocusToken = 0
    @AppStorage("AOMAppearance") private var appearance = "system"
    /// 7.36 (§14): the search a result was opened from, to go back to, and
    /// the row it was opened at; kept with the pane across closing Settings.
    @State private var returnQuery: String?
    @State private var returnRowID: String?
    @AppStorage("AOMSettingsLastCategory") private var storedCategory = SettingsCategory.general.rawValue
    @AppStorage("AOMSettingsReturnQuery") private var storedReturnQuery = ""

    @State private var searchScope: SettingsCategory?
    @State private var returnScope: SettingsCategory?
    @Environment(\.locale) private var locale
    @State private var searchSelection: SettingsSearchNavigation.Selection?
    private var searchSelectionID: String? { searchSelection?.rowID(for: query) }
    @Environment(\.controlActiveState) private var controlActiveState

    private var isSearching: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The category's rows in their groups, in catalog order.
    private func groups(_ rows: [SettingItem]) -> [(title: String?, rows: [SettingItem])] {
        var result: [(title: String?, rows: [SettingItem])] = []
        for row in rows {
            if let index = result.firstIndex(where: { $0.title == row.group }) {
                result[index].rows.append(row)
            } else {
                result.append((row.group, [row]))
            }
        }
        return result
    }

    private var sidebarSelection: Binding<SettingsCategory?> {
        Binding(get: { isSearching ? nil : category },
                set: {
                    guard let next = $0 else { return }
                    // 7.36 (§14): leaving results for a pane keeps the way back.
                    if isSearching { setReturn(query.trimmingCharacters(in: .whitespacesAndNewlines), row: nil) }
                    query = ""
                    category = next
                })
    }

    /// System Settings arrangement: a system sidebar (Liquid Glass on
    /// macOS 26) with search at its top, the selected pane titled in the
    /// window toolbar, grouped boxes on the system canvas.
    // 7.38: built in typed steps (sidebar, detail, the split view, then its
    // notifications and sheet); one chain took 1.8–4.2 s to type-check.
    var body: some View {
        splitView
            .onReceive(NotificationCenter.default.publisher(for: .aomRestartTutorial)) { _ in startTutorial() }
            .onReceive(NotificationCenter.default.publisher(for: .aomResetPreferences)) { _ in confirmReset() }
            .onReceive(NotificationCenter.default.publisher(for: .aomOpenReleaseNotes)) { _ in openReleaseNotes() }
            .onReceive(NotificationCenter.default.publisher(for: .aomOpenCaptureOptions)) { _ in sheet = .captureDetail }
            .onReceive(NotificationCenter.default.publisher(for: .aomShowSettingsCategory)) { note in
                show(note.object as? String ?? AOMSettingsLink.take())
            }
            .onAppear {
                // Isolated previews can open one pane for review (`--aom-preview-settings-pane permissions`).
                let args = ProcessInfo.processInfo.arguments
                if PresetManager.isUIPreview, let index = args.firstIndex(of: "--aom-preview-settings-pane"),
                   args.indices.contains(index + 1), let pane = SettingsCategory(rawValue: args[index + 1]) {
                    category = pane
                }
                if PresetManager.isUIPreview, let index = args.firstIndex(of: "--aom-preview-settings-query"),
                   args.indices.contains(index + 1) { query = args[index + 1] }
#if DEBUG || AOM_INTERNAL_PREVIEWS
                if PresetManager.isUIPreview, let index = args.firstIndex(of: "--aom-preview-settings-scope"),
                   args.indices.contains(index + 1) { searchScope = SettingsCategory(rawValue: args[index + 1]) }
#endif
                // …and one of its sheets (`--aom-preview-settings-sheet linkRules`).
                if PresetManager.isUIPreview, let index = args.firstIndex(of: "--aom-preview-settings-sheet"),
                   args.indices.contains(index + 1), let preview = AdvancedSheet(rawValue: args[index + 1]) {
                    sheet = preview
                }
                // …and a section further down (`--aom-preview-settings-section pointerEngine`).
                if PresetManager.isUIPreview, let index = args.firstIndex(of: "--aom-preview-settings-section"),
                   args.indices.contains(index + 1) {
                    let row = args[index + 1], pane = category
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { groupJump = GroupJump(category: pane, row: row) }
                }
            }
            .aomSheet(item: $rows.sheet) { sheet in
                // Resizable from a sensible minimum, so long lists and editors
                // (shortcuts, presets) can use a larger Settings window.
                SettingsSheetHost(sheet: sheet)
                    .environmentObject(appState)
                    .frame(minWidth: AOMSize.readableWidth, idealWidth: AOMSize.readableWidth, maxWidth: .infinity,
                           minHeight: SettingsHubMetrics.sheetMinHeight, idealHeight: SettingsHubMetrics.sheetIdealHeight,
                           maxHeight: .infinity)
            }
    }

    /// A section by its name, or one of the sheets ("sheet:linkRules").
    private func show(_ place: String?) {
        guard let place else { return }
        if let hash = place.firstIndex(of: "#") {
            sheet = nil
            let id = place[place.index(after: hash)...]
            if let row = rows.items.first(where: { $0.id == id }) { go(to: row) } else { return show(String(place[..<hash])) }
        } else if place.hasPrefix("sheet:"), let target = AdvancedSheet(rawValue: String(place.dropFirst(6))) {
            sheet = target
            category = .general
        } else if let target = SettingsCategory(rawValue: place) {
            // 9.3.1: the section came up behind a sheet that was open.
            sheet = nil
            category = target
        } else { return }
        query = ""
        // A window that is only now appearing opens at the stored one.
        storedCategory = category.rawValue
    }

    /// The window's own colour scheme when Appearance is not System.
    private var colorScheme: ColorScheme? {
        appearance == "system" ? nil : (appearance == "dark" ? .dark : .light)
    }

    /// Sidebar and pane with search, the remembered pane and the window size.
    private var splitView: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detailPane
        }
        // The native field can be very narrow at 900 pt. Keep its prompt
        // intact; the pane title already identifies this as Settings.
        .searchable(text: $query, placement: .sidebar, prompt: "Search")
        .searchSuggestions {
            if !isSearching {
                ForEach(SettingsSearch.suggestions, id: \.self) { term in
                    Text(term).searchCompletion(term)
                }
            }
        }
        .onChange(of: locale) { _, _ in
            rows.make()
            changed.follow(rows.items)
        }
        .onChange(of: rest.isResting, initial: true) { _, isResting in
            if isResting { changed.rest() } else { changed.follow(rows.items) }
        }
        .onAppear {
            // 7.36 (§14): Settings opens where it was left, with its way back
            // to the results. Isolated previews always open on General.
            guard !PresetManager.isUIPreview else {
                if ProcessInfo.processInfo.arguments.contains("--aom-preview-menu-settings") { category = .menuBar }
                return
            }
            if let last = SettingsCategory(rawValue: storedCategory) {
                category = last
                history = SettingsPaneHistory(last)
            }
            if !storedReturnQuery.isEmpty { returnQuery = storedReturnQuery }
            show(AOMSettingsLink.take())
        }
        .onChange(of: category) { _, next in
            history.visit(next)
            storedCategory = next.rawValue
        }
        .onChange(of: query) { _, next in
            // A fresh search starts at its best match. Back to Results
            // explicitly restores the old row instead.
            if searchSelection?.query != next { searchSelection = nil }
            if !isSearching { searchScope = nil }
            // A new search replaces the one to go back to.
            if !next.isEmpty, next != returnQuery { setReturn(nil, row: nil) }
        }
        .onExitCommand {
            let composing = (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() == true
            switch SettingsSearchNavigation.escape(searching: isSearching, hasReturn: returnQuery != nil,
                                                   blocked: composing || sheet != nil || NSApp.modalWindow != nil) {
            case .results: backToResults()
            case .clear: query = ""
            case nil: break
            }
        }
        .frame(minWidth: SettingsHubMetrics.windowMinWidth, idealWidth: SettingsHubMetrics.windowIdealWidth,
               maxWidth: .infinity, minHeight: SettingsHubMetrics.windowMinHeight,
               idealHeight: SettingsHubMetrics.windowIdealHeight, maxHeight: .infinity)
        .preferredColorScheme(colorScheme)
        .background(AOMUnifiedToolbar())
        .background(SettingsWindowWatch(rest: rest))
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("settings.window", ["category": category.rawValue, "search": isSearching])
#endif
    }

    private var sidebar: some View {
        List(selection: sidebarSelection) {
            ForEach(SettingsPaneGroup.allCases, id: \.self) { group in
                Section {
                    ForEach(group.categories) { cat in
                        HStack(spacing: AOMSpace.x1) {
                            Label { Text(cat.sidebarTitle).lineLimit(1) } icon: {
                                AOMIconTile(identity: cat.identity, size: AOMIcon.identityRow)
                            }
                            .help("\(cat.title)\n\(cat.purpose)")
                            .accessibilityLabel(cat.title)
                            .accessibilityHint(cat.purpose)
                            Spacer(minLength: 0)
                            if cat == .permissions { PermissionSummaryBadge(compact: true, onAccent: false) }
                            if cat == .changed, !changed.rows.isEmpty {
                                Text("\(changed.rows.count)").aomText(AOMFont.caption, AOMColor.textGuide).monospacedDigit()
                                    .accessibilityLabel(changed.rows.count == 1 ? "1 setting" : "\(changed.rows.count) settings")
                            }
                        }
                        .frame(minHeight: AOMSize.rowSingle)
                        .contentShape(Rectangle())
                        .tag(cat)
                        .aomRowPlate(category == cat && !isSearching)
                    }
                } header: {
                    if let header = group.header {
                        Text(header).font(AOMFont.caption.weight(.semibold))
                            .foregroundStyle(AOMColor.textGuide)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .aomSoftSelection()
        // Row size and text follow the system sidebar size (design-336 b.10).
        // 9.0-g: a fixed 200 pt sidebar, as in System Settings.
        .navigationSplitViewColumnWidth(min: AOMSize.settingsSidebar, ideal: AOMSize.settingsSidebar, max: AOMSize.settingsSidebar)
        .toolbar(removing: .sidebarToggle)
    }

    private var searchContext: SettingsSearchNavigation.Context {
        .init(query: query, scope: searchScope, generation: rows.index.generation)
    }

    private var detailPane: some View {
        let results = rows.index.results(query: query, category: category, scope: searchScope)
        let displayed = searchContext
        return VStack(spacing: 0) {
            if isSearching {
                SettingsSearchStrip(results: results) { scope in
                    guard displayed == searchContext, sheet == nil, searchScope != scope else { return }
                    searchSelection = nil
                    searchScope = scope
                }
                // The strip stands over the results, as the panes' own line does.
                .modifier(AOMBareToolbar())
            }
            if rest.isResting {
                Color.clear
            } else {
                content(results, from: displayed)
            }
        }
            .aomButtonDefaults()
            // The Settings window is not under MainShell, so it sets the
            // shell's content default itself: Body text, regular controls.
            .font(AOMFont.body)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            // 9.2: a pane never asks for a taller window. Privacy's header, whose
            // lines may wrap, asked for 550 points: a low window then had an
            // empty strip at its foot, or lost ten points of the page.
            .frame(minHeight: 0, alignment: .top)
            .aomPageGround()
            // Translucent window is the main window's; Settings stays solid.
            .background { AOMColor.canvas.ignoresSafeArea() }
            .navigationTitle(isSearching ? "Search Results" : category.title)
            .toolbar {
                // 9.0 (second pass): Back and Forward sit beside the title and
                // the jump list at the end, as in System Settings; the pane
                // itself starts with its icon, name and purpose.
                ToolbarItemGroup(placement: .navigation) { paneNavigation }
                ToolbarItem(placement: .automatic) { jumpMenu(results.sections) }
                ToolbarItem(placement: .automatic) { SettingsSavedMark() }
            }
    }

    @ViewBuilder private var paneNavigation: some View {
        if let returnQuery, !isSearching {
            Button { backToResults() } label: {
                Label("Back to Results", systemImage: "chevron.backward").labelStyle(.titleAndIcon)
            }
            .help("Back to the results for “\(returnQuery)”")
            .accessibilityLabel("Back to the results for \(returnQuery)")
            .keyboardShortcut("[", modifiers: .command)
        } else {
            Button { category = history.back() } label: { Label("Back", systemImage: "chevron.backward") }
                .disabled(history.previous.isEmpty)
                .keyboardShortcut("[", modifiers: .command)
                .help(history.previous.last.map { "Back to \($0.title) (⌘[)" } ?? "Back")
                .accessibilityLabel("Previous settings pane")
            Button { category = history.forward() } label: { Label("Forward", systemImage: "chevron.forward") }
                .disabled(history.next.isEmpty)
                .keyboardShortcut("]", modifiers: .command)
                .help(history.next.last.map { "Forward to \($0.title) (⌘])" } ?? "Forward")
                .accessibilityLabel("Next settings pane")
        }
    }

    /// The pane's groups by name, when it has more than one screen of them.
    @ViewBuilder private func jumpMenu(_ sections: [SettingsSectionGroup]) -> some View {
        let destinations = isSearching || category.isDashboard ? [] : groups(sections.flatMap(\.items))
        if destinations.count > 2 {
            Menu {
                ForEach(Array(destinations.enumerated()), id: \.offset) { _, group in
                    if let row = group.rows.first {
                        Button(group.title ?? row.title) {
                            guard row.category == category, !isSearching else { return }
                            groupJump = GroupJump(category: category, row: row.id)
                        }
                    }
                }
            } label: {
                Label("Jump To", systemImage: "list.bullet").labelStyle(.iconOnly)
            }
            .help("Go to a section in \(category.title)")
            .accessibilityLabel("Jump to a section")
        }
    }

    // Navigation owns the title and the sidebar owns the icon. Keep a
    // single line of orientation at the top of the scrolling content.
    private var paneHero: some View {
        Text(category.purpose)
            .aomText(AOMFont.body, AOMColor.textGuide)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, AOMSpace.rowInset)
            .accessibilityLabel(category.title + ". " + category.purpose)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func content(_ results: SettingsSearch.Results, from displayed: SettingsSearchNavigation.Context) -> some View {
        let sections = results.sections
        if !isSearching && category.isDashboard {
            // The panes bring their own 16 pt margins and column, like the rest.
            VStack(spacing: 0) {
                paneHero
                    .frame(maxWidth: AOMSize.settingsColumn, alignment: .leading)
                    .padding(.horizontal, AOMSpace.pageMargin)
                    .padding(.top, AOMSpace.x4)
                    .frame(maxWidth: .infinity, alignment: .center)
                switch category {
                case .shortcuts:
                    ShortcutsSettingsView(showsBanner: false,
                                          visit: ShortcutSettingsDestination.Visit(rowID: revealedRowID, token: revealFocusToken))
                case .ai:
                    AOMAISettingsView(visit: revealedRowID, helpers: AnyView(VStack(alignment: .leading, spacing: AOMSpace.x6) {
                        ForEach(Array(groups(SettingsCatalog.helperItems(on: .ai)).enumerated()), id: \.offset) { _, group in
                            groupView(group.title, rows: group.rows)
                        }
                    }))
                case .changed:
                    SettingsChangedPane(changed: changed, show: { go(to: $0) }) {
                        ForEach(SettingsCategory.allCases) { pane in
                            let differing = rows.items.filter { $0.category == pane && changed.rows.contains($0.id) }
                            if !differing.isEmpty { groupView(pane.title, rows: differing) }
                        }
                    }
                default: PermissionsSettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            // 9.15: their line stands over the scrolling part, so nothing ever
            // passes under the title. The bar drew itself as a white strip.
            .modifier(AOMBareToolbar())
        } else if sections.isEmpty, let scope = results.scope {
            ContentUnavailableView {
                Label("No Results in " + scope.title, systemImage: "magnifyingglass")
            } description: {
                Text(results.total > 0 ? "Other panes have matching settings." : "Try a different search.")
            } actions: {
                Button(results.total > 0 ? "Show All Results" : "Clear Filter") {
                    guard displayed == searchContext, sheet == nil else { return }
                    searchSelection = nil
                    searchScope = nil
                }
            }
            .frame(maxHeight: .infinity)
        } else if sections.isEmpty {
            VStack(spacing: AOMSpace.x4) {
                ContentUnavailableView.search(text: query)
                    .fixedSize(horizontal: false, vertical: true)
                Menu("Try Another Search") {
                    ForEach(SettingsSearch.suggestions, id: \.self) { term in
                        Button(term) { if displayed == searchContext, sheet == nil { query = term } }
                    }
                }
                .fixedSize()
                Button("Clear Search") { if displayed == searchContext, sheet == nil { query = "" } }
                    .buttonStyle(AOMSoftButtonStyle())
            }
            .frame(maxHeight: .infinity)
        } else {
            let hits = isSearching ? sections.flatMap(\.items) : []
            let selected = SettingsSearchNavigation.row(in: hits, selected: searchSelectionID)
            ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                    if !isSearching { paneHero }
                    ForEach(sections) { section in
                        if isSearching {
                            // 7.36 (§14): each result group names its way there.
                            groupView(SettingsSearchPath.title(section.category, group: section.items.first?.group),
                                      rows: section.items, from: displayed, selectedID: selected?.id)
                        } else {
                            ForEach(Array(groups(section.items).enumerated()), id: \.offset) { _, group in
                                groupView(group.title, rows: group.rows)
                                    .id("settings.group." + (group.rows.first?.id ?? ""))
                            }
                        }
                    }
                }
                // One column, as the Shortcuts and Permissions panes, so
                // switching panes never moves the cards.
                .frame(maxWidth: AOMSize.settingsColumn, alignment: .leading)
                .padding(.horizontal, AOMSpace.pageMargin)
                .padding(.top, AOMSpace.x4)
                .frame(maxWidth: .infinity, alignment: .center)
                // About has nothing to save.
                if isSearching ? hits.contains(where: { !$0.navigationOnly }) : sections.contains(where: { $0.category != .about }) {
                    footer
                        .frame(maxWidth: AOMSize.settingsColumn, alignment: .leading)
                        .padding(.horizontal, AOMSpace.pageMargin)
                        .padding(.bottom, AOMSpace.x6)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .scrollIndicators(.aomQuiet)
            .background {
                if isSearching {
                    // The existing local bridge is scoped to this window,
                    // excludes sheets and lets marked text keep its keys.
                    PaletteNavigationKeys(handle: { event in
                        navigateSearch(event, hits: hits, from: displayed, proxy: proxy)
                    })
                }
            }
            // A link to a row of the pane that is open already.
            .onChange(of: revealFocusToken) { _, _ in
                guard !isSearching, let row = revealedRowID else { return }
                DispatchQueue.main.async { proxy.scrollTo(row, anchor: .center) }
            }
            .onChange(of: groupJump) { _, request in
                guard let request, !isSearching, request.category == category else { return }
                proxy.scrollTo("settings.group." + request.row, anchor: .top)
            }
            .onChange(of: query) { _, _ in
                if isSearching, let first = hits.first, searchSelectionID == nil {
                    proxy.scrollTo(first.id, anchor: .center)
                }
            }
            .onChange(of: searchScope) { _, _ in
                if isSearching, let first = hits.first, searchSelectionID == nil {
                    proxy.scrollTo(first.id, anchor: .center)
                }
            }
            // Isolated previews only: `--aom-preview-scroll-bottom` or
            // `--aom-preview-scroll-fraction` open a long pane part-way down.
            .defaultScrollAnchor(PreviewScrollAnchor.current)
            .onAppear {
                // Back in the results: the row they were left at.
                if isSearching, let row = searchSelectionID {
                    DispatchQueue.main.async { proxy.scrollTo(row, anchor: .center) }
                    return
                }
                // A revealed result: scroll its row into the middle.
                guard !isSearching, let row = revealedRowID else { return }
                DispatchQueue.main.async { proxy.scrollTo(row, anchor: .center) }
            }
            }
            // Replace the lazy results of a partial search when the full
            // shortcut arrives. The sidebar search field keeps its identity.
            .id(isSearching ? (SettingsSearch.literalShortcutID(query) ?? "search") : category.id)
        }
    }

    private func navigateSearch(_ event: NSEvent, hits: [SettingItem],
                                from displayed: SettingsSearchNavigation.Context, proxy: ScrollViewProxy) -> Bool {
        guard displayed == searchContext, sheet == nil, isSearching,
              let editor = event.window?.firstResponder as? NSTextView, editor.isFieldEditor,
              let action = SettingsSearchNavigation.action(keyCode: event.keyCode, modifiers: event.modifierFlags,
                                                          isRepeat: event.isARepeat, composing: editor.hasMarkedText()),
              let field = editor.delegate as? NSSearchField, field.currentEditor() === editor,
              field.window === event.window, editor.string == query else { return false }
        switch action {
        case .move(let step):
            guard let next = SettingsSearchNavigation.row(in: hits, selected: searchSelectionID, step: step) else { return false }
            searchSelection = .init(query: query, id: next.id)
            proxy.scrollTo(next.id, anchor: .center)
        case .reveal:
            guard let row = SettingsSearchNavigation.row(in: hits, selected: searchSelectionID) else { return false }
            reveal(row, from: displayed)
        }
        return true
    }

    /// D31: from a search result to its place — the category in the sidebar,
    /// the row scrolled into view and marked for a moment.
    private func reveal(_ row: SettingItem, from displayed: SettingsSearchNavigation.Context?) {
        guard let target = displayed?.target(for: row, current: searchContext, sheetOpen: sheet != nil) else { return }
        revealTask?.cancel()
        revealedRowID = target.rowID
        revealFocusToken &+= 1
        setReturn(query.trimmingCharacters(in: .whitespacesAndNewlines), row: row.id)
        query = ""
        category = target.category
        forgetReveal()
    }

    /// To a row, from Changed or from a link elsewhere in AOM ("capture#captureFormat").
    private func go(to row: SettingItem) {
        guard let target = SettingsSearchReveal.target(category: row.category, rowID: row.id, sheetOpen: false) else { return }
        revealTask?.cancel()
        query = ""
        revealedRowID = target.rowID
        category = target.category
        revealFocusToken &+= 1
        forgetReveal()
    }

    private func forgetReveal() {
        revealTask = Task {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run { withAnimation(AOMMotion.resolve(.easeIn(duration: 0.2))) { revealedRowID = nil } }
        }
    }

    /// 7.36 (§14): back to the results a setting was opened from (the
    /// toolbar's Back to Results or Esc), at the row it was opened at.
    private func backToResults() {
        guard let saved = returnQuery, !saved.isEmpty else { return }
        searchSelection = returnRowID.map { .init(query: saved, id: $0) }
        searchScope = returnScope
        query = saved
        setReturn(nil, row: nil)
    }

    private func setReturn(_ text: String?, row: String?) {
        returnQuery = (text?.isEmpty ?? true) ? nil : text
        returnRowID = returnQuery == nil ? nil : row
        returnScope = returnQuery == nil ? nil : searchScope
        storedReturnQuery = returnQuery ?? ""
    }

    /// e.2: the title above the card in the Section style every main-window
    /// page uses, the rows inside with dividers inset to the title text.
    private func groupView(_ title: String?, rows: [SettingItem], from displayed: SettingsSearchNavigation.Context? = nil,
                           selectedID: String? = nil) -> some View {
        let revealCategory = displayed == nil ? nil : rows.first?.category
        return VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
            if let title {
                if let revealCategory, !revealCategory.isDashboard, let first = rows.first {
                    // One path is also the link; don't repeat the pane name at the other edge.
                    Button { reveal(first, from: displayed) } label: {
                        HStack(spacing: AOMSpace.x1) {
                            Text(title).aomText(AOMFont.section, AOMColor.text)
                            Image(systemName: "chevron.forward")
                                .aomText(AOMFont.caption, AOMColor.textGuide)
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, AOMSpace.rowInset)
                        .frame(minHeight: AOMSize.rowStandard)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(AOMRowButtonStyle())
                    .disabled(sheet != nil)
                    .help("Show \(first.title) in \(revealCategory.title)")
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityHint("Opens this section in \(revealCategory.title)")
                } else {
                    AOMSectionTitle(title)
                }
            }
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    Group {
                        if let revealCategory, row.navigationOnly {
                            Button { reveal(row, from: displayed) } label: {
                                row.content.contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(sheet != nil)
                            .help("Open \(row.title) in \(revealCategory.title)")
                            .accessibilityHint("Opens \(revealCategory.title). Escape returns to these results.")
#if DEBUG || AOM_INTERNAL_PREVIEWS
                            .aomPreviewSection("settings.hit." + row.id, ["selected": row.id == selectedID])
#endif
                            .accessibilityAddTraits(.aomSelected(row.id == selectedID))
                            .background { if row.id == selectedID { searchHighlight } }
                            .contextMenu {
                                Button("Show in \(revealCategory.title)") { reveal(row, from: displayed) }
                                    .disabled(sheet != nil)
                            }
                        } else if let revealCategory {
                            // 7.19 (R08): every result has its own way to its place.
                            HStack(spacing: 0) {
                                row.content
                                Button { reveal(row, from: displayed) } label: {
                                    Image(systemName: row.id == selectedID ? "return" : "chevron.forward")
                                        .foregroundStyle(row.id == selectedID ? AOMColor.text : AOMColor.textSecondary)
                                        .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.borderless)
                                .disabled(sheet != nil)
                                .help("Show \(row.title) in \(revealCategory.title)")
                                .accessibilityLabel("Show \(row.title) in \(revealCategory.title)")
                                .accessibilityAddTraits(.aomSelected(row.id == selectedID))
                                .padding(.trailing, AOMSpace.x1)
                            }
                            .background { if row.id == selectedID { searchHighlight } }
                            .contextMenu {
                                Button("Show in \(revealCategory.title)") { reveal(row, from: displayed) }
                                    .disabled(sheet != nil)
                            }
                        } else {
                            row.content
                                .id(changed.turn(row.id))
                                .modifier(SettingChangedMark(title: row.title, keepsValue: !row.stored.isEmpty,
                                                             isChanged: changed.rows.contains(row.id)) { changed.putBack(row) })
                                .background(revealedRowID == row.id ? AOMColor.accent.opacity(0.12) : Color.clear)
                                // D31: the revealed row's control takes keyboard focus.
                                .background {
                                    if revealedRowID == row.id { AOMFocusFirstControl(token: revealFocusToken) }
                                }
                        }
                    }
                    .id(row.id)
                    if index < rows.count - 1 {
                        // Inset to the title text, as `AOMSettingRow` draws it.
                        AOMRowDivider(inset: AOMSpace.rowSymbolInset)
                    }
                }
            }
            .aomCard(padding: 0)
        }
    }

    /// Live switches keep their own system contrast. The outline identifies
    /// the keyboard destination even with a grey accent or without colour.
    private var searchHighlight: some View {
        let shape = RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
        return shape.fill(AOMColor.selectionFill(active: controlActiveState != .inactive).opacity(AOMDim.wash))
            .overlay { shape.strokeBorder(AOMColor.strongLine, lineWidth: 1) }
            .allowsHitTesting(false)
    }

    private var footer: some View {
        Label("Changes are applied and saved automatically.", systemImage: "checkmark.circle")
            .aomText(AOMFont.caption, AOMColor.textGuide)
            .padding(.leading, AOMSpace.x1)
            .padding(.top, AOMSpace.x2)
    }

    private func startTutorial() {
        let window = NSApp.keyWindow
        AppDelegate.current?.showMainWindow()
        window?.close()
        appState.showTutorialRequested = true
    }

    private func openReleaseNotes() {
        if let url = URL(string: "https://github.com/kyw1-2/All-of-MacOS/releases") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Settings › Advanced › Reset Preferences (3.3.3, N333-07): every preference
    /// `PreferenceResetRegistry` names, not nine fixed keys; the alert says
    /// what is kept before anything changes. The title-bar snap and the Dock
    /// and menu-bar gestures read their settings when they act, and the
    /// change notice refreshes the rest that listens; the parts that read
    /// their settings at launch need a reopen, as after a restore.
    private func confirmReset() {
        let alert = NSAlert()
        alert.messageText = "Reset Preferences?"
        alert.informativeText = "Every preference goes back to its default: general, gestures (title bar, Dock and menu bar), "
            + "capture and recording, clipboard, audio and shortcuts.\n\n"
            + "Kept: automations and presets; favorites, aliases, saved searches and link rules; servers, folder backups "
            + "and saved colors; D-days, world clocks and names you gave; clipboard history, pinboards and the apps it "
            + "ignores; captures, recordings and how long their history keeps them; saved window layouts, floating menus, "
            + "key remaps, EQ curves and annotation styles; access granted to AI tools; backups; and whether AOM is paused."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Reset")
        alert.addButton(withTitle: "Cancel")
        guard AOMOverlayActivation.runModal(alert) == .alertFirstButtonReturn else { return }
        SettingsChangeLog.shared.by(.reset)
        let removed = PreferenceResetRegistry.reset(.standard)
        NotificationCenter.default.post(name: .aomSettingChanged, object: nil)
        appState.presetOperationReporter("Preferences Reset", removed.isEmpty
            ? "Every preference was already at its default."
            : "\(removed.count) preference\(removed.count == 1 ? "" : "s") went back to the default. "
                + "Quit and reopen All of MacOS so every part uses the defaults.", .actionNeeded)
    }
}

struct SettingsSectionGroup: Identifiable {
    let category: SettingsCategory
    var items: [SettingItem]
    // A ranked search can return to the same pane further down the list.
    var id: String { category.id + ":" + (items.first?.id ?? "") }
}

/// Settings window sizes the shared scale does not name.
/// One toolbar row with the pane's title at its leading edge, as in System
/// Settings. A SwiftUI `Settings` scene gives its window the preference style
/// (a centred title over a second row) whatever the scene asks for.
private struct AOMUnifiedToolbar: NSViewRepresentable {
    private final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
            // The scene sets its own style once more after the view arrives.
            DispatchQueue.main.async { [weak self] in self?.apply() }
        }
        func apply() { if let window, window.toolbarStyle != .unified { window.toolbarStyle = .unified } }
    }

    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ view: NSView, context: Context) { (view as? Probe)?.apply() }
}

enum SettingsHubMetrics {
    // 9.0-g: 780 × 560, down to 680 × 480 (System Settings' proportions).
    static let windowMinWidth: CGFloat = AOMSize.settingsWindowMin.width
    static let windowIdealWidth: CGFloat = AOMSize.settingsWindow.width
    static let windowMinHeight: CGFloat = AOMSize.settingsWindowMin.height
    static let windowIdealHeight: CGFloat = AOMSize.settingsWindow.height
    static let sheetMinHeight: CGFloat = 560
    static let sheetIdealHeight: CGFloat = 620
}

struct SettingsSheetHost: View {
    let sheet: AdvancedSheet
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(sheet.title).font(AOMFont.headline)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction).aomPrimaryButton()
            }
            .padding(.horizontal, AOMSpace.x4)
            .padding(.vertical, AOMSpace.x3)
            AOMDivider()
            content
        }
    }

    @ViewBuilder
    private var content: some View {
        switch sheet {
        case .gestures: GestureSettingsView()
        case .shortcuts: ShortcutsSettingsView()
        case .permissions: PermissionsSettingsView()
        case .backups: BackupSettingsView()
        case .clipboardDetail: ClipboardSettingsView()
        case .captureDetail: CaptureSettingsView()
        case .linkRules:
            ScrollView {
                PaletteLinkRouterSettingsView()
                    .padding(AOMSpace.x5)
                    .frame(maxWidth: AOMSize.readableWidth, alignment: .leading)
            }
        }
    }
}

extension SettingsCategory {
    /// Settings panes borrow the hue of the tool they configure; the rest
    /// take System Settings' conventions (graphite General, blue Privacy).
    var identity: AOMIdentity {
        switch self {
        case .changed: return .neutral("arrow.uturn.backward")
        case .general: return .neutral("gearshape.fill")
        case .appearance: return AOMIdentity(symbol: "circle.lefthalf.filled", color: AOMBrand.graphite, tint: .ink)
        case .contexts: return AOMIdentity(symbol: "circle.hexagongrid.fill", color: AOMBrand.graphite, tint: .sunrise)
        case .modules: return AOMIdentity(symbol: "square.grid.2x2.fill", color: AOMBrand.graphite, tint: .indigo)
        case .menuBar: return AOMMainTab.menuBar.identity
        case .windows: return AOMMainTab.snapping.identity
        case .input: return AOMIdentity(symbol: "keyboard.fill", color: AOMBrand.graphite, tint: .steel)
        case .capture: return AOMMainTab.capture.identity
        case .clipboard: return AOMMainTab.clipboard.identity
        case .automation: return AOMIdentity(symbol: "hand.draw.fill", color: AOMModule.automation.hue, tint: .amber)
        case .ai: return AOMIdentity(symbol: AOMSymbol.ask, color: AOMModule.capture.hue, tint: .fuchsia)
        case .shortcuts: return AOMIdentity(symbol: "command", color: AOMBrand.graphite, tint: .teal)
        case .permissions: return AOMIdentity(symbol: "hand.raised.fill", color: AOMModule.tiling.hue, tint: .blue)
        case .data: return AOMIdentity(symbol: "externaldrive.fill", color: AOMModule.folderRules.hue, tint: .green)
        case .about: return .neutral("info")
        }
    }
}
