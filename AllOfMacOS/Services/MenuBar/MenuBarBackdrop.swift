import AOMCore
import AppKit

/// 9.2.1: the background behind the macOS menu bar, on every display that has
/// one. A window of its own directly under the bar's level: the words and icons
/// of the bar stay as macOS draws them, and clicks go through. Nothing repeats;
/// it looks again when a display, a Space or the app in front changes.
@MainActor
final class MenuBarBackdrop: NSObject {
    static let shared = MenuBarBackdrop()
    static let enabledKey = "AOMMenuBarBackdrop"
    static let strengthKey = "AOMMenuBarBackdropStrength"

    /// On unless turned off: a menu bar that can't be told from the page under
    /// it is what this is for, and it takes nothing from anyone.
    static var isOn: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey); shared.apply() }
    }

    static var strength: MenuBarBackdropPlan.Strength {
        get { UserDefaults.standard.string(forKey: strengthKey).flatMap(MenuBarBackdropPlan.Strength.init(rawValue:)) ?? .medium }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: strengthKey); shared.apply() }
    }

    /// The menu bar's own look, as its icons get it: macOS picks black or white
    /// words after the desktop picture, not after Light or Dark.
    var appearance: () -> NSAppearance? = { nil }

    private var panels: [BackdropPanel] = []
    private var tokens: [(center: NotificationCenter, token: NSObjectProtocol)] = []
    private var settling: DispatchWorkItem?
    private var settlingReorders = false
    private var watchesOptions = false

    /// Starts or stops with the setting.
    func apply() {
        guard !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        guard Self.isOn else { return stop() }
        if tokens.isEmpty { listen() }
        refresh()
    }

    func stop() {
        settling?.cancel(); settling = nil
        tokens.forEach { $0.center.removeObserver($0.token) }
        tokens = []
        if watchesOptions {
            NSApp.removeObserver(self, forKeyPath: Self.optionsPath)
            watchesOptions = false
        }
        clear()
    }

    private static let optionsPath = "currentSystemPresentationOptions"

    private func listen() {
        let workspace = NSWorkspace.shared.notificationCenter, system = DistributedNotificationCenter.default()
        let news: [(NotificationCenter, Notification.Name)] = [
            (.default, NSApplication.didChangeScreenParametersNotification),
            (workspace, NSWorkspace.activeSpaceDidChangeNotification),
            (workspace, NSWorkspace.didActivateApplicationNotification),
            (workspace, NSWorkspace.didWakeNotification),
            (workspace, NSWorkspace.screensDidWakeNotification),
            (workspace, NSWorkspace.accessibilityDisplayOptionsDidChangeNotification),
            (system, Notification.Name("AppleInterfaceMenuBarHidingChangedNotification")),
            (system, Notification.Name("AppleInterfaceThemeChangedNotification")),
        ]
        tokens = news.map { center, name in
            // Another app in front moves no window of ours (9.5.3).
            let reorders = name != NSWorkspace.didActivateApplicationNotification
            return (center, center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { MenuBarBackdrop.shared.changed(reorders: reorders) }
            })
        }
        NSApp.addObserver(self, forKeyPath: Self.optionsPath, options: [], context: nil)
        watchesOptions = true
    }

    override nonisolated func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?,
                                           context: UnsafeMutableRawPointer?) {
        DispatchQueue.main.async { MainActor.assumeIsolated { MenuBarBackdrop.shared.changed() } }
    }

    /// Now, and once more when the bar has settled: its look and its height
    /// follow a new desktop picture or display a moment later.
    private func changed(reorders: Bool = true) {
        guard Self.isOn else { return }
        // A change that is still settling keeps its turn to the front.
        settlingReorders = reorders || (settling != nil && settlingReorders)
        refresh(reorders: reorders)
        settling?.cancel()
        let work = DispatchWorkItem {
            MainActor.assumeIsolated {
                let shared = MenuBarBackdrop.shared
                shared.settling = nil
                shared.refresh(reorders: shared.settlingReorders)
            }
        }
        settling = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    private func refresh(reorders: Bool = true) {
        let options = NSApp.currentSystemPresentationOptions
        // A full-screen app's Space has no such window at all (`.fullScreenNone`).
        let appHidesBar = !options.isDisjoint(with: [.hideMenuBar, .autoHideMenuBar]) && !options.contains(.fullScreen)
        guard MenuBarBackdropPlan.isShown(
            isOn: Self.isOn, barHides: UserDefaults.standard.bool(forKey: "_HIHideMenuBar"), appHidesBar: appHidesBar,
            solidBar: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency) else { return clear() }
        let screens = NSScreen.screens
        let displays = screens.map {
            MenuBarBackdropPlan.Display(frame: $0.frame, visibleTop: $0.visibleFrame.maxY, safeTop: $0.safeAreaInsets.top)
        }
        let separateSpaces = NSScreen.screensHaveSeparateSpaces
        let bars = MenuBarBackdropPlan.needsBars(displays: displays, separateSpaces: separateSpaces) ? Self.bars(on: screens) : []
        let frames = MenuBarBackdropPlan.frames(displays: displays, bars: bars, separateSpaces: separateSpaces)
        while panels.count > frames.count { panels.removeLast().orderOut(nil) }
        while panels.count < frames.count { panels.append(BackdropPanel()) }
        let whiteWords = appearance()?.bestMatch(from: [.aqua, .darkAqua, .vibrantLight, .vibrantDark]).map { $0 == .darkAqua || $0 == .vibrantDark } ?? false
        for (panel, frame) in zip(panels, frames) { panel.show(frame, strength: Self.strength, whiteWords: whiteWords, reorders: reorders) }
    }

    private func clear() {
        panels.forEach { $0.orderOut(nil) }
        panels = []
    }

    private static func bars(on screens: [NSScreen]) -> [CGRect] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return [] }
        let windows: [(layer: Int, bounds: CGRect)] = list.compactMap { info in
            guard let layer = info[kCGWindowLayer as String] as? Int, let raw = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: raw as CFDictionary) else { return nil }
            return (layer, bounds)
        }
        return MenuBarBackdropPlan.bars(in: windows, menuBarLayer: NSWindow.Level.mainMenu.rawValue, displays: screens.map(\.frame))
    }
}

/// One display's background: a tint with a line at its foot.
private final class BackdropPanel: NSPanel {
    private let line = CALayer()
    /// What it was last drawn for: most changes of the app in front change
    /// nothing here, and a new colour draws the whole width again (9.3.1).
    private var drawn: (tint: Double, ink: Double, alpha: Double, frame: CGRect)?

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue - 1)
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        // `.transient`: Mission Control, which takes the bar away, takes this too.
        collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenNone]
        setAccessibilityElement(false)
        let view = NSView()
        view.wantsLayer = true
        view.layer?.addSublayer(line)
        contentView = view
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    /// AppKit keeps a window under the menu bar's level below the bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    /// `reorders`: to the front of its level, also when it is up already. macOS
    /// holds the main thread some 15 ms for that, and it was asked for twice
    /// with every switch to another app (9.5.3).
    func show(_ frame: CGRect, strength: MenuBarBackdropPlan.Strength, whiteWords: Bool, reorders: Bool) {
        defer { if reorders || !isVisible { orderFrontRegardless() } }
        let ink = MenuBarBackdropPlan.line(whiteWords: whiteWords), tint = MenuBarBackdropPlan.tint(strength, whiteWords: whiteWords)
        if let drawn, drawn == (tint, ink.white, ink.alpha, frame), self.frame == frame { return }
        drawn = (tint, ink.white, ink.alpha, frame)
        backgroundColor = NSColor(white: 0, alpha: tint)
        if self.frame != frame { setFrame(frame, display: true) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        line.backgroundColor = CGColor(gray: ink.white, alpha: ink.alpha)
        line.frame = CGRect(x: 0, y: 0, width: frame.width, height: 1)
        CATransaction.commit()
    }
}
