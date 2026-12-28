import AppKit
import Combine
import CoreServices
import Foundation

/// A recent download or screenshot.
public struct FilesRecentFile: Identifiable, Equatable {
    public var url: URL
    /// When it arrived in its folder (creation date when the system has none).
    public var added: Date
    public var size: Int64?
    public var isFolder: Bool

    public init(url: URL, added: Date, size: Int64? = nil, isFolder: Bool) {
        self.url = url
        self.added = added
        self.size = size
        self.isFolder = isFolder
    }

    public var id: String { url.path }
    public var name: String { FileManager.default.displayName(atPath: url.path) }
}

/// Lists the newest items of a folder. Pure apart from the directory read;
/// sorting and the screenshot-folder rule are unit-tested.
public enum FilesRecentScanner {
    public static let keys: [URLResourceKey] = [.addedToDirectoryDateKey, .creationDateKey, .fileSizeKey,
                                         .isDirectoryKey, .isPackageKey, .isHiddenKey]

    /// Newest first by date added, then by name; at most `limit`. Skips hidden
    /// files and downloads still in progress.
    public static func newest(in folder: URL, limit: Int, include: (URL) -> Bool = { _ in true },
                              fileManager: FileManager = .default) -> [FilesRecentFile] {
        read(folder, limit: limit, include: include, fileManager: fileManager) ?? []
    }

    /// `newest`, or nil when the folder can't be read (missing, or privacy
    /// settings don't allow it).
    public static func read(_ folder: URL, limit: Int, include: (URL) -> Bool = { _ in true },
                            fileManager: FileManager = .default) -> [FilesRecentFile]? {
        guard let urls = try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                               options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]) else { return nil }
        let files = urls.compactMap { url -> FilesRecentFile? in
            guard !isInProgressDownload(url), include(url) else { return nil }
            let values = try? url.resourceValues(forKeys: Set(keys))
            guard values?.isHidden != true else { return nil }
            // The date added can't be set, so preview samples use their creation date.
            let previewDate = AOMUIPreview.isActive ? values?.creationDate : nil
            let added = previewDate ?? values?.addedToDirectoryDate ?? values?.creationDate ?? .distantPast
            let folderLike = values?.isDirectory == true && values?.isPackage != true
            return FilesRecentFile(url: url, added: added, size: folderLike ? nil : values?.fileSize.map(Int64.init),
                                   isFolder: folderLike)
        }
        return newest(files, limit: limit)
    }

    static func newest(_ files: [FilesRecentFile], limit: Int) -> [FilesRecentFile] {
        guard limit > 0 else { return [] }
        guard FileRankPrefix.worthwhile(count: files.count, limit: limit) else {
            return Array(sorted(files).prefix(limit))
        }
        return FileRankPrefix.indices(count: files.count, limit: limit) { i, j in
            let a = files[i], b = files[j]
            if a.added != b.added { return a.added > b.added }
            let order = a.url.lastPathComponent.localizedStandardCompare(b.url.lastPathComponent)
            return order == .orderedSame ? i < j : order == .orderedAscending
        }.map { files[$0] }
    }

    public static func sorted(_ files: [FilesRecentFile]) -> [FilesRecentFile] {
        files.sorted { lhs, rhs in
            if lhs.added != rhs.added { return lhs.added > rhs.added }
            return lhs.url.lastPathComponent.localizedStandardCompare(rhs.url.lastPathComponent) == .orderedAscending
        }
    }

    static let inProgressExtensions = AOMPathPolicy.inProgressDownloadExtensions

    static func isInProgressDownload(_ url: URL) -> Bool {
        inProgressExtensions.contains(url.pathExtension.lowercased())
    }

    /// Where macOS saves screenshots: `location` in com.apple.screencapture
    /// (Screenshot app › Options › Save to), else the Desktop. A location that
    /// no longer exists also means the Desktop.
    public static func screenshotFolder(preference: (_ key: String, _ domain: String) -> Any?, home: URL,
                                        fileManager: FileManager = .default) -> URL {
        let desktop = home.appendingPathComponent("Desktop", isDirectory: true)
        guard let raw = preference("location", "com.apple.screencapture") as? String else { return desktop }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return desktop }
        let expanded = FilesPath.expandTilde(trimmed, home: home.path)
        guard expanded.hasPrefix("/") else { return desktop }
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: expanded, isDirectory: &isDirectory), isDirectory.boolValue else { return desktop }
        return URL(fileURLWithPath: expanded, isDirectory: true).standardizedFileURL
    }

    /// Screenshots carry the Spotlight attribute kMDItemIsScreenCapture. When
    /// Spotlight has nothing for the file (indexing off), the Screenshot
    /// app's own names stand in.
    static func isScreenshot(_ url: URL, metadata: (URL) -> Bool? = spotlightScreenCapture) -> Bool {
        if let flag = metadata(url) { return flag }
        let name = url.deletingPathExtension().lastPathComponent
        let prefixes = ["Screenshot ", "Screen Shot ", "Screen Recording ", "스크린샷 ", "화면 기록 ", "스크린샷"]
        return prefixes.contains { name.hasPrefix($0) }
    }

    static func spotlightScreenCapture(_ url: URL) -> Bool? {
        guard let item = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL),
              let value = MDItemCopyAttribute(item, "kMDItemIsScreenCapture" as CFString) else { return nil }
        if CFGetTypeID(value) == CFBooleanGetTypeID() { return CFBooleanGetValue((value as! CFBoolean)) }
        return (value as? NSNumber)?.boolValue
    }

    static let screenshotExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff", "tif", "pdf", "gif", "mov", "mp4"]
}

/// The Files page's live recent downloads and screenshots, and the status
/// menu's Recent Downloads. Folder watchers run only while something shows the
/// lists; reading happens off the main thread.
@MainActor
public final class FilesRecentModel: ObservableObject {
    public static let shared = FilesRecentModel()

    /// What the reads found: one value, published only when it differs. 9.2
    /// (re-review 10-26): it was six, so a file still being downloaded drew the
    /// whole Files page anew several times for each part that arrived.
    public struct Found: Equatable {
        var downloads: [FilesRecentFile] = []
        var downloadsToday = 0
        var downloadsReadable = false
        var downloadsRead = false
        var screenshots: [FilesRecentFile] = []
        var screenshotFolder: URL
        var loaded = false
    }

    @Published public private(set) var found: Found
    public let downloadsFolder: URL
    public var downloads: [FilesRecentFile] { found.downloads }
    public var screenshots: [FilesRecentFile] { found.screenshots }
    public var screenshotFolder: URL { found.screenshotFolder }
    /// True after the first read finished (until then the page shows "…").
    public var loaded: Bool { found.loaded }
    /// Downloads added in the last 24 hours (the Workspace tile's count).
    public var downloadsToday: Int { found.downloadsToday }
    /// The last read of Downloads succeeded (privacy settings allow it).
    public var downloadsReadable: Bool { found.downloadsReadable }
    /// Whether Downloads was read at all since AOM opened.
    public var downloadsRead: Bool { found.downloadsRead }

    nonisolated static let downloadLimit = 12
    nonisolated static let screenshotLimit = 12
    private var watchers: [DispatchSourceFileSystemObject] = []
    private var watching = 0
    private var refreshTask: Task<Void, Never>?
    public var onChange: (() -> Void)?

    public init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        downloadsFolder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? home.appendingPathComponent("Downloads", isDirectory: true)
        found = Found(screenshotFolder: home.appendingPathComponent("Desktop", isDirectory: true))
    }

    /// Changes what was found; an equal value is no news. Tells whether it differed.
    @discardableResult
    func take(_ change: (inout Found) -> Void) -> Bool {
        var next = found
        change(&next)
        guard next != found else { return false }
        found = next
        return true
    }

    /// Starts watching while a view shows the lists; balanced by `endWatching`.
    public func beginWatching() {
        watching += 1
        if watching == 1 { refresh(); armWatchers() }
    }

    public func endWatching() {
        watching = max(0, watching - 1)
        guard watching == 0 else { return }
        disarmWatchers()
        pendingRefresh?.cancel()
    }

    public func refresh() {
        refreshTask?.cancel()
        let shotsURL = FilesRecentScanner.screenshotFolder(preference: AOMAppHooks.systemPreference,
                                                           home: FileManager.default.homeDirectoryForCurrentUser)
        // 9.3.1: another folder was chosen for screenshots meanwhile; the old one
        // went on being watched.
        if take({ $0.screenshotFolder = shotsURL }), watching > 0 { armWatchers() }
        let downloadsURL = downloadsFolder
        refreshTask = Task(priority: .utility) { [weak self] in
            let downloads = await Self.readDownloads(downloadsURL)
            let shots = await Self.readScreenshots(shotsURL)
            guard let self, !Task.isCancelled else { return }
            let differs = self.take {
                $0.show(downloads)
                $0.screenshots = shots
                $0.loaded = true
            }
            if differs { self.onChange?() }
        }
    }

    // Off the main thread, and part of the task that asks: ending it ends them.
    nonisolated private static func readDownloads(_ folder: URL) async -> [FilesRecentFile]? {
        FilesRecentScanner.read(folder, limit: 200)
    }

    nonisolated private static func readScreenshots(_ folder: URL) async -> [FilesRecentFile] {
        guard !Task.isCancelled else { return [] }
        let candidates = FilesRecentScanner.newest(in: folder, limit: 400) { url in
            FilesRecentScanner.screenshotExtensions.contains(url.pathExtension.lowercased())
        }
        // Newest first, so Spotlight is asked only until the list is full.
        var shots: [FilesRecentFile] = []
        for file in candidates where shots.count < screenshotLimit && !Task.isCancelled {
            if FilesRecentScanner.isScreenshot(file.url) { shots.append(file) }
        }
        return shots
    }

    /// Reads Downloads alone, for the status menu, so macOS asks for no other
    /// folder because of it; `done` when what was found is in `downloads`.
    public func refreshDownloads(_ done: @escaping @MainActor () -> Void) {
        let folder = downloadsFolder
        Task(priority: .userInitiated) { [weak self] in
            let read = await Self.readDownloads(folder)
            guard let self else { return }
            self.take { $0.show(read) }
            done()
        }
    }

    private func armWatchers() {
        disarmWatchers()
        for folder in [downloadsFolder, screenshotFolder] {
            let descriptor = open(folder.path, O_EVTONLY)
            guard descriptor >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor,
                                                                   eventMask: [.write, .rename, .delete, .link], queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.scheduleRefresh() }
            }
            source.setCancelHandler { close(descriptor) }
            source.resume()
            watchers.append(source)
        }
    }

    private func disarmWatchers() {
        for watcher in watchers { watcher.cancel() }
        watchers.removeAll()
    }

    /// 7.27: a model made for a preview or test closes its folder descriptors.
    deinit { watchers.forEach { $0.cancel() }; refreshTask?.cancel() }

    private var pendingRefresh: DispatchWorkItem?
    /// Downloads write in bursts; one read after the burst settles.
    private func scheduleRefresh() {
        pendingRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.refresh() } }
        pendingRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }
}

extension FilesRecentModel.Found {
    /// `read`: the newest files of Downloads, or nil when they can't be read.
    mutating func show(_ read: [FilesRecentFile]?, now: Date = Date()) {
        let files = read ?? [], dayAgo = now.addingTimeInterval(-86_400)
        downloads = Array(files.prefix(FilesRecentModel.downloadLimit))
        downloadsToday = files.filter { $0.added >= dayAgo }.count
        downloadsReadable = read != nil
        downloadsRead = true
    }
}
