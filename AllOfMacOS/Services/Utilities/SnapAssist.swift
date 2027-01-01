import AOMCore
import AppKit
import ScreenCaptureKit
import SwiftUI

/// 9.4: after a window took one side of a display, the other open windows show
/// in what is left, and a click puts one there. It never takes the keyboard:
/// typing, a click elsewhere, another app or Space, or a while without the
/// pointer puts it away.
@MainActor
final class SnapAssist: ObservableObject {
    static let shared = SnapAssist()

    struct Card: Identifiable {
        let id: CGWindowID
        let target: WindowManager.Target?
        let title: String
        let appName: String
        let icon: NSImage?
        let picture: WindowSwitcherController.Picture
    }

    @Published private(set) var cards: [Card] = []
    private(set) var grid: (columns: Int, rows: Int) = (1, 1)

    private var panel: NSPanel?
    private var place: (rest: CGRect, visible: CGRect)?
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private var pictures: Task<Void, Never>?
    private var away: DispatchWorkItem?
    /// The last window that landed: an answer for an earlier one is dropped.
    private var serial = 0
    /// The window chosen here lands too, and has its place.
    private var placing = false

    /// Without the pointer on it, it goes after this long.
    static let patience: TimeInterval = 8

    // MARK: A window landed

    /// From every way AOM snaps a window; `frame` is where it really went.
    func landed(_ target: WindowManager.Target, at frame: CGRect) {
        guard EverydaySettings.snapAssist, !placing, !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        dismiss()
        let screens = WindowManager.shared.screens()
        guard let index = WindowGeometry.screenIndex(for: frame, screens: screens.map(\.frame)),
              let rest = SnapAssistPlan.remainder(of: screens[index].visible, beside: frame) else { return }
        serial += 1
        let serial = serial, visible = screens[index].visible
        for (center, name) in [(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification),
                               (.default, PermissionWatchdog.accessibilityLost),
                               (NSWorkspace.shared.notificationCenter, NSWorkspace.activeSpaceDidChangeNotification)] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.dismiss() }
            })
        }
        // A swipe that goes on moves the window again: only where it rests counts.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.serial == serial else { return }
                WindowManager.shared.readWindows(holdsPlacing: false) { [weak self] windows in
                    MainActor.assumeIsolated {
                        guard let self, self.serial == serial else { return }
                        guard let windows else { self.dismiss(); return }
                        self.offer(windows.filter { !($0.target.pid == target.pid && CFEqual($0.target.window, target.window)) },
                                   in: rest, visible: visible, beside: target.pid)
                    }
                }
            }
        }
    }

    private func offer(_ windows: [WindowManager.OpenWindow], in rest: CGRect, visible: CGRect, beside pid: pid_t) {
        // The window server knows what is on this Space, front to back.
        let server = SwitcherWindowReader.serverWindows().filter { $0.isOnScreen && $0.layer == 0 }
        var open = windows
        let found: [(id: CGWindowID, window: WindowManager.OpenWindow)] = server.compactMap { one in
            guard let index = open.firstIndex(where: { $0.target.pid == one.pid && SwitcherWindowList.close($0.frame, one.frame) })
            else { return nil }
            return (one.windowID, open.remove(at: index))
        }
        guard !found.isEmpty, !SnapAssistPlan.isFilled(rest, windowsFrontToBack: found.map(\.window.frame)) else { dismiss(); return }
        let running = Dictionary(NSWorkspace.shared.runningApplications.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
        let mayPicture = CGPreflightScreenCaptureAccess()
        SwitcherThumbnailCache.shared.opened()
        cards = found.prefix(24).map { id, window in
            let app = running[window.target.pid]
            return Card(id: id, target: window.target, title: window.title, appName: app?.localizedName ?? "", icon: app?.icon,
                        picture: .init(mayPicture ? SwitcherThumbnailCache.shared.image(for: id) : nil))
        }
        place = (rest, visible)
        show(in: SwishSnap.appKitRect(rest, primaryTop: NSScreen.screens.first?.frame.maxY ?? 0))
        watch(beside: pid)
        if mayPicture { takePictures() }
    }

    // MARK: The panel

    private func show(in frame: CGRect) {
        let room = CGSize(width: frame.width - SnapAssistMetrics.padding * 2, height: frame.height - SnapAssistMetrics.chrome)
        grid = SnapAssistPlan.grid(count: cards.count, in: room, card: SnapAssistMetrics.card, gap: SnapAssistMetrics.gap)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        AOMHUDWindow.configure(panel)
        panel.isMovable = false
        panel.level = .floating
        panel.collectionBehavior = [.fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.contentView = NSHostingView(rootView: SnapAssistView(assist: self))
        panel.setFrame(frame, display: false)
        self.panel = panel
        AOMHUDWindow.present(panel)
        waitForThePointer()
    }

    func hover(_ inside: Bool) { inside ? away?.cancel() : waitForThePointer() }

    private func waitForThePointer() {
        away?.cancel()
        guard !PresetManager.isUIPreview else { return }
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.dismiss() } }
        away = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.patience, execute: work)
    }

    private func watch(beside pid: pid_t) {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: clicks.union(.keyDown), handler: { [weak self] event in
            // The keys that snapped the window may still be down.
            guard event.type != .keyDown || !event.isARepeat else { return }
            self?.dismiss()
        }) { monitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: clicks.union(.keyDown), handler: { [weak self] event in
            if let self, event.window !== self.panel { self.dismiss() }
            return event
        }) { monitors.append(monitor) }
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.processIdentifier != pid else { return }
            MainActor.assumeIsolated { self?.dismiss() }
        })
    }

    func dismiss() {
        serial += 1
        observers.forEach {
            NSWorkspace.shared.notificationCenter.removeObserver($0)
            NotificationCenter.default.removeObserver($0)
        }
        observers = []
        guard let panel else { return }
        self.panel = nil
        place = nil
        pictures?.cancel()
        pictures = nil
        away?.cancel()
        away = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        AOMHUDWindow.dismiss(panel) { [weak self] in
            panel.contentView = nil
            guard let self, self.panel == nil else { return }
            self.cards = []
        }
        SwitcherThumbnailCache.shared.closed()
    }

    // MARK: The choice

    func choose(_ card: Card) {
        guard let place, let target = card.target, cards.contains(where: { $0.picture === card.picture }) else { return }
        dismiss()
        placing = true
        WindowManager.shared.applySnap(place.rest, target: target, visible: place.visible) { [weak self] landed in
            MainActor.assumeIsolated {
                self?.placing = false
                guard landed != nil else {
                    GestureHUD.shared.show(title: "\(card.appName) didn't move", detail: "The window doesn't take that size.")
                    return
                }
                _ = AXUIElementPerformAction(target.window, kAXRaiseAction as CFString)
                NSRunningApplication(processIdentifier: target.pid)?.activate(options: [])
            }
        }
    }

    // MARK: Pictures

    /// One window at a time, as the switcher takes them.
    private func takePictures() {
        let wanted = cards.filter { !SwitcherThumbnailCache.shared.isFresh($0.id) }
        guard !wanted.isEmpty else { return }
        pictures = Task {
            guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else { return }
            let windows = Dictionary(content.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { first, _ in first })
            for card in wanted {
                guard !Task.isCancelled, let window = windows[card.id] else { continue }
                guard let image = try? await SwitcherThumbnailCache.capture(window), !Task.isCancelled else { continue }
                SwitcherThumbnailCache.shared.store(image, for: card.id)
                card.picture.image = image
            }
        }
    }

    // MARK: Preview

    /// Isolated screenshots: made-up windows, never the user's.
    func showPreviewSample(in frame: CGRect) {
        guard PresetManager.isUIPreview, panel == nil else { return }
        let samples = [("Lecture notes", "Notes", "com.apple.Notes"), ("Swift Forums", "Safari", "com.apple.Safari"),
                       ("Projects", "Terminal", "com.apple.Terminal"), ("Downloads", "Finder", "com.apple.finder"),
                       ("Assignment 3", "TextEdit", "com.apple.TextEdit")]
        cards = samples.enumerated().map { index, sample in
            let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: sample.2).map { AOMIconCache.file($0.path) }
            return Card(id: CGWindowID(500 + index), target: nil, title: sample.0, appName: sample.1, icon: icon, picture: .init())
        }
        show(in: frame)
    }
}
