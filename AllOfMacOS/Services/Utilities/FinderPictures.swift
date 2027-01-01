import AOMCore
import AppKit

/// 9.4: "Paste pictures as files". ⌘V in the Finder with a picture on the
/// clipboard, where the Finder itself has nothing to paste, makes a file of it
/// in the folder in front.
@MainActor
final class FinderPictures {
    static let shared = FinderPictures()
    /// After "finderCut", as the names go: with a file that was cut, moving it is what ⌘V means.
    private static let claim = "finderPictures"

    func apply() {
        guard EverydaySettings.finderPictures else { AOMFrontAppKeys.shared.set(Self.claim, nil); return }
        AOMFrontAppKeys.shared.set(Self.claim, AOMFrontAppKeys.Claim(
            chords: [KeyTapChord(keyCode: AOMLetterKeys.codeOrUsual("v"), modifiers: CGEventFlags.maskCommand.rawValue)],
            wants: { $0.bundleIdentifier == FinderInFront.bundleID },
            judge: { _ in Self.types().map { PastedPicture.choice(of: $0) != nil } == true ? .ask : .theirs },
            answer: { key in key.standing == .asked && key.kind == .down && !key.isRepeat && FinderPictures.shared.takes() },
            letGo: {}))
    }

    nonisolated private static func types() -> [String]? { NSPasteboard.general.types?.map(\.rawValue) }

    /// A clipboard of nothing but a picture is no use in a name or a search,
    /// so the Finder is asked only when there are words too.
    private func takes() -> Bool {
        let revision = NSPasteboard.general.changeCount
        guard let types = Self.types(), PastedPicture.choice(of: types) != nil,
              !PastedPicture.hasWords(types) || !FinderInFront.isTyping() else { return false }
        // The key waits for this answer, and a large picture takes a moment to read.
        DispatchQueue.main.async { FinderPictures.shared.paste(at: revision) }
        return true
    }

    static func picture(on board: NSPasteboard, at revision: Int) -> (type: String, fileExtension: String, data: Data)? {
        guard board.changeCount == revision,
              let (type, fileExtension) = PastedPicture.choice(of: board.types?.map(\.rawValue) ?? []),
              let data = board.data(forType: .init(type)), board.changeCount == revision else { return nil }
        return (type, fileExtension, data)
    }

    private func paste(at revision: Int) {
        guard let (type, fileExtension, data) = Self.picture(on: .general, at: revision) else {
            GestureHUD.shared.show(title: "Picture not saved", detail: "Check the clipboard and paste again.", icon: "exclamationmark.triangle")
            return
        }
        let time = Date()
        Task.detached(priority: .userInitiated) {
            let shown = FinderInFront.folder()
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
