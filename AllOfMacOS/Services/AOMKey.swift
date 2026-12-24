import AOMCore
import AppKit
import Carbon.HIToolbox

/// 9.3 (U8): every key of AOM's own that can be changed, read and set in one
/// place. What a screen says of one is `keys`, never written down: it would be
/// wrong once the key is changed.
enum AOMKey: Hashable, Identifiable {
    case launcher, quickEntry
    case capture(CaptureShortcutAction)
    case text(TextCaptureShortcutAction)
    case clip(ClipboardShortcuts.Command)
    /// A launcher row that was given a key, by its item.
    case row(String)

    var id: String {
        switch self {
        case .launcher: return "launcher"
        case .quickEntry: return "quickEntry"
        case .capture(let action): return "capture." + action.rawValue
        case .text(let action): return "text." + action.rawValue
        case .clip(let command): return "clip." + command.rawValue
        case .row(let item): return "row." + item
        }
    }

    @MainActor static var all: [AOMKey] {
        [.launcher, .quickEntry] + CaptureShortcutAction.allCases.map(AOMKey.capture) + ClipboardShortcuts.Command.allCases.map(AOMKey.clip)
            + TextCaptureShortcutAction.allCases.map(AOMKey.text) + PaletteHotkeyStore.shared.bindings.map { .row($0.itemID) }
    }

    @MainActor var title: String {
        switch self {
        case .launcher: return "Launcher"
        case .quickEntry: return "Quick Entry"
        case .capture(let action): return action.displayName
        case .text(let action): return action.displayName
        case .clip(let command): return command.title
        case .row(let item): return PaletteHotkeyStore.shared.binding(for: item)?.title ?? EverydayCommand(itemID: item)?.title ?? item
        }
    }

    @MainActor var shortcut: KeyboardShortcut? {
        switch self {
        case .launcher: return PaletteHotkeyRules.launcherShortcut()
        case .quickEntry:
            let key = QuickEntryShortcut.current
            guard let carbon = key.carbonModifiers else { return nil }
            return KeyboardShortcut(keyCode: UInt16(key.keyCode), modifiers: Self.flags(carbon))
        case .capture(let action): return CaptureShortcuts.shared.shortcut(for: action)
        case .text(let action): return TextCaptureShortcuts.shared.shortcut(for: action)
        case .clip(let command): return ClipboardShortcuts.shared.shortcut(for: command)
        case .row(let item): return PaletteHotkeyStore.shared.binding(for: item)?.shortcut
        }
    }

    /// "⇧⌘V"; nil when it has none.
    @MainActor var keys: String? { shortcut?.displayString }

    /// The launcher's and Quick Entry's are chosen from a list instead.
    var isRecorded: Bool { self != .launcher && self != .quickEntry }

    /// Throws where the key is refused; the one it had goes on working.
    @MainActor func set(_ shortcut: KeyboardShortcut?) throws {
        switch self {
        case .launcher, .quickEntry: break
        case .capture(let action): CaptureShortcuts.shared.setShortcut(shortcut, for: action)
        case .text(let action): TextCaptureShortcuts.shared.setShortcut(shortcut, for: action)
        case .clip(let command): ClipboardShortcuts.shared.setShortcut(shortcut, for: command)
        case .row(let item):
            if let shortcut { try PaletteHotkeyStore.shared.set(shortcut, for: item, title: title) } else { PaletteHotkeyStore.shared.remove(item) }
            AOMKeyChanges.shared.changed()
        }
    }

    static func flags(_ carbon: UInt32) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if carbon & UInt32(cmdKey) != 0 { flags.insert(.command) }
        if carbon & UInt32(optionKey) != 0 { flags.insert(.option) }
        if carbon & UInt32(controlKey) != 0 { flags.insert(.control) }
        if carbon & UInt32(shiftKey) != 0 { flags.insert(.shift) }
        return flags
    }

    // MARK: Used twice

    /// One key that does more than one thing.
    struct Overlap: Identifiable, Equatable {
        let shortcut: KeyboardShortcut
        let keys: [AOMKey]
        /// Automations and macOS's own keys, by name.
        let others: [String]
        var id: String { shortcut.displayString }
    }

    /// Pure: which of `keys` share a combination, with each other or with one of `others`.
    static func overlaps(_ keys: [(key: AOMKey, shortcut: KeyboardShortcut)], others: [(name: String, shortcut: KeyboardShortcut)]) -> [Overlap] {
        var seen: [KeyboardShortcut] = []
        return keys.compactMap { entry in
            guard !seen.contains(where: { PaletteHotkeyRules.same($0, entry.shortcut) }) else { return nil }
            seen.append(entry.shortcut)
            let own = keys.filter { PaletteHotkeyRules.same($0.shortcut, entry.shortcut) }.map(\.key)
            let rest = others.filter { PaletteHotkeyRules.same($0.shortcut, entry.shortcut) }.map(\.name)
            return own.count + rest.count > 1 ? Overlap(shortcut: entry.shortcut, keys: own, others: rest) : nil
        }
    }

    @MainActor static func overlaps() -> [Overlap] {
        overlaps(all.compactMap { key in key.shortcut.map { (key, $0) } }, others: otherUses())
    }

    /// Who has `shortcut` already, for a recorder that refuses it.
    @MainActor static func owners(of shortcut: KeyboardShortcut, except key: AOMKey) -> [String] {
        all.filter { $0 != key && $0.shortcut.map { PaletteHotkeyRules.same($0, shortcut) } == true }.map(\.title)
            + otherUses().filter { PaletteHotkeyRules.same($0.shortcut, shortcut) }.map(\.name)
    }

    @MainActor private static func otherUses() -> [(name: String, shortcut: KeyboardShortcut)] {
        let automations: [(name: String, shortcut: KeyboardShortcut)] =
            automationKeys(AppState.current?.currentPreset.triggers ?? []).map { ($0.name, $0.shortcut) }
        return automations + PaletteHotkeyStore.macOSKeys().map { ("macOS: \($0.name)", $0.shortcut) }
    }

    /// An automation's key, by the name it has where a key is used twice.
    struct AutomationKey: Equatable {
        let name: String
        let shortcut: KeyboardShortcut
    }

    /// Pure: the keys of the automations that are on.
    static func automationKeys(_ triggers: [Trigger]) -> [AutomationKey] {
        triggers.compactMap { trigger in
            guard trigger.isEnabled, case .keyboardShortcut(let key) = trigger.input else { return nil }
            return AutomationKey(name: "Automation: \(trigger.displayName)", shortcut: key)
        }
    }
}
