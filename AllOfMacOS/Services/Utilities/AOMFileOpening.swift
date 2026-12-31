import AppKit

/// Opens files in their own apps, and says so when one is gone: macOS only
/// answers false, and the press looked like it did nothing (9.16).
enum AOMFileOpening {
    @MainActor static func open(_ files: [URL]) {
        let failed = files.filter { !NSWorkspace.shared.open($0) }
        guard let detail = problem(failed, exists: { FileManager.default.fileExists(atPath: $0.path) }) else { return }
        GestureHUD.shared.show(title: "Couldn't Open", detail: detail, kind: .failure)
    }

    static func problem(_ failed: [URL], exists: (URL) -> Bool) -> String? {
        guard let first = failed.first else { return nil }
        let name = "“\(first.lastPathComponent)”"
        if failed.count > 1 { return "\(name) and \(failed.count - 1) more did not open. They may have been moved or deleted." }
        return exists(first) ? "No app on this Mac opened \(name)." : "\(name) was moved or deleted."
    }
}
