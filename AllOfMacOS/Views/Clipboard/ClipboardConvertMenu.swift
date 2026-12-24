import AOMCore
import AppKit
import SwiftUI

/// 9.4 (U17; Advanced Paste): ⌥↩ on the ⇧⌘V shelf opens the recipes that make
/// something else of the clip, under its card. One that would paste it as it is,
/// or can't read it, isn't in the list.
@MainActor
enum ClipboardConvertMenu {
    /// ⌥, or ⇧ where ⌥ already pastes plain text.
    static var modifier: ClipboardPreferences.Modifier { ClipboardPreferences.shared.plainModifier == .option ? .shift : .option }

    static func isAsked(_ event: NSEvent) -> Bool {
        [36, 76].contains(event.keyCode) && event.modifierFlags.intersection([.command, .option, .control, .shift]) == modifier.flags
    }

    /// Those that work on every text and change at least one.
    nonisolated static func fitting(_ texts: [String], own: [PasteRecipe]) -> [ClipboardRewrite] {
        guard !texts.isEmpty else { return [] }
        return (ClipboardRecipe.allCases.map(ClipboardRewrite.builtIn) + own.map(ClipboardRewrite.recipe)).filter { rewrite in
            var changes = false
            for text in texts {
                guard let new = try? rewrite.apply(to: text), !new.isEmpty else { return false }
                if new != text { changes = true }
            }
            return changes
        }
    }

    static func show(_ rewrites: [ClipboardRewrite], under id: UUID, use: @escaping @MainActor (ClipboardRewrite) -> Void) {
        guard let card = ClipboardCardAnchor.views.object(forKey: id as NSUUID), card.window != nil else { return }
        let lines = rewrites.enumerated().map { index, rewrite in
            var line = AOMBarAction.choice(rewrite.title, id: "\(index)", help: help(rewrite)) { use(rewrite) }
            // 1 to 9 choose without the arrows.
            if index < 9 { line.key = .init(KeyEquivalent(Character("\(index + 1)")), modifiers: []) }
            return line
        }
        AOMActionBarModel.menu("Paste As", lines).popUp(positioning: nil, at: NSPoint(x: 0, y: -AOMSpace.x1), in: card)
    }

    private static func help(_ rewrite: ClipboardRewrite) -> String? {
        switch rewrite {
        case .builtIn(let recipe): recipe.help
        case .recipe(let recipe): recipe.note
        }
    }
}

/// Where a chosen card is, for what opens under it.
struct ClipboardCardAnchor: NSViewRepresentable {
    let id: UUID
    @MainActor static let views = NSMapTable<NSUUID, NSView>.strongToWeakObjects()

    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) { Self.views.setObject(view, forKey: id as NSUUID) }
}
