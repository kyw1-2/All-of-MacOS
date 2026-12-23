import AppKit
import QuickLookUI

/// 8.15 (feature spec E17): Quick Look for the selected file row, as in
/// Finder and LaunchBar (Space) and Raycast (⌘Y). The preview opens above the
/// launcher without taking the keys, so ↑ and ↓ keep moving the selection and
/// the preview follows it. Only rows with a file on disk offer it: a clip's
/// contents are never written out to be previewed.
@MainActor
final class LauncherQuickLook: NSObject, QLPreviewPanelDataSource {
    static let shared = LauncherQuickLook()
    /// The file in the preview, and the one asked for last.
    private(set) var url: URL?
    private var wanted: URL?

    var isShowing: Bool { QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible }

    /// ⌘Y and Space: open the row's preview, or close the one showing.
    /// Returns whether the key did something.
    @discardableResult
    func toggle(_ url: URL?) -> Bool {
        if isShowing { close(); return true }
        guard let url else { return false }
        show(url)
        return true
    }

    /// Previews the file if it is still there, which is asked off the main
    /// thread (9.2): one on a network volume that is away answers late.
    func show(_ url: URL) {
        wanted = url
        Task {
            let exists = await Task.detached(priority: .userInitiated) { FileManager.default.fileExists(atPath: url.path) }.value
            guard wanted == url else { return }
            if exists { open(url); return }
            let asked = !isShowing
            close()
            if asked {
                GestureHUD.shared.show(title: "Nothing to Preview", detail: "“\(url.lastPathComponent)” isn't there any more.", kind: .failure)
            }
        }
    }

    private func open(_ url: URL) {
        self.url = url
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.updateController()
        if (panel.dataSource as AnyObject?) !== self { panel.dataSource = self }
        // Above the launcher (floating + 1), and never key: the launcher
        // closes when it loses the keys.
        panel.level = NSWindow.Level(rawValue: AOMLauncherController.panelLevel.rawValue + 1)
        panel.reloadData()
        panel.orderFront(nil)
    }

    /// The selection moved: show the new row, or close when it has no file.
    func follow(_ url: URL?) {
        guard isShowing, url != wanted else { return }
        guard let url else { close(); return }
        show(url)
    }

    func close() {
        url = nil
        wanted = nil
        guard QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared() else { return }
        if (panel.dataSource as AnyObject?) === self { panel.dataSource = nil }
        if panel.isVisible { panel.orderOut(nil) }
    }

    // MARK: QLPreviewPanelDataSource

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { url == nil ? 0 : 1 }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        MainActor.assumeIsolated { url.map { $0 as NSURL } }
    }

    /// Pure: what a key does to the preview. ⌘Y always toggles; Space opens
    /// only while the list (not the search field) has the keys, and closes
    /// an open preview from anywhere; Escape closes it first.
    enum Key: Equatable { case toggle, close }

    static func key(code: UInt16, command: Bool, otherModifiers: Bool, fieldFocused: Bool,
                    showing: Bool, hasPreview: Bool) -> Key? {
        guard !otherModifiers else { return nil }
        switch (code, command) {
        case (16, true): return showing || hasPreview ? .toggle : nil   // ⌘Y
        case (49, false): return showing ? .close : (!fieldFocused && hasPreview ? .toggle : nil) // Space
        case (53, false): return showing ? .close : nil                 // Escape
        default: return nil
        }
    }
}
