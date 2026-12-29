import AOMCore
import AppKit
import SwiftUI

/// 7.40.2: Edit › Find… (⌘F) and File › New … (⌘N) belong to the selected
/// page. ⌘F was a hidden key monitor in four pages' search fields while the
/// menu showed only a disabled "Search Automations", and ⌘N was a disabled
/// "New Automation" on eleven pages. A page that has a search publishes
/// `pageFind`, one that makes things publishes `pageNewItem` (both through
/// `aomPageFocusedSceneValue`, so only while the page is selected); with
/// neither the menu shows Find… disabled and no New item at all.
struct AOMPageFind {
    let run: () -> Void
}

struct AOMPageNewItem {
    /// The menu title, "New Automation".
    let title: String
    let run: () -> Void
}

/// A one-step AOM placement, scoped to Window Tiling. Never replace
/// AppKit's Edit > Undo, or register a key equivalent in a text editor.
struct AOMPageSnapUndo {
    let run: (() -> Void)?
}

private struct AOMPageSnapUndoKey: FocusedValueKey { typealias Value = AOMPageSnapUndo }
private struct AOMPageFindKey: FocusedValueKey { typealias Value = AOMPageFind }
private struct AOMPageNewItemKey: FocusedValueKey { typealias Value = AOMPageNewItem }

extension FocusedValues {
    var pageSnapUndo: AOMPageSnapUndo? {
        get { self[AOMPageSnapUndoKey.self] }
        set { self[AOMPageSnapUndoKey.self] = newValue }
    }
    var pageFind: AOMPageFind? {
        get { self[AOMPageFindKey.self] }
        set { self[AOMPageFindKey.self] = newValue }
    }
    var pageNewItem: AOMPageNewItem? {
        get { self[AOMPageNewItemKey.self] }
        set { self[AOMPageNewItemKey.self] = newValue }
    }
}

struct AOMPageCommands: Commands {
    @FocusedValue(\.pageSnapUndo) private var snapUndo
    @FocusedValue(\.pageFind) private var find
    @FocusedValue(\.pageNewItem) private var newItem

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            if let newItem {
                Button(newItem.title) { newItem.run() }.keyboardShortcut("n", modifiers: .command)
            }
        }
        // 9.4: paper, through Continuity Camera.
        CommandGroup(after: .newItem) {
            Button("Scan with iPhone…") { AOMFileToolsLauncher.scanWithPhone() }
        }
        CommandGroup(before: .windowArrangement) {
            if let run = snapUndo?.run {
                Button("Undo Last Snap", action: run)
            }
        }
        CommandGroup(before: .textEditing) {
            Button("Find…") { AOMPageFindRouting.perform(find) }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(find == nil && !AOMPageFindRouting.textViewHasFindBar())
        }
    }
}

@MainActor
enum AOMPageFindRouting {
    /// A text view with its own find bar keeps ⌘F (a note, a script).
    static func textViewHasFindBar() -> Bool {
        guard let text = NSApp.keyWindow?.firstResponder as? NSTextView else { return false }
        return !text.isFieldEditor && (text.usesFindBar || text.usesFindPanel)
    }

    static func perform(_ find: AOMPageFind?) {
        if textViewHasFindBar(), let text = NSApp.keyWindow?.firstResponder as? NSTextView {
            let item = NSMenuItem()
            item.tag = Int(NSFindPanelAction.showFindPanel.rawValue)
            text.performFindPanelAction(item)
            return
        }
        find?.run()
    }
}

extension AOMMainTab {
    /// 7.40.2: pages in the order the sidebar shows them: Workspace, then
    /// each group's pages. ⌘1…⌘9 covered the first nine in declaration order
    /// (Automation ⌘2, Capture ⌘4, Folder Rules ⌘9) and four pages had none.
    static var displayOrder: [AOMMainTab] {
        var seen = Set<AOMMainTab>()
        return ([.home] + AOMFeatureGroup.allCases.flatMap(\.tabs) + AOMMainTab.allCases).filter { seen.insert($0).inserted }
    }

    /// ⌘1…⌘9 for the first nine in sidebar order, ⌥⌘1… for the rest.
    var pageShortcut: SwiftUI.KeyboardShortcut? {
        guard let index = Self.displayOrder.firstIndex(of: self) else { return nil }
        if index < 9 { return SwiftUI.KeyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command) }
        guard index < 18 else { return nil }
        return SwiftUI.KeyboardShortcut(KeyEquivalent(Character(String(index - 8))), modifiers: [.command, .option])
    }

    /// The shortcut as the menu writes it ("⌘3", "⌥⌘2").
    var pageShortcutLabel: String? {
        guard let shortcut = pageShortcut else { return nil }
        return (shortcut.modifiers.contains(.option) ? "⌥⌘" : "⌘") + String(shortcut.key.character)
    }
}
