import AOMCore
import AppKit
import SwiftUI

// Customize Today: which cards stand under Today's two lists, and the order of
// the quick actions. All of them are off until a person turns one on (9.0-p;
// N023, N025). Control Center's Edit Controls and CARROT's layout editor let
// people choose and arrange; every change here is undoable.

/// The built-in quick actions, in their default order: the six people start
/// most make the first row.
enum WorkspaceQuickActionKind: String, CaseIterable, Identifiable {
    case captureArea, recordScreen, copyText, clipboardHistory, windowSwitcher, dropShelf
    case captureWindow, measureScreen, muteMicrophone

    var layoutID: String { "qa." + rawValue }

    var title: String { aomTitleMetadata.title }

    private var aomTitleMetadata: (title: String, symbol: String, help: String) {
        switch self {
        case .captureArea: return ("Capture Area", "viewfinder", "Captures a part of the screen you select")
        case .captureWindow: return ("Capture Window", "macwindow", "Captures the window you click")
        case .recordScreen: return ("Record Screen", "record.circle", "Starts or stops a screen recording")
        case .copyText: return ("Copy Text", "text.viewfinder", "Copies the text in a part of the screen you select")
        case .clipboardHistory: return ("Clipboard History", "doc.on.clipboard", "Opens the clipboard shelf")
        case .measureScreen: return ("Measure Screen", "ruler", "Measures distances on the screen under the pointer")
        case .dropShelf: return ("Drop Shelf", "tray.and.arrow.down", "Opens a shelf to collect files while you drag")
        case .muteMicrophone: return ("Mute Microphone", "mic.slash", "Mutes or unmutes the microphone")
        case .windowSwitcher: return ("Window Switcher", "rectangle.stack", "Shows every open window to switch to")
        }
    }

    var symbol: String { aomTitleMetadata.symbol }

    /// The module whose hue the tile wears and whose page explains it.
    var module: AOMModule {
        switch self {
        case .captureArea, .captureWindow, .recordScreen, .copyText, .measureScreen: return .capture
        case .clipboardHistory: return .clipboard
        case .dropShelf: return .files
        case .muteMicrophone: return .audio
        case .windowSwitcher: return .tiling
        }
    }

    /// What the tooltip says the tile does (HIG Offering help: the action,
    /// not the control's name).
    var help: String { aomTitleMetadata.help }

    /// The global shortcut shown under the name.
    @MainActor var shortcut: String? {
        let capture: CaptureShortcutAction?
        switch self {
        case .captureArea: capture = .captureArea
        case .captureWindow: capture = .captureWindow
        case .recordScreen: capture = .recordScreen
        case .copyText: capture = .ocr
        case .measureScreen: capture = .measureScreen
        case .dropShelf: capture = .showDropShelf
        case .muteMicrophone: capture = .toggleMicMute
        case .clipboardHistory: return ClipboardShortcuts.shared.shortcut(for: .history)?.displayString
        case .windowSwitcher: capture = .windowSwitcher
        }
        return capture.flatMap { CaptureShortcuts.shared.shortcut(for: $0)?.displayString }
    }

    /// Runs the same entry point as the hotkey and the menus.
    @MainActor func run() {
        switch self {
        case .captureArea: CaptureCoordinator.shared.captureArea()
        case .captureWindow: CaptureCoordinator.shared.captureWindowInteractive()
        case .recordScreen: ScreenRecordingService.shared.toggleRecording()
        case .copyText: CaptureCoordinator.shared.captureText()
        case .clipboardHistory: ClipboardPanelController.shared.show()
        case .measureScreen: ScreenRulerModule.measure()
        case .dropShelf: FilesModule.showShelf()
        case .muteMicrophone: MicMuteModule.toggleMute()
        case .windowSwitcher: WindowSwitcherController.shared.show()
        }
    }
}

/// What Today shows beside its headline and what is next, saved as what is
/// hidden.
@MainActor
final class AOMWorkspaceLayout: ObservableObject {
    static let shared = AOMWorkspaceLayout()
    static let hiddenKey = "AOMTodayHidden"
    /// Until 9.0.0, when every card showed unless it was hidden.
    static let formerHiddenKey = "AOMWorkspaceHidden"
    static let quickActionsKey = "AOMWorkspaceQuickActions"
    /// Which cards a saved choice knew of (9.4): what came later has its own
    /// first state, not "shown because it isn't among the hidden".
    static let knownKey = "AOMTodayKnownCards"

    /// The cards a person can turn on or off, in the order Today shows them.
    enum Part: String, CaseIterable, Identifiable {
        case thisMac, quickActions, work, day, weather, focus, recent, suggestions, ready

        var title: String { words.title }
        var detail: String { words.detail }
        var symbol: String { words.symbol }

        private var words: (title: String, detail: String, symbol: String) {
            switch self {
            case .work: return ("What AOM Did", "Automations, sorted files, captures and copies of the day", "checklist")
            case .day: return ("The Day", "What you made, over a ruler of the day with your plans", "calendar.day.timeline.left")
            case .weather: return ("Weather", "Every hour's weather on the day's own sky", "cloud.sun")
            case .quickActions: return ("Quick Actions", "On the page too, beside the toolbar's Start menu", "bolt")
            case .focus: return ("Focus", "The Focus clock with Start", "timer")
            case .thisMac: return ("This Mac", "Processor, memory, storage, battery and network", "gauge.with.dots.needle.33percent")
            case .recent: return ("Recent", "The last captures and copies", "clock")
            case .suggestions: return ("Suggestions", "Things to try, one button each", "lightbulb")
            case .ready: return ("Ready to Turn On", "How many built-in features are still off", "switch.2")
            }
        }
    }

    struct State: Equatable {
        /// How the Mac is, what AOM did and the day show from the start (9.4:
        /// with the day alone, on a Mac without a calendar, the page was the
        /// weather); every other card is folded until it is turned on.
        /// 9.26: so are the quick actions, which the toolbar's Start has.
        static let standard: Set<String> = [Part.quickActions, .weather, .focus, .recent, .suggestions, .ready].reduce(into: []) { $0.insert($1.rawValue) }
        var hidden = State.standard
        var order = WorkspaceQuickActionKind.allCases
    }

    @Published private(set) var state: State
    private var revision = UUID()
    var hidden: Set<String> { state.hidden }
    var order: [WorkspaceQuickActionKind] { state.order }
    @Published var customizeRequested = false
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Everyone starts with the same cards; a quick action or a suggestion
        // someone hid on the former page stays hidden.
        let former = (defaults.stringArray(forKey: Self.formerHiddenKey) ?? []).filter { $0.hasPrefix("qa.") || $0.hasPrefix("suggest.") }
        state = State(hidden: defaults.stringArray(forKey: Self.hiddenKey)
                          .map { Self.known(Set($0), by: defaults.stringArray(forKey: Self.knownKey)) } ?? State.standard.union(former),
                      order: Self.normalized(defaults.stringArray(forKey: Self.quickActionsKey) ?? []))
    }

    /// Pure: a saved choice, with the cards it couldn't know of as they are
    /// from the start. Before 9.4 it knew all but these two.
    static func known(_ hidden: Set<String>, by saved: [String]?) -> Set<String> {
        let new = saved.map { Set(Part.allCases.map(\.rawValue)).subtracting($0) } ?? [Part.work.rawValue, Part.weather.rawValue]
        return hidden.union(State.standard.intersection(new))
    }

    /// Saved ids in order, unknown ones dropped and new ones appended in
    /// their default place, so an update never loses or duplicates a tile.
    static func normalized(_ saved: [String]) -> [WorkspaceQuickActionKind] {
        var result: [WorkspaceQuickActionKind] = []
        for id in saved {
            if let kind = WorkspaceQuickActionKind(rawValue: id), !result.contains(kind) { result.append(kind) }
        }
        for kind in WorkspaceQuickActionKind.allCases where !result.contains(kind) { result.append(kind) }
        return result
    }

    var isDefault: Bool { state == State() }
    /// The page's last line: what there still is to add.
    var customizeTitle: String {
        invites ? "Add This Mac, Quick Actions and More…" : "Customize Today…"
    }
    /// No card is on: the page offers them in words.
    var invites: Bool { !Part.allCases.contains(where: shows) }

    func shows(_ part: Part) -> Bool { !hidden.contains(part.rawValue) }
    func shows(_ kind: WorkspaceQuickActionKind) -> Bool { !hidden.contains(kind.layoutID) }

    /// The quick actions Today shows, in order.
    var visibleQuickActions: [WorkspaceQuickActionKind] { order.filter(shows) }

    /// A toast belongs to this exact layout edit, not whichever document or
    /// text field most recently registered an undo with the window.
    struct HideReceipt {
        fileprivate let id: String
        fileprivate let name: String
        fileprivate let revision: UUID
    }

    func hide(_ id: String, name: String, undoManager: UndoManager?) -> HideReceipt? {
        guard !hidden.contains(id) else { return nil }
        change("Hide \(name)", undoManager: undoManager) { $0.setHidden(id, true) }
        return HideReceipt(id: id, name: name, revision: revision)
    }

    func show(_ receipt: HideReceipt, undoManager: UndoManager?) -> Bool {
        guard revision == receipt.revision, hidden.contains(receipt.id) else { return false }
        change("Show \(receipt.name)", undoManager: undoManager) { $0.setHidden(receipt.id, false) }
        return true
    }

    func setHidden(_ id: String, _ hide: Bool) {
        var next = state
        if hide { next.hidden.insert(id) } else { next.hidden.remove(id) }
        restore(next)
    }

    var hasHiddenSuggestions: Bool { hidden.contains { $0.hasPrefix("suggest.") } }

    func restoreSuggestions() {
        var next = state
        next.hidden = next.hidden.filter { !$0.hasPrefix("suggest.") }
        restore(next)
    }

    /// Moves a quick action one place earlier (-1) or later (+1) among the
    /// ones Today shows.
    func move(_ kind: WorkspaceQuickActionKind, by offset: Int) {
        let visible = visibleQuickActions
        guard let index = visible.firstIndex(of: kind) else { return }
        let target = index + offset
        guard visible.indices.contains(target) else { return }
        move(kind, before: offset < 0 ? visible[target] : (visible.indices.contains(target + 1) ? visible[target + 1] : nil))
    }

    /// Puts `kind` in front of `target` (nil: at the end).
    func move(_ kind: WorkspaceQuickActionKind, before target: WorkspaceQuickActionKind?) {
        guard kind != target else { return }
        var next = order
        next.removeAll { $0 == kind }
        if let target, let index = next.firstIndex(of: target) {
            next.insert(kind, at: index)
        } else {
            next.append(kind)
        }
        var updated = state
        updated.order = next
        restore(updated)
    }

    func canMove(_ kind: WorkspaceQuickActionKind, by offset: Int) -> Bool {
        let visible = visibleQuickActions
        guard let index = visible.firstIndex(of: kind) else { return false }
        return visible.indices.contains(index + offset)
    }

    func restore(_ next: State) {
        guard next != state else { return }
        let old = state
        revision = UUID()
        state = next
        if old.hidden != next.hidden {
            if next.hidden == State.standard {
                defaults.removeObject(forKey: Self.hiddenKey)
                defaults.removeObject(forKey: Self.knownKey)
            } else {
                defaults.set(next.hidden.sorted(), forKey: Self.hiddenKey)
                defaults.set(Part.allCases.map(\.rawValue), forKey: Self.knownKey)
            }
            defaults.removeObject(forKey: Self.formerHiddenKey)
        }
        if old.order != next.order {
            if next.order == WorkspaceQuickActionKind.allCases { defaults.removeObject(forKey: Self.quickActionsKey) }
            else { defaults.set(next.order.map(\.rawValue), forKey: Self.quickActionsKey) }
        }
    }

    func reset() { restore(State()) }

#if DEBUG || AOM_INTERNAL_PREVIEWS
    /// A preview's own layout, never written to the preferences.
    func preview(_ next: State) { state = next }
#endif

    /// Applies a change as one undoable step named `name` ("Hide Tile").
    func change(_ name: String, undoManager: UndoManager?, _ body: (AOMWorkspaceLayout) -> Void) {
        let before = state
        body(self)
        let after = state
        guard before != after else { return }
        AOMUndo.perform(name, undoManager: undoManager,
                        perform: { [weak self] in self?.restore(after) },
                        revert: { [weak self] in self?.restore(before) })
    }
}

// MARK: - Customize sheet

/// Customize Today (HIG Sheets: a reasonable size, Done as the default,
/// Escape closes it). Switches show or hide each card and quick action; quick
/// actions move with ↑ ↓, or by dragging them on Today.
struct WorkspaceCustomizeSheet: View {
    @ObservedObject var layout: AOMWorkspaceLayout
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var undoManager
    @AppStorage(AOMTodayDetails.hidesPreviews) private var hidesPreviews = false
    @AppStorage(AOMTodayDetails.showsAgents) private var showsAgents = true
    @AppStorage(AOMTodayMacStrip.chartsKey) private var showsCharts = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: AOMSpace.x3) {
                AOMTitleMark(AOMMainTab.home.identity.symbol)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Customize Today").aomText(AOMFont.title, AOMColor.text).accessibilityAddTraits(.isHeader)
                    Text("What stands beside what is next and what waits for you").aomText(AOMFont.callout, AOMColor.textGuide)
                }
                Spacer(minLength: 0)
            }
            .padding(AOMSpace.x5)
#if DEBUG || AOM_INTERNAL_PREVIEWS
            .aomPreviewSection("workspace.customize", ["cards": AOMWorkspaceLayout.Part.allCases.count, "recent": layout.shows(.recent)])
#endif
            AOMDivider()
            ScrollView {
                VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                    AOMSection("Cards") {
                        ForEach(AOMWorkspaceLayout.Part.allCases) { part in
                            AOMToggleRow(part.title, detail: part.detail, symbol: part.symbol, isOn: binding(part.rawValue, name: "Card"))
                        }
                        if layout.hasHiddenSuggestions {
                            AOMSettingRow("Hidden Suggestions", symbol: "lightbulb") {
                                Button("Restore Suggestions") {
                                    layout.change("Restore Suggestions", undoManager: undoManager) { $0.restoreSuggestions() }
                                }
                            }
                        }
                    }
                    AOMSection("Details") {
                        AOMToggleRow("Agent Usage", detail: "How much each coding agent has used, beside what is next", symbol: "terminal", isOn: $showsAgents)
                        AOMToggleRow("Previews of What You Made", detail: "Captures and copies as themselves under Made Today", symbol: "eye",
                                     isOn: Binding(get: { !hidesPreviews }, set: { hidesPreviews = !$0 }))
                        AOMToggleRow("Charts for This Mac", detail: "The last minute and each share as a row of ticks", symbol: "chart.bar", isOn: $showsCharts)
                    }
                    AOMSection("Quick Actions", footer: layout.shows(.quickActions) ? "In the Start menu and on Today, where you can also drag one onto another."
                                                                                    : "In the Start menu, in this order.") {
                        AOMReorderStack(items: layout.order, name: \.title, move: { from, to in
                            let kind = layout.order[from], next = AOMReorderPlan.moved(layout.order, from: from, to: to)
                            layout.change("Move Quick Action", undoManager: undoManager) {
                                $0.move(kind, before: next.indices.contains(to + 1) ? next[to + 1] : nil)
                            }
                        }) { kind, _, handle in quickActionRow(kind, handle) }
                    }
                }
                .padding(AOMSpace.x5)
            }
            AOMDivider()
            HStack(spacing: AOMSpace.x2) {
                Button("Restore Defaults") {
                    layout.change("Reset Today", undoManager: undoManager) { $0.reset() }
                }
                .disabled(layout.isDefault)
                .help("Show the cards Today starts with and restore the suggestions and the quick actions' order")
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction).aomPrimaryButton()
            }
            .padding(.horizontal, AOMSpace.x5)
            .padding(.vertical, AOMSpace.x3)
        }
        .frame(width: 560, height: 520)
        .background(AOMColor.canvas)
    }

    private func quickActionRow(_ kind: WorkspaceQuickActionKind, _ handle: AOMReorderHandle) -> some View {
        AOMSettingRow(kind.title, detail: kind.shortcut, symbol: kind.symbol) {
            HStack(spacing: AOMSpace.x2) {
                Toggle(kind.title, isOn: binding(kind.layoutID, name: "Quick Action"))
                handle
            }
        }
        .aomActionMenu(ring: AOMRadius.well) { handle.actions }
    }

    /// A switch that shows (on) or hides (off) one id, as an undoable step.
    private func binding(_ id: String, name: String) -> Binding<Bool> {
        Binding(get: { !layout.hidden.contains(id) },
                set: { show in
                    layout.change(show ? "Show \(name)" : "Hide \(name)", undoManager: undoManager) {
                        $0.setHidden(id, !show)
                    }
                })
    }
}
