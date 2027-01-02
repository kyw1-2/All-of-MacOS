import AOMCore
import AppKit

/// 9.5: a download is done: the island says which, with Open and Put on Shelf.
/// macOS tells of each new name in Downloads; nothing is read in between.
@MainActor
final class DownloadNotice: AOMExtraService {
    static let shared = DownloadNotice()
    static let didChange = Notification.Name("AOMDownloadNoticeDidChange")
    /// How long it stays.
    static let stay: TimeInterval = 12
    private static let downloaded = "Downloaded"

    struct Done: Equatable {
        let activityID = "download." + UUID().uuidString
        let files: [URL]
        let words: String
        let at: Date
    }

    private(set) var done: Done?
    private var isOn = false
    private var leaving: DispatchWorkItem?
    private lazy var finder = Finder { [weak self] file in
        DispatchQueue.main.async { MainActor.assumeIsolated { self?.finished(file) } }
    }

    func start() {
        guard !isOn, !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        isOn = true
        guard let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return }
        finder.watch(folder.resolvingSymlinksInPath().path)
    }

    func stop() {
        guard isOn else { return }
        isOn = false
        finder.watch(nil)
        dismiss()
    }

    func settingsChanged() {}

    private func finished(_ file: URL) {
        guard isOn else { return }
        // Several that end together are one line.
        let before = done.flatMap { $0.words == Self.downloaded ? $0.files : nil } ?? []
        tell(before.filter { $0 != file } + [file], Self.downloaded)
    }

    /// Any file that is ready, with the same two buttons: a sound recording too.
    func tell(_ files: [URL], _ words: String) {
        done = Done(files: files, words: words, at: Date())
        leaving?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.dismiss() } }
        leaving = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.stay, execute: work)
        NotificationCenter.default.post(name: Self.didChange, object: nil)
        if !AOMIslandController.isEnabled { AOMExtraNotice.say(words, Self.name(files), symbol: AOMExtra.downloadNotice.symbol, key: "download") }
    }

    func dismiss() {
        leaving?.cancel()
        guard done != nil else { return }
        done = nil
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    func open() {
        guard let files = done?.files else { return }
        dismiss()
        // Several, or one that is gone: the folder shows what there is.
        if files.count == 1, FileManager.default.fileExists(atPath: files[0].path) { NSWorkspace.shared.open(files[0]) }
        else { NSWorkspace.shared.activateFileViewerSelecting(files.filter { FileManager.default.fileExists(atPath: $0.path) }) }
    }

    func openSource() {
        guard let done, done.words == Self.downloaded, done.files.count == 1, let file = done.files.first else { return }
        dismiss()
        DownloadSourceWindow.show(file)
    }

    func putOnShelf() {
        guard let files = done?.files.filter({ FileManager.default.fileExists(atPath: $0.path) }) else { return }
        dismiss()
        guard !files.isEmpty else { return }
        FilesShelfStore.shared.add(files)
        FilesModule.showShelf()
    }

    nonisolated static func name(_ files: [URL]) -> String { files.count == 1 ? files[0].lastPathComponent : "\(files.count) files" }

    /// What the island shows.
    var activity: AOMLiveActivity? {
        done.map { done in
            AOMLiveActivity(id: done.activityID, kind: .transfer, symbol: done.words == Self.downloaded ? "arrow.down.circle.fill" : "waveform", leading: MenuBarTokenLine.cut(Self.name(done.files), to: 22),
                            trailing: "Done", detail: done.words, tone: .done,
                            actions: [.init(id: "open", title: done.files.count == 1 ? "Open" : "Show")]
                                + (done.words == Self.downloaded && done.files.count == 1 ? [.init(id: "source", title: "Download Source")] : [])
                                + (AOMModuleSwitches.shared.isOn(.files) ? [.init(id: "shelf", title: "Put on Shelf")] : []), since: done.at)
        }
    }

    /// Whether a file that has just got its name came over the net and is whole. Pure.
    nonisolated static func isDownload(_ path: String, in folder: String, cameFrom: Bool, changed: Date, now: Date) -> Bool {
        guard cameFrom, (path as NSString).deletingLastPathComponent == folder, NewFileNamePolicy.concerns(path, folders: [folder]) else { return false }
        // One that was moved here has been whole for long.
        return now.timeIntervalSince(changed) < 180
    }

    /// Off the main thread: looks at each new file once it rests.
    private final class Finder: @unchecked Sendable {
        private let queue = DispatchQueue(label: "com.kyw.allofmacos.download-notice", qos: .utility)
        private lazy var watcher = NewFileWatcher { [weak self] paths in self?.queue.async { self?.found(paths) } }
        private let told: @Sendable (URL) -> Void
        /// On `queue`.
        private var folder: String?
        private var said: [String: Date] = [:]

        init(_ told: @escaping @Sendable (URL) -> Void) { self.told = told }

        func watch(_ folder: String?) {
            queue.async { (self.folder, self.said) = (folder, [:]) }
            if !watcher.watch(folder.map { [$0] } ?? []) { GestureLog.shared.logFromAnyThread("Downloads: the folder can't be watched", level: .error) }
        }

        private func found(_ paths: [String]) {
            guard let folder else { return }
            for path in Set(paths) where NewFileNamePolicy.concerns(path, folders: [folder]) && (path as NSString).deletingLastPathComponent == folder {
                look(path, tries: 4)
            }
        }

        /// A browser writes where a file came from just before or after its name.
        private func look(_ path: String, tries: Int) {
            queue.asyncAfter(deadline: .now() + 0.7) { [weak self] in
                guard let self, let folder = self.folder else { return }
                var facts = stat()
                guard lstat(path, &facts) == 0, facts.st_size > 0 else { return }
                let changed = Date(timeIntervalSince1970: Double(facts.st_mtimespec.tv_sec)), now = Date()
                let cameFrom = getxattr(path, "com.apple.metadata:kMDItemWhereFroms", nil, 0, 0, XATTR_NOFOLLOW) > 0
                guard DownloadNotice.isDownload(path, in: folder, cameFrom: cameFrom, changed: changed, now: now) else {
                    if tries > 1 { self.look(path, tries: tries - 1) }
                    return
                }
                self.said = self.said.filter { now.timeIntervalSince($0.value) < 60 }
                guard self.said.updateValue(now, forKey: path) == nil else { return }
                self.told(URL(fileURLWithPath: path))
            }
        }
    }
}
