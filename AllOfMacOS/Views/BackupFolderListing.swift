import AppKit

/// A row and its actions belong to one visit to one folder. An old read
/// or button must stay stale even after A → B → A, or a refresh of A.
struct BackupFolderListing {
    struct Request: Equatable, Sendable {
        let directory: URL
        private let generation = UUID()
        init(directory: URL) { self.directory = directory }
    }

    enum Phase: Equatable { case loading, ready, unavailable }

    private(set) var request: Request?
    private(set) var phase: Phase = .loading
    private(set) var rows: [PresetManager.BackupInfo] = []

    @discardableResult
    mutating func begin(in directory: URL) -> Request {
        let next = Request(directory: directory)
        request = next
        rows = []
        phase = .loading
        return next
    }

    mutating func finish(_ result: [PresetManager.BackupInfo]?, for pending: Request, current: URL) {
        guard request == pending, phase == .loading else { return }
        guard pending.directory == current, let result,
              result.allSatisfy({ $0.url.deletingLastPathComponent().standardizedFileURL.path == current.standardizedFileURL.path
                  && PresetManager.isPresetBackup($0.url) }) else {
            phase = .unavailable
            return
        }
        // Foundation may enumerate /var/... as /private/var/... on macOS.
        // Only after validating each direct parent, express its row using
        // the same directory spelling as the user's current visit. Keep the
        // exact URL check in allows; never resolve a symlink at the leaf.
        rows = result.map { row in
            (date: row.date, size: row.size,
             url: current.appendingPathComponent(row.url.lastPathComponent, isDirectory: false))
        }
        phase = .ready
    }

    /// Cancel is the second button for older backups and the third for
    /// backups with settings. Never infer consent from a button index alone.
    static func confirmed(_ source: PresetManager.PreparedRestore,
                          response: NSApplication.ModalResponse) -> PresetManager.PreparedRestore? {
        switch response {
        case .alertFirstButtonReturn:
            return .init(url: source.url, preset: source.preset, settings: nil)
        case .alertSecondButtonReturn where source.settings != nil:
            return source
        default:
            return nil
        }
    }

    /// Explicit nomination is scoped to this visit; it does not insert a
    /// copied or older file in the managed list or give permission to prune.
    func nominated(_ url: URL, from visit: Request, current: URL) -> PresetManager.BackupInfo? {
        guard request == visit, visit.directory == current, phase == .ready, url.isFileURL,
              url.deletingLastPathComponent().standardizedFileURL.path == current.standardizedFileURL.path else { return nil }
        return PresetManager.backupInfo(url)
    }

    /// Check the exact row or the one file nominated in the Open panel,
    /// both before the preview and after the modal confirmation.
    func allows(_ url: URL, from visit: Request, current: URL,
                nominated chosen: PresetManager.BackupInfo? = nil) -> Bool {
        guard request == visit, visit.directory == current, phase == .ready,
              let row = chosen ?? rows.first(where: { $0.url == url }), row.url == url,
              let fresh = nominated(url, from: visit, current: current) else { return false }
        return fresh.size == row.size && fresh.date == row.date
    }
}
