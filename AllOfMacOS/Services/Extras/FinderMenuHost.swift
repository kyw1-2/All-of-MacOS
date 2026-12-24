import AOMCore
import AppKit
import FinderSync

/// 9.4 (B1): AOM's side of the Finder menu. While it is on, the plan the
/// extension reads says so; what is chosen there arrives as a sealed link.
/// AOM stays behind Finder for all of it. (The way of Menubloom's plan file, MIT.)
@MainActor
final class FinderMenuHost: AOMExtraService {
    static let itemsKey = "AOMFinderMenu.items"
    static let typesKey = "AOMFinderMenu.types"
    static let terminalKey = "AOMFinderMenu.terminal"
    static let foldersKey = "AOMFinderMenu.folders"
    static let appleTerminal = "com.apple.Terminal"

    /// The plan as the settings have it.
    static func plan(isOn: Bool, _ defaults: UserDefaults = .standard) -> FinderMenuPlan {
        var plan = FinderMenuPlan()
        plan.isOn = isOn
        plan.items = (defaults.stringArray(forKey: itemsKey) ?? FinderMenuPlan.Item.allCases.map(\.rawValue)).compactMap(FinderMenuPlan.Item.init(rawValue:))
        plan.fileTypes = types(defaults.string(forKey: typesKey) ?? "txt, md")
        plan.terminalName = AOMAppDisplayName.name(terminal(defaults))
        plan.folders = Array((defaults.stringArray(forKey: foldersKey) ?? []).prefix(FinderMenuPlan.mostFolders))
        return plan
    }

    /// "txt, .MD html" as txt, md and html: letters and digits only, each once.
    nonisolated static func types(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
            .filter { $0.count <= 12 && seen.insert($0).inserted }.prefix(8).map { $0 }
    }

    static func terminal(_ defaults: UserDefaults = .standard) -> String {
        defaults.string(forKey: terminalKey).flatMap { $0.isEmpty ? nil : $0 } ?? appleTerminal
    }

    /// The extension is AOM's, but macOS has its switch.
    static var isAllowed: Bool { FIFinderSyncController.isExtensionEnabled }

    func start() { write(isOn: true) }
    func settingsChanged() { write(isOn: true) }
    func stop() {
        // AOM quits: the menu stays, and starts AOM again when it is used.
        if !AOMExtras.isOn(.finderMenu) { write(isOn: false) }
    }

    private func write(isOn: Bool) {
        guard !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        let plan = Self.plan(isOn: isOn)
        guard FinderMenuPlan.key() == nil || FinderMenuPlan.read() != plan else { return }
        do { try plan.write() } catch {
            AOMExtraNotice.warn("Finder Menu Not Updated", error.localizedDescription, key: "finderMenu")
        }
    }

    // MARK: What was chosen

    private static var used: [String: Date] = [:]

    static func receive(_ link: URL) {
        guard AOMExtras.isOn(.finderMenu), let key = FinderMenuPlan.key(), let (request, number) = FinderMenuRequest.open(link, key: key) else { return }
        let now = Date()
        used = used.filter { now.timeIntervalSince($0.value) < 2 * FinderMenuRequest.lifetime }
        guard used.updateValue(now, forKey: number) == nil else { return }
        let files = request.files.map { URL(fileURLWithPath: $0) }
        let folder = request.folder.map { URL(fileURLWithPath: $0, isDirectory: true) }
        switch request.item {
        case .newFile:
            guard let folder, let type = request.choice, types(type) == [type] else { return }
            newFile(type, in: folder)
        case .copyPath:
            let paths = files.isEmpty ? [folder].compactMap { $0 } : files
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(paths.map(\.path).joined(separator: "\n"), forType: .string)
            AOMExtraNotice.say(paths.count == 1 ? "Path copied" : "\(paths.count) paths copied", symbol: "link", key: "finderMenu")
        case .terminal: openTerminal(at: places(files, folder))
        case .copyTo, .moveTo:
            // Only a folder that is in the list now.
            guard let choice = request.choice, plan(isOn: true).folders.contains(choice), !files.isEmpty else { return }
            FilesTransferQueue.shared.add(files, to: URL(fileURLWithPath: choice, isDirectory: true), move: request.item == .moveTo)
        case .compress: compress(files)
        case .annotate: files.prefix(8).forEach { AppDelegate.current?.openLocalDocument($0) }
        }
    }

    /// The folders themselves, or those the files are in: each once. Pure but for asking what is a folder.
    nonisolated static func places(_ files: [URL], _ folder: URL?, isFolder: (URL) -> Bool = { url in
        (try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])).map { $0.isDirectory == true && $0.isPackage != true } ?? false
    }) -> [URL] {
        guard !files.isEmpty else { return [folder].compactMap { $0 } }
        var seen = Set<String>()
        return files.map { isFolder($0) ? $0 : $0.deletingLastPathComponent() }.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    private static func newFile(_ type: String, in folder: URL) {
        DispatchQueue.global(qos: .userInitiated).async {
            let made = Result { try Self.makeFile(type, in: folder) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    switch made {
                    case .success(let url): NSWorkspace.shared.activateFileViewerSelecting([url])
                    case .failure(let error): AOMExtraNotice.warn("No New File Here", error.localizedDescription, key: "finderMenu")
                    }
                }
            }
        }
    }

    /// Never writes over a file: the name is taken as it is made, or the next one is tried.
    nonisolated static func makeFile(_ type: String, in folder: URL) throws -> URL {
        for _ in 0..<20 {
            let url = AOMPathPolicy.uniqueURL(folder.appendingPathComponent("Untitled.\(type)"))
            let descriptor = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
            if descriptor >= 0 {
                Darwin.close(descriptor)
                return url
            }
            let reason = errno
            if reason != EEXIST { throw POSIXError(POSIXErrorCode(rawValue: reason) ?? .EIO) }
        }
        throw POSIXError(.EEXIST)
    }

    private static func openTerminal(at folders: [URL]) {
        guard !folders.isEmpty else { return }
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: terminal()) else {
            AOMExtraNotice.warn("Terminal Not Found", "Choose another one in Files › In Finder.", key: "finderMenu")
            return
        }
        NSWorkspace.shared.open(Array(folders.prefix(5)), withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            guard let error else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { AOMExtraNotice.warn("The Folder Didn’t Open", error.localizedDescription, key: "finderMenu") } }
        }
    }

    private static func compress(_ files: [URL]) {
        guard let first = files.first else { return }
        let folder = first.deletingLastPathComponent()
        let name = files.count == 1 ? first.lastPathComponent : "Archive"
        let job = AOMJobs.shared.start(.archive, "Compress \(files.count == 1 ? "“\(first.lastPathComponent)”" : "\(files.count) items")", isOnItsOwn: true)
        let line = job.line
        job.onRetry = { compress(files) }
        Task.detached(priority: .userInitiated) {
            let destination = AOMPathPolicy.uniqueURL(folder.appendingPathComponent("\(name).zip"))
            let made = Result { try AOMArchive.create(files, format: .zip, to: destination, isCancelled: { line.isStopped }, report: { line.report($0) }) }
            await MainActor.run {
                switch made {
                case .success(let left):
                    job.showInFinder([destination], in: folder)
                    job.end(AOMJobEnd(.done, "Made \(destination.lastPathComponent)", failures: left))
                case .failure(let error):
                    job.end(line.isStopped ? AOMJobEnd(.stopped, "Stopped; no archive was made") : AOMJobEnd(.failed, error.localizedDescription))
                }
            }
        }
    }
}
