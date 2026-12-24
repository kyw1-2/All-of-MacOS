import AOMCore
import AppKit

/// 9.4: "Paste pictures as files". ⌘V in the Finder with a picture on the
/// clipboard, where the Finder itself has nothing to paste, makes a file of it
/// in the folder in front.
@MainActor
final class FinderPictures {
    static let shared = FinderPictures()
    private static let id = "pictures"

    func apply() {
        guard EverydaySettings.finderPictures else { FinderKeys.shared.release(Self.id); return }
        // After a file that was cut: moving it is what ⌘V means then.
        FinderKeys.shared.claim(.init(id: Self.id, key: .paste, wants: Self.wants, run: { FinderPictures.shared.paste() }), rank: 10)
    }

    /// On the input thread. A clipboard of nothing but a picture is no use in a
    /// name or a search, so the Finder is asked only when there are words too.
    nonisolated private static func wants() -> Bool {
        let types = NSPasteboard.general.types?.map(\.rawValue) ?? []
        guard PastedPicture.choice(of: types) != nil else { return false }
        return !PastedPicture.hasWords(types) || !FinderKeys.isTyping()
    }

    private func paste() {
        let board = NSPasteboard.general
        guard let (type, fileExtension) = PastedPicture.choice(of: board.types?.map(\.rawValue) ?? []),
              let data = board.data(forType: .init(type)) else { return }
        let time = Date()
        Task.detached(priority: .userInitiated) {
            let shown = FinderKeys.folder()
            let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            guard let folder = shown ?? desktop else { return }
            let file = AOMPathPolicy.uniqueURL(folder.appendingPathComponent(PastedPicture.name(at: time, fileExtension: fileExtension)))
            var problem: String?
            if let bytes = PastedPicture.bytes(data, type: type) {
                do { try bytes.write(to: file, options: .withoutOverwriting) } catch { problem = error.localizedDescription }
            } else {
                problem = "The picture couldn't be read."
            }
            let reason = problem
            await MainActor.run {
                guard reason == nil else {
                    GestureHUD.shared.show(title: "Picture not saved", detail: reason, icon: "exclamationmark.triangle")
                    return
                }
                GestureHUD.shared.show(title: file.lastPathComponent, detail: "Saved in \(FileManager.default.displayName(atPath: folder.path))", icon: "photo")
                // Chosen in its window, ready for ↩ and a better name.
                if shown != nil { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            }
        }
    }
}
