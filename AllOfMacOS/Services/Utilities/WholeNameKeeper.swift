import AOMCore
import AppKit

/// 9.4: "Keep Korean file names whole". A new file on the Desktop, in
/// Documents or Downloads gets its name in one piece, so what is attached or
/// uploaded from there reads right everywhere. The file system tells of each
/// new file; nothing is read in between.
final class WholeNameKeeper: @unchecked Sendable {
    static let shared = WholeNameKeeper()
    private let queue = DispatchQueue(label: "com.kyw.allofmacos.whole-names", qos: .utility)
    private lazy var watcher = NewFileWatcher { [weak self] paths in self?.queue.async { self?.found(paths) } }
    /// On `queue`: files whose names are in pieces, until they rest.
    private var waiting = Set<String>()
    private var isLooking = false
    private var folders: [String] = []

    static var places: [String] {
        [FileManager.SearchPathDirectory.desktopDirectory, .documentDirectory, .downloadsDirectory].compactMap {
            FileManager.default.urls(for: $0, in: .userDomainMask).first?.resolvingSymlinksInPath().path
        }
    }

    @MainActor func apply() {
        guard EverydaySettings.wholeNames else { watcher.stop(); queue.async { self.waiting = [] }; return }
        let places = Self.places
        queue.async { self.folders = places }
        if !watcher.watch(places) { GestureLog.shared.log("File names: the folders can't be watched", level: .error) }
    }

    /// Turned on by hand: macOS asks for the folders now, not at some file later.
    @MainActor func askForFolders() {
        let places = Self.places
        queue.async { for place in places { _ = try? FileManager.default.contentsOfDirectory(atPath: place) } }
    }

    // MARK: On the queue

    private func found(_ paths: [String]) {
        for path in paths where NewFileNamePolicy.concerns(path, folders: folders) {
            // Most names are plain letters: only the others are looked at on the disk.
            guard !path.utf8.allSatisfy({ $0 < 0x80 }), let name = WholeFileNames.storedName(path), WindowsNames.isInPieces(name) else { continue }
            waiting.insert(path)
        }
        look()
    }

    private func look() {
        guard !isLooking, !waiting.isEmpty else { return }
        isLooking = true
        queue.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self else { return }
            self.isLooking = false
            for path in self.waiting where self.rests(path) {
                self.waiting.remove(path)
                if case .failed(let reason) = WholeFileNames.repair(path) {
                    GestureLog.shared.logFromAnyThread("File name left in pieces: \(reason)", level: .detect)
                }
            }
            self.look()
        }
    }

    /// Gone counts as resting: there is nothing to wait for.
    private func rests(_ path: String) -> Bool {
        var facts = stat()
        guard lstat(path, &facts) == 0 else { return true }
        return Date().timeIntervalSince1970 - Double(facts.st_mtimespec.tv_sec) >= NewFileNamePolicy.rest
    }
}

/// "ZIP for Windows" and "Fix Korean Names": from the Finder's Services menu
/// and the file lists.
@MainActor
enum WindowsFiles {
    static func makeZip(_ items: [URL]) {
        guard let first = items.first else { return }
        let base = items.count == 1 ? (first.hasDirectoryPath ? first.lastPathComponent : first.deletingPathExtension().lastPathComponent) : "Archive"
        var folder = first.deletingLastPathComponent()
        if !FileManager.default.isWritableFile(atPath: folder.path) {
            folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? folder
        }
        let destination = AOMPathPolicy.uniqueURL(folder.appendingPathComponent(WindowsNames.safe(base) + ".zip"))
        let job = AOMJobs.shared.start(.archive, "Make \(destination.lastPathComponent)", AOMJobProgress("Reading", unit: .items), isOnItsOwn: true)
        let line = job.line
        Task.detached(priority: .userInitiated) {
            let result = Result {
                try AOMArchive.create(items, format: .zip, forWindows: true, to: destination, isCancelled: { line.isStopped }, report: { line.report($0) })
            }
            _ = WholeFileNames.repair(destination.path)
            await MainActor.run {
                switch result {
                case .success(let skipped):
                    job.showInFinder([destination], in: folder)
                    job.end(AOMJobEnd(.done, "Made \(destination.lastPathComponent) for Windows", failures: skipped))
                case .failure(AOMArchive.Failure.cancelled):
                    job.end(AOMJobEnd(.stopped, "Stopped; no ZIP was made"))
                case .failure(let error):
                    job.onRetry = { makeZip(items) }
                    job.end(AOMJobEnd(.failed, error.localizedDescription))
                }
            }
        }
    }

    static func fixNames(_ items: [URL]) {
        guard !items.isEmpty else { return }
        let job = AOMJobs.shared.start(.archive, items.count == 1 ? "Fix the Name of \(WindowsNames.whole(items[0].lastPathComponent))" : "Fix \(items.count) Names",
                                       AOMJobProgress("Checking names", unit: .items), isOnItsOwn: true)
        let line = job.line
        Task.detached(priority: .userInitiated) {
            let result = WholeFileNames.repair(items, isCancelled: { line.isStopped }, report: { line.report($0) })
            await MainActor.run {
                if result.renamed == 0, result.failures.isEmpty, !line.isStopped { job.end(AOMJobEnd(.done, "Every name was whole already")); return }
                job.end(.counted(result.renamed, of: result.renamed + result.failures.count, "renamed", unit: .items,
                                 isStopped: line.isStopped, failures: result.failures))
            }
        }
    }
}

/// The Finder's Services menu (Info.plist, NSServices).
extension AppDelegate {
    private func files(on pasteboard: NSPasteboard) -> [URL] {
        let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard files.isEmpty, let paths = pasteboard.propertyList(forType: .init("NSFilenamesPboardType")) as? [String] else { return files }
        return paths.map { URL(fileURLWithPath: $0) }
    }

    @objc func zipForWindows(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let files = files(on: pasteboard)
        guard !files.isEmpty else { error.pointee = "Select one or more files to put into a ZIP."; return }
        Task { @MainActor in WindowsFiles.makeZip(files) }
    }

    @objc func fixFileNames(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let files = files(on: pasteboard)
        guard !files.isEmpty else { error.pointee = "Select one or more files whose names to fix."; return }
        Task { @MainActor in WindowsFiles.fixNames(files) }
    }
}
