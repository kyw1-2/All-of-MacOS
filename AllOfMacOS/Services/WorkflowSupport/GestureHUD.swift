import AOMCore
import AppKit
import SwiftUI
import IOKit.ps

// 7.27: split out of WorkflowSupport.swift (one type per file).

final class GestureHUD {
    static let shared = GestureHUD()
    private var panel: NSPanel?
    private var sheet: FilesFloatingPanel?
    private var notchPanel: NSPanel?
    private var observer: NSObjectProtocol?
    private var generation = UUID()

    func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: .gestureDidFire, object: nil, queue: .main) { [weak self] notification in
            guard UserDefaults.standard.object(forKey: AOMDefaultsKey.hudEnabled) as? Bool ?? true,
                  notification.userInfo?["quiet"] as? Bool != true,
                  let name = notification.userInfo?["name"] as? String else { return }
            let actions = notification.userInfo?["actions"] as? String ?? ""
            self?.show(title: name, detail: actions.isEmpty ? nil : actions)
        }
    }

    private func makePanel(size: NSSize) -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.titlebarAppearsTransparent = true
        panel.hasShadow = false  // 7.54: no square outline (AOMHUDWindow)
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return panel
    }

    func show(_ text: String) {
        let lines = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        let title = lines.first.map(String.init) ?? text
        let detail = lines.count > 1 ? String(lines[1]) : nil
        show(title: title, detail: detail)
    }

    func show(title: String, detail: String? = nil, icon: String? = nil) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.show(title: title, detail: detail, icon: icon)
            }
            return
        }
        guard NSApp != nil else { return }
        let pointerScreen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if Self.atNotch, let screen = pointerScreen, let notch = Self.notchRect(screen) {
            showAtNotch(title: title, detail: detail, icon: icon, screen: screen, notch: notch)
            return
        }
        // One HUD at a time: the other one's fade-out is cancelled by the new
        // generation, so it is taken down here (Gemini review).
        notchPanel?.orderOut(nil)

        // Apple-style native OSD HUD card: 200 x 160 pt, balanced & ultra-translucent.
        // A detail longer than its one-line badge (an outcome with a reason or
        // an instruction) gets a wider card, several lines and more time;
        // until 3.3.1 about 25 characters of it were visible for 1.1 s.
        let notice = Self.isNotice(detail)
        let card = notice ? NSSize(width: 320, height: 210) : NSSize(width: 200, height: 160)
        let size = AOMHUDWindow.windowSize(card: card)
        let panel = panel ?? makePanel(size: size)
        AOMHUDWindow.configure(panel)
        // White type on the dark HUD material in every appearance: in Light
        // mode `.hudWindow` turned light grey under white text (7.25).
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.setContentSize(size)
        self.panel = panel
        let token = UUID()
        generation = token

        // Behind-window blur cut to the card's continuous rounded rectangle,
        // with the drawn shadow round it (no window shadow: its Dark Mode
        // outline was the black frame round the HUD — see AOMHUDWindow).
        let root = NSView(frame: NSRect(origin: .zero, size: size))
        let ring = NSHostingView(rootView: AOMHUDShadowRing(radius: 20))
        ring.frame = root.bounds
        root.addSubview(ring)
        let margin = AOMHUDWindow.margin
        let effectView = NSVisualEffectView(frame: NSRect(x: margin, y: margin, width: card.width, height: card.height))
        effectView.material = .hudWindow
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.maskImage = AOMHUDWindow.cardMask(size: card, radius: 20)

        let content = NSHostingView(
            rootView: BTTHUDView(
                title: String(title.prefix(80)),
                detail: detail.map { String($0.prefix(notice ? 320 : 120)) },
                customIcon: icon,
                notice: notice
            )
        )
        content.frame = effectView.bounds
        content.autoresizingMask = [.width, .height]
        effectView.addSubview(content)
        root.addSubview(effectView)
        panel.contentView = root

        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2))
        }

        panel.alphaValue = 0
        panel.orderFrontRegardless()

        // Apple-style smooth pop-in
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.10
            panel.animator().alphaValue = 1.0
        }

        // Auto-dismiss after 1.1 s (a notice: long enough to read) with smooth fade
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.displayDuration(detail)) { [weak self, weak panel] in
            guard self?.generation == token, let panel else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                panel.animator().alphaValue = 0.0
            } completionHandler: {
                if self?.generation == token {
                    panel.orderOut(nil)
                }
            }
        }
    }

    // MARK: Notch (7.4)

    static let atNotchKey = "AOMHUDAtNotch"
    /// Settings › General: HUDs hang from the notch on a display that has one.
    static var atNotch: Bool {
        get { UserDefaults.standard.bool(forKey: atNotchKey) }
        set { UserDefaults.standard.set(newValue, forKey: atNotchKey) }
    }

    /// The notch in screen coordinates, from the menu bar areas either side of it.
    static func notchRect(_ screen: NSScreen) -> CGRect? {
        guard screen.safeAreaInsets.top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea else { return nil }
        return notchRect(frame: screen.frame, left: left, right: right, top: screen.safeAreaInsets.top)
    }

    /// Pure: the gap between the two top areas, as tall as the safe-area inset.
    static func notchRect(frame: CGRect, left: CGRect, right: CGRect, top: CGFloat) -> CGRect? {
        let width = right.minX - left.maxX
        guard width > 20, top > 0 else { return nil }
        return CGRect(x: left.maxX, y: frame.maxY - top, width: width, height: top)
    }

    private func showAtNotch(title: String, detail: String?, icon: String?, screen: NSScreen, notch: CGRect) {
        let wings: CGFloat = 130
        let size = NSSize(width: notch.width + wings * 2, height: notch.height + 40)
        let panel = notchPanel ?? makePanel(size: size)
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)
        notchPanel = panel
        self.panel?.orderOut(nil)
        let token = UUID()
        generation = token
        let host = NSHostingView(rootView: NotchHUDView(title: String(title.prefix(60)), detail: detail.map { String($0.prefix(90)) },
                                                        icon: icon, notchHeight: notch.height))
        host.frame = NSRect(origin: .zero, size: size)
        panel.contentView = host
        panel.setFrame(NSRect(x: notch.midX - size.width / 2, y: screen.frame.maxY - size.height, width: size.width, height: size.height), display: true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.12; panel.animator().alphaValue = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.displayDuration(detail) + 0.4) { [weak self, weak panel] in
            guard self?.generation == token, let panel else { return }
            NSAnimationContext.runAnimationGroup { $0.duration = 0.22; panel.animator().alphaValue = 0 } completionHandler: {
                if self?.generation == token { panel.orderOut(nil) }
            }
        }
    }

    /// A detail that does not fit the one-line badge of the 200 pt card.
    static func isNotice(_ detail: String?) -> Bool { (detail?.count ?? 0) > 30 }

    /// 1.1 s for a gesture badge; a notice stays about as long as it takes
    /// to read (2.5 s plus 1 s per 25 characters, at most 8 s).
    static func displayDuration(_ detail: String?) -> TimeInterval {
        guard isNotice(detail), let detail else { return 1.1 }
        return min(8, 2.5 + Double(min(detail.count, 320)) / 25)
    }

    /// Takes the HUD down immediately, without waiting for its auto-dismiss.
    ///
    /// A capture countdown uses this so the last number is gone before the
    /// selection overlay appears — otherwise the overlay would photograph the HUD.
    func dismiss() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.dismiss() }
            return
        }
        // Bumping the generation invalidates any pending auto-dismiss, so the
        // scheduled fade-out cannot hide a HUD that was shown again since.
        generation = UUID()
        panel?.orderOut(nil)
        notchPanel?.orderOut(nil)
    }

    func toggleCheatSheet() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.toggleCheatSheet()
            }
            return
        }
        if let sheet, sheet.isVisible {
            sheet.orderOut(nil)
            return
        }
        let front = ActionExecutor.externalBundleID
        showCheatSheet(triggers: ActionExecutor.cheatSheetTriggers(), bundleID: front)
    }

    @discardableResult
    func showCheatSheet(triggers: [Trigger], bundleID: String?) -> NSPanel {
        let size = NSSize(width: 680, height: 520)
        let panel = sheet ?? FilesFloatingPanel(size: size, label: "AOM Cheat Sheet")
        sheet = panel
        panel.allowsKey = true
        panel.onEscape = { [weak panel] in panel?.orderOut(nil) }
        let hosting = NSHostingView(
            rootView: CheatSheetView(
                triggers: triggers,
                app: bundleID.map(AOMAppDisplayName.name) ?? "All Apps",
                bundleID: bundleID,
                close: { [weak panel] in panel?.orderOut(nil) }
            )
        )
        hosting.sizingOptions = []
        panel.contentView = hosting
        panel.setContentSize(size)
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2))
        }
        panel.alphaValue = 1
        panel.makeKeyAndOrderFront(nil)
        return panel
    }
}
