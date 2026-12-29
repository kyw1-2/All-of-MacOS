import AOMCore
import AppKit
import CoreWLAN
import IOBluetooth

/// A tool's live state, shown beside its name or on its tile.
enum SystemToolState: Equatable {
    case on(String = "On")
    case off(String = "Off")
    case value(String)

    var text: String {
        switch self {
        case .on(let text), .off(let text), .value(let text): return text
        }
    }

    var tone: AOMTone {
        switch self {
        case .on: return .success
        case .off, .value: return .neutral
        }
    }

    init(_ on: Bool) { self = on ? .on() : .off() }
}

/// A cleanup scan waiting for the user's review: checkboxes, sizes and one
/// Move to Trash button (or a read-only list, for Folder Sizes).
struct CleanupReview: Identifiable {
    let id = UUID()
    let title: String
    let detail: String
    var candidates: [CleanupCandidate]
    var selected: Set<String>
    /// 8.8 (R-110): Free Up Space rows offer Don't Show Again, and the review
    /// says how many rows the ignore list kept out.
    var allowsIgnore = false
    var hiddenByIgnoreList = 0

    /// What is left to review once `moved` went to the Trash. A set of
    /// duplicates with one copy left is no set any more.
    func without(_ moved: [URL]) -> CleanupReview {
        let gone = Set(moved.map(\.path))
        var copy = self
        copy.candidates.removeAll { gone.contains($0.id) }
        if let sets = duplicateSets {
            let still = sets.map { $0.members.map(\.url.path).filter { !gone.contains($0) } }.filter { $0.count > 1 }
            let listed = Set(still.flatMap { $0 })
            copy.candidates.removeAll { !listed.contains($0.id) }
        }
        copy.selected.formIntersection(copy.candidates.map(\.id))
        return copy
    }

    /// The same review without one row (hidden by Don't Show Again).
    func removing(_ id: String) -> CleanupReview {
        var copy = self
        copy.candidates.removeAll { $0.id == id }
        copy.selected.remove(id)
        copy.hiddenByIgnoreList += 1
        return copy
    }

    /// False for read-only lists (Folder Sizes): no checkboxes, no Trash.
    var allowsTrash = true
    /// Rows in sections by their note (the uninstaller's folders).
    var groupsByNote = false
    /// Return means Cancel, not Move to Trash.
    var safeDefault = false
    /// A second line for some rows (id → hint), shown instead of the note
    /// when rows are grouped by it.
    var hints: [String: String] = [:]
    var uninstallTarget: (url: URL, bundleID: String)?
    /// 7.5 (Codex D01): what the duplicate scan hashed, checked again
    /// right before anything moves; and the scan to run again.
    var duplicateSets: [FileTools.DuplicateSet]?
    var duplicateScan: (folder: URL, minimum: Int64)?
    /// 7.36 (Codex System Tools P2): what the scan could not read, said with
    /// the list ("3 folders macOS keeps private weren't read"), names in its tooltip.
    var skippedNote: String?
    var skipped: [String] = []
}

/// A Free Up Space scan that found nothing to review, said beside its Start
/// Scan button so "nothing found" and "couldn't look" stay on screen.
struct CleanupNotice: Equatable {
    let scan: SystemToolsModel.CleanupScan
    let text: String
    /// "checkmark.circle" for nothing found, "lock" for what macOS kept private.
    let symbol: String
}

/// Processes in a sheet, each with Quit.
struct ProcessReview: Identifiable {
    var id = UUID()
    let title: String
    /// Activity's CPU or Memory sort; nil for every other list.
    var sort: ProcessTools.Order?
    var rows: [Row]
    struct Row: Identifiable, Hashable {
        let id: String; let pid: pid_t; let command: String; let detail: String
        /// When the listed process started, so Quit reaches that one only.
        var started: UInt64? = nil
    }
}

/// Everything the System Tools page does: runs a tool by id, keeps toggle
/// states fresh, remembers favorites and recent tools, and reports results
/// truthfully (a toast only after real success; failures stay on screen).
@MainActor
final class SystemToolsModel: ObservableObject {
    struct ToolResult: Equatable {
        let tool: SystemToolID
        let message: String
        let succeeded: Bool
        let date: Date
    }

    static let favoritesKey = "AOMSystemToolsFavorites"
    static let recentKey = "AOMSystemToolsRecent"
    nonisolated static let recentLimit = 6

    @Published private(set) var states: [SystemToolID: SystemToolState] = [:]
    @Published var running: Set<SystemToolID> = []
    @Published private(set) var rowFailures: [SystemToolID: String] = [:]
    private var pendingToggles: [SystemToolID: UUID] = [:]

    /// Keep the old switch value while the operating system settles.
    private func verifyToggle(_ id: SystemToolID, success: String) {
        switch states[id] {
        case .on?: awaitToggle(id, expected: false, success: success)
        case .off?: awaitToggle(id, expected: true, success: success)
        default:
            running.remove(id)
            refreshSoon()
        }
    }

    private func awaitToggle(_ id: SystemToolID, expected: Bool, success: String) {
        let ticket = UUID()
        pendingToggles[id] = ticket
        let preferences = preferences
        Task { [weak self] in
            for wait in [150, 450, 1400] {
                try? await Task.sleep(for: .milliseconds(wait))
                guard let self, self.pendingToggles[id] == ticket else { return }
                let system = await Task.detached { Self.systemStates(preferences) }.value
                guard self.pendingToggles[id] == ticket else { return }
                let actual = self.ownStates()[id] ?? system[id]
                let matches: Bool
                switch actual {
                case .on?: matches = expected
                case .off?: matches = !expected
                default: matches = false
                }
                if matches, let actual {
                    self.states[id] = actual
                    self.pendingToggles[id] = nil
                    self.running.remove(id)
                    self.succeed(id, success)
                    return
                }
            }
            guard let self, self.pendingToggles[id] == ticket else { return }
            self.pendingToggles[id] = nil
            self.running.remove(id)
            self.fail(id, "Change not confirmed", "Check the setting in macOS and try again.")
        }
    }
    @Published private(set) var favorites: [SystemToolID]
    @Published private(set) var recent: [SystemToolID]
    @Published var lastResult: ToolResult?
    /// The window's toasts: results in the success tone, notes while
    /// something runs, failures in the danger tone with why.
    let toasts = AOMToastModel()
    var toast: String? {
        get { toasts.message }
        set {
            if let newValue { toasts.show(newValue, tone: .info, seconds: 4) } else { toasts.dismiss() }
        }
    }
    /// A cleanup scan waiting for the user's review, and the tool reporting it.
    @Published var cleanupReview: CleanupReview? {
        didSet {
            if cleanupReview?.id != oldValue?.id {
                reviewIsInPlace = cleanupReview != nil && showFreeUpSpace && cleanupTool == .freeUpSpace
            }
            // 8.11 (UX-08): each Free Up Space scan's totals, for the tiles.
            guard showFreeUpSpace, cleanupTool == .freeUpSpace, let review = cleanupReview else { return }
            cleanupSummaries[cleanupScan] = CleanupSummary(review)
        }
    }
    /// 9.3.1: the Free Up Space sheet shows this list itself. The page's own
    /// review sheet waited behind it for the same list and came up by itself
    /// when Free Up Space was closed with the list open.
    private(set) var reviewIsInPlace = false

    /// Free Up Space was closed: a list nobody answered goes with it. Opened
    /// again, the sheet showed it under Folder Sizes.
    func leftFreeUpSpace() {
        if reviewIsInPlace { cleanupReview = nil }
    }

    /// 8.11 (spec UX-08, R-111): what the last scan of each kind found in
    /// this session — shown as tiles; Review scans that kind again.
    @Published var cleanupSummaries: [CleanupScan: CleanupSummary] = [:]

    struct CleanupSummary: Equatable {
        var bytes: Int64
        var count: Int
        var hidden: Int
        var at = Date()

        init(bytes: Int64, count: Int, hidden: Int, at: Date = Date()) {
            self.bytes = bytes; self.count = count; self.hidden = hidden; self.at = at
        }

        init(_ review: CleanupReview, at: Date = Date()) {
            self.init(bytes: review.candidates.reduce(0) { $0 + max(0, $1.size) }, count: review.candidates.count,
                      hidden: review.hiddenByIgnoreList, at: at)
        }

        /// "1.2 GB in 14 items", "Nothing found".
        var text: String {
            guard count > 0 else { return "Nothing found" }
            return "\(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) in \(count == 1 ? "1 item" : "\(count) items")"
        }
    }
    /// 7.5 (Codex F06): Folder Sizes' map, shown in place in Free Up Space.
    @Published var storageMap: StorageMapModel?
    var cleanupTool: SystemToolID = .freeUpSpace
    /// The Free Up Space sheet's chosen scan and its preview.
    @Published var showFreeUpSpace = false
    @Published var cleanupScan: CleanupScan = .folderSizes
    /// The last scan that found nothing to review.
    @Published var cleanupNotice: CleanupNotice?
    /// 8.8 (R-110): what Free Up Space no longer lists (Don't Show Again).
    @Published private(set) var cleanupIgnored = CleanupIgnoreList(defaults: .standard)
    /// Processes that hold a port or a file, with Quit.
    @Published var processReview: ProcessReview?
    /// The Network Info sheet opens from its tile and the This Mac strip.
    @Published var showNetworkInfo = false
    /// The startup disk's detail popover from the This Mac strip. A popover,
    /// not a sheet: the strip is the only way in and nothing here is modal.
    @Published var showStartupDisk = false
    var processTool: SystemToolID = .activity

    private var vpnRefreshThrottle = RefreshThrottle(interval: 30)
    private(set) var isVisible = false

    let service = MacMagicSystemToolService.shared
    let preferences: SystemPreferenceStore = CFPreferenceStore()
    private let defaults: UserDefaults
    private var refreshTimer: Timer?
    private let stateObserver = SystemToolsStateObserver()
    private var eventRefresh: DispatchWorkItem?
    private var settlingRefreshes: [DispatchWorkItem] = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        favorites = Self.storedTools(defaults.stringArray(forKey: Self.favoritesKey))
        recent = Array(Self.storedTools(defaults.stringArray(forKey: Self.recentKey)).prefix(Self.recentLimit))
        // Rewrite lists that held merged or removed ids, so the user's
        // defaults match what the page offers.
        rewriteIfChanged(Self.favoritesKey, favorites)
        rewriteIfChanged(Self.recentKey, recent)
    }

    private func rewriteIfChanged(_ key: String, _ list: [SystemToolID]) {
        guard let stored = defaults.stringArray(forKey: key), stored != list.map(\.rawValue) else { return }
        defaults.set(list.map(\.rawValue), forKey: key)
    }

    /// A stored favorites or recent list: ids from 3.4.x are migrated to the
    /// tools that replaced them, unknown ids (removed tools, typos, a newer
    /// version's tools) are dropped silently, duplicates once.
    nonisolated static func storedTools(_ raw: [String]?) -> [SystemToolID] {
        var seen = Set<SystemToolID>()
        let retired = SystemToolCatalog.retiredIDs
        return (raw ?? []).compactMap { raw -> SystemToolID? in
            // Migration first: a retired id may have a successor (forceQuit → killApps).
            SystemToolMigration.map[raw] ?? SystemToolID(rawValue: raw)
        }.filter { !retired.contains($0) && seen.insert($0).inserted }
    }

    // MARK: - Lifecycle

    /// When `refreshStates` last ran (system uptime).
    private var lastStatesRefresh: TimeInterval?
    /// Selecting the page again this soon after a refresh keeps its states.
    static let appearRefreshInterval: TimeInterval = 2

    func appear() {
        guard refreshTimer == nil else { return }
        isVisible = true
        let now = ProcessInfo.processInfo.systemUptime
        if let last = lastStatesRefresh, now - last < Self.appearRefreshInterval {
            refreshVPNIfNeeded()
        } else {
            refreshStates()
            refreshVPNIfNeeded(force: true)
        }
        stateObserver.start { [weak self] in self?.scheduleEventRefresh() }
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isVisible else { return }
                self.refreshStates()
                self.refreshVPNIfNeeded()
            }
        }
        refreshTimer?.tolerance = 3
    }

    deinit {
        refreshTimer?.invalidate()
        eventRefresh?.cancel()
        settlingRefreshes.forEach { $0.cancel() }
    }

    private func scheduleEventRefresh() {
        guard isVisible, eventRefresh == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.eventRefresh = nil
            guard self.isVisible else { return }
            self.refreshStates()
            self.refreshVPNIfNeeded()
        }
        eventRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    func disappear() {
        isVisible = false
        stateObserver.stop()
        eventRefresh?.cancel(); eventRefresh = nil
        settlingRefreshes.forEach { $0.cancel() }; settlingRefreshes.removeAll()
        vpnRefreshThrottle.invalidate()
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    // MARK: - Favorites and recent

    func isFavorite(_ id: SystemToolID) -> Bool { favorites.contains(id) }

    func toggleFavorite(_ id: SystemToolID) {
        if let index = favorites.firstIndex(of: id) { favorites.remove(at: index) } else { favorites.append(id) }
        defaults.set(favorites.map(\.rawValue), forKey: Self.favoritesKey)
    }

    /// Most recent first, no duplicates, at most `limit`.
    nonisolated static func updatedRecent(_ list: [SystemToolID], adding id: SystemToolID, limit: Int = recentLimit) -> [SystemToolID] {
        Array(([id] + list.filter { $0 != id }).prefix(limit))
    }

    private func noteUsed(_ id: SystemToolID) {
        recent = Self.updatedRecent(recent, adding: id)
        defaults.set(recent.map(\.rawValue), forKey: Self.recentKey)
    }

    // MARK: - States

    private var statesReading: Task<Void, Never>?

    /// 9.2: what macOS has to be asked for is asked off the main thread, each
    /// preference file once. One reading waited for about 14 of them there.
    func reread(_ id: SystemToolID) {
        guard !running.contains(id) else { return }
        rowFailures[id] = nil
        refreshStates()
    }

    func refreshStates() {
        guard isVisible else { return }
        lastStatesRefresh = ProcessInfo.processInfo.systemUptime
        statesReading?.cancel()
        let preferences = preferences
        statesReading = Task { [weak self] in
            let system = await Task.detached(priority: .userInitiated) { Self.systemStates(preferences) }.value
            guard let self, !Task.isCancelled else { return }
            var next = system.merging(self.ownStates()) { _, own in own }
            for id in self.running where Self.confirmedToggles.contains(id) { next[id] = self.states[id] }
            if next != self.states { self.states = next }
        }
    }

    /// What macOS says about itself.
    private nonisolated static func systemStates(_ store: SystemPreferenceStore) -> [SystemToolID: SystemToolState] {
        let interval = AOMPerformance.begin("SystemTools.refresh")
        defer { AOMPerformance.end("SystemTools.refresh", interval) }
        let tweaks: [(SystemToolID, SystemTweak)] = [(.extensions, .showAllExtensions), (.pathbar, .pathBar), (.statusbar, .statusBar),
                                                     (.posixtitle, .fullPathInTitle), (.dockactive, .dockActiveAppsOnly),
                                                     (.dockdelay, .dockInstantAutoHide), (.dockrecents, .dockRecentApps),
                                                     (.shotshadow, .screenshotShadows)]
        let preferences = store.broughtUpToDate([CFPreferenceStore.globalDomain, SystemTweak.finder, SystemTweak.dock,
                                                 SystemTweak.screenshotFormat.domain, SystemTweak.screenshotFolder.domain]
                                                + tweaks.map(\.1.domain))
        var next: [SystemToolID: SystemToolState] = [:]
        let style = preferences.value("AppleInterfaceStyle", domain: CFPreferenceStore.globalDomain) as? String
        next[.darkMode] = SystemToolState(style?.caseInsensitiveCompare("Dark") == .orderedSame)
        let finder = UserDefaults(suiteName: SystemTweak.finder)
        next[.hidden] = SystemToolState(MacMagicSystemToolService.finderFlag("AppleShowAllFiles", in: finder, default: false))
        next[.desktop] = SystemToolState(MacMagicSystemToolService.finderFlag("CreateDesktop", in: finder, default: true))
        next[.dockAutoHide] = SystemToolState(SystemTweak.bool(preferences.value("autohide", domain: SystemTweak.dock)) ?? false)
        next[.hideMenuBar] = SystemToolState(SystemTweak.bool(preferences.value("_HIHideMenuBar", domain: CFPreferenceStore.globalDomain)) ?? false)
        next[.lowPower] = SystemToolState(ProcessInfo.processInfo.isLowPowerModeEnabled)
        next[.wifi] = CWWiFiClient.shared().interface().map { SystemToolState($0.powerOn()) } ?? .value("Unavailable")
        for (id, tweak) in tweaks { next[id] = SystemToolState(tweak.isOn(in: preferences) ?? false) }
        next[.showLibrary] = SystemToolState(!isLibraryHidden())
        next[.shotformat] = .value((SystemTweak.screenshotFormat.currentString(in: preferences) ?? "png").uppercased())
        next[.shotfolder] = .value(URL(fileURLWithPath: SystemTweak.screenshotFolder.currentString(in: preferences) ?? "~/Desktop").lastPathComponent)
        if let mode = DisplayControlService.currentMode(CGMainDisplayID()) {
            next[.resolution] = .value("\(mode.pointWidth)×\(mode.pointHeight)")
        }
        // Without hardware brightness, no software dim means full brightness.
        let main = CGMainDisplayID()
        let level = DisplayControlService.supportsHardwareBrightness(main)
            ? DisplayControlService.combinedBrightness(main) : (DisplayControlService.softwareDim(main) ?? 1)
        if let text = DisplaySoundState.percentText(level) { next[.brightness] = .value(text) }
        return next
    }

    /// What AOM knows itself.
    private func ownStates() -> [SystemToolID: SystemToolState] {
        var next: [SystemToolID: SystemToolState] = [:]
        let awake = KeepAwakeService.shared
        next[.keepAwake] = awake.isActive ? .on(awake.origin == .externalDisplay ? "Display connected" : awake.endsAt.map { "Until " + $0.formatted(date: .omitted, time: .shortened) } ?? "On") : .off()
        next[.windowDim] = SystemToolState(WindowDimmer.shared.isEnabled)
        let timer = SleepTimerService.shared
        next[.sleepTimer] = timer.isActive ? .on("At " + (timer.firesAt?.formatted(date: .omitted, time: .shortened) ?? "")) : .off()
        next[.awakeWhileApp] = SystemToolState(AppAwakeService.shared.isActive)
        if let services = VPNModel.shared.lastServices { next[.vpn] = Self.vpnState(services) }
        if let outdated = HomebrewModel.shared.outdated {
            next[.homebrew] = outdated.isEmpty ? .on("Up to date") : .value("\(outdated.count) to upgrade")
        }
        return next
    }

    /// VPN status delegates to a throttled reader; VPNModel owns in-flight deduplication.
    private func refreshVPNIfNeeded(force: Bool = false) {
        guard isVisible, vpnRefreshThrottle.shouldStart(at: ProcessInfo.processInfo.systemUptime, force: force) else { return }
        VPNModel.shared.refreshForTiles()
    }

    nonisolated static func isLibraryHidden() -> Bool {
        var url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library", isDirectory: true)
        url.removeAllCachedResourceValues()
        return (try? url.resourceValues(forKeys: [.isHiddenKey]))?.isHidden ?? true
    }

    nonisolated static func vpnState(_ services: [VPNTools.Service]) -> SystemToolState {
        let up = services.filter { $0.state == .connected }
        if up.count == 1 { return .on(DisplaySoundState.shortName(up[0].name, limit: 14)) }
        if up.count > 1 { return .on("\(up.count) on") }
        if services.contains(where: { $0.state == .connecting }) { return .value("Connecting") }
        return services.isEmpty ? .value("None") : .off()
    }

    /// System changes land a moment after the command returns (Finder
    /// relaunching, System Events applying the appearance).
    func refreshSoon() {
        vpnRefreshThrottle.invalidate()
        settlingRefreshes.forEach { $0.cancel() }; settlingRefreshes.removeAll()
        guard isVisible else { return }
        refreshVPNIfNeeded(force: true)
        refreshStates()
        for delay in [0.6, 2.0] {
            let work = DispatchWorkItem { [weak self] in self?.refreshStates() }
            settlingRefreshes.append(work)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    // MARK: - Reporting

    func succeed(_ id: SystemToolID, _ message: String) {
        rowFailures[id] = nil
        lastResult = ToolResult(tool: id, message: message, succeeded: true, date: Date())
        toasts.show(message, tone: .success)
        refreshSoon()
    }

    /// Failures are a danger toast that says why, long enough to read, and
    /// stay in the page header's last-result line.
    func fail(_ id: SystemToolID, _ title: String, _ message: String) {
        if Self.confirmedToggles.contains(id) {
            rowFailures[id] = message
            running.remove(id)
            pendingToggles[id] = nil
        }
        lastResult = ToolResult(tool: id, message: "\(title): \(message)", succeeded: false, date: Date())
        refreshSoon()
        toasts.show("\(title): \(message)", tone: .danger, seconds: Self.failureSeconds(message))
        GestureLog.shared.logFromAnyThread("System Tools — \(title): \(message)", level: .error)
    }

    /// 6 s, plus a second per 30 characters of reason, at most 12 s.
    nonisolated static func failureSeconds(_ message: String) -> Double {
        min(12, 6 + Double(message.count) / 30)
    }

    func fail(_ id: SystemToolID, _ error: Error) {
        fail(id, "\(SystemToolCatalog.info(id).title.replacingOccurrences(of: "…", with: "")) Didn't Finish", error.localizedDescription)
    }

    /// Long jobs run off the main thread, show a spinner on their tile and
    /// can't be started twice.
    func runInBackground<T>(_ id: SystemToolID, _ work: @escaping () throws -> T,
                            then done: @escaping (T) -> Void) {
        guard !running.contains(id) else { return }
        running.insert(id)
        Task.detached(priority: .userInitiated) {
            let outcome = Swift.Result<T, Error>(catching: work)
            await MainActor.run {
                self.running.remove(id)
                switch outcome {
                case .success(let value): done(value)
                // Stopped by the person: there is nothing to report.
                case .failure(is CancellationError): break
                case .failure(let error): self.fail(id, error)
                }
            }
        }
    }

    /// Runs one of AOM's existing actions (the same code the Automation page
    /// uses) and reports on its completion.
    func runAction(_ id: SystemToolID, _ type: ActionType, configure: (inout ActionParameters) -> Void = { _ in },
                   success: String?, failure: String) {
        var parameters = type.defaultParameters
        configure(&parameters)
        ActionExecutor.executeActions([TriggerAction(actionType: type, parameters: parameters)]) { ok in
            DispatchQueue.main.async {
                if ok {
                    if let success, Self.confirmedToggles.contains(id), self.running.contains(id) {
                        self.verifyToggle(id, success: success)
                    } else if let success { self.succeed(id, success) } else { self.refreshSoon() }
                } else {
                    self.fail(id, "\(SystemToolCatalog.info(id).title.replacingOccurrences(of: "…", with: "")) Didn't Run", failure)
                }
            }
        }
    }

    // MARK: - Dispatch

    private static let confirmedToggles: Set<SystemToolID> = [.hidden, .desktop, .darkMode, .dockAutoHide, .wifi]

    func run(_ id: SystemToolID) {
        guard !running.contains(id) else { return }
        rowFailures[id] = nil
        if Self.confirmedToggles.contains(id) { running.insert(id) }
        noteUsed(id)
        switch id {
        // Quick Toggles
        case .darkMode:
            let wasDark = states[.darkMode] == .on()
            runAction(id, .toggleDarkMode, success: wasDark ? "Light appearance" : "Dark appearance",
                      failure: "Allow All of MacOS to control System Events in System Settings › Privacy & Security › Automation.")
        case .keepAwake: keepAwakeMenu()
        case .hideMenuBar: toggleHideMenuBar()
        case .dockAutoHide:
            let wasOn = states[.dockAutoHide] == .on()
            runAction(id, .toggleDockAutoHide, success: wasOn ? "Dock always shown" : "Dock hides automatically",
                      failure: "Allow All of MacOS to control System Events in System Settings › Privacy & Security › Automation.")
        case .hidden:
            Task {
                do { let next = try await service.toggleHiddenFiles(); awaitToggle(id, expected: next, success: next ? "Hidden files shown" : "Hidden files hidden") }
                catch { fail(id, "Hidden Files Not Changed", error.localizedDescription) }
            }
        case .desktop:
            Task {
                do { let next = try await service.toggleDesktopIcons(); awaitToggle(id, expected: next, success: next ? "Desktop icons shown" : "Desktop icons hidden") }
                catch { fail(id, "Desktop Icons Not Changed", error.localizedDescription) }
            }
        case .wifi:
            guard SystemToolAvailability.hasWiFi else { running.remove(id); toast = "This Mac has no Wi-Fi hardware"; return }
            let wasOn = states[.wifi] == .on()
            runAction(id, .setWiFiPower, success: wasOn ? "Wi-Fi off" : "Wi-Fi on", failure: "macOS didn't change the Wi-Fi power.")
        case .bluetooth: bluetoothMenu()
        case .lowPower: toggleLowPowerMode()
        // Display
        case .resolution: resolutionMenu()
        case .brightness: brightnessMenu()
        // Power & Session
        case .lockScreen: runAction(id, .lockScreen, success: nil, failure: "The screen could not be locked.")
        case .sleep: runAction(id, .sleepComputer, success: nil, failure: "pmset could not put the Mac to sleep.")
        case .sleepDisplays: runAction(id, .sleepDisplay, success: nil, failure: "pmset could not turn the displays off.")
        case .batteryDetails: showBatteryDetails()
        case .sleepTimer: sleepTimerMenu()
        case .awakeWhileApp: awakeWhileAppMenu()
        // Apps
        case .activity: showActivity()
        case .killApps: AOMLauncherController.shared.show(route: .killApps)
        case .relaunchApp: relaunchAppMenu()
        case .uninstall: uninstallMenu()
        case .loginItems: showLoginItems()
        case .awakeReasons: showAwakeReasons()
        case .resetSavedState: resetSavedState()
        // Storage
        case .freeUpSpace: cleanupScan = .folderSizes; showFreeUpSpace = true
        case .eject: ejectMenu()
        case .installDMG: FolderRulesModule.installDiskImage()
        case .backups: BackupModel.shared.present()
        // Network
        case .networkInfo: showNetworkInfo = true
        case .speedTest:
            toast = "Testing the connection (about 20 s)…"
            runInBackground(id, { try NetworkTools.runSpeedTest() }) { self.succeed(id, $0.summary) }
        case .vpn: VPNModel.shared.present()
        case .hotspotSaver: HotspotSaver.shared.present()
        case .appUpdates: AOMFileToolsLauncher.appUpdates()
        // 7.28
        case .windowDim:
            WindowDimmer.shared.toggle()
            refreshStates()
        case .bluetoothBatteries: AOMFileToolsLauncher.bluetoothBatteries()
        case .connections: AOMFileToolsLauncher.connections()
        case .localServers: AOMFileToolsLauncher.localServers()
        case .dns: flushDNS()
        // Homebrew
        case .homebrew: HomebrewModel.shared.present(.outdated, refresh: true)
        // Fix It
        case .finder: restartFinder(id, "Finder restarted")
        case .restartDock:
            runInBackground(id, { try SystemToolsCommand.restartProcesses(["Dock"]) }) { _ in self.succeed(id, "Dock restarted") }
        case .restartMenuBar:
            // All of its processes; the third draws macOS 27's own items.
            runInBackground(id, { AOMSystemRestarter.restart() }) { restarted in
                if restarted.isEmpty { self.fail(id, "Menu Bar Didn't Restart", "None of its processes answered.") }
                else { self.succeed(id, "Menu bar restarted") }
            }
        case .launchServices: rebuildLaunchServices()
        case .spotlight:
            administrator(id, title: "Reindex Spotlight?",
                          message: "Spotlight erases its index of the startup disk and rebuilds it in the background. Search results are incomplete until it finishes, which can take an hour.",
                          button: "Reindex…", wish: "reindex Spotlight", commands: [.init(path: "/usr/bin/mdutil", arguments: ["-E", "/"])],
                          success: "Spotlight is rebuilding its index")
        // Tweaks
        case .extensions: toggleTweak(id, .showAllExtensions, on: "File extensions shown", off: "File extensions as Finder decides")
        case .pathbar: toggleTweak(id, .pathBar, on: "Path bar shown", off: "Path bar hidden")
        case .statusbar: toggleTweak(id, .statusBar, on: "Status bar shown", off: "Status bar hidden")
        case .posixtitle: toggleTweak(id, .fullPathInTitle, on: "Full path in Finder titles", off: "Folder names in Finder titles")
        case .showLibrary: toggleLibraryFolder()
        case .dockactive: toggleTweak(id, .dockActiveAppsOnly, on: "Dock shows only open apps", off: "Dock shows kept apps")
        case .dockdelay: toggleTweak(id, .dockInstantAutoHide, on: "Hidden Dock appears instantly", off: "Dock delay back to default")
        case .dockrecents: toggleTweak(id, .dockRecentApps, on: "Recent apps in the Dock", off: "No recent apps in the Dock")
        case .shotshadow: toggleTweak(id, .screenshotShadows, on: "Window screenshots keep their shadow", off: "Window screenshots without shadow")
        case .shotformat: screenshotFormatMenu()
        case .menuBarSpacing: menuBarSpacingMenu()
        case .shotfolder: chooseScreenshotFolder()
        // 7.2.2: grouped tiles (Codex audit R04–R07)
        case .finderDisplay, .dockSettings, .screenshotDefaults, .repair: groupMenu(id)
        }
    }

    // MARK: - Toggles and pickers

    private func keepAwakeMenu() {
        let awake = KeepAwakeService.shared
        let menu = NSMenu()
        if awake.hasAssertion {
            menu.addItem(SystemToolMenuItem(title: "Turn Off Keep Awake") {
                awake.stop(); self.succeed(.keepAwake, "Keep Awake off")
            })
            menu.addItem(.separator())
        }
        let durations: [(String, Int?)] = [("15 Minutes", 15), ("30 Minutes", 30), ("1 Hour", 60), ("2 Hours", 120),
                                           ("4 Hours", 240), ("8 Hours", 480), ("Until Turned Off", nil)]
        for keepDisplay in [false, true] {
            let header = NSMenuItem(title: keepDisplay ? "Mac and Display" : "Mac Only (display may sleep)", action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            for (title, minutes) in durations {
                menu.addItem(SystemToolMenuItem(title: title) {
                    if awake.start(minutes: minutes, keepDisplay: keepDisplay) { self.succeed(.keepAwake, "Keeping awake \(awake.remainingDescription ?? "")") }
                    else {
                        let reason = awake.blockedByLowPower()
                            ? "Low Power Mode is on. Review the rule under Keep Awake → Automatically."
                            : "Check the battery stop rule and macOS power availability."
                        self.fail(.keepAwake, "Keep Awake Didn't Start", reason)
                    }
                })
            }
            if !keepDisplay { menu.addItem(.separator()) }
        }
        // Amphetamine's triggers and KeepingYouAwake's conditions.
        let rules = KeepAwakeRules.shared
        menu.addItem(.separator())
        menu.addItem(headerItem("Automatically"))
        let display = SystemToolMenuItem(title: "While an External Display Is Connected") {
            rules.whileExternalDisplay.toggle()
            self.succeed(.keepAwake, rules.whileExternalDisplay ? "Stays awake while a display is connected" : "External display rule off")
        }
        display.state = rules.whileExternalDisplay ? .on : .off
        menu.addItem(display)
        let battery = NSMenuItem(title: "Let the Mac Sleep on Low Battery", action: nil, keyEquivalent: "")
        let floors = NSMenu()
        for floor in [0] + KeepAwakeRules.batteryFloors {
            let item = SystemToolMenuItem(title: floor == 0 ? "Never" : "At or Below \(floor)%") {
                rules.batteryFloor = floor
                self.succeed(.keepAwake, floor == 0 ? "Keeps awake at any battery level" : "Turns off at or below \(floor)% battery")
            }
            item.state = rules.batteryFloor == floor ? .on : .off
            floors.addItem(item)
        }
        battery.submenu = floors
        menu.addItem(battery)
        let lowPower = SystemToolMenuItem(title: "Let the Mac Sleep in Low Power Mode") {
            rules.stopsInLowPowerMode.toggle()
            self.succeed(.keepAwake, rules.stopsInLowPowerMode ? "Turns off in Low Power Mode" : "Keeps awake in Low Power Mode")
        }
        lowPower.state = rules.stopsInLowPowerMode ? .on : .off
        menu.addItem(lowPower)
        popUp(menu)
    }

    /// 7.2.2: a grouped tile's options with their current state; each runs
    /// as its own tile did.
    private func groupMenu(_ group: SystemToolID) {
        let menu = NSMenu()
        for info in SystemToolCatalog.all where info.groupedInto == group && info.isAvailable {
            var title = info.title
            if case .value(let value)? = states[info.id] { title += " — \(value)" }
            let item = SystemToolMenuItem(title: title) { self.run(info.id) }
            if case .on? = states[info.id] { item.state = .on }
            item.toolTip = info.help
            menu.addItem(item)
        }
        if group == .screenshotDefaults {
            menu.addItem(.separator())
            menu.addItem(SystemToolMenuItem(title: "AOM's Own Capture Settings…") {
                AppState.current?.selectedMainTab = .capture
                AppDelegate.current?.showMainWindow()
            })
        }
        popUp(menu)
    }

    func toggleHideMenuBar() {
        let wasOn = states[.hideMenuBar] == .on()
        let script = "tell application \"System Events\" to tell dock preferences to set autohide menu bar to \(wasOn ? "false" : "true")"
        runInBackground(.hideMenuBar, { try SystemToolsCommand.runChecked("/usr/bin/osascript", ["-e", script]) }) { _ in
            self.succeed(.hideMenuBar, wasOn ? "Menu bar always shown" : "Menu bar hides automatically")
        }
    }

    private func bluetoothMenu() {
        let devices = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? [])
            .filter { $0.name != nil }.sorted { ($0.name ?? "") < ($1.name ?? "") }
        guard !devices.isEmpty else {
            fail(.bluetooth, "No Paired Devices", "Pair the device in System Settings › Bluetooth first. If Bluetooth access was declined, allow All of MacOS in Privacy & Security › Bluetooth.")
            return
        }
        let menu = NSMenu()
        for device in devices {
            let name = device.name ?? ""
            let connected = device.isConnected()
            let item = SystemToolMenuItem(title: connected ? "Disconnect \(name)" : "Connect \(name)") {
                self.runAction(.bluetooth, .bluetoothDevice, configure: { $0.bluetoothDevice = name; $0.switchMode = connected ? "off" : "on" },
                               success: connected ? "\(name) disconnected" : "\(name) connected",
                               failure: "\(name) didn't \(connected ? "disconnect" : "connect"). Make sure it is on and in range.")
            }
            item.state = connected ? .on : .off
            menu.addItem(item)
        }
        popUp(menu)
    }

    func toggleLowPowerMode() {
        let isOn = ProcessInfo.processInfo.isLowPowerModeEnabled
        runInBackground(.lowPower, { try SystemToolsCommand.run("/usr/bin/pmset", ["-g"]).stdout }) { text in
            guard PowerTools.supportsLowPowerMode(PowerTools.parsePmsetSettings(text)) else {
                self.fail(.lowPower, "Low Power Mode Isn't Available", "pmset on this Mac has no lowpowermode setting."); return
            }
            self.administrator(.lowPower, title: isOn ? "Turn Off Low Power Mode?" : "Turn On Low Power Mode?",
                               message: "Low Power Mode lowers energy use on battery and power adapter; the Mac may feel slower while it is on.",
                               button: isOn ? "Turn Off…" : "Turn On…", wish: isOn ? "turn off Low Power Mode" : "turn on Low Power Mode",
                               commands: [.init(path: "/usr/bin/pmset", arguments: PowerTools.lowPowerArguments(on: !isOn))],
                               success: isOn ? "Low Power Mode off" : "Low Power Mode on")
        }
    }

    private func restartFinder(_ id: SystemToolID, _ done: String) {
        Task {
            if await service.restartFinder() { succeed(id, done) }
            else { fail(id, "Finder Didn't Restart", "Finder is busy, copying perhaps. It opens again once it has quit.") }
        }
    }

    private func toggleTweak(_ id: SystemToolID, _ tweak: SystemTweak, on: String, off: String) {
        do {
            let next = try tweak.toggle(in: preferences)
            applyTweak(id, tweak, message: next ? on : off)
        } catch { fail(id, "Setting Not Changed", error.localizedDescription) }
    }

    private func applyTweak(_ id: SystemToolID, _ tweak: SystemTweak, message: String) {
        switch tweak.apply {
        case .restartFinder:
            restartFinder(id, message)
        case .restartDock:
            runInBackground(id, { try SystemToolsCommand.restartProcesses(["Dock"]) }) { _ in self.succeed(id, message) }
        case .nextScreenshot:
            succeed(id, message + " (next screenshot)")
        }
    }

    private func screenshotFormatMenu() {
        let tweak = SystemTweak.screenshotFormat
        guard case .choice(let options, _) = tweak.kind else { return }
        let current = tweak.currentString(in: preferences)
        let menu = NSMenu()
        for option in options {
            let item = SystemToolMenuItem(title: option.uppercased()) {
                do { try tweak.setChoice(option, in: self.preferences); self.applyTweak(.shotformat, tweak, message: "Screenshots save as \(option.uppercased())") }
                catch { self.fail(.shotformat, "Format Not Changed", error.localizedDescription) }
            }
            item.state = option == current ? .on : .off
            menu.addItem(item)
        }
        popUp(menu)
    }

    /// 6.11 (Ice): `NSStatusItemSpacing` / `NSStatusItemSelectionPadding` in
    /// the current host's global domain, then Control Center and the system
    /// UI server relaunch; other apps' icons follow when they next start.
    enum MenuBarSpacing: String, CaseIterable {
        case standard, compact, tight
        var title: String {
            switch self {
            case .standard: return "Default"
            case .compact: return "Compact — more icons beside the notch"
            case .tight: return "Tight"
            }
        }
        /// (spacing, selection padding); nil restores macOS's values.
        var values: (Int, Int)? {
            switch self {
            case .standard: return nil
            case .compact: return (8, 6)
            case .tight: return (4, 4)
            }
        }
        static func current(spacing: Int?) -> MenuBarSpacing {
            switch spacing {
            case nil: return .standard
            case let value? where value <= 5: return .tight
            default: return .compact
            }
        }
        /// 7.6 (Codex MB05): the two keys as a store — read, write (nil
        /// removes), synchronize — so they change together or not at all.
        struct Store {
            var read: (String) -> Int?
            var write: (String, Int?) -> Void
            var synchronize: () -> Bool

            static let keys = ["NSStatusItemSpacing", "NSStatusItemSelectionPadding"]

            /// The current host's global domain, as `defaults -currentHost … -globalDomain`.
            static let live = Store(
                read: { key in
                    (CFPreferencesCopyValue(key as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser,
                                            kCFPreferencesCurrentHost) as? NSNumber)?.intValue
                },
                write: { key, value in
                    CFPreferencesSetValue(key as CFString, value.map { NSNumber(value: $0) }, kCFPreferencesAnyApplication,
                                          kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
                },
                synchronize: { CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost) })
        }

        enum Outcome { case applied, putBack, unconfirmed }

        /// Pure apart from `store`: writes both keys, reads them back, and
        /// puts both previous values back (present or absent) when either
        /// didn't take. 7.60 (line audit W16): the put-back is read back too,
        /// so a failed one is said, not assumed.
        func apply(to store: Store) -> Outcome {
            let previous = Store.keys.map { store.read($0) }
            let wanted: [Int?] = values.map { [$0.0, $0.1] } ?? [nil, nil]
            for (key, value) in zip(Store.keys, wanted) { store.write(key, value) }
            if store.synchronize(), Store.keys.map({ store.read($0) }) == wanted { return .applied }
            for (key, value) in zip(Store.keys, previous) { store.write(key, value) }
            return store.synchronize() && Store.keys.map({ store.read($0) }) == previous ? .putBack : .unconfirmed
        }

        /// Pure: the `defaults` invocations for this choice.
        var commands: [[String]] {
            let base = ["-currentHost"]
            guard let (spacing, padding) = values else {
                return [base + ["delete", "-globalDomain", "NSStatusItemSpacing"],
                        base + ["delete", "-globalDomain", "NSStatusItemSelectionPadding"]]
            }
            return [base + ["write", "-globalDomain", "NSStatusItemSpacing", "-int", "\(spacing)"],
                    base + ["write", "-globalDomain", "NSStatusItemSelectionPadding", "-int", "\(padding)"]]
        }
    }

    private func menuBarSpacingMenu() {
        let current = MenuBarSpacing.current(spacing: MenuBarSpacing.Store.live.read("NSStatusItemSpacing"))
        let menu = NSMenu()
        for choice in MenuBarSpacing.allCases {
            let item = SystemToolMenuItem(title: choice.title) { self.setMenuBarSpacing(choice) }
            item.state = choice == current ? .on : .off
            menu.addItem(item)
        }
        popUp(menu)
    }

    private func setMenuBarSpacing(_ choice: MenuBarSpacing) {
        runInBackground(.menuBarSpacing, { () -> (written: MenuBarSpacing.Outcome, restarted: [String]) in
            // Both keys or neither (Codex MB05); the restarts are reported apart.
            let written = choice.apply(to: .live)
            return (written, written == .applied ? AOMSystemRestarter.restart() : [])
        }) { outcome in
            let name = choice.title.components(separatedBy: " —").first ?? choice.title
            switch outcome.written {
            case .applied: break
            case .putBack:
                self.fail(.menuBarSpacing, "Spacing Not Changed", "macOS didn't keep the two spacing settings, so both were put back as they were.")
                return
            case .unconfirmed:
                self.fail(.menuBarSpacing, "Spacing Not Confirmed", "macOS didn't keep the new spacing, and AOM couldn't confirm the old one is back. Choose Menu Bar Spacing again.")
                return
            }
            if outcome.restarted.count >= 2 {
                self.succeed(.menuBarSpacing, "Menu bar spacing: \(name). Other apps' icons follow when they relaunch or after you log out.")
            } else {
                self.succeed(.menuBarSpacing, "Menu bar spacing saved as \(name); the menu bar didn't restart, so it shows after you log out.")
            }
        }
    }

    private func chooseScreenshotFolder() {
        let tweak = SystemTweak.screenshotFolder
        guard let url = pickFolder(message: "Choose where macOS saves screenshots.") else { return }
        do { try tweak.setFolder(url, in: preferences); applyTweak(.shotfolder, tweak, message: "Screenshots save to \(url.lastPathComponent)") }
        catch { fail(.shotfolder, "Folder Not Changed", error.localizedDescription) }
    }

    private func toggleLibraryFolder() {
        let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library").path
        let hidden = Self.isLibraryHidden()
        runInBackground(.showLibrary, { try SystemToolsCommand.runChecked("/usr/bin/chflags", [hidden ? "nohidden" : "hidden", library]) }) { _ in
            if Self.isLibraryHidden() == hidden { self.fail(.showLibrary, "Library Folder Not Changed", "chflags ran, but the folder's hidden flag didn't change."); return }
            self.succeed(.showLibrary, hidden ? "Library folder shown in Finder" : "Library folder hidden")
        }
    }

    // MARK: - Display

    func resolutionMenu() {
        let displays = DisplayControlService.displays()
        guard !displays.isEmpty else { fail(.resolution, "No Display Found", "CoreGraphics reported no active display."); return }
        let menu = NSMenu()
        // 9.3.1: AppKit turned every size and rate on again as the menu opened,
        // also those AOM could not come back from.
        menu.autoenablesItems = false
        for display in displays {
            let id = display.displayID
            guard let current = DisplayControlService.currentMode(id) else { continue }
            if displays.count > 1 { menu.addItem(headerItem(display.name)) }
            let canChange = DisplayControlService.canReturnToCurrentMode(id)
            if !canChange { menu.addItem(headerItem("macOS hides the current mode; change it in System Settings")) }
            for option in DisplayControlService.resolutionOptions(id, preferringHiDPI: current.isHiDPI) {
                let markers = DisplayControlService.markers(id, for: option).filter { $0 == .default }.map(\.label)
                let title = "\(option.pointWidth) × \(option.pointHeight)" + (option.isHiDPI ? " HiDPI" : "") + (markers.isEmpty ? "" : " (Default)")
                let item = SystemToolMenuItem(title: title) {
                    self.applyMode(display, width: option.pointWidth, height: option.pointHeight, refresh: current.refreshRate, hiDPI: current.isHiDPI)
                }
                item.state = option.matchesSize(current) ? .on : .off
                item.isEnabled = canChange
                menu.addItem(item)
            }
            let rates = Array(Set(DisplayControlService.refreshRates(id, pointWidth: current.pointWidth, pointHeight: current.pointHeight,
                                                                     hiDPI: current.isHiDPI).map { $0.rounded() })).sorted()
            if rates.count > 1 {
                let rateItem = NSMenuItem(title: "Refresh Rate", action: nil, keyEquivalent: "")
                let sub = NSMenu()
                sub.autoenablesItems = false
                for rate in rates {
                    let item = SystemToolMenuItem(title: "\(Int(rate)) Hz") {
                        self.applyMode(display, width: current.pointWidth, height: current.pointHeight, refresh: rate, hiDPI: current.isHiDPI)
                    }
                    item.state = abs(rate - current.refreshRate) < 0.6 ? .on : .off
                    item.isEnabled = canChange
                    sub.addItem(item)
                }
                rateItem.submenu = sub
                menu.addItem(rateItem)
            }
            menu.addItem(.separator())
        }
        menu.addItem(SystemToolMenuItem(title: "Displays Settings…") { self.openPane(.resolution, .displays) })
        popUp(menu)
    }

    private func applyMode(_ display: DisplayTarget, width: Int, height: Int, refresh: Double, hiDPI: Bool) {
        let id = display.displayID
        guard DisplayModeConfirmation.shared.apply(id, pointWidth: width, pointHeight: height, refreshRate: refresh, hiDPI: hiDPI),
              let now = DisplayControlService.currentMode(id), now.pointWidth == width, now.pointHeight == height else {
            fail(.resolution, "Mode Not Changed", "\(display.name) didn't switch to \(width) × \(height). The display may not support that mode."); return
        }
        succeed(.resolution, "\(display.name): \(now.label)")
    }

    func brightnessMenu() {
        let displays = DisplayControlService.displays()
        let menu = NSMenu()
        for display in displays {
            let id = display.displayID
            let hardware = DisplayControlService.supportsHardwareBrightness(id)
            let current = DisplayControlService.combinedBrightness(id) ?? (hardware ? nil : 1)
            menu.addItem(headerItem(display.name + (hardware ? "" : " (software dim)")))
            for percent in DisplaySoundState.brightnessPresets {
                let item = SystemToolMenuItem(title: "\(percent)%") {
                    guard DisplayControlService.displayUUID(id) == display.id else {
                        self.fail(.brightness, "Display Changed", "Open the menu again.")
                        return
                    }
                    DisplayControlService.setCombinedBrightness(id, Float(percent) / 100) { ok in
                        DispatchQueue.main.async {
                            guard DisplayControlService.displayUUID(id) == display.id else { return }
                            if ok {
                                let measured = DisplayControlService.combinedBrightness(id) ?? Float(percent) / 100
                                self.succeed(.brightness, "\(display.name): \(Int((measured * 100).rounded()))% brightness")
                            } else {
                                self.fail(.brightness, "Brightness Not Changed", "Refresh the display and try again.")
                            }
                        }
                    }
                }
                if let current, Int((current * 100).rounded()) == percent { item.state = .on }
                menu.addItem(item)
            }
            if !hardware, DisplayControlService.softwareDim(id) != nil {
                menu.addItem(SystemToolMenuItem(title: "Undo Software Dim") {
                    if DisplayControlService.clearSoftwareDim(id) { self.succeed(.brightness, "\(display.name): software dim removed") }
                    else { self.fail(.brightness, "Dim Not Removed", "The display's color curve could not be restored.") }
                })
            }
            menu.addItem(.separator())
        }
        menu.addItem(SystemToolMenuItem(title: "Displays Settings…") { self.openPane(.brightness, .displays) })
        popUp(menu)
    }

    // MARK: - Power & Session

    func confirm(_ title: String, _ message: String, button: String, destructive: Bool = true) -> Bool {
        if destructive { return AOMDelete.ask(.forGood, title, message, button: button) }
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        return AOMOverlayActivation.runModal(alert) == .alertFirstButtonReturn
    }


    func showBatteryDetails() {
        runInBackground(.batteryDetails, { () -> (PowerTools.BatteryDetails?, String?) in
            let condition = (try? SystemToolsCommand.run("/usr/sbin/system_profiler", ["SPPowerDataType", "-json"]))
                .flatMap { PowerTools.parseBatteryCondition($0.stdout) }
            return (PowerTools.batteryDetails(), condition)
        }) { details, condition in
            guard let details else { self.fail(.batteryDetails, "No Battery", "This Mac has no internal battery."); return }
            var lines = details.lines
            if let condition { lines.insert("Condition: \(condition)", at: 1) }
            self.info(.batteryDetails, title: "Battery", lines: lines, extra: ("Battery Settings…", { self.openPane(.batteryDetails, .battery) }))
        }
    }

    func sleepTimerMenu() {
        let timer = SleepTimerService.shared
        let menu = NSMenu()
        if timer.isActive, let date = timer.firesAt {
            menu.addItem(SystemToolMenuItem(title: "Cancel (Sleeps at \(date.formatted(date: .omitted, time: .shortened)))") {
                timer.cancel(); self.succeed(.sleepTimer, "Sleep timer cancelled")
            })
            menu.addItem(.separator())
        }
        let durations: [(String, Int)] = [("In 15 Minutes", 15), ("In 30 Minutes", 30), ("In 45 Minutes", 45),
                                          ("In 1 Hour", 60), ("In 1.5 Hours", 90), ("In 2 Hours", 120)]
        for (title, minutes) in durations {
            menu.addItem(SystemToolMenuItem(title: title) {
                timer.start(minutes: minutes)
                let at = timer.firesAt?.formatted(date: .omitted, time: .shortened) ?? ""
                self.succeed(.sleepTimer, "The Mac sleeps at \(at) (keep All of MacOS open)")
            })
        }
        popUp(menu)
    }

    func awakeWhileAppMenu() {
        let awake = AppAwakeService.shared
        let menu = appMenu(ProcessTools.regularApps()) { app in
            if awake.start(for: app) { self.succeed(.awakeWhileApp, "Awake until \(app.localizedName ?? "the app") quits") }
            else { self.fail(.awakeWhileApp, "Didn't Start", "macOS refused the power assertion, or the app already quit.") }
        }
        Self.prependAwakeStop(to: menu, appName: awake.appName) {
            awake.stop()
            self.succeed(.awakeWhileApp, "Awake-while-app off")
        }
        popUp(menu)
    }

    /// AppKit allows only one owner per item. Keep the app rows in their original menu.
    static func prependAwakeStop(to menu: NSMenu, appName: String?, stop: @escaping () -> Void) {
        guard let appName else { return }
        menu.insertItem(SystemToolMenuItem(title: "Stop (Awake While \(appName) Runs)", handler: stop), at: 0)
        menu.insertItem(.separator(), at: 1)
    }

    func showAwakeReasons() {
        runInBackground(.awakeReasons, { try PowerTools.activeAssertions() }) { assertions in
            guard !assertions.isEmpty else { self.succeed(.awakeReasons, "Nothing is keeping the Mac awake"); return }
            self.processTool = .awakeReasons
            self.processReview = ProcessReview(title: "Keeping the Mac Awake", rows: assertions.map {
                .init(id: $0.id, pid: $0.pid, command: $0.process,
                      detail: "\(PowerTools.assertionKind($0.type)) · \($0.name.isEmpty ? $0.type : $0.name) · PID \($0.pid)",
                      started: PaletteProcesses.bsd($0.pid)?.started)
            })
        }
    }

    // MARK: - Apps

    /// Top CPU and Top Memory in one list: the sort control changes `order`.
    func showActivity(_ order: ProcessTools.Order = .cpu) {
        runInBackground(.activity, { try ProcessTools.samples() }) { samples in
            let top = ProcessTools.top(samples, by: order)
            guard !top.isEmpty else { self.fail(.activity, "No Processes", "ps returned no processes."); return }
            self.processTool = .activity
            var review = ProcessReview(title: order == .cpu ? "Activity · CPU" : "Activity · Memory", sort: order, rows: top.map {
                .init(id: "\($0.pid)", pid: $0.pid, command: $0.name, detail: ProcessTools.detail($0),
                      started: PaletteProcesses.bsd($0.pid)?.started)
            })
            // 9.3.1: sorted the other way in the sheet that is open; it was
            // closed and opened again for each.
            if let open = self.processReview, open.sort != nil { review.id = open.id }
            self.processReview = review
        }
    }

    /// Called by the process sheet's sort control.
    func resortActivity(_ order: ProcessTools.Order) { showActivity(order) }

    func appMenu(_ apps: [NSRunningApplication], action: @escaping (NSRunningApplication) -> Void) -> NSMenu {
        let menu = NSMenu()
        if apps.isEmpty { menu.addItem(headerItem("No other apps are open")) }
        for app in apps {
            let item = SystemToolMenuItem(title: app.localizedName ?? app.bundleIdentifier ?? "App") { action(app) }
            item.image = app.icon.map { icon in let copy = icon.copy() as? NSImage ?? icon; copy.size = NSSize(width: 16, height: 16); return copy }
            menu.addItem(item)
        }
        return menu
    }

    func relaunchAppMenu() {
        popUp(appMenu(ProcessTools.regularApps()) { app in
            let name = app.localizedName ?? "the app"
            guard let bundle = app.bundleURL else { self.fail(.relaunchApp, "Can't Relaunch", "\(name) has no app bundle to reopen."); return }
            guard !self.running.contains(.relaunchApp) else { return }
            self.running.insert(.relaunchApp)
            app.askToQuit()
            self.reopen(app, bundle: bundle, name: name, triesLeft: 20)
        })
    }

    /// Apps with unsaved documents may ask first; waits up to 10 s for the
    /// quit before reopening, and reopens nothing if the app stays open.
    private func reopen(_ app: NSRunningApplication, bundle: URL, name: String, triesLeft: Int) {
        if app.isTerminated {
            NSWorkspace.shared.openApplication(at: bundle, configuration: NSWorkspace.OpenConfiguration()) { opened, error in
                let ok = opened != nil, message = error?.localizedDescription
                Task { @MainActor in
                    self.running.remove(.relaunchApp)
                    if ok { self.succeed(.relaunchApp, "\(name) relaunched") }
                    else { self.fail(.relaunchApp, "\(name) Didn't Reopen", message ?? "macOS didn't open it.") }
                }
            }
        } else if triesLeft > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.reopen(app, bundle: bundle, name: name, triesLeft: triesLeft - 1) }
        } else {
            running.remove(.relaunchApp)
            fail(.relaunchApp, "\(name) Didn't Quit", "\(name) is still open. Answer its save dialog if it shows one, then try again. Nothing was reopened.")
        }
    }

    func showLoginItems() {
        runInBackground(.loginItems, { ProcessTools.loginItems() }) { result in
            var lines = result.items.prefix(40).map { "\($0.name) — \($0.kind)" }
            if result.items.count > 40 { lines.append("… and \(result.items.count - 40) more") }
            if result.systemEventsFailed {
                lines.insert("Open-at-login apps couldn't be read: "
                    + (result.failureDetail ?? "allow All of MacOS to control System Events (Privacy & Security › Automation)."), at: 0)
            }
            if lines.isEmpty { lines = ["No login items or launch agents found."] }
            lines.append("Items that apps add in the background are listed only in System Settings.")
            self.info(.loginItems, title: "Login Items", lines: lines, extra: ("Open Login Items Settings…", { self.openPane(.loginItems, .loginItems) }))
        }
    }

    func resetSavedState() {
        let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")
        runInBackground(.resetSavedState, { () -> [CleanupCandidate] in
            FileTools.savedStateBundleIDs(library: library).compactMap { bundleID in
                let folder = FileTools.savedStateFolder(bundleID: bundleID, library: library)
                let name = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)?.deletingPathExtension().lastPathComponent ?? bundleID
                let open = !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
                return CleanupCandidate(url: folder, size: CleanupTools.allocatedSize(folder), note: name + (open ? " · open now: quit it first or it saves again" : ""))
            }.sorted { $0.note.localizedStandardCompare($1.note) == .orderedAscending }
        }) { items in
            self.review(.resetSavedState, title: "Saved Window State",
                        detail: "Apps reopen these windows at launch. Checked items move to the Trash, so the app starts without its old windows; documents are not touched.",
                        items: items, preselect: false, empty: "No app has saved window state")
        }
    }

    // MARK: - Storage

    /// The one Free Up Space sheet's scans: each entry was its own tool in
    /// 3.4.x and keeps its own confirmation-free preview.
    enum CleanupScan: String, CaseIterable, Identifiable {
        case folderSizes, largeFiles, oldDownloads, duplicates, similarPhotos, orphans, devJunk, cache, trash

        var title: String {
            switch self {
            case .folderSizes: return "Folder Sizes"
            case .largeFiles: return "Large Files"
            case .oldDownloads: return "Old Downloads"
            case .duplicates: return "Duplicates"
            case .similarPhotos: return "Similar Photos"
            case .orphans: return "Removed Apps"
            case .devJunk: return "Xcode Junk"
            case .cache: return "Caches"
            case .trash: return "Trash"
            }
        }

        var symbol: String {
            switch self {
            case .folderSizes: return "chart.bar.doc.horizontal"
            case .largeFiles: return "externaldrive.badge.exclamationmark"
            case .oldDownloads: return "arrow.down.circle"
            case .duplicates: return "square.on.square"
            case .similarPhotos: return "photo.on.rectangle"
            case .orphans: return "app.dashed"
            case .devJunk: return "hammer"
            case .cache: return "paintbrush"
            case .trash: return "trash"
            }
        }

        var help: String {
            switch self {
            case .folderSizes: return "Adds up what each item in a folder takes on disk."
            case .largeFiles: return "Finds files over a size you choose in a folder."
            case .oldDownloads: return "Lists Downloads items untouched for a while."
            case .duplicates: return "Finds identical files by size and SHA-256."
            case .similarPhotos: return "Finds one picture in several sizes, and pictures taken in a row."
            case .orphans: return "Finds data in your Library left by apps that are no longer on this Mac. Nothing is checked until you choose."
            case .devJunk: return "Lists rebuildable Xcode data; archives are never listed."
            case .cache: return "Lists app caches in ~/Library/Caches by size. Apps rebuild them when needed."
            case .trash: return "Permanently deletes everything in the Trash."
            }
        }
    }

    /// 7.60 (line audit W16): a Free Up Space scan reports to the scan it was
    /// started from. Once the sidebar has moved to another, its result is not
    /// put under that one. (Moving to the Trash always reports.)
    private func scanInBackground<T>(_ work: @escaping () throws -> T, then done: @escaping (T) -> Void) {
        let scan = cleanupScan
        runInBackground(.freeUpSpace, work) { result in
            guard scan == self.cleanupScan else {
                self.succeed(.freeUpSpace, "\(scan.title) finished after you moved on. Scan again to see what it found.")
                return
            }
            done(result)
        }
    }

    /// Called by the Free Up Space sheet when the sidebar's choice changes.
    func selectCleanup(_ scan: CleanupScan) {
        guard scan != cleanupScan else { return }
        stopCleanup()
        cleanupScan = scan
        cleanupReview = nil
        storageMap?.cancel()
        storageMap = nil
    }

    /// Ends a search for duplicates or large files that nobody waits for any
    /// more (9.2: it read every candidate to its end, with the sheet closed).
    func stopCleanup() { cleanupStop.set() }
    private var cleanupStop = AOMCancelFlag()

    /// Starts one scan of the Free Up Space sheet.
    func startCleanup(_ scan: CleanupScan) {
        guard scan == .folderSizes || canStartScan() else { return }
        if cleanupNotice?.scan == scan { cleanupNotice = nil }
        switch scan {
        case .folderSizes: scanFolderSizes()
        case .largeFiles: scanLargeFiles()
        case .oldDownloads: scanOldDownloads()
        case .duplicates: scanDuplicates()
        case .similarPhotos: scanSimilarPhotos()
        case .orphans: scanOrphans()
        case .devJunk: scanDeveloperJunk()
        case .cache: scanCaches()
        case .trash: confirmEmptyTrash()
        }
    }

    /// 9.3.1: one at a time, and said. A second one was asked for its folder
    /// and then dropped without a word, and the first couldn't be stopped any more.
    private func canStartScan() -> Bool {
        guard running.contains(.freeUpSpace) else { return true }
        toasts.show("Another scan or cleanup is still running. Start this one when it's done.", tone: .warning)
        return false
    }

    /// A Free Up Space scan with nothing to review: the result stays beside
    /// its Start Scan button as well as in the toast.
    private func nothingToReview(_ message: String, symbol: String = "checkmark.circle") {
        cleanupNotice = CleanupNotice(scan: cleanupScan, text: message, symbol: symbol)
        if showFreeUpSpace { cleanupSummaries[cleanupScan] = CleanupSummary(bytes: 0, count: 0, hidden: 0) }
        succeed(.freeUpSpace, message)
    }

    func review(_ id: SystemToolID, title: String, detail: String, items: [CleanupCandidate], preselect: Bool, empty: String) {
        let shown: (kept: [CleanupCandidate], hidden: Int) = id == .freeUpSpace
            ? cleanupIgnored.filter(items) : (kept: items, hidden: 0)
        let items = shown.kept
        guard !items.isEmpty else {
            if id == .freeUpSpace { nothingToReview(Self.emptyResult(empty, hidden: shown.hidden)) } else { succeed(id, empty) }
            return
        }
        cleanupTool = id
        var review = CleanupReview(title: title, detail: detail, candidates: items,
                                   selected: preselect ? Set(items.map(\.id)) : [])
        if id == .freeUpSpace {
            review.allowsIgnore = true
            review.hiddenByIgnoreList = shown.hidden
        }
        cleanupReview = review
    }

    /// "Nothing found" stays true when the only finds were rows the user hid.
    nonisolated static func emptyResult(_ empty: String, hidden: Int) -> String {
        guard hidden > 0 else { return empty }
        return "Only items you chose not to see again were found (\(hidden))"
    }

    /// Don't Show Again on a Free Up Space row: it leaves this review and later
    /// scans until Show Again. Nothing on disk changes.
    func ignoreCleanupItem(_ item: CleanupCandidate) {
        guard cleanupIgnored.add(item.url) else { return }
        cleanupIgnored.save(to: .standard)
        if let review = cleanupReview, review.candidates.contains(item) {
            cleanupReview = review.removing(item.id)
        }
        toasts.show("\(item.url.lastPathComponent) won't be listed again", tone: .neutral, seconds: 8,
                    actionTitle: "Undo") { self.showCleanupItemAgain(item.url.path) }
    }

    func showCleanupItemAgain(_ path: String) {
        guard cleanupIgnored.remove(path) else { return }
        cleanupIgnored.save(to: .standard)
    }

    func showAllCleanupItemsAgain() {
        guard !cleanupIgnored.paths.isEmpty else { return }
        cleanupIgnored.removeAll()
        cleanupIgnored.save(to: .standard)
    }

    /// Called by the review sheet's Move to Trash button.
    func trashSelected(_ review: CleanupReview) {
        let chosen = review.candidates.filter { review.selected.contains($0.id) }
        cleanupReview = nil
        guard !chosen.isEmpty else { return }
        let id: SystemToolID = review.uninstallTarget == nil ? cleanupTool : .uninstall
        let counted = id == .freeUpSpace ? cleanupSummaries[cleanupScan].map { CountedScan(scan: cleanupScan, summary: $0) } : nil
        // 8.17 (U06): an app AOM itself removes is never offered again by the Trash watcher.
        if let target = review.uninstallTarget, chosen.contains(where: { $0.url.standardizedFileURL == target.url.standardizedFileURL }) {
            UninstallSentinelWatcher.shared.noteUninstalledByAOM(target.bundleID)
        }
        if let sets = review.duplicateSets {
            // 7.6 (Codex DT01/DT02): set by set, checked right before each move;
            // done only when nothing failed or was held back.
            runInBackground(id, {
                FileTools.trashDuplicates(sets, selected: review.selected, hash: { try FileTools.sha256Hex(fileAt: $0) },
                                          trash: { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) })
            }) { result in
                self.countLeft(of: review, after: result.moved, in: counted)
                if result.succeeded { self.succeed(id, result.summary); return }
                self.lastResult = ToolResult(tool: id, message: result.summary, succeeded: false, date: Date())
                if let scan = review.duplicateScan {
                    self.toasts.show("Not All Moved: \(result.summary)", tone: .danger, seconds: Self.failureSeconds(result.summary),
                                     actionTitle: "Scan Again") { self.duplicates(minimum: scan.minimum, in: scan.folder) }
                } else {
                    self.fail(id, "Not All Moved", result.summary)
                }
            }
            return
        }
        runInBackground(id, { () -> CleanupTools.TrashOutcome in
            if let target = review.uninstallTarget {
                _ = try CleanupTools.checkUninstallTarget(target.url, expectedID: target.bundleID) {
                    !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty
                }
                return CleanupTools.moveToTrash(app: target.url, andItsFiles: chosen)
            }
            return CleanupTools.moveToTrash(chosen)
        }) { outcome in
            self.countLeft(of: review, after: outcome.moved, in: counted)
            if !outcome.trashed.isEmpty {
                let complete = outcome.failures.isEmpty
                self.lastResult = ToolResult(tool: id, message: outcome.summary, succeeded: complete, date: Date())
                let action = complete && outcome.trashed.count == outcome.moved.count ? "Undo" : "Undo \(outcome.trashed.count)"
                self.toasts.show(outcome.summary, tone: complete ? .success : .warning, seconds: 10, actionTitle: action) {
                    self.undoTrash(id, outcome.trashed, counted: counted)
                }
                self.refreshSoon()
            } else if outcome.failures.isEmpty { self.succeed(id, outcome.summary) }
            else { self.fail(id, "Some Items Stayed", outcome.summary) }
        }
    }

    /// A scan's tile as it was before a move, for its Undo.
    struct CountedScan {
        let scan: CleanupScan
        let summary: CleanupSummary
    }

    /// 9.3.1: a tile counts what is still there. It went on saying "1.2 GB in
    /// 14 items" once they had gone to the Trash; with nothing left it goes.
    private func countLeft(of review: CleanupReview, after moved: [URL], in counted: CountedScan?) {
        guard let counted, !moved.isEmpty else { return }
        let left = review.without(moved)
        cleanupSummaries[counted.scan] = left.candidates.isEmpty ? nil : CleanupSummary(left)
    }

    /// Retry only items still at the original verified Trash location.
    func undoTrash(_ id: SystemToolID, _ items: [CleanupTools.TrashedItem], counted: CountedScan? = nil) {
        guard !running.contains(id) else {
            toasts.show("Wait for the current cleanup, then try Undo again.", tone: .warning, seconds: 10,
                        actionTitle: "Retry Undo") { self.undoTrash(id, items, counted: counted) }
            return
        }
        runInBackground(id, { CleanupTools.restoreFromTrash(items) }) { outcome in
            if outcome.failures.isEmpty {
                if let counted { self.cleanupSummaries[counted.scan] = counted.summary }
                self.succeed(id, outcome.summary)
            } else if !outcome.retryable.isEmpty {
                self.lastResult = ToolResult(tool: id, message: outcome.summary, succeeded: false, date: Date())
                self.toasts.show(outcome.summary, tone: .warning, seconds: Self.failureSeconds(outcome.summary),
                                 actionTitle: "Retry Undo") { self.undoTrash(id, outcome.retryable, counted: counted) }
                self.refreshSoon()
            } else {
                self.fail(id, "Not All Put Back", outcome.summary)
            }
        }
    }

    private func scanLargeFiles() {
        let menu = NSMenu()
        for (title, bytes) in [("Over 100 MB…", Int64(100_000_000)), ("Over 500 MB…", 500_000_000), ("Over 1 GB…", 1_000_000_000), ("Over 5 GB…", 5_000_000_000)] {
            menu.addItem(SystemToolMenuItem(title: title) { self.largeFiles(minimum: bytes) })
        }
        popUp(menu)
    }

    private func largeFiles(minimum: Int64) {
        let panel = AOMFilePicker.open(files: false, folders: true, directory: FileManager.default.homeDirectoryForCurrentUser,
                                       message: "Choose a folder to scan. ~/Library and hidden items are skipped.", prompt: "Scan")
        guard AOMOverlayActivation.runModal(panel) == .OK, let folder = panel.url else { return }
        toast = "Scanning \(folder.lastPathComponent)…"
        // 9.3.1: closing the sheet or moving on ends this walk over the disk, too.
        let stop = AOMCancelFlag()
        cleanupStop = stop
        scanInBackground({ () -> [CleanupCandidate] in
            let found = CleanupTools.largeFiles(in: folder, minimumBytes: minimum, isCancelled: { stop.isSet })
            if stop.isSet { throw CancellationError() }
            return found
        }) { items in
            self.review(.freeUpSpace, title: "Files over \(SystemStatus.size(minimum)) in \(folder.lastPathComponent)",
                        detail: "Largest first. Check the files you no longer need; they go to the Trash.",
                        items: items, preselect: false, empty: "No files over \(SystemStatus.size(minimum)) in \(folder.lastPathComponent)")
        }
    }

    private func scanOldDownloads() {
        let menu = NSMenu()
        for days in [30, 90, 180, 365] {
            menu.addItem(SystemToolMenuItem(title: "Untouched for \(days) Days…") { self.oldDownloads(days: days) })
        }
        popUp(menu)
    }

    private func oldDownloads(days: Int) {
        guard let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return }
        scanInBackground({ CleanupTools.oldDownloads(in: downloads, days: days) }) { items in
            self.review(.freeUpSpace, title: "Downloads untouched for \(days) days",
                        detail: "Not added, changed or opened for \(days) days. Check what can go; it moves to the Trash.",
                        items: items, preselect: false, empty: "Nothing in Downloads is older than \(days) days")
        }
    }

    private func scanDuplicates() {
        let menu = NSMenu()
        for (title, bytes) in [("Files over 100 KB…", Int64(100_000)), ("Files over 1 MB…", 1_000_000), ("Files over 10 MB…", 10_000_000)] {
            menu.addItem(SystemToolMenuItem(title: title) { self.duplicates(minimum: bytes) })
        }
        popUp(menu)
    }

    private func duplicates(minimum: Int64) {
        guard let folder = pickFolder(message: "Choose a folder to search for identical files. ~/Library, hidden items, package contents and files that are only in iCloud are skipped.") else { return }
        duplicates(minimum: minimum, in: folder)
    }

    private func duplicates(minimum: Int64, in folder: URL) {
        guard canStartScan() else { return }
        toast = "Looking for duplicates in \(folder.lastPathComponent)…"
        let stop = AOMCancelFlag()
        cleanupStop = stop
        scanInBackground({ () -> (sets: [FileTools.DuplicateSet], items: [CleanupCandidate], preselected: Set<String>, wasted: Int64) in
            let isCancelled = { stop.isSet }
            let files = FileTools.sizedFiles(in: folder, minimumBytes: minimum, isCancelled: isCancelled)
            let sets = FileTools.duplicateSets(files, isCancelled: isCancelled) { try FileTools.sha256Hex(fileAt: $0, isCancelled: isCancelled) }
            if stop.isSet { throw CancellationError() }
            let rows = FileTools.duplicateCandidates(sets)
            let wasted = sets.reduce(Int64(0)) { $0 + ($1.members.first?.fingerprint.size ?? 0) * Int64($1.members.count - 1) }
            return (sets, rows.items, rows.preselected, wasted)
        }) { result in
            guard !result.items.isEmpty else { self.nothingToReview("No duplicates over \(SystemStatus.size(minimum)) in \(folder.lastPathComponent)"); return }
            self.cleanupTool = .freeUpSpace
            var review = CleanupReview(title: "\(result.sets.count) Sets of Duplicates in \(folder.lastPathComponent)",
                                       detail: "Same size and SHA-256. In each set the oldest copy is unchecked and stays; checked copies (\(SystemStatus.size(result.wasted))) move to the Trash. Each copy is checked again before it moves, and a set that changed since the scan stays.",
                                       candidates: result.items, selected: result.preselected)
            review.duplicateSets = result.sets
            review.duplicateScan = (folder, minimum)
            self.cleanupReview = review
        }
    }

    /// 9.5: the first of each set, the one with the most pixels, is there to
    /// compare with; which go is for the person to see.
    private func scanSimilarPhotos() {
        guard let folder = pickFolder(message: "Choose a folder of pictures. They are compared on this Mac. Packages such as the Photos library, and pictures that are only in iCloud, are skipped.") else { return }
        guard canStartScan() else { return }
        toast = "Comparing the pictures in \(folder.lastPathComponent)…"
        let stop = AOMCancelFlag()
        cleanupStop = stop
        scanInBackground({ () -> [[SimilarPhotos.Print]] in
            let files = FileTools.sizedFiles(in: folder, minimumBytes: 10_000, isCancelled: { stop.isSet })
            let sets = SimilarPhotos.find(files) { stop.isSet }
            if stop.isSet { throw CancellationError() }
            return sets
        }) { sets in
            guard !sets.isEmpty else { self.nothingToReview("No similar pictures in \(folder.lastPathComponent)"); return }
            self.cleanupTool = .freeUpSpace
            self.cleanupReview = Self.review(of: sets, in: folder.lastPathComponent)
        }
    }

    static func review(of sets: [[SimilarPhotos.Print]], in folder: String) -> CleanupReview {
        var review = CleanupReview(title: "\(sets.count) \(sets.count == 1 ? "Set" : "Sets") of Similar Pictures in \(folder)",
                                   detail: "In each set the largest picture is first. Click a name to look at it, and check those that can go; they move to the Trash.",
                                   candidates: [], selected: [])
        review.groupsByNote = true
        for (index, set) in sets.enumerated() {
            let name = "Set \(index + 1), like \(set[0].url.lastPathComponent)"
            for (place, print) in set.enumerated() {
                let candidate = CleanupCandidate(url: print.url, size: print.bytes, note: name)
                review.candidates.append(candidate)
                review.hints[candidate.id] = "\(print.width) \u{00D7} \(print.height)" + (place == 0 ? ", the largest" : "")
            }
        }
        return review
    }

    /// Pearcleaner's orphaned files: ~/Library data of apps that are no
    /// longer on this Mac. Bundle IDs can belong to helpers and frameworks
    /// too, so nothing starts checked.
    private func scanOrphans() {
        let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")
        toast = "Looking for data of removed apps…"
        scanInBackground({ () -> (items: [CleanupCandidate], hints: [String: String]) in
            let items = CleanupTools.orphanedFiles(library: library, installed: CleanupTools.isInstalledOrRunning)
            return (items, Dictionary(uniqueKeysWithValues: items.map { ($0.id, CleanupTools.orphanHint(for: $0.url)) }))
        }) { result in
            let shown = self.cleanupIgnored.filter(result.items)
            guard !shown.kept.isEmpty else {
                self.nothingToReview(Self.emptyResult("No data of removed apps found", hidden: shown.hidden)); return
            }
            let total = shown.kept.reduce(0) { $0 + $1.size }
            let apps = Set(shown.kept.map(\.note)).count
            self.cleanupTool = .freeUpSpace
            var review = CleanupReview(title: "Data of \(apps) Removed App\(apps == 1 ? "" : "s")",
                                       detail: "\(SystemStatus.size(total)) in your Library is named after apps that are no longer installed, grouped by app. Nothing is checked: a helper or a framework can share an app's ID, so check only what you recognise.",
                                       candidates: shown.kept, selected: [])
            review.allowsIgnore = true
            review.hiddenByIgnoreList = shown.hidden
            review.groupsByNote = true
            review.hints = result.hints
            self.cleanupReview = review
        }
    }

    private func scanDeveloperJunk() {
        let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")
        scanInBackground({ CleanupTools.developerJunk(library: library) }) { items in
            self.review(.freeUpSpace, title: "Xcode Junk", detail: "Xcode rebuilds or downloads these again when needed. Archives are not listed.",
                        items: items, preselect: true, empty: "No Xcode build data or caches found")
        }
    }

    /// 7.5 (Codex F06): the folder measured once, then walked down as a map.
    private func scanFolderSizes() {
        guard let folder = pickFolder(message: "Choose a folder; AOM measures everything in it so you can follow the space down.") else { return }
        storageMap?.cancel()
        let map = StorageMapModel(root: folder)
        storageMap = map
        map.start()
    }

    /// 7.36 (Codex System Tools P2): Caches is a scan like the others — each
    /// cache with its size and app before anything moves, Cancel to leave it
    /// all, the checked ones to the Trash (Put Back works) — and the folders
    /// macOS keeps private are named apart from "nothing to clear".
    private func scanCaches() {
        let root = MacMagicSystemToolService.shared.diskCacheSize()
        scanInBackground({ CleanupTools.caches(in: root) }) { scan in
            let shown = self.cleanupIgnored.filter(scan.candidates)
            if scan.candidates.isEmpty == false && shown.kept.isEmpty {
                self.nothingToReview(Self.emptyResult(scan.emptyResult, hidden: shown.hidden))
                return
            }
            guard !scan.candidates.isEmpty else {
                if scan.rootUnreadable {
                    self.cleanupNotice = CleanupNotice(scan: .cache, text: scan.emptyResult, symbol: "lock")
                    self.fail(.freeUpSpace, "Caches Not Read", "macOS didn't let All of MacOS list ~/Library/Caches.")
                } else {
                    self.nothingToReview(scan.emptyResult, symbol: scan.unreadable.isEmpty ? "checkmark.circle" : "lock")
                }
                return
            }
            let total = shown.kept.reduce(Int64(0)) { $0 + $1.size }
            self.cleanupTool = .freeUpSpace
            var review = CleanupReview(title: "\(SystemStatus.size(total)) in Caches",
                                       detail: "Apps rebuild their caches when needed, so some may start slower once. All of MacOS's own cache is not listed.",
                                       candidates: shown.kept, selected: Set(shown.kept.map(\.id)))
            review.allowsIgnore = true
            review.hiddenByIgnoreList = shown.hidden
            review.skippedNote = scan.skippedNote
            review.skipped = scan.unreadable
            // Running apps use their caches: Return cancels; moving them is a click.
            review.safeDefault = true
            self.cleanupReview = review
        }
    }

    private func confirmEmptyTrash() {
        guard confirm("Empty Trash?", "Items in your Trash will be permanently deleted.", button: "Empty Trash") else { return }
        // 9.3.1: a full Trash takes a while, and nothing showed that it was at work.
        running.insert(.freeUpSpace)
        Task {
            defer { running.remove(.freeUpSpace) }
            do {
                let result = try await service.forceEmptyTrash()
                if result.succeeded {
                    cleanupNotice = CleanupNotice(scan: .trash, text: result.summary, symbol: "checkmark.circle")
                    succeed(.freeUpSpace, result.summary)
                } else { fail(.freeUpSpace, "Trash Not Fully Emptied", result.summary) }
            } catch { fail(.freeUpSpace, "Trash Not Emptied", error.localizedDescription) }
        }
    }

    func ejectMenu() {
        let volumes = DiskTools.volumes().filter(\.isEjectable)
        let menu = NSMenu()
        menu.addItem(SystemToolMenuItem(title: "Eject All Disks") {
            self.runAction(.eject, .ejectAllDisks, success: "Disks ejected (or none to eject)", failure: "A disk could not be ejected; a file on it may be open.")
        })
        if !volumes.isEmpty {
            menu.addItem(.separator())
            for volume in volumes {
                let item = SystemToolMenuItem(title: "\(volume.name) — \(SystemStatus.size(volume.available)) free of \(SystemStatus.size(volume.total))") {
                    self.runInBackground(.eject, { try NSWorkspace.shared.unmountAndEjectDevice(at: volume.url) }) { _ in
                        self.succeed(.eject, "Ejected \(volume.name)")
                    }
                }
                item.image = (NSWorkspace.shared.icon(forFile: volume.url.path).copy() as? NSImage).map { $0.size = NSSize(width: 16, height: 16); return $0 }
                menu.addItem(item)
            }
        }
        popUp(menu)
    }


    // MARK: - Network

    /// Success only when every step exited 0; a standard user can't restart
    /// the DNS resolver, so the administrator prompt is offered.
    private func flushDNS() {
        Task {
            do {
                try await service.flushDNSCache()
                succeed(.dns, "DNS cache flushed")
            } catch let error as SystemToolError where error.needsAdministrator {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "Flush DNS Needs an Administrator"
                alert.informativeText = "macOS refused part of the flush (\(error.localizedDescription)), so the DNS cache is not fully flushed. Flush it with an administrator password?"
                alert.addButton(withTitle: "Use Administrator Password…")
                alert.addButton(withTitle: "Cancel")
                guard AOMOverlayActivation.runModal(alert) == .alertFirstButtonReturn else {
                    lastResult = ToolResult(tool: .dns, message: "DNS cache not flushed", succeeded: false, date: Date()); return
                }
                switch await service.flushDNSCacheAsAdministrator() {
                case .done: succeed(.dns, "DNS cache flushed")
                case .cancelled: lastResult = ToolResult(tool: .dns, message: "DNS cache not flushed", succeeded: false, date: Date())
                case .failed(let message): fail(.dns, "DNS Cache Not Flushed", message)
                }
            } catch {
                fail(.dns, "DNS Cache Not Flushed", error.localizedDescription)
            }
        }
    }

    /// Called by the process sheet's Quit button.
    func quitProcess(_ row: ProcessReview.Row) {
        let id = processTool
        guard confirm("Quit \(row.command)?", "Process \(row.pid) is asked to quit. Unsaved work may be lost. This can’t be undone.", button: "Quit") else { return }
        // 7.60 (line audit W20): the process that was listed, not another
        // that has taken its number since the list was made.
        guard let started = row.started, PaletteProcesses.bsd(row.pid)?.started == started else {
            processReview?.rows.removeAll { $0.pid == row.pid }
            fail(id, "Not Quit", row.started == nil ? "AOM can’t tell which process that is. Look again." : "\(row.command) has already quit; process \(row.pid) is another program now.")
            return
        }
        do {
            try NetworkTools.quit(pid: row.pid)
            processReview?.rows.removeAll { $0.pid == row.pid }
            if processReview?.rows.isEmpty == true { processReview = nil }
            succeed(id, "Asked \(row.command) to quit")
        } catch { fail(id, "Not Quit", error.localizedDescription) }
    }

    // MARK: - Maintenance

    func administrator(_ id: SystemToolID, title: String, message: String, button: String, wish: String,
                       commands: [MacMagicSystemToolService.ToolCommand], success: String) {
        guard !running.contains(id),
              confirm(title, message + " macOS asks for an administrator password.", button: button, destructive: false) else { return }
        running.insert(id)
        Task {
            let result = await SystemToolsCommand.runAsAdministrator(commands, wish: wish)
            running.remove(id)
            switch result {
            case .done: succeed(id, success)
            case .cancelled: lastResult = ToolResult(tool: id, message: "Cancelled", succeeded: false, date: Date())
            case .failed(let message): fail(id, "\(title.replacingOccurrences(of: "?", with: "")) Failed", message)
            }
        }
    }

    private func rebuildLaunchServices() {
        let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
        guard confirm("Rebuild Open With?", "AOM re-registers every app in the system, local and user domains, then compacts the Launch Services database. It takes a minute or two; Finder may be slow meanwhile.",
                      button: "Rebuild", destructive: false) else { return }
        toast = "Rebuilding Open With (a minute or two)…"
        runInBackground(.launchServices, {
            try SystemToolsCommand.runChecked(lsregister, ["-r", "-f", "-apps", "system,local,user"])
            try SystemToolsCommand.runChecked(lsregister, ["-gc"])
        }) { _ in self.succeed(.launchServices, "Open With rebuilt") }
    }


    // MARK: - Shared pieces

    /// A details alert with Copy (and an optional extra button). The first
    /// line becomes the last-result line.
    func info(_ id: SystemToolID, title: String, lines: [String], extra: (title: String, action: () -> Void)? = nil) {
        lastResult = ToolResult(tool: id, message: lines.first ?? title, succeeded: true, date: Date())
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = lines.joined(separator: "\n")
        alert.addButton(withTitle: "Done")
        alert.addButton(withTitle: "Copy")
        if let extra { alert.addButton(withTitle: extra.title) }
        switch AOMOverlayActivation.runModal(alert) {
        case .alertSecondButtonReturn:
            copy(id, ([title] + lines).joined(separator: "\n"), message: "\(title) copied")
        case .alertThirdButtonReturn:
            extra?.action()
        default:
            break
        }
    }

    func openPane(_ id: SystemToolID, _ pane: SystemInfo.Pane) {
        if SystemInfo.open(pane) { lastResult = ToolResult(tool: id, message: "Opened \(pane.title) settings", succeeded: true, date: Date()) }
        else { fail(id, "Settings Didn't Open", "macOS couldn't open System Settings › \(pane.title).") }
    }

    func headerItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    // MARK: - Clipboard

    func copy(_ id: SystemToolID, _ text: String, message: String) {
        guard AOMPlainText.write(text) else {
            fail(id, "Clipboard Not Changed", "macOS didn't accept the new clipboard text."); return
        }
        succeed(id, message)
    }

    // MARK: - Panels

    func popUp(_ menu: NSMenu) {
        _ = menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    func pickFolder(message: String) -> URL? {
        let panel = AOMFilePicker.open(files: false, folders: true, message: message)
        guard AOMOverlayActivation.runModal(panel) == .OK else { return nil }
        return panel.url
    }
}

/// An NSMenuItem that runs a closure — the AppKit bridge for the page's
/// choice menus.
@MainActor
final class SystemToolMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(runHandler), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) {
        fatalError("SystemToolMenuItem is created in code only")
    }

    @objc private func runHandler() { handler() }
}
