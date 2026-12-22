import AOMCore
import AppKit
import ApplicationServices
import SwiftUI

/// Mission Control Plus parity: when Mission Control is open, poll its AX
/// tree for the window thumbnails and float a small ✕ button panel over each
/// — clicking one closes the thumbnail's window with its own close button, so
/// closing windows from Mission Control takes one click. Mission Control
/// ending tears the overlays down. Mechanism after Mission Control Plus 1.24
/// (ExposeController.performTimerBasedUpdate + CloseButtonWindow).
///
/// 3.3.3: the thumbnails come from `MissionControlWindows` (WindowManager's
/// tree on macOS 27, the Dock's before), and the window behind a thumbnail is
/// found by its app and title. Until 3.3.2 the window was looked up among the
/// windows of the process `AXUIElementGetPid` reported for the thumbnail,
/// which is the process that draws Mission Control, so the ✕ never found it.
/// A click also checks AOM's switch, its pause, the lock and the window app's
/// own pause, and never closes one of AOM's windows.
@MainActor
final class MissionControlOverlayService: ObservableObject {
    static let shared = MissionControlOverlayService()

    static let defaultsEnabledKey = "AOMMissionControlButtons"

    @Published private(set) var isMissionControlActive = false {
        didSet { KeyTap.set(.missionControl, takesKeys: isMissionControlActive) }
    }
    private var pollTimer: Timer?
    private var tiles: [(panel: NSPanel, thumbnail: MissionControlThumbnail)] = []
    private let probeQueue = DispatchQueue(label: "com.kyw.allofmacos.mission-control-probe", qos: .utility)
    private var probeInFlight = false
    private var generation = 0
    private struct Snapshot: @unchecked Sendable {
        let thumbnails: [MissionControlThumbnail]?
    }

    var isEnabled: Bool {
        UserDefaults.standard.object(forKey: Self.defaultsEnabledKey) as? Bool ?? true
    }

    /// Whether the poller may look at Mission Control now. It runs for the ✕
    /// buttons and for the W/⇧W/M/H keys, which act only while it reports
    /// Mission Control open. 3.4.0 audit: Pause AOM was not asked, so the ✕
    /// buttons kept appearing over Mission Control while AOM was paused (a
    /// click then did nothing), and with the ✕ buttons off the keys never
    /// worked at all. `locked` is asked last (a window-server call).
    static func shouldProbe(buttons: Bool, hotkeys: Bool, automationOn: Bool, paused: Bool,
                            locked: @autoclosure () -> Bool) -> Bool {
        (buttons || hotkeys) && automationOn && !paused && !locked()
    }

    private func mayProbe(checkLock: Bool = true) -> Bool {
        Self.shouldProbe(buttons: isEnabled, hotkeys: MissionControlHotKeyHandler.isEnabled,
                         automationOn: AutomationGate.isOn, paused: TriggerSuppression.shared.isPaused,
                         locked: checkLock && ScreenLock.isLocked)
    }

    /// Whether the poller runs, so `isMissionControlActive` is current.
    var isPolling: Bool { pollTimer != nil }
    private var settingsObserver: NSObjectProtocol?

    /// Launch (through `MissionControlHotKeyHandler.start`): the poller runs
    /// while the ✕ buttons or the keys are on and follows Settings. Until
    /// 3.4.0 it started only with the ✕ buttons on at launch, so turning them
    /// on later did nothing until AOM was reopened.
    func followSettings() {
        guard settingsObserver == nil else { return }
        settingsObserver = NotificationCenter.default.addObserver(forName: .aomSettingChanged, object: nil,
                                                                  queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applySettings() }
        }
        applySettings()
    }

    private func applySettings() {
        if isEnabled || MissionControlHotKeyHandler.isEnabled { start() } else if isStarted { stop() }
    }

    /// Mission Control is closed most of the time, so four window-server probes
    /// a second forever were measurable on the main thread. Idle polling runs at
    /// half that rate; the Dock's "about to show" notification opens a short
    /// fast burst so the ✕ buttons still arrive with the animation.
    private static let idleInterval: TimeInterval = 0.5
    private static let burstInterval: TimeInterval = 0.2
    private static let burstDuration: TimeInterval = 4

    private var isStarted = false
    enum Suspension: Hashable { case system, screens, session, otherApp }

    /// Mission Control Plus draws the same ✕ buttons and answers the same
    /// keys. While it runs, AOM's poller stops altogether: two sets of
    /// buttons and a key acting twice help no one, and the poll read the
    /// Dock's accessibility tree twice a second all day for nothing.
    nonisolated static let deferringBundleIDs: Set<String> = ["io.fadel.MissionControlPlus"]

    nonisolated static func otherAppHandlesMissionControl(
        running: [String?] = NSWorkspace.shared.runningApplications.map(\.bundleIdentifier)) -> Bool {
        running.contains { $0.map(deferringBundleIDs.contains) ?? false }
    }

    private var suspensions: Set<Suspension> = []
    private var lifecycleObservers: [NSObjectProtocol] = []
    private var spaceObserver: NSObjectProtocol?
    /// Monotonic (`systemUptime`): a wall-clock jump must not stretch or skip a burst.
    private var fastUntil: TimeInterval = 0
    /// 9.0: every opening so far came with the Dock's notification, so idle
    /// checks are only a backstop. One that didn't puts the pace back.
    private var announcesOpenings = false
    private var lastProbe: TimeInterval = 0

    /// Pure: whether an idle tick reads the Dock's accessibility tree (2–12 ms
    /// each, twice a second all day until 8.18). Mission Control opens only
    /// when someone does something, so a Mac nobody touches is asked every
    /// three seconds, and one whose openings are announced every two.
    nonisolated static func shouldProbe(showing: Bool, bursting: Bool, announced: Bool,
                                        sinceInput: TimeInterval, sinceProbe: TimeInterval) -> Bool {
        if showing || bursting { return true }
        if announced { return sinceProbe >= 2 }
        return sinceInput < 1.5 || sinceProbe >= 3
    }

    private var currentInterval: TimeInterval {
        ProcessInfo.processInfo.systemUptime < fastUntil ? Self.burstInterval : Self.idleInterval
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true
        observeLifecycle()
        observeOtherApps()
        observeMissionControlShows()
        scheduleTimer()
    }

    private func scheduleTimer() {
        pollTimer?.invalidate()
        pollTimer = nil
        guard isStarted, suspensions.isEmpty else { return }
        let interval = currentInterval
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.poll()
                // A burst started or expired: move to the matching cadence.
                if self.pollTimer != nil, abs(self.currentInterval - interval) > 0.01 {
                    self.scheduleTimer()
                }
            }
        }
        timer.tolerance = interval * 0.25
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func observeMissionControlShows() {
        guard spaceObserver == nil else { return }
        // Dock's pre-reveal signal. Idle polling still discovers Mission Control
        // when the notification never arrives, only half a second later.
        spaceObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.spaces.shows-before"),
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.pollTimer != nil else { return }
                self.fastUntil = ProcessInfo.processInfo.systemUptime + Self.burstDuration
                if abs(self.currentInterval - (self.pollTimer?.timeInterval ?? 0)) > 0.01 {
                    self.scheduleTimer()
                }
            }
        }
    }

    private func observeOtherApps() {
        if Self.otherAppHandlesMissionControl() { suspensions.insert(.otherApp) }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            lifecycleObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard let id = app?.bundleIdentifier, Self.deferringBundleIDs.contains(id) else { return }
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let handled = Self.otherAppHandlesMissionControl(
                        running: NSWorkspace.shared.runningApplications.filter { !$0.isTerminated }.map(\.bundleIdentifier))
                    if handled != self.suspensions.contains(.otherApp) { self.setSuspended(handled, reason: .otherApp) }
                }
            })
        }
    }

    private func observeLifecycle() {
        let center = NSWorkspace.shared.notificationCenter
        let events: [(Notification.Name, Suspension, Bool)] = [
            (NSWorkspace.willSleepNotification, .system, true),
            (NSWorkspace.didWakeNotification, .system, false),
            (NSWorkspace.screensDidSleepNotification, .screens, true),
            (NSWorkspace.screensDidWakeNotification, .screens, false),
            (NSWorkspace.sessionDidResignActiveNotification, .session, true),
            (NSWorkspace.sessionDidBecomeActiveNotification, .session, false)
        ]
        for (name, reason, suspended) in events {
            lifecycleObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setSuspended(suspended, reason: reason) }
            })
        }
    }

    func setSuspended(_ suspended: Bool, reason: Suspension) {
        if suspended { suspensions.insert(reason) } else { suspensions.remove(reason) }
        guard isStarted else { return }
        generation += 1
        if !suspensions.isEmpty { fastUntil = 0; teardown() }
        scheduleTimer()
    }

    func stop() {
        isStarted = false
        lifecycleObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        lifecycleObservers.removeAll()
        suspensions.removeAll()
        pollTimer?.invalidate()
        pollTimer = nil
        if let spaceObserver {
            DistributedNotificationCenter.default().removeObserver(spaceObserver)
            self.spaceObserver = nil
        }
        fastUntil = 0
        generation += 1
        teardown()
    }

    // MARK: - Poll

    private func poll() {
        guard mayProbe(checkLock: false) else {
            generation += 1
            if isMissionControlActive || !tiles.isEmpty { teardown() }
            return
        }
        guard !probeInFlight else { return }
        let uptime = ProcessInfo.processInfo.systemUptime
        let bursting = uptime < fastUntil
        let anyInput = CGEventType(rawValue: ~0).map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) } ?? 0
        guard Self.shouldProbe(showing: isMissionControlActive || !tiles.isEmpty, bursting: bursting, announced: announcesOpenings,
                               sinceInput: anyInput, sinceProbe: uptime - lastProbe) else { return }
        lastProbe = uptime
        probeInFlight = true
        let requestGeneration = generation
        probeQueue.async { [weak self] in
            // Idle polling must not block event delivery on WindowServer IPC.
            let snapshot = Snapshot(thumbnails: ScreenLock.isLockedForPolling ? nil : MissionControlWindows.liveThumbnails())
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.probeInFlight = false
                // Recheck the lock synchronously before showing any content.
                // An empty probe only tears down overlays, so needs no IPC.
                guard self.pollTimer != nil, self.generation == requestGeneration,
                      self.mayProbe(checkLock: snapshot.thumbnails != nil) else { return }
                if let thumbnails = snapshot.thumbnails {
                    if !self.isMissionControlActive {
                        self.isMissionControlActive = true
                        self.announcesOpenings = bursting
                    }
                    // The keys alone need to know Mission Control shows; the
                    // ✕ buttons only appear with their own switch on.
                    if self.isEnabled { self.rebuildTiles(thumbnails) } else { self.removeTiles() }
                } else if self.isMissionControlActive || !self.tiles.isEmpty {
                    self.teardown()
                }
            }
        }
    }

    // MARK: - Tiles

    private func rebuildTiles(_ thumbnails: [MissionControlThumbnail]) {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        // Thumbnails too small for a button keep none (as in 3.3.2).
        let shown = thumbnails.filter { $0.frame.width > 120 && $0.frame.height > 90 }
        for (index, thumbnail) in shown.enumerated() {
            let frame = CGRect(x: thumbnail.frame.minX, y: top - thumbnail.frame.maxY,
                               width: thumbnail.frame.width, height: thumbnail.frame.height)
            if index < tiles.count {
                let old = tiles[index]
                if old.thumbnail.identifier == thumbnail.identifier, old.thumbnail.title == thumbnail.title {
                    if old.panel.frame != frame { old.panel.setFrame(frame, display: true) }
                    tiles[index].thumbnail = thumbnail
                    continue
                }
                // Another window can take the same place. Its ✕ must not keep
                // the previous window captured in a closure.
                old.panel.orderOut(nil)
                tiles[index] = (makeCloseButton(frame: frame, thumbnail: thumbnail), thumbnail)
            } else {
                tiles.append((makeCloseButton(frame: frame, thumbnail: thumbnail), thumbnail))
            }
        }
        while tiles.count > shown.count { tiles.removeLast().panel.orderOut(nil) }
    }

    private func makeCloseButton(frame: CGRect, thumbnail: MissionControlThumbnail) -> NSPanel {
        let panel = NSPanel(contentRect: frame,
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating + 2
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.ignoresMouseEvents = false
        panel.contentView = NSHostingView(rootView: MissionControlTileOverlay(
            onHover: { [weak panel] hovering in
                // Dim the rest of the tile so the button reads as attached.
                panel?.backgroundColor = NSColor.black.withAlphaComponent(hovering ? 0.001 : 0)
            },
            onClose: { [weak self] in
                self?.closeTile(thumbnail)
            }))
        panel.orderFrontRegardless()
        return panel
    }

    /// The ✕: the one window the thumbnail stands for (its app and title,
    /// never a guess), closed with its own close button, so the app may ask
    /// to save.
    private func closeTile(_ thumbnail: MissionControlThumbnail) {
        guard AutomationGate.isOn, !TriggerSuppression.shared.isPaused, !ScreenLock.isLocked else { return }
        guard let target = MissionControlWindows.window(for: thumbnail) else {
            GestureLog.shared.logFromAnyThread("Mission Control: no single window matches \"\(thumbnail.title ?? "?")\"",
                                               level: .error)
            return
        }
        guard target.pid != ProcessInfo.processInfo.processIdentifier,
              !TriggerSuppression.shared.isPaused(forApp: NSRunningApplication(processIdentifier: target.pid)?.bundleIdentifier)
        else { return }
        if !MissionControlWindows.close(target.element) {
            GestureLog.shared.logFromAnyThread("Mission Control: the window has no close button", level: .error)
        }
    }

    private func teardown() {
        if isMissionControlActive { isMissionControlActive = false }
        removeTiles()
    }

    private func removeTiles() {
        for tile in tiles { tile.panel.orderOut(nil) }
        tiles.removeAll()
    }
}
