import AOMCore
import AppKit
import SwiftUI

/// Filter the names, not the action closures. Indices always address the
/// original stamped action list; a filtered row can never acquire a new verb.
enum LauncherActionPanel {
    enum Group: String, Equatable { case primary = "Primary", related = "Actions", share = "Share", configure = "Configure", manage = "Manage", favorites = "Favorites" }
    enum Editor: String, Equatable {
        case hotkey, alias, quickKey
        /// Alias and Quick Key are typed in a field; a hotkey is recorded.
        var isText: Bool { self != .hotkey }
    }

    struct Row: Identifiable, Equatable {
        let index: Int
        let heading: Group?
        var id: Int { index }
    }

    /// One rendering of the footer, the inspector and its field shares one
    /// filter pass. It is never stored between renders. Execution re-checks
    /// the stamped target against the current source, not this presentation.
    struct Listing {
        let actions: [QuickCommandPalette.PaletteAction]
        let rows: [Row]

        init(_ actions: [QuickCommandPalette.PaletteAction], query: String) {
            self.actions = actions
            rows = actions.isEmpty ? [] : LauncherActionPanel.rows(actions, query: query)
        }

        func contains(_ index: Int) -> Bool { rows.contains { $0.index == index } }
    }

    /// Compact panels replace the list but still need both a visible subject
    /// and a field. Wider panels align that field exactly with its column.
    static func fieldWidth(in width: CGFloat) -> CGFloat {
        let column = QuickCommandPalette.Inspector.actions.width(in: width)
        return column < width ? column : (width * 0.55).rounded()
    }

    static func rows(_ actions: [QuickCommandPalette.PaletteAction], query: String) -> [Row] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            var previous: Group?
            return actions.enumerated().map { index, action in
                let group = index == 0 ? .primary : action.panelGroup ?? (action.isDestructive ? .manage : .related)
                defer { previous = group }
                return Row(index: index, heading: group != previous ? group : nil)
            }
        }
        guard let fuzzy = PaletteFuzzy.Query(text) else { return [] }
        let needle = text.lowercased()
        let matches: [(index: Int, rank: Int, score: Int)] = actions.enumerated().compactMap { index, action in
            let title = action.title.lowercased()
            if title == needle { return (index, 0, 0) }
            if title.hasPrefix(needle) { return (index, 1, 0) }
            if title.localizedCaseInsensitiveContains(needle) { return (index, 2, 0) }
            if matchesIntent(action, term: needle) { return (index, 3, 0) }
            guard let score = PaletteFuzzy.score(fuzzy, text: action.title) else { return nil }
            return (index, 4, -score)
        }
        // Prefer definite matches in this tiny, action-bearing list. Use
        // fuzzy completion only when nothing contains the query; “set”
        // must not put “Send To” under the next Return press.
        let hasDefinite = matches.contains { $0.rank < 4 }
        return matches.filter { !hasDefinite || $0.rank < 4 }
            .sorted { ($0.rank, $0.score, $0.index) < ($1.rank, $1.score, $1.index) }
            .map { Row(index: $0.index, heading: nil) }
    }

    /// Search only verbs offered on this item, never content, hidden
    /// commands or global aliases. In particular "pin" can't mean "unpin".
    private static func matchesIntent(_ action: QuickCommandPalette.PaletteAction, term: String) -> Bool {
        guard !action.isDestructive else { return false }
        switch action.inlineEditor {
        case .hotkey: return ["shortcut", "key binding", "단축키", "핫키"].contains(term)
        case .alias: return ["nickname", "별칭", "별명"].contains(term)
        case .quickKey: return ["quick key", "퀵 키", "단축어"].contains(term)
        case nil: break
        }
        guard case .editFavorite(let edit, _) = action.effect else { return false }
        if term == "즐겨찾기" || term == "favourite" || term == "favourites" { return true }
        switch edit {
        case .add: return ["pin", "star", "고정", "즐겨찾기 추가"].contains(term)
        case .remove: return ["unpin", "unstar", "고정 해제", "즐겨찾기 해제", "즐겨찾기 제거"].contains(term)
        case .up: return ["위로", "즐겨찾기 위로"].contains(term)
        case .down: return ["아래로", "즐겨찾기 아래로"].contains(term)
        }
    }

    static func selectedIndex(_ previous: Int, rows: [Row]) -> Int? {
        if rows.contains(where: { $0.index == previous }) { return previous }
        return rows.first?.index
    }

    static func move(_ previous: Int, by offset: Int, rows: [Row]) -> Int? {
        guard let first = rows.first else { return nil }
        guard let offsetInRows = rows.firstIndex(where: { $0.index == previous }) else { return first.index }
        return rows[min(rows.count - 1, max(0, offsetInRows + offset))].index
    }

    static func keys(index: Int, selected: Int, item: QuickCommandPalette.PaletteItem,
                     action: QuickCommandPalette.PaletteAction) -> [String] {
        var keys = index == selected ? ["↩"] : []
        if index == 1, !item.secondaries.isEmpty { keys.append("⌘↩") }
        if index == 2, item.shiftReturnAction != nil { keys.append("⇧↩") }
        if action.panelGroup == .share && item.canSend { keys.append("⌥↩") }
        return keys
    }

    enum Escape: Equatable { case finishEditor, clearFilter, returnToResults }

    static func escape(editor: Editor?, query: String, composing: Bool) -> Escape? {
        guard !composing else { return nil }
        if editor != nil { return .finishEditor }
        return query.isEmpty ? .returnToResults : .clearFilter
    }

    static func ownsRecorderShortcut(_ shortcut: KeyboardShortcut) -> Bool {
        let flags = shortcut.modifiers.intersection(PaletteHotkeyRules.mask)
        let returnModifiers: [NSEvent.ModifierFlags] = [.command, .option, .shift]
        if [36, 76].contains(shortcut.keyCode), returnModifiers.contains(flags) { return true }
        if flags == .command, [40, 43, 35, 33, 24, 27, 18, 19, 20, 21, 23, 22, 26, 28, 25].contains(shortcut.keyCode) {
            return true
        }
        if flags == .control, [45, 35].contains(shortcut.keyCode) { return true }
        return shortcut.keyCode == 48 && (flags == .control || flags == [.control, .shift])
    }

    /// Esc and Return are controls only without modifiers. Repeats must
    /// neither replace a proposal nor save it multiple times.
    enum RecorderKey: Equatable { case cancel, save, capture(KeyboardShortcut), ignore }
    static func recorderKey(code: UInt16, modifiers: NSEvent.ModifierFlags, repeated: Bool) -> RecorderKey {
        guard !repeated, ![54, 55, 56, 57, 58, 59, 60, 61, 62, 63].contains(code) else { return .ignore }
        let flags = modifiers.intersection(PaletteHotkeyRules.mask)
        if flags.isEmpty, code == 53 { return .cancel }
        if flags.isEmpty, code == 36 || code == 76 { return .save }
        if flags.isEmpty, code == 48 { return .ignore }
        return .capture(KeyboardShortcut(keyCode: code, modifiers: flags))
    }
}

/// Root-search aliases are local to this Mac and attach to a durable item
/// ID. They are not global shortcuts and never bypass the current scope.
@MainActor
final class LauncherAliasStore: ObservableObject {
    static let shared = LauncherAliasStore()
    private static let key = "AOMLauncherAliases.v1"
    private let defaults: UserDefaults?
    @Published private(set) var aliases: [String: String]

    enum Problem: LocalizedError, Equatable {
        case invalid, reserved, duplicate
        var errorDescription: String? {
            switch self {
            case .invalid: "Use 1–32 characters, including a letter. Numbers, hyphens and underscores are allowed."
            case .reserved: "That name is already a command or a quicklink."
            case .duplicate: "That alias is already assigned to another result."
            }
        }
    }

    init(defaults: UserDefaults? = nil) {
        let storage: UserDefaults? = defaults ?? ((PresetManager.isRunningTests || PresetManager.isUIPreview) ? nil : .standard)
        self.defaults = storage
        aliases = storage?.dictionary(forKey: Self.key) as? [String: String] ?? [:]
    }

    nonisolated static func canonical(_ input: String) -> String {
        input.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping.lowercased()
    }

    func set(_ text: String, for itemID: String, reserved: Set<String> = []) throws {
        let alias = Self.canonical(text)
        guard (1...32).contains(alias.count),
              alias.contains(where: \.isLetter),
              alias.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else { throw Problem.invalid }
        guard !reserved.contains(alias) else { throw Problem.reserved }
        guard !aliases.contains(where: { $0.key != itemID && $0.value == alias }) else { throw Problem.duplicate }
        guard aliases[itemID] != alias else { return }
        aliases[itemID] = alias
        defaults?.set(aliases, forKey: Self.key)
    }

    func remove(_ itemID: String) {
        guard aliases.removeValue(forKey: itemID) != nil else { return }
        defaults?.set(aliases, forKey: Self.key)
    }
}

extension QuickCommandPalette {
    struct InlineActionEditor: Equatable {
        let kind: LauncherActionPanel.Editor
        let target: ActionTarget
        let scope: SearchScope
        var alias = ""
        var proposal: KeyboardShortcut?
        var error: String?
    }

    func beginInlineActionEditor(_ kind: LauncherActionPanel.Editor, item: PaletteItem) {
        guard navigation.isRoot, item.hotkeyable, !item.isDimmed,
              !kind.isText || Self.canHaveAlias(item) else { return }
        selectedID = item.id
        let target = ActionTarget(item: item, actions: panelActions(item))
        actionTarget = target
        let typed = kind == .quickKey ? quickKeys.key(for: item.id) : aliasStore.aliases[item.id]
        inlineActionEditor = InlineActionEditor(kind: kind, target: target, scope: searchScope, alias: typed ?? "")
        isActionSearchFocused = false
        isAliasFieldFocused = kind.isText
        if kind == .hotkey { startInlineCapture() }
    }

    func startInlineCapture() {
        guard !holdsInlineCapture, !PresetManager.isUIPreview else { return }
        KeyboardMonitor.beginShortcutRecording()
        hotkeys.suspend()
        holdsInlineCapture = true
    }

    func releaseInlineCapture() {
        guard holdsInlineCapture else { return }
        holdsInlineCapture = false
        KeyboardMonitor.endShortcutRecording()
        hotkeys.resume()
    }

    func finishInlineActionEditor(returnFocus: Bool = true) {
        releaseInlineCapture()
        inlineActionEditor = nil
        isAliasFieldFocused = false
        if returnFocus && showsActions { isActionSearchFocused = true }
    }

    func actionEscape() {
        let composing = (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() == true
        switch LauncherActionPanel.escape(editor: inlineActionEditor?.kind, query: actionQuery, composing: composing) {
        case .finishEditor: finishInlineActionEditor()
        case .clearFilter: actionQuery = ""; isActionSearchFocused = true
        case .returnToResults: actionTarget = nil
        case nil: break
        }
    }

    func handleInlineHotkey(_ event: NSEvent) -> Bool {
        guard inlineActionEditor?.kind == .hotkey else { return false }
        let flags = event.modifierFlags.intersection(PaletteHotkeyRules.mask)
        // Keep keyboard access to Save/Cancel/Clear, even while recording.
        if event.keyCode == 48, flags.isDisjoint(with: [.command, .option, .control]) { return false }
        switch LauncherActionPanel.recorderKey(code: event.keyCode, modifiers: flags, repeated: event.isARepeat) {
        case .cancel: finishInlineActionEditor()
        case .save: saveInlineActionEditor()
        case .capture(let proposal):
            inlineActionEditor?.proposal = proposal
            if let target = inlineActionEditor?.target {
                inlineActionEditor?.error = inlineHotkeyProblem(proposal, itemID: target.id)
            }
        case .ignore: break
        }
        return true
    }

    private func inlineHotkeyProblem(_ shortcut: KeyboardShortcut, itemID: String) -> String? {
        if LauncherActionPanel.ownsRecorderShortcut(shortcut) { return "This key is used inside the launcher." }
        if let problem = PaletteHotkeyRules.problem(with: shortcut) { return problem }
        return hotkeys.owner(of: shortcut, excluding: itemID, triggers: appState.currentPreset.triggers)
            .map { "Already used by \($0)" }
    }

    func saveInlineActionEditor(clear: Bool = false) {
        guard let editor = inlineActionEditor, editor.scope == searchScope, navigation.isRoot,
              let target = actionTarget, target == editor.target, let item = selection(in: results),
              target.matches(item, actions: panelActions(item)), !PresetManager.isUIPreview else { return }
        do {
            switch editor.kind {
            case .hotkey:
                if clear {
                    releaseInlineCapture()
                    hotkeys.remove(item.id)
                } else {
                    guard let proposal = editor.proposal else { return }
                    if let problem = inlineHotkeyProblem(proposal, itemID: item.id) {
                        inlineActionEditor?.error = problem
                        return
                    }
                    if let system = hotkeys.usages(of: proposal, triggers: []).first(where: { $0.kind == .macOS }) {
                        inlineActionEditor?.error = "Already used by \(system.title)"
                        return
                    }
                    releaseInlineCapture() // Carbon must test the real global registration on Save.
                    _ = try hotkeys.set(proposal, for: item.id, title: item.title, triggers: appState.currentPreset.triggers)
                }
            case .alias:
                if clear { aliasStore.remove(item.id) }
                else { try aliasStore.set(editor.alias, for: item.id, reserved: reservedLauncherAliases) }
            case .quickKey:
                if clear { quickKeys.remove(item.id) }
                else { try quickKeys.set(editor.alias, for: item.id) }
            }
            finishInlineActionEditor()
            actionTarget = ActionTarget(item: item, actions: panelActions(item))
            actionIndex = LauncherActionPanel.rows(panelActions(item), query: actionQuery).first?.index ?? -1
            sourcesChanged()
            screens.show(clear ? "Removed" : "Saved for “\(item.title)”")
        } catch {
            inlineActionEditor?.error = error.localizedDescription
            if editor.kind == .hotkey { startInlineCapture() }
        }
    }

    static func canHaveAlias(_ item: PaletteItem) -> Bool {
        // Quicklinks already have a dedicated keyword; an alias must not
        // fight that parser. Other eligible root providers have stable IDs.
        canHaveHotkey(item) && item.section != .quicklinks && item.id != "brew.lookup"
    }

    var reservedLauncherAliases: Set<String> {
        let builtIn = Self.screenCommands.flatMap(\.aliases) + LauncherTool.entries.flatMap(\.aliases)
        return Set((builtIn + quicklinks.links.map(\.keyword)).map(LauncherAliasStore.canonical))
    }
}
