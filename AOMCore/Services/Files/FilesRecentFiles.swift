import AppKit
import Combine
import CoreServices
import Foundation

/// A recent download or screenshot.
public struct FilesRecentFile: Identifiable, Equatable, Sendable {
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
        readCandidates(folder, include: include, fileManager: fileManager).map { newest($0, limit: limit) }
    }

    fileprivate static func readCandidates(_ folder: URL, include: (URL) -> Bool = { _ in true },
                                           fileManager: FileManager = .default) -> [FilesRecentFile]? {
        guard let urls = try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                               options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]) else { return nil }
        let requested = Set(keys)
        return urls.compactMap { url -> FilesRecentFile? in
            guard !isInProgressDownload(url), include(url) else { return nil }
            // Preserve the known name if its metadata isn't available; its
            // date/size are unknown rather than a claimed recent arrival.
            let values = try? url.resourceValues(forKeys: requested)
            guard values?.isHidden != true else { return nil }
            // The date added can't be set, so preview samples use their creation date.
            let previewDate = AOMUIPreview.isActive ? values?.creationDate : nil
            let added = previewDate ?? values?.addedToDirectoryDate ?? values?.creationDate ?? .distantPast
            let folderLike = values?.isDirectory == true && values?.isPackage != true
            return FilesRecentFile(url: url, added: added, size: folderLike ? nil : values?.fileSize.map(Int64.init),
                                   isFolder: folderLike)
        }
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
    /// The top list is bounded independently of the full count in the last
    /// 24 hours; a directory with 201 downloads isn't reported as 200.
    struct DownloadsReading: Sendable {
        let files: [FilesRecentFile]
        let today: Int
        init(_ files: [FilesRecentFile], now: Date = Date()) {
            self.files = FilesRecentScanner.newest(files, limit: FilesRecentModel.downloadLimit)
            let dayAgo = now.addingTimeInterval(-86_400)
            today = files.filter { $0.added >= dayAgo && $0.added <= now }.count
        }
    }
    typealias DownloadReader = @Sendable (URL) async -> DownloadsReading?
    typealias ScreenshotReader = @Sendable (URL) async -> [FilesRecentFile]

    private let downloadReader: DownloadReader
    private let screenshotReader: ScreenshotReader
    private let screenshotLocation: @MainActor () -> URL
    private let watchesFilesystem: Bool
    private var watchers: [DispatchSourceFileSystemObject] = []
    private var watching = 0
    // Blocking directory/Spotlight calls finish before their slots are reused:
    // canceling a Swift task does not stop those calls.
    private var downloadTask: Task<Void, Never>?
    private var downloadsRequested = false
    private var downloadCallbacks: [@MainActor () -> Void] = []
    private var screenshotTask: Task<Void, Never>?
    private var screenshotRequested: URL?
    private var screenshotGeneration: UInt64 = 0
    private var screenshotsRead = false
    public var onChange: (() -> Void)?

    public convenience init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? home.appendingPathComponent("Downloads", isDirectory: true)
        self.init(downloadsFolder: downloads, screenshotFolder: home.appendingPathComponent("Desktop", isDirectory: true),
                  screenshotLocation: { FilesRecentScanner.screenshotFolder(preference: AOMAppHooks.systemPreference, home: home) },
                  downloadReader: { await Self.readDownloads($0) }, screenshotReader: { await Self.readScreenshots($0) })
    }

    /// Injected readers and paths let tests exercise delayed completions with
    /// no permission prompt, watchers, or user's files.
    init(downloadsFolder: URL, screenshotFolder: URL, screenshotLocation: @escaping @MainActor () -> URL,
         watchesFilesystem: Bool = true, downloadReader: @escaping DownloadReader,
         screenshotReader: @escaping ScreenshotReader) {
        self.downloadsFolder = downloadsFolder
        found = Found(screenshotFolder: screenshotFolder)
        self.screenshotLocation = screenshotLocation
        self.watchesFilesystem = watchesFilesystem
        self.downloadReader = downloadReader
        self.screenshotReader = screenshotReader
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
        if watching == 1 { refresh(); if watchers.isEmpty { armWatchers() } }
    }

    public func endWatching() {
        watching = max(0, watching - 1)
        guard watching == 0 else { return }
        disarmWatchers()
        pendingRefresh?.cancel()
        pendingRefresh = nil
        // Discard this visibility episode's screenshot reply. Keep the
        // running slot until its actual I/O returns; don't launch another.
        screenshotGeneration &+= 1
        screenshotRequested = nil
    }

    public func refresh() {
        let shotsURL = screenshotLocation()
        if shotsURL != found.screenshotFolder {
            screenshotGeneration &+= 1
            screenshotsRead = false
            // Never advertise old screenshots under a newly chosen folder.
            take { $0.screenshotFolder = shotsURL; $0.screenshots = []; $0.loaded = false }
            if watching > 0 { armWatchers() }
        }
        screenshotRequested = shotsURL
        requestDownloads()
        startScreenshotRead()
    }

    private func requestDownloads(_ done: (@MainActor () -> Void)? = nil) {
        downloadsRequested = true
        if let done { downloadCallbacks.append(done) }
        startDownloadRead()
    }

    private func startDownloadRead() {
        guard downloadTask == nil, downloadsRequested else { return }
        downloadsRequested = false
        let callbacks = downloadCallbacks
        downloadCallbacks.removeAll(keepingCapacity: true)
        let reader = downloadReader, folder = downloadsFolder
        downloadTask = Task { [weak self] in
            let read = await Task.detached(priority: .utility) { await reader(folder) }.value
            guard let self else { return }
            self.downloadTask = nil
            let differs = self.take { $0.showDownloads(read); $0.loaded = self.screenshotsRead }
            if differs { self.onChange?() }
            callbacks.forEach { $0() }
            // One trailing read, covering any requests made while blocking.
            self.startDownloadRead()
        }
    }

    private func startScreenshotRead() {
        guard screenshotTask == nil, let folder = screenshotRequested else { return }
        screenshotRequested = nil
        let reader = screenshotReader, generation = screenshotGeneration
        screenshotTask = Task { [weak self] in
            let shots = await Task.detached(priority: .utility) { await reader(folder) }.value
            guard let self else { return }
            self.screenshotTask = nil
            if generation == self.screenshotGeneration, folder == self.found.screenshotFolder {
                self.screenshotsRead = true
                let differs = self.take { $0.screenshots = shots; $0.loaded = $0.downloadsRead }
                if differs { self.onChange?() }
            }
            self.startScreenshotRead()
        }
    }

    nonisolated private static func readDownloads(_ folder: URL) async -> DownloadsReading? {
        FilesRecentScanner.readCandidates(folder).map { DownloadsReading($0) }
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
        requestDownloads(done)
    }

    private func armWatchers() {
        disarmWatchers()
        guard watchesFilesystem else { return }
        for folder in Set([downloadsFolder, screenshotFolder]) {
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
    deinit { watchers.forEach { $0.cancel() }; downloadTask?.cancel(); screenshotTask?.cancel(); pendingRefresh?.cancel() }

    private var pendingRefresh: DispatchWorkItem?
    /// Downloads write in bursts; one read after the burst settles.
    private func scheduleRefresh() {
        guard watching > 0 else { return }
        pendingRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.watching > 0 else { return }
                self.pendingRefresh = nil
                self.refresh()
            }
        }
        pendingRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }
}

extension FilesRecentModel.Found {
    /// `read`: the newest files of Downloads, or nil when they can't be read.
    mutating func show(_ read: [FilesRecentFile]?, now: Date = Date()) {
        showDownloads(read.map { FilesRecentModel.DownloadsReading($0, now: now) })
    }

    mutating func showDownloads(_ read: FilesRecentModel.DownloadsReading?) {
        downloads = read?.files ?? []
        downloadsToday = read?.today ?? 0
        downloadsReadable = read != nil
        downloadsRead = true
    }
}
