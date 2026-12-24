import AOMCore
import AppKit
import ApplicationServices
import Combine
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

    nonisolated static let defaultsEnabledKey = "AOMMissionControlButtons"

    @Published private(set) var isMissionControlActive = false {
        didSet { KeyTap.set(.missionControl, takesKeys: isMissionControlActive) }
    }
    private var tiles: [(panel: NSPanel, thumbnail: MissionControlThumbnail)] = []
    /// Counts the watch's runs: what an ended one still says is dropped.
    private var run = 0
    /// 9.2: the looking itself, on a queue of its own.
    private lazy var watch = MissionControlWatch(
        mayLook: { Self.mayLook() },
        look: { ScreenLock.isLockedForPolling ? nil : MissionControlWindows.liveThumbnails() },
        tell: { [weak self] run, thumbnails in AOMMain.async { [weak self] in self?.found(thumbnails, run: run) } })

    var isEnabled: Bool { Self.showsButtons }
    nonisolated private static var showsButtons: Bool { UserDefaults.standard.object(forKey: defaultsEnabledKey) as? Bool ?? true }

    /// Whether the watch may look at Mission Control now. It runs for the ✕
    /// buttons and for the W/⇧W/M/H keys, which act only while it reports
    /// Mission Control open. 3.4.0 audit: Pause AOM was not asked, so the ✕
    /// buttons kept appearing over Mission Control while AOM was paused (a
    /// click then did nothing), and with the ✕ buttons off the keys never
    /// worked at all. `locked` is asked last (a window-server call).
    nonisolated static func shouldProbe(buttons: Bool, hotkeys: Bool, automationOn: Bool, paused: Bool,
                                        locked: @autoclosure () -> Bool) -> Bool {
        (buttons || hotkeys) && automationOn && !paused && !locked()
    }

    nonisolated private static func mayLook(checkLock: Bool = false) -> Bool {
        shouldProbe(buttons: showsButtons, hotkeys: MissionControlHotKeyHandler.isEnabled,
                    automationOn: AutomationGate.isOn, paused: TriggerSuppression.shared.isPaused,
                    locked: checkLock && ScreenLock.isLocked)
    }

    /// Whether the watch runs, so `isMissionControlActive` is current.
    var isPolling: Bool { isStarted && suspensions.isEmpty }
    private var settingsObserver: NSObjectProtocol?

    /// Launch (through `MissionControlHotKeyHandler.start`): the watch runs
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

    private var isStarted = false
    enum Suspension: Hashable { case nobody, otherApp }

    /// Mission Control Plus draws the same ✕ buttons and answers the same
    /// keys. While it runs, AOM's watch stops altogether: two sets of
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
    private var screenUse: AnyCancellable?

    func start() {
        guard !isStarted else { return }
        isStarted = true
        observeOtherApps()
        observeMissionControlShows()
        // Nobody opens Mission Control while the Mac sleeps or is locked.
        screenUse = AOMScreenUse.shared.$isInUse.removeDuplicates().sink { [weak self] inUse in
            self?.setSuspended(!inUse, reason: .nobody)
        }
    }

    private func observeMissionControlShows() {
        guard spaceObserver == nil else { return }
        // Dock's pre-reveal signal. The watch still discovers Mission Control
        // when the notification never arrives, only a little later.
        spaceObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.spaces.shows-before"),
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.watch.expectOpening() }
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

    func setSuspended(_ suspended: Bool, reason: Suspension) {
        if suspended { suspensions.insert(reason) } else { suspensions.remove(reason) }
        guard isStarted else { return }
        run += 1
        if isPolling { watch.start(run: run) } else { watch.stop(); teardown() }
    }

    func stop() {
        isStarted = false
        lifecycleObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        lifecycleObservers.removeAll()
        suspensions.removeAll()
        screenUse = nil
        watch.stop()
        if let spaceObserver {
            DistributedNotificationCenter.default().removeObserver(spaceObserver)
            self.spaceObserver = nil
        }
        run += 1
        teardown()
    }

    /// The watch found Mission Control open, or closed after it was.
    private func found(_ thumbnails: [MissionControlThumbnail]?, run: Int) {
        guard isPolling, run == self.run else { return }
        // The lock is asked of the window server before anything shows. A
        // finding that only takes the buttons away needs no such call.
        guard let thumbnails, Self.mayLook(checkLock: true) else { teardown(); return }
        if !isMissionControlActive { isMissionControlActive = true }
        // The keys alone need to know Mission Control shows; the ✕ buttons
        // only appear with their own switch on.
        if isEnabled { rebuildTiles(thumbnails) } else { removeTiles() }
    }

    // MARK: - Tiles

    private func rebuildTiles(_ thumbnails: [MissionControlThumbnail]) {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        // Thumbnails too small for a button keep none (as in 3.3.2).
        let shown = thumbnails.filter { $0.frame.width > 120 && $0.frame.height > 90 }
        // 9.2 (re-review 09-17): a button stays with its window (its closure
        // holds that window), whatever its place in the list. One window closed
        // or opened made the buttons of all that follow anew.
        let old = tiles
        let places = Self.places(of: shown.map(Self.key), in: old.map { Self.key($0.thumbnail) })
        let kept = Set(places.compactMap { $0 })
        for index in old.indices where !kept.contains(index) { old[index].panel.orderOut(nil) }
        tiles = zip(shown, places).map { thumbnail, place in
            let frame = CGRect(x: thumbnail.frame.minX, y: top - thumbnail.frame.maxY,
                               width: thumbnail.frame.width, height: thumbnail.frame.height)
            guard let panel = place.map({ old[$0].panel }) else {
                return (makeCloseButton(frame: frame, thumbnail: thumbnail), thumbnail)
            }
            if panel.frame != frame { panel.setFrame(frame, display: true) }
            return (panel, thumbnail)
        }
    }

    /// The window a thumbnail stands for, as far as Mission Control tells.
    nonisolated static func key(_ thumbnail: MissionControlThumbnail) -> [String?] { [thumbnail.identifier, thumbnail.title] }

    /// Pure: where each of `wanted` is in `old`; equal ones are paired in their
    /// order, and nil is a new one.
    nonisolated static func places<Key: Hashable>(of wanted: [Key], in old: [Key]) -> [Int?] {
        var left = Dictionary(grouping: old.indices) { old[$0] }
        return wanted.map { key in
            guard let first = left[key]?.first else { return nil }
            left[key]?.removeFirst()
            return first
        }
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
            // 9.3.1: the click did nothing and said nothing.
            GestureHUD.shared.show(title: "Window Not Closed", detail: "AOM can’t tell which window this is. Open it, then press ⌘W.",
                                   icon: "macwindow")
            return
        }
        guard target.pid != ProcessInfo.processInfo.processIdentifier,
              !TriggerSuppression.shared.isPaused(forApp: NSRunningApplication(processIdentifier: target.pid)?.bundleIdentifier)
        else { return }
        if !MissionControlWindows.close(target.element) {
            GestureLog.shared.logFromAnyThread("Mission Control: the window has no close button", level: .error)
            GestureHUD.shared.show(title: "Window Not Closed", detail: "It has no close button.", icon: "macwindow")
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
