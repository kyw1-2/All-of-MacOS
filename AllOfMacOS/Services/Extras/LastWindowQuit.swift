import AOMCore
import AppKit

/// 9.4 (A5): closing the last window of an app that is chosen quits the app, as
/// its own Quit does, so it still asks about unsaved work. Nothing is watched
/// all the time: a click where a close button is, or ⌘W, has the app's windows
/// counted half a second and a second and a half later. (The idea is Swift
/// Quit's; none of its code is here.)
@MainActor
final class LastWindowQuit: AOMExtraService {
    static let everyKey = "AOMLastWindowQuit.everyApp"
    static let menuBarKey = "AOMLastWindowQuit.sparesMenuBarApps"
    static let apps = AOMAppList(key: "AOMLastWindowQuit.apps")
    static let spared = AOMAppList(key: "AOMLastWindowQuit.spared")
    /// Finder and the Dock never quit, and AOM is meant to stay.
    nonisolated static let never: Set<String> = ["com.apple.finder", "com.apple.dock", "com.apple.systemuiserver",
                                                 "com.apple.loginwindow", "com.apple.controlcenter", "com.apple.notificationcenterui"]
    static let looks: [TimeInterval] = [0.5, 1.5]

    /// Pure. `isRegular`: it has a Dock icon.
    nonisolated static func applies(_ bundleID: String?, isRegular: Bool, every: Bool, sparesMenuBarApps: Bool,
                                    chosen: (String) -> Bool, spared: (String) -> Bool) -> Bool {
        guard let bundleID, !never.contains(bundleID), bundleID != Bundle.main.bundleIdentifier, isRegular || !sparesMenuBarApps else { return false }
        return every ? !spared(bundleID) : chosen(bundleID)
    }

    /// Pure: where a window's close button is, in the window server's
    /// coordinates, on either side.
    nonisolated static func isAtCloseButton(_ point: CGPoint, of window: CGRect) -> Bool {
        guard window.contains(point), point.y - window.minY <= 56 else { return false }
        return point.x - window.minX <= 96 || window.maxX - point.x <= 96
    }

    private static let claim = "lastWindowQuit"
    private static weak var active: LastWindowQuit?
    private let monitors = EventMonitorBag()
    /// The app whose close button the mouse went down on.
    private var pressed: pid_t?
    private var counting = Set<pid_t>()

    func start() {
        Self.active = self
        monitors.addGlobal([.leftMouseDown, .leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated {
                if event.type == .leftMouseDown { self?.down() } else { self?.up() }
            }
        }
        settingsChanged()
    }

    func settingsChanged() {
        let w = AOMLetterKeys.codeOrUsual("w"), command = CGEventFlags.maskCommand
        let chords = [command, command.union(.maskAlternate), command.union(.maskShift)].map { KeyTapChord(keyCode: w, modifiers: $0.rawValue) }
        AOMFrontAppKeys.shared.set(Self.claim, AOMFrontAppKeys.Claim(
            chords: Set(chords), wants: Self.applies,
            judge: { [weak self] key in
                // The app gets its key; its windows are counted afterwards.
                if key.kind == .down, !key.isRepeat {
                    DispatchQueue.main.async { MainActor.assumeIsolated { self?.closing(NSWorkspace.shared.frontmostApplication) } }
                }
                return .theirs
            },
            answer: { _ in false }, letGo: {}))
    }

    func stop() {
        monitors.removeAll()
        AOMFrontAppKeys.shared.set(Self.claim, nil)
        pressed = nil
        counting.removeAll()
    }

    /// AOM closed a window of an app itself: ⌘W that was held, or a preview's button.
    static func closed(_ pid: pid_t) { active?.closing(NSRunningApplication(processIdentifier: pid)) }

    private static func applies(_ app: NSRunningApplication) -> Bool {
        let defaults = UserDefaults.standard
        return applies(app.bundleIdentifier, isRegular: app.activationPolicy == .regular, every: defaults.bool(forKey: everyKey),
                       sparesMenuBarApps: defaults.object(forKey: menuBarKey) as? Bool ?? true,
                       chosen: { apps.contains($0) }, spared: { Self.spared.contains($0) })
    }

    private func down() {
        pressed = nil
        guard AutomationGate.isOn, let window = AOMAppWindows.under(NSEvent.mouseLocation), window.layer == 0 else { return }
        let point = CGPoint(x: NSEvent.mouseLocation.x, y: AOMScreenCoords.primaryHeight - NSEvent.mouseLocation.y)
        guard Self.isAtCloseButton(point, of: window.frame), let app = NSRunningApplication(processIdentifier: window.pid), Self.applies(app) else { return }
        pressed = window.pid
    }

    private func up() {
        guard let pid = pressed else { return }
        pressed = nil
        closing(NSRunningApplication(processIdentifier: pid))
    }

    private func closing(_ app: NSRunningApplication?) {
        guard let app, AutomationGate.isOn, Self.applies(app), counting.insert(app.processIdentifier).inserted else { return }
        look(at: app, Self.looks[...], waited: 0)
    }

    private func look(at app: NSRunningApplication, _ rest: ArraySlice<TimeInterval>, waited: TimeInterval) {
        let pid = app.processIdentifier
        guard let next = rest.first else {
            counting.remove(pid)
            quit(app)
            return
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + next - waited) { [weak self] in
            // The last look asks as well whether it plays, records or may be on camera.
            let isLast = rest.count == 1
            let stays = AOMAppWindows.hasWindow(pid: pid) || (isLast && Self.isBusy(pid))
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.counting.contains(pid) else { return }
                    if stays || app.isTerminated { self.counting.remove(pid) } else { self.look(at: app, rest.dropFirst(), waited: next) }
                }
            }
        }
    }

    /// Off the main thread. A camera's app isn't known, so none quits while one is on.
    private nonisolated static func isBusy(_ pid: pid_t) -> Bool {
        if let sound = AOMInUse.sound(), sound.playing.contains(pid) || sound.recording.contains(pid) { return true }
        return AOMInUse.isAnyCameraOn()
    }

    private func quit(_ app: NSRunningApplication) {
        guard Self.applies(app), !app.isTerminated else { return }
        TrackpadUtilityGestures.politeQuit(app, gracePeriod: 5, report: { _, _ in
            // It asks to save, and shows so itself.
        })
    }
}
