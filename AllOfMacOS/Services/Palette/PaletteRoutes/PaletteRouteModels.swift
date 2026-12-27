import AOMCore
import AppKit
import CoreAudio
import Combine
import Darwin

/// What the launcher's screens load or watch while they are open, outside
/// the view so the results cache can be rebuilt when it changes.
@MainActor
final class PaletteRouteModels: ObservableObject {
    @Published private(set) var uninstall: PaletteUninstallFlow?
    @Published private(set) var sound: PaletteSoundDevices?
    @Published private(set) var menuBarItems: [PaletteMenuBarItems.Item]?
    @Published private(set) var browserTabs: PaletteBrowserTabs.Scan?
    @Published private(set) var sameTabs: NormalWindowTabReader.Read?
    /// Kill Apps rows a normal quit was asked for, and when.
    @Published private(set) var quitting: [pid_t: Date] = [:]
    /// One line under the search after an action that keeps the screen
    /// ("Quitting Safari…", "Sound output: AirPods").
    @Published var notice: String?
    /// 8.11 (UX-01): the footer's result line at the root.
    @Published private(set) var feedback: LauncherFeedback?
    private var feedbackTicket = 0
    var feedbackTicketValue: Int { feedbackTicket }

    private var forwarding: AnyCancellable?
    private var observers: [NSObjectProtocol] = []
    private var noticeTicket = 0
    /// Row IDs of the last two builds, so a row that disappears (an app
    /// that quit) hands the selection to its neighbour.
    private(set) var previousIDs: [String] = []
    private var currentIDs: [String] = []

    func remember(_ ids: [String]) {
        guard ids != currentIDs else { return }
        previousIDs = currentIDs
        currentIDs = ids
    }

    /// Pure: the row after `id` in the previous list that is still listed.
    nonisolated static func neighbor(of id: String?, previous: [String], current: [String]) -> String? {
        guard let id, let index = previous.firstIndex(of: id) else { return nil }
        let live = Set(current)
        if let next = previous[(index + 1)...].first(where: live.contains) { return next }
        return previous[..<index].last(where: live.contains)
    }

    func neighbor(of id: String?) -> String? {
        Self.neighbor(of: id, previous: previousIDs, current: currentIDs)
    }

    /// 8.11 (UX-01): one line in the footer's left slot. A success clears
    /// itself after 3.5 s; a failure waits for the next keystroke.
    func report(_ kind: LauncherFeedback.Kind, _ text: String) {
        feedbackTicket &+= 1
        let ticket = feedbackTicket
        let line = LauncherFeedback(kind: kind, text: text, ticket: ticket)
        feedback = line
        if kind != .running {
            // VoiceOver reads the result once, not on every redraw.
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                 userInfo: [.announcement: text,
                                            .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
        guard kind == .success else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + LauncherFeedback.successSeconds) { [weak self] in
            guard let self, self.feedback?.ticket == ticket else { return }
            self.feedback = nil
        }
    }

    func clearFeedback() {
        guard feedback != nil else { return }
        feedbackTicket &+= 1
        feedback = nil
    }

    func show(_ text: String) {
        notice = text
        noticeTicket &+= 1
        let ticket = noticeTicket
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self, self.noticeTicket == ticket else { return }
            self.notice = nil
        }
    }

    // Uninstall

    func beginUninstall(_ app: URL) {
        uninstall?.cancel()
        let flow = PaletteUninstallFlow(app: app)
        forwarding = flow.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        uninstall = flow
        flow.start()
    }

    func endUninstall() {
        uninstall?.cancel()
        forwarding = nil
        uninstall = nil
    }

    // Kill Apps

    func watchApps(_ on: Bool) {
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers = []
        guard on else { quitting = [:]; return }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if name == NSWorkspace.didTerminateApplicationNotification, let pid {
                        self.quitting.removeValue(forKey: pid)
                    }
                    self.objectWillChange.send()
                }
            })
        }
    }

    func markQuitting(_ pid: pid_t) {
        quitting[pid] = Date()
        // Flip the row to "Still running" once the patience runs out.
        DispatchQueue.main.asyncAfter(deadline: .now() + PaletteKillApps.quitPatience + 0.1) { [weak self] in
            guard let self, self.quitting[pid] != nil else { return }
            self.objectWillChange.send()
        }
    }

    // Kill Process (7.11)

    #if DEBUG || AOM_INTERNAL_PREVIEWS
    /// The open Kill Process screen, for the launcher probe on CI.
    static weak var previewKillScreen: PaletteRouteModels?
    #endif

    /// The last read of every process; nil until the first read lands.
    @Published private(set) var processes: [PaletteProcesses.Entry]? {
        didSet {
            guard let processes, killConfirmation.armed != nil else { return }
            var next = killConfirmation
            next.keep(only: Set(processes.map(\.id)))
            guard next != killConfirmation else { return }
            killConfirmation = next
            notice = nil // its process left the list
        }
    }
    /// 7.53.2: the row whose force quit is being asked about, if any.
    @Published private(set) var killConfirmation = PaletteProcesses.Confirmation()
    private var processTimer: Timer?
    private var processTicket = 0

    /// The row's ↩, click or footer button: asks first, ends on the second
    /// separate press on the same instance.
    func requestForceQuit(_ entry: PaletteProcesses.Entry, input: PaletteProcesses.Confirmation.Input,
                          then ended: () -> Void = {}) {
        // Written back only when it changed: an ignored press publishes nothing.
        var next = killConfirmation
        let decision = next.press(entry.id, input)
        if next != killConfirmation { killConfirmation = next }
        switch decision {
        case .ignore: return
        case .ask:
            noticeTicket &+= 1 // an earlier notice's timer must not clear the question
            notice = "Force quit \(entry.name) (PID \(entry.pid))? Unsaved work in it is lost. ↩ again to force quit, esc to keep it."
        case .kill:
            ended()
            forceQuit(entry)
        }
    }

    /// Esc, a new search, another selection or the launcher closing.
    func cancelForceQuit() {
        guard killConfirmation.armed != nil else { return }
        killConfirmation.cancel()
        notice = nil
    }

    /// 7.53.4: key releases seen while Kill Process is open, by key, so a
    /// second press is known to come after the first was let go.
    private(set) var keyReleases: [UInt16: Int] = [:]
    private var releaseMonitor: Any?

    func releases(of code: UInt16) -> Int { keyReleases[code] ?? 0 }

    func noteKeyUp(_ code: UInt16) {
        keyReleases[PaletteProcesses.Confirmation.keyCode(code), default: 0] += 1
    }

    private func watchKeyReleases(_ on: Bool) {
        if let releaseMonitor { NSEvent.removeMonitor(releaseMonitor); self.releaseMonitor = nil }
        guard on else { return }
        releaseMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyUp) { [weak self] event in
            let code = event.keyCode
            MainActor.assumeIsolated { self?.noteKeyUp(code) }
            return event
        }
    }

    func watchProcesses(_ on: Bool, keepingRows: Bool = false) {
        if !on { cancelForceQuit() }
        watchKeyReleases(on)
        #if DEBUG || AOM_INTERNAL_PREVIEWS
        if on { Self.previewKillScreen = self } else if Self.previewKillScreen === self { Self.previewKillScreen = nil }
        #endif
        processTimer?.invalidate()
        processTimer = nil
        guard on else {
            guard !keepingRows else { return }
            // 9.3.1: a read under way brought the whole list back after it was let go.
            processTicket &+= 1
            processes = nil
            return
        }
        loadProcesses()
        // Fresh while the screen is open; reading ~500 processes takes a few ms.
        let timer = Timer(timeInterval: 3, repeats: true) { _ in MainActor.assumeIsolated { [weak self] in self?.loadProcesses() } }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        processTimer = timer
    }

    /// Only the newest read may land (an older one finishing late would
    /// bring back a row that was just ended).
    func loadProcesses() {
        processTicket &+= 1
        let ticket = processTicket
        let apps = PaletteProcesses.runningApps(), shown = processes ?? []
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let list = PaletteProcesses.steadied(PaletteProcesses.snapshot(apps: apps), shown: shown)
            AOMMain.async {
                guard let self, ticket == self.processTicket, self.processes != list else { return }
                self.processes = list
            }
        }
    }

    /// Force quits that one instance and says how it went; the row goes once
    /// the process is confirmed gone, and the list and search stay.
    func forceQuit(_ entry: PaletteProcesses.Entry) {
        let label = "\(entry.name) (PID \(entry.pid))"
        switch PaletteProcesses.forceQuit(entry) {
        case .protected: notice = "\(entry.name) keeps your session running; AOM doesn't end it"
        case .notPermitted: notice = "\(label): not allowed — it belongs to the system or another user"
        case .alreadyGone, .changed:
            notice = "\(label) had already ended"
            drop(entry)
        case .sent:
            GestureLog.shared.logFromAnyThread("Kill Process: SIGKILL \(label)", level: .action)
            notice = "Ending \(label)…"
            confirmEnded(entry, label: label, triesLeft: 20)
        }
    }

    private func confirmEnded(_ entry: PaletteProcesses.Entry, label: String, triesLeft: Int) {
        if !PaletteProcesses.isAlive(entry) {
            notice = "Ended \(label)"
            drop(entry)
            return
        }
        guard triesLeft > 0 else { notice = "\(label) is still running after the kill request"; return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.confirmEnded(entry, label: label, triesLeft: triesLeft - 1)
        }
    }

    private func drop(_ entry: PaletteProcesses.Entry) {
        processes?.removeAll { $0.id == entry.id }
        processTicket &+= 1 // a read already under way would bring it back
    }

    // Sound

    private var soundTicket = 0

    /// 6.8 (Codex review): only the latest read may land, so an older read
    /// finishing late never puts the previous device back.
    func loadSound() {
        soundTicket &+= 1
        let ticket = soundTicket
        Task { [weak self] in
            let devices = await PaletteSoundDevices.load()
            guard let self, ticket == self.soundTicket else { return }
            self.sound = devices
        }
    }

    func clearSound() { soundTicket &+= 1; sound = nil }

    // Tabs and menu bar items: read when the screen opens, let go when it closes.

    private var tabsTask: Task<Void, Never>?
    private var menuBarTask: Task<Void, Never>?
    private var sameTabsTask: Task<Void, Never>?

    func loadBrowserTabs() {
        clearBrowserTabs()
        tabsTask = Task { [weak self] in
            let scan = await PaletteBrowserTabs.scan()
            guard let self, !Task.isCancelled else { return }
            self.browserTabs = scan
        }
    }

    func clearBrowserTabs() {
        tabsTask?.cancel()
        tabsTask = nil
        if browserTabs != nil { browserTabs = nil }
    }

    /// 9.8: read once when asked, never on a timer.
    func loadSameTabs() {
        clearSameTabs()
#if DEBUG || AOM_INTERNAL_PREVIEWS
        if PresetManager.isUIPreview { sameTabs = .sample; return }
#endif
        sameTabsTask = Task { [weak self] in
            let read = await NormalWindowTabReader.read()
            guard let self, !Task.isCancelled else { return }
            self.sameTabs = read
        }
    }

    func clearSameTabs() {
        sameTabsTask?.cancel()
        sameTabsTask = nil
        if sameTabs != nil { sameTabs = nil }
    }

    func loadMenuBarItems() {
        clearMenuBarItems()
        menuBarTask = Task { [weak self] in
            let items = await PaletteMenuBarItems.scan()
            guard let self, !Task.isCancelled else { return }
            self.menuBarItems = items
        }
    }

    func clearMenuBarItems() {
        menuBarTask?.cancel()
        menuBarTask = nil
        if menuBarItems != nil { menuBarItems = nil }
    }

    func end() {
        watchApps(false)
        watchProcesses(false)
        endUninstall()
        clearSound()
        clearBrowserTabs()
        clearSameTabs()
        clearMenuBarItems()
        notice = nil
    }
}
