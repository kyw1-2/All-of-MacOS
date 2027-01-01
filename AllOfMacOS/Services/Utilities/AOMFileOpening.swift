import AppKit

/// Opens files in their own apps, and says so when one is gone: macOS only
/// answers false, and the press looked like it did nothing (9.16).
enum AOMFileOpening {
    @MainActor static func open(_ files: [URL]) {
        let failed = files.filter { !NSWorkspace.shared.open($0) }
        guard let detail = problem(failed, exists: { FileManager.default.fileExists(atPath: $0.path) }) else { return }
        GestureHUD.shared.show(title: "Couldn't Open", detail: detail, kind: .failure)
    }

    /// 9.16: an app removed since the list was read did nothing at all. What
    /// keeps one that is there from starting, macOS says itself.
    @MainActor static func launch(_ app: URL) {
        guard FileManager.default.fileExists(atPath: app.path) else {
            GestureHUD.shared.show(title: "Couldn't Open",
                                   detail: "“\(app.deletingPathExtension().lastPathComponent)” was moved or deleted.", kind: .failure)
            return
        }
        NSWorkspace.shared.openApplication(at: app, configuration: .init())
    }

    /// Selects in Finder what is still there. Finder does nothing for the rest.
    @MainActor static func show(_ files: [URL]) {
        let here = files.filter { FileManager.default.fileExists(atPath: $0.path) }
        if !here.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(here) }
        else if let first = files.first {
            GestureHUD.shared.show(title: "Couldn't Show in Finder",
                                   detail: files.count > 1 ? "These files were moved or deleted." : "“\(first.lastPathComponent)” was moved or deleted.",
                                   kind: .failure)
        }
    }

    static func problem(_ failed: [URL], exists: (URL) -> Bool) -> String? {
        guard let first = failed.first else { return nil }
        let name = "“\(first.lastPathComponent)”"
        if failed.count > 1 { return "\(name) and \(failed.count - 1) more did not open. They may have been moved or deleted." }
        return exists(first) ? "No app on this Mac opened \(name)." : "\(name) was moved or deleted."
    }
}
