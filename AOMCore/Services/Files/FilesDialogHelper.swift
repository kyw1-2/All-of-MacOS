import AppKit
import Carbon.HIToolbox
import Combine

/// What the panel beside a dialog shows.
@MainActor
public final class FilesDialogPanelModel: ObservableObject {
    public enum FinderState: Equatable {
        case off, loading, ready, notRunning
        case needsPermission(denied: Bool)
        case failed(String)
    }

    public enum Status: Equatable {
        case working(String)
        case done(String)
        case failed(String)
        /// 9.6: neither done nor failed: what is left to do by hand.
        case told(String)
    }

    @Published public var appName = ""
    @Published public var kind: FilesDialogKind = .open
    @Published public var finder: [FilesFolderEntry] = []
    @Published public var finderState: FinderState = .off
    @Published public var favorites: [FilesFolderEntry] = []
    @Published public var recents: [FilesFolderEntry] = []
    @Published public var showsRecents = true
    @Published public var clipboard: FilesFolderEntry?
    @Published public var showsClipboard = true
    /// 9.6: finished downloads and screenshots; none beside a Save dialog.
    @Published public var files: [FilesAttachable] = []
    @Published public var status: Status?
    /// Takes back what the status tells, while it is told.
    @Published public var undo: (() -> Void)?
    @Published public var showsShortcuts = false
    @Published public var busy = false

    public var jump: (String) -> Void = { _ in }
    public var select: (FilesAttachable) -> Void = { _ in }
    public var allowFinder: () -> Void = {}
    public var excludeApp: () -> Void = {}
    public var hideForThisDialog: () -> Void = {}
    public var openFilesPage: () -> Void = {}
    public var refreshClipboard: () -> Void = {}

    public init() {}
}

/// The Open and Save dialog helper: follows the tracker, decides whether the
/// panel may show (Pause AOM, per-app pause, excluded apps), fills the lists
/// and runs jumps.
@MainActor
public final class FilesDialogHelper {
    public static let shared = FilesDialogHelper()

    public let model = FilesDialogPanelModel()
    /// 7.54: the app's `FilesDialogPanelController`, made on first use (`AOMAppHooks`).
    public private(set) lazy var panel: FilesDialogPanelHosting? = AOMAppHooks.makeDialogPanel(model)
    private let tracker = FilesDialogTracker.shared
    private let settings: FilesSettings
    public private(set) var attached: FilesDialogState?
    private var latest: FilesDialogState?
    private var observers: [NSObjectProtocol] = []
    private var cancellables: Set<AnyCancellable> = []
    private var running = false
    private var hiddenDialog: AXUIElement?
    private var loadTask: Task<Void, Never>?
    private var statusReset: DispatchWorkItem?
    private var attachmentGeneration = 0
    private var lastClipboardChange = -1
    /// Tells the module the status board's line may have changed.
    public var onChange: (() -> Void)?

    public init(settings: FilesSettings? = nil) {
        self.settings = settings ?? .shared
        model.jump = { [weak self] in self?.jump(to: $0) }
        model.allowFinder = { [weak self] in self?.allowFinderAccess() }
        model.excludeApp = { [weak self] in self?.excludeCurrentApp() }
        model.hideForThisDialog = { [weak self] in self?.hideForThisDialog() }
        model.openFilesPage = { AOMAppHooks.openFilesPage() }
        model.refreshClipboard = { [weak self] in self?.loadClipboard(); self?.loadFiles() }
        model.select = { [weak self] in self?.select($0) }
    }

    /// Starts or stops with the switch, the Accessibility permission and Pause AOM.
    /// 7.3: the Files module is switched off.
    public var suspended = false

    public func refresh() {
        let wanted = !suspended && settings.dialogHelper && AXIsProcessTrusted() && !AOMUIPreview.isActive && !AOMSupportDirectory.isRunningTests
        if wanted { start() } else { stop() }
        onChange?()
    }

    private func start() {
        guard !running else { apply(); return }
        running = true
        tracker.publish = { [weak self] state in self?.receive(state) }
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            MainActor.assumeIsolated { FilesDialogHelper.shared.frontmostChanged(app) }
        })
        observers.append(NotificationCenter.default.addObserver(forName: PermissionWatchdog.accessibilityLost, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { FilesDialogHelper.shared.refresh() }
        })
        AOMAppHooks.pauseChanges()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.apply() } }
            .store(in: &cancellables)
        // 7.27: only the two things apply() reads from settings: Files' own
        // settings and the automation switch. Every unrelated preference
        // write in AOM used to re-run apply().
        settings.didChange
            .debounce(for: .milliseconds(200), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.apply() } }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .map { _ in AOMAppHooks.automationAllows(.system) }
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.apply() } }
            .store(in: &cancellables)
        tracker.setEnabled(true)
        if let front = NSWorkspace.shared.frontmostApplication { frontmostChanged(front) }
    }

    private func stop() {
        guard running else { return }
        running = false
        tracker.setEnabled(false)
        for observer in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
        cancellables.removeAll()
        latest = nil
        apply()
    }

    private func frontmostChanged(_ app: NSRunningApplication) {
        tracker.frontmostChanged(pid: app.processIdentifier, bundleID: app.bundleIdentifier, name: app.localizedName ?? "")
    }

    private func receive(_ state: FilesDialogState?) {
        latest = state
        apply()
    }

    /// Shows, moves or hides the panel for the latest dialog.
    public func apply() {
        var state = running ? latest : nil
        if let candidate = state {
            let blocked = !AOMAppHooks.automationAllows(.system)
                || AOMAppHooks.isPausedForApp(candidate.bundleID)
                || settings.isExcluded(candidate.bundleID)
                || (hiddenDialog.map { CFEqual($0, candidate.element) } ?? false)
            if blocked { state = nil }
        }
        if hiddenDialog != nil, latest == nil { hiddenDialog = nil }
        guard let state else {
            if attached != nil {
                attachmentGeneration &+= 1
                statusReset?.cancel()
                model.busy = false
                attached = nil
                panel?.detach()
                AOMDigitHotKeys.dialog.unregister()
                loadTask?.cancel()
                model.status = nil
                model.undo = nil
                onChange?()
            }
            return
        }
        if state.isSameDialog(as: attached) {
            attached = state
            panel?.move(to: state.frame)
            return
        }
        attachmentGeneration &+= 1
        statusReset?.cancel()
        attached = state
        model.appName = state.appName
        model.kind = state.classification.kind
        model.status = nil
        model.undo = nil
        model.busy = false
        load()
        panel?.attach(to: state.frame)
        registerHotKeys()
        onChange?()
    }

    // MARK: Lists

    private func load() {
        loadTask?.cancel()
        let favorites = settings.favorites
        model.favorites = favoritesRead.paths == favorites ? favoritesRead.entries
            : favorites.map { FilesFolderEntry(path: $0, source: .favorite, name: ($0 as NSString).lastPathComponent) }
        readFavorites(favorites)
        model.showsShortcuts = settings.favoriteShortcuts
        model.showsRecents = settings.showsRecentFolders
        model.showsClipboard = settings.showsClipboardPath
        model.finder = []
        model.recents = []
        rawRecents = nil
        model.files = []
        loadFiles()
        model.finderState = settings.showsFinderWindows ? .loading : .off
        loadClipboard()
        let wantsFinder = settings.showsFinderWindows
        let wantsRecents = settings.showsRecentFolders
        let wantsNewest = settings.includesNewestFiles
        let jumps = FilesRecentFolderStore.shared.jumps
        let generation = attachmentGeneration
        // 7.13 (GPT UX3-11): each list shows as soon as it is ready — a
        // Finder that takes its 2 s no longer holds back the recent folders.
        let recents = Task { [weak self] in
            let files = await Self.newestFiles(wanted: wantsRecents && wantsNewest)
            guard let self, !Task.isCancelled, wantsRecents, self.attachmentGeneration == generation else { return }
            self.applyRecents(jumps: jumps, newest: files)
        }
        loadTask = Task { [weak self] in
            await withTaskCancellationHandler {
                let finder = await Self.finderFolders(wanted: wantsFinder)
                guard let self, !Task.isCancelled, self.attachmentGeneration == generation else { return }
                self.applyFinder(finder)
                _ = await recents.value
            } onCancel: {
                recents.cancel()
            }
        }
    }

    /// The favorites as they were last read, and the paths they are for.
    private var favoritesRead: (paths: [String], entries: [FilesFolderEntry]) = ([], [])

    /// 9.3.1: which folders are there, and their names, are asked away from the
    /// main thread, for this list and the others. A favorite or a recent folder on
    /// a sleeping disk or a lost server held all of AOM as a dialog opened.
    private func readFavorites(_ paths: [String]) {
        Task { [weak self] in
            let entries = await Self.favoriteFolders(paths)
            guard let self, self.settings.favorites == paths else { return }
            self.favoritesRead = (paths, entries)
            guard self.attached != nil, self.model.favorites != entries else { return }
            self.model.favorites = entries
            self.registerHotKeys()
            if let raw = self.rawRecents { self.applyRecents(jumps: raw.jumps, newest: raw.newest) }
        }
    }

    nonisolated private static func favoriteFolders(_ paths: [String]) async -> [FilesFolderEntry] {
        paths.filter { FileManager.default.fileExists(atPath: $0) }.map { FilesFolderEntry(path: FilesPath.key($0), source: .favorite) }
    }

    /// Off the main actor: the Finder answers through osascript (≤ 2 s).
    nonisolated private static func finderFolders(wanted: Bool) async -> Result<[FilesFolderEntry], FilesFinder.Failure>? {
        guard wanted else { return nil }
        return FilesFinder.windowFolders().map { paths in
            FilesFolderLists.finderFolders(paths).enumerated().map { index, path in
                FilesFolderEntry(path: path, source: .finder, date: nil, detail: index == 0 ? "Front Finder window" : nil)
            }
        }
    }

    nonisolated private static func newestFiles(wanted: Bool) async -> [FilesNewestFile] {
        wanted ? newestFiles() : []
    }

    private func applyFinder(_ result: Result<[FilesFolderEntry], FilesFinder.Failure>?) {
        guard let result else { model.finderState = .off; return }
        switch result {
        case .success(let folders):
            model.finder = folders
            model.finderState = .ready
            // 7.14 (Codex 7.13): recents that arrived first are de-duplicated again.
            if let raw = rawRecents { applyRecents(jumps: raw.jumps, newest: raw.newest) }
        case .failure(.permission(.notAsked)): model.finderState = .needsPermission(denied: false)
        case .failure(.permission(.denied)): model.finderState = .needsPermission(denied: true)
        case .failure(.permission(.finderNotRunning)): model.finderState = .notRunning
        case .failure(.permission): model.finderState = .failed("Finder didn't answer")
        case .failure(.timedOut): model.finderState = .failed("Finder didn't answer in time")
        case .failure(.failed(let message)): model.finderState = .failed(message.isEmpty ? "Finder didn't answer" : message)
        }
    }

    /// The recents as read, kept so a Finder list arriving later can take
    /// its folders out of them (either may finish first).
    private var rawRecents: (jumps: [FilesRecentJump], newest: [FilesNewestFile])?

    /// 9.5.8: out of the recent folders from now on, with a way back at once
    /// here and later in Files.
    public func hideRecent(_ path: String) {
        settings.hideRecent(path)
        if let raw = rawRecents { applyRecents(jumps: raw.jumps, newest: raw.newest) }
        show(.done("Hidden from Recent"), seconds: 6) { [weak self] in
            guard let self else { return }
            self.settings.showRecent(path)
            if let raw = self.rawRecents { self.applyRecents(jumps: raw.jumps, newest: raw.newest) }
            self.statusReset?.cancel()
            self.model.status = nil
            self.model.undo = nil
        }
    }

    /// The newest of the lists asked for is the one shown.
    private var recentsRequest = 0

    private func applyRecents(jumps: [FilesRecentJump], newest: [FilesNewestFile]) {
        rawRecents = (jumps, newest)
        let shown = Set(model.favorites.map(\.path) + model.finder.map(\.path) + settings.hiddenRecents)
        recentsRequest &+= 1
        let request = recentsRequest, generation = attachmentGeneration
        Task { [weak self] in
            let folders = await Self.recentFolders(jumps, newest, excluding: shown)
            guard let self, self.recentsRequest == request, self.attachmentGeneration == generation else { return }
            if self.model.recents != folders { self.model.recents = folders }
        }
    }

    nonisolated private static func recentFolders(_ jumps: [FilesRecentJump], _ newest: [FilesNewestFile],
                                                  excluding shown: Set<String>) async -> [FilesFolderEntry] {
        FilesFolderLists.recents(jumps: jumps, newestFiles: newest, excluding: shown)
    }

    /// The newest items in Downloads and on the Desktop (five each).
    nonisolated static func newestFiles() -> [FilesNewestFile] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let folders = [FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                        ?? home.appendingPathComponent("Downloads"),
                       home.appendingPathComponent("Desktop")]
        return folders.flatMap { folder in
            FilesRecentScanner.newest(in: folder, limit: 5).map { FilesNewestFile(url: $0.url, added: $0.added, isFolder: $0.isFolder) }
        }
    }

    /// The files, read away from the main thread; asked again when the
    /// pointer comes to the panel, for a download that finished meanwhile.
    private func loadFiles() {
        guard settings.showsRecentFiles, attached?.classification.kind == .open, !AOMUIPreview.isActive, !model.busy else { return }
        let generation = attachmentGeneration
        Task { [weak self] in
            let files = await Self.attachables()
            guard let self, self.attachmentGeneration == generation, self.model.files != files else { return }
            self.model.files = files
        }
    }

    nonisolated private static func attachables() async -> [FilesAttachable] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? home.appendingPathComponent("Downloads")
        let shots = [FilesRecentScanner.screenshotFolder(preference: AOMAppHooks.systemPreference, home: home), CaptureSettings.saveDirectory]
        return FilesAttachList.read(downloads: downloads, shots: shots.filter { FilesAttachList.isReadable($0) })
    }

    private func loadClipboard() {
        guard settings.showsClipboardPath, !AOMUIPreview.isActive else { model.clipboard = nil; return }
        let change = NSPasteboard.general.changeCount
        guard change != lastClipboardChange || model.clipboard == nil else { return }
        lastClipboardChange = change
        if let folder = FilesClipboardPath.current() {
            model.clipboard = FilesFolderEntry(path: folder.path, source: .clipboard, date: nil,
                                               detail: FilesPath.abbreviated(folder.path))
        } else {
            model.clipboard = nil
        }
    }

    // MARK: Jumps

    public func jump(to path: String) {
        guard let dialog = attached, !model.busy else { return }
        guard AOMAppHooks.automationAllows(.system), !AOMAppHooks.isPausedForApp(dialog.bundleID) else {
            show(.failed("Couldn't go there because AOM is paused"))
            return
        }
        guard let folder = FilesPath.jumpFolder(for: path) else {
            show(.failed("Couldn't go to “\(FilesPath.displayName(path))” because it no longer exists"))
            return
        }
        let name = FilesPath.displayName(folder.path)
        let generation = attachmentGeneration
        model.busy = true
        model.undo = nil
        model.status = .working("Going to \(name)…")
        // 7.29 (audit §4.4): the focused app from Accessibility (thread-safe),
        // not a main.sync hop that waited for whatever main was doing.
        tracker.jump(to: folder, frontmostPID: { FilesDialogHelper.focusedApplicationPID() }) { [weak self] result in
            guard let self else { return }
            if case .success(let folder) = result { FilesRecentFolderStore.shared.note(folder) }
            guard self.attachmentGeneration == generation else { return }
            self.model.busy = false
            switch result {
            case .success:
                self.show(.done("Went to \(name)"))
                self.applyRecents(jumps: FilesRecentFolderStore.shared.jumps, newest: self.rawRecents?.newest ?? [])
            case .failure(let failure):
                self.show(.failed("Couldn't go to “\(name)” because \(failure.reason)"))
            }
        }
    }

    /// 9.6: selects a file in the dialog. Open, Attach or Upload stays the
    /// person's to press.
    private func select(_ file: FilesAttachable) {
        guard let dialog = attached, !model.busy else { return }
        guard AOMAppHooks.automationAllows(.system), !AOMAppHooks.isPausedForApp(dialog.bundleID) else {
            show(.failed("Couldn't select it because AOM is paused"))
            return
        }
        let generation = attachmentGeneration, folder = file.url.deletingLastPathComponent()
        model.busy = true
        model.undo = nil
        model.status = .working("Selecting \(file.name)…")
        tracker.select(file, in: dialog, frontmostPID: { FilesDialogHelper.focusedApplicationPID() }) { [weak self] result in
            guard let self, self.attachmentGeneration == generation else { return }
            self.model.busy = false
            switch result {
            case .success(true):
                self.show(.done("Selected “\(file.name)”"), seconds: 4)
            case .success(false):
                self.show(.told("Went to \(FilesPath.displayName(folder.path)). Check that “\(file.name)” is selected."), seconds: 8)
            case .failure(let failure):
                self.show(.failed("Couldn't select “\(file.name)” because \(failure.reason)"))
                if failure == .fileChanged { self.loadFiles() }
            }
        }
    }

    func jumpToFavorite(_ index: Int) {
        guard model.favorites.indices.contains(index) else { return }
        jump(to: model.favorites[index].path)
    }

    private func show(_ status: FilesDialogPanelModel.Status, seconds told: Double? = nil, undo: (() -> Void)? = nil) {
        statusReset?.cancel()
        model.status = status
        model.undo = undo
        let seconds: Double
        if let told { seconds = told } else if case .failed = status { seconds = 8 } else { seconds = 2.5 }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                if self?.model.status == status { self?.model.status = nil; self?.model.undo = nil }
            }
        }
        statusReset = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func registerHotKeys() {
        guard settings.favoriteShortcuts, !model.favorites.isEmpty else { AOMDigitHotKeys.dialog.unregister(); return }
        AOMDigitHotKeys.dialog.onPress = { _, index in FilesDialogHelper.shared.jumpToFavorite(index) }
        AOMDigitHotKeys.dialog.register(count: model.favorites.count, modifiers: [cmdKey | optionKey])
    }

    // MARK: Panel menu

    private func allowFinderAccess() {
        model.finderState = .loading
        Task { [weak self] in
            let state = await Task.detached(priority: .userInitiated) { FilesFinder.permission(ask: true) }.value
            guard let self else { return }
            if state == .denied {
                self.model.finderState = .needsPermission(denied: true)
                NSWorkspace.shared.open(FilesFinder.automationSettingsURL)
                return
            }
            let result = await Self.finderFolders(wanted: true)
            self.applyFinder(result)
            self.applyRecents(jumps: FilesRecentFolderStore.shared.jumps, newest: self.rawRecents?.newest ?? [])
        }
    }

    private func excludeCurrentApp() {
        guard let bundleID = attached?.bundleID else { return }
        settings.exclude(bundleID)
        apply()
    }

    private func hideForThisDialog() {
        hiddenDialog = attached?.element
        apply()
    }
}

extension FilesDialogHelper {
    /// The app that has keyboard focus, read off any thread. No messaging
    /// timeout is set on the system-wide element (7.25: that affects every
    /// later AX call of the process).
    nonisolated static func focusedApplicationPID() -> pid_t? {
        let system = AXUIElementCreateSystemWide()
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedApplicationAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        var pid: pid_t = 0
        return AXUIElementGetPid(value as! AXUIElement, &pid) == .success ? pid : nil
    }
}
