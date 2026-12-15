import AOMCore
import Foundation

/// A clip can expire, be edited or become concealed while Send To stays
/// open. The route (also cached by the panel) has no clip title or text.
struct LauncherClipboardSend: Equatable {
    static let unavailable = "The clip changed, expired or is hidden. Select a visible clip again."
    let intent: ClipboardLibraryIntent
    private let canQueue: Bool

    init?(_ item: QuickCommandPalette.PaletteItem) {
        guard case .clipboard(let source, true)? = item.sourceIntent else { return nil }
        intent = source
        // Sending from Paste Stack must not offer to add it to itself.
        canQueue = item.id.hasPrefix("clipboard.") || item.id.hasPrefix("cliphistory.")
    }

    var route: PaletteSendPayload {
        PaletteSendPayload(text: "", title: "Clipboard Item", clipboardEntry: intent.id)
    }

    @MainActor
    func resolve(in store: ClipboardStore) -> PaletteSendPayload? {
        resolve(store.entries.first { $0.id == intent.id }, concealed: { ClipboardSecretDisplay.conceals($0) })
    }

    func resolve(_ current: ClipboardEntry?, now: Date = Date(),
                 concealed: (ClipboardEntry) -> Bool) -> PaletteSendPayload? {
        guard let entry = intent.resolve(current, now: now),
              entry.kind == .text || entry.kind == .link, !concealed(entry),
              let text = entry.text, !text.isEmpty else { return nil }
        return PaletteSendPayload(text: text, title: entry.title, clipboardEntry: canQueue ? entry.id : nil)
    }
}
