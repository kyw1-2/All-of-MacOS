import AOMCore
import AppKit
import SwiftUI

// Workspace customization (docs/design-3.4.0.md b.15): which parts, module
// tiles and quick actions Workspace shows, and the order of the quick
// actions. Control Center's Edit Controls and CARROT's layout editor let
// people choose and arrange (#222, #253); every change here is undoable
// (#103–#106). Needs attention and the status line can't be hidden.

/// The built-in quick actions, in their default order.
enum WorkspaceQuickActionKind: String, CaseIterable, Identifiable {
    case captureArea, captureWindow, recordScreen, copyText, clipboardHistory
    case measureScreen, dropShelf, muteMicrophone, windowSwitcher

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

/// One restorable layout for both Customize and the sidebar. Revealing a
/// tile may also need to reveal its section and the parent tool groups.
@MainActor
final class AOMWorkspaceLayout: ObservableObject {
    static let shared = AOMWorkspaceLayout()
    static let hiddenKey = "AOMWorkspaceHidden"
    static let quickActionsKey = "AOMWorkspaceQuickActions"
    static let groupsKey = "AOMWorkspaceShowsToolGroups"
    static let singleColumnKey = "AOMWorkspaceSingleColumn"
    static let legacyRecentKey = "AOMWorkspaceShowRecent"

    /// The sections that can be hidden.
    enum Part: String, CaseIterable, Identifiable {
        case tools, productivity, quickActions, recent, today, thisMac
        var title: String {
            switch self {
            case .tools: return "Tools"
            case .productivity: return "Productivity"
            case .quickActions: return "Quick Actions"
            case .recent: return "Recent Work"
            case .today: return "Today"
            case .thisMac: return "This Mac"
            }
        }
        var symbol: String {
            switch self {
            case .tools: return "square.grid.2x2"
            case .productivity: return "folder.badge.gearshape"
            case .quickActions: return "bolt.horizontal"
            case .recent: return "clock.arrow.circlepath"
            case .today: return "chart.bar"
            case .thisMac: return "laptopcomputer"
            }
        }
    }

    struct State: Equatable {
        var hidden: Set<String> = []
        var order = WorkspaceQuickActionKind.allCases
        var toolGroups = false
        var singleColumn = false
    }

    @Published private(set) var state: State
    private var revision = UUID()
    var hidden: Set<String> { state.hidden }
    var order: [WorkspaceQuickActionKind] { state.order }
    @Published var customizeRequested = false
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var hidden = Set(defaults.stringArray(forKey: Self.hiddenKey) ?? [])
        // Either of the two former switches could hide Recent. Honor both
        // until the user edits their layout, then persist just one choice.
        if defaults.object(forKey: Self.legacyRecentKey) as? Bool == false {
            hidden.insert(Part.recent.rawValue)
        }
        state = State(hidden: hidden,
                      order: Self.normalized(defaults.stringArray(forKey: Self.quickActionsKey) ?? []),
                      toolGroups: defaults.bool(forKey: Self.groupsKey),
                      singleColumn: defaults.bool(forKey: Self.singleColumnKey))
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

    func shows(_ part: Part) -> Bool { !hidden.contains(part.rawValue) }
    func shows(_ module: AOMModule) -> Bool { !hidden.contains(Self.tileID(module)) }
    func shows(_ kind: WorkspaceQuickActionKind) -> Bool { !hidden.contains(kind.layoutID) }
    static func tileID(_ module: AOMModule) -> String { "module." + module.rawValue }

    /// The quick actions Workspace shows, in order.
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

    private func section(for module: AOMModule) -> Part {
        AOMHomeView.toolModuleList.contains(module) ? .tools : .productivity
    }

    func showsTile(_ module: AOMModule) -> Bool {
        state.toolGroups && shows(section(for: module)) && shows(module)
    }

    func setTile(_ module: AOMModule, visible: Bool) {
        var next = state
        let id = Self.tileID(module)
        if visible {
            next.toolGroups = true
            next.hidden.remove(section(for: module).rawValue)
            next.hidden.remove(id)
        } else {
            next.hidden.insert(id)
        }
        restore(next)
    }

    var hasHiddenSuggestions: Bool { hidden.contains { $0.hasPrefix("suggest.") } }

    func restoreSuggestions() {
        var next = state
        next.hidden = next.hidden.filter { !$0.hasPrefix("suggest.") }
        restore(next)
    }

    /// Moves a quick action one place earlier (-1) or later (+1) among the
    /// ones Workspace shows.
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
        let migrate = defaults.object(forKey: Self.legacyRecentKey) != nil
        if migrate || old.hidden != next.hidden {
            if next.hidden.isEmpty { defaults.removeObject(forKey: Self.hiddenKey) }
            else { defaults.set(next.hidden.sorted(), forKey: Self.hiddenKey) }
            if migrate { defaults.removeObject(forKey: Self.legacyRecentKey) }
        }
        if old.order != next.order {
            if next.order == WorkspaceQuickActionKind.allCases { defaults.removeObject(forKey: Self.quickActionsKey) }
            else { defaults.set(next.order.map(\.rawValue), forKey: Self.quickActionsKey) }
        }
        if old.toolGroups != next.toolGroups { defaults.set(next.toolGroups, forKey: Self.groupsKey) }
        if old.singleColumn != next.singleColumn { defaults.set(next.singleColumn, forKey: Self.singleColumnKey) }
    }

    func reset() { restore(State()) }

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

/// Customize Workspace (HIG Sheets: a reasonable size, Done as the default,
/// Escape closes it). Switches show or hide each part, tile and quick
/// action; quick actions move with ↑ ↓ (or by dragging them on Workspace).
struct WorkspaceCustomizeSheet: View {
    @ObservedObject var layout: AOMWorkspaceLayout
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: AOMSpace.x3) {
                AOMModuleBadge(symbol: "slider.horizontal.3", size: AOMIcon.tileBadge)
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    Text("Customize Workspace")
                        .aomText(AOMFont.title, AOMColor.text)
                    Text("Choose what appears on Now. Status and important alerts stay visible.")
                        .aomText(AOMFont.callout, AOMColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(AOMSpace.x5)
#if DEBUG || AOM_INTERNAL_PREVIEWS
            .aomPreviewSection("workspace.customize", ["toolGroups": layout.state.toolGroups, "recent": layout.shows(.recent)])
#endif
            AOMDivider()
            ScrollView {
                VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                    AOMSection("On Workspace") {
                        ForEach([AOMWorkspaceLayout.Part.recent, .quickActions, .today, .thisMac]) { part in
                            AOMToggleRow(part.title, symbol: part.symbol, isOn: binding(part.rawValue, name: "Section"))
                        }
                        AOMToggleRow("Show Tool Groups", detail: "Add Tools and Productivity below your work.",
                                     symbol: "square.grid.2x2", isOn: option(\.toolGroups, name: "Tool Groups"))
                        if layout.hasHiddenSuggestions {
                            AOMSettingRow("Hidden Suggestions", symbol: "lightbulb") {
                                Button("Restore Suggestions") {
                                    layout.change("Restore Suggestions", undoManager: undoManager) { $0.restoreSuggestions() }
                                }
                            }
                        }
                    }
                    AOMSection("Quick Actions", footer: "Drag a quick action on Workspace to move it, too.") {
                        ForEach(layout.order) { kind in
                            quickActionRow(kind)
                        }
                    }
                    .disabled(!layout.shows(.quickActions))
                    AOMSection("Tool Layout") {
                        AOMToggleRow("Single Column", detail: "Stack tool tiles and utilities in one column.",
                                     symbol: "rectangle.grid.1x2", isOn: option(\.singleColumn, name: "Single Column"))
                        ForEach([AOMWorkspaceLayout.Part.tools, .productivity]) { part in
                            AOMToggleRow(part.title, symbol: part.symbol, isOn: binding(part.rawValue, name: "Section"))
                                .disabled(!layout.state.toolGroups)
                        }
                    }
                    moduleSection("Tools", modules: AOMHomeView.toolModuleList, part: .tools)
                    moduleSection("Productivity", modules: AOMHomeView.productivityModuleList, part: .productivity)
                }
                .padding(AOMSpace.x5)
            }
            AOMDivider()
            HStack(spacing: AOMSpace.x2) {
                Button("Reset Layout") {
                    layout.change("Reset Layout", undoManager: undoManager) { $0.reset() }
                }
                .disabled(layout.isDefault)
                .help("Restore the original sections, suggestions and quick action order")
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

    private func moduleSection(_ title: String, modules: [AOMModule], part: AOMWorkspaceLayout.Part) -> some View {
        AOMSection("\(title) tiles") {
            ForEach(modules) { module in
                AOMToggleRow(module.title, symbol: module.symbol,
                             isOn: binding(AOMWorkspaceLayout.tileID(module), name: "Tile"))
            }
        }
        .disabled(!layout.state.toolGroups || !layout.shows(part))
    }

    private func quickActionRow(_ kind: WorkspaceQuickActionKind) -> some View {
        AOMSettingRow(kind.title, detail: kind.shortcut, symbol: kind.symbol) {
            HStack(spacing: AOMSpace.x1) {
                AOMIconButton("chevron.up", label: "Move \(kind.title) Up") {
                    layout.change("Move Quick Action", undoManager: undoManager) { $0.move(kind, by: -1) }
                }
                .disabled(!layout.shows(kind) || !layout.canMove(kind, by: -1))
                AOMIconButton("chevron.down", label: "Move \(kind.title) Down") {
                    layout.change("Move Quick Action", undoManager: undoManager) { $0.move(kind, by: 1) }
                }
                .disabled(!layout.shows(kind) || !layout.canMove(kind, by: 1))
                Toggle(kind.title, isOn: binding(kind.layoutID, name: "Quick Action"))
            }
        }
    }

    private func option(_ path: WritableKeyPath<AOMWorkspaceLayout.State, Bool>, name: String) -> Binding<Bool> {
        Binding(get: { layout.state[keyPath: path] }, set: { value in
            layout.change(name, undoManager: undoManager) { current in
                var next = current.state
                next[keyPath: path] = value
                current.restore(next)
            }
        })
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
