import AOMCore
import AppKit
import SwiftUI

/// A borderless panel that takes clicks and keys without activating AOM.
private final class AOMStatusPanelWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// 6.8: the menu bar panel without activating AOM.
///
/// Through 6.7 a click on AOM's menu bar icon activated the app to show an
/// NSPopover, and activation brings AOM's main window in front of the app
/// you were using ("the main window pops up"). Bartender, iStat Menus and
/// Raycast's menu bar use a non-activating panel instead: it takes clicks
/// and keys while the app in front stays active, so nothing else of AOM moves.
@MainActor
final class AOMStatusPanelController: NSObject, NSWindowDelegate {
    static let shared = AOMStatusPanelController()

    private var panel: AOMStatusPanelWindow?
    /// 7.37 (C3): this showing's place in AOMOverlayCoordinator.
    private var overlay = AOMOverlayCoordinator.Slot()
    private var clickMonitor: Any?
    private var keyMonitor: Any?
    private var screenToken: NSObjectProtocol?
    /// The icon, shown selected while its panel is open, as a menu does.
    private weak var button: NSStatusBarButton?
    /// The status item's frame on screen while the panel is open.
    private var anchor: CGRect = .null
    /// Hold the icon's display for the whole presentation. A screen change
    /// closes the panel; a search or an expanded tile does not change screens.
    private var iconBounds: CGRect = .infinite
    /// 7.11 (spec §4): a press on the icon itself can close the panel before
    /// its click arrives (the panel resigns key on mouse-down); that click
    /// must not open it again. Uptime until which a reopen is refused.
    private var reopenBlockedUntil: TimeInterval = 0

    var isShown: Bool { panel?.isVisible == true }

    /// 7.42.2 (N02): the panel's own step back for Esc (clear the search,
    /// close a tool's choices, …); true when it took one. Asked before the
    /// window closes, so the key has one owner and does one thing.
    var escapeStep: (() -> Bool)?

    /// 7.42.2 (N08): the height the window is held to on the icon's screen,
    /// so the panel's body scrolls by the same amount.
    private(set) var heightLimit: CGFloat = AOMStatusPanelController.maxHeight(visible: NSScreen.main?.visibleFrame ?? .zero)

    /// 7.56 (audit, 2026-12-14): the display the icon is on — its own
    /// window's, else the one holding the icon, else the pointer's. Never
    /// `NSScreen.main`, the display with the keyboard focus: with a window
    /// key on another monitor the panel opened there.
    static func iconScreen(_ own: NSScreen?, anchor: CGRect, screens: [NSScreen] = NSScreen.screens,
                           pointer: CGPoint = NSEvent.mouseLocation) -> NSScreen? {
        if let own { return own }
        let centre = CGPoint(x: anchor.midX, y: anchor.midY)
        return screens.first { !anchor.isNull && $0.frame.contains(centre) }
            ?? screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? screens.first
    }

    /// Pure: under the status item, centred on it, kept inside the screen — 7.57 (audit F05): never wider than
    /// the screen less its margins either, so never past its left edge. With no screen it is centred under the icon.
    static func frame(size: CGSize, under button: CGRect, visible: CGRect) -> CGRect {
        let width = min(size.width, max(visible.width - 16, 0))
        let x = min(max(visible.minX + 8, button.midX - width / 2), visible.maxX - width - 8)
        let height = min(size.height, maxHeight(visible: visible, under: button))
        let y = max(visible.minY + 8, min(button.minY, visible.maxY) - 6 - height)
        return CGRect(x: x.rounded(), y: y.rounded(), width: width, height: height)
    }

    /// 7.24.1 (agy §6.1-2): the app in front when the panel opened — where a
    /// copy from the panel is pasted, even though the panel holds the keys.
    private(set) var destination: NSRunningApplication?
    private var clipboardRequestGeneration: UInt64 = 0

    /// A paste or copy asked for from the panel now showing; nil without one.
    func beginClipboardRequest(closingPanel: Bool) -> (generation: UInt64, target: NSRunningApplication?)? {
        guard isShown else { return nil }
        clipboardRequestGeneration &+= 1
        let request = (clipboardRequestGeneration, destination)
        if closingPanel { close() }
        return request
    }

    /// Pure: a request ends when a newer one starts, when its panel opens
    /// again, or when another overlay holds the keys.
    static func ownsClipboardRequest(_ generation: UInt64, current: UInt64, isShown: Bool,
                                     closedForRequest: Bool, overlayOwnsKeys: Bool) -> Bool {
        generation == current && (closedForRequest ? !isShown && !overlayOwnsKeys : isShown)
    }

    func isCurrentClipboardRequest(_ generation: UInt64, closedForRequest: Bool) -> Bool {
        Self.ownsClipboardRequest(generation, current: clipboardRequestGeneration, isShown: isShown,
                                  closedForRequest: closedForRequest, overlayOwnsKeys: AOMOverlayCoordinator.shared.activeSurface != nil)
    }

    /// 7.25.1 (your request): the panel grows down as its content grows —
    /// an open tile menu, more copies — and scrolls only past the bottom of
    /// the screen (7.24.1 capped it at 560 pt and scrolled inside, which
    /// felt cramped). The space below the menu bar less the gaps above and below.
    static let screenGaps: CGFloat = 6 + 8
    /// 7.56 (audit): measured from the icon down. With the menu bar hidden
    /// (full screen, "Automatically hide and show") the visible frame reaches
    /// the top of the display while the panel still starts under the icon; a
    /// tall panel capped by the visible frame alone was pushed over the menu bar.
    static func maxHeight(visible: CGRect, under anchor: CGRect = .null) -> CGFloat {
        guard visible.height > 0 else { return 560 }
        let top = anchor.isNull ? visible.maxY : min(visible.maxY, anchor.minY)
        return max(0, top - visible.minY - screenGaps).rounded(.down)
    }

    /// 9.18: how high each page is once it stands. What it shows comes in over
    /// its first moments (the agents, this Mac, the weather), and the window
    /// grew and shrank with each: it opens as high as it was the last time.
    private var heights: [AOMPanelPage: CGFloat] = [:]
    /// The page it opened with, until another one is chosen in it.
    var page: AOMPanelPage?
    /// Until when the window only grows, by `systemUptime`.
    private var settlesAt: TimeInterval = 0
    static let settleSeconds: TimeInterval = 0.4

    /// Pure: the height to open with.
    static func openingHeight(_ fitting: CGFloat, last: CGFloat?, limit: CGFloat) -> CGFloat {
        min(max(fitting, last ?? 0), limit)
    }

    func show<Content: View>(_ content: Content, under button: NSStatusBarButton, page: AOMPanelPage? = nil) {
        close()
        self.page = page
        // The last panel's target must not survive a show from AOM itself.
        destination = nil
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            destination = front
        }
        guard let buttonWindow = button.window else { return }
        // 7.0: no launcher or shelf left open under the menu bar panel.
        AOMOverlayCoordinator.shared.present(.menuBarPanel, dismiss: { [weak self] in self?.close() }) { [weak self] in
            self?.overlay.hold($0)
        }
        let anchor = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        self.anchor = anchor
        // The first SwiftUI layout must use this icon's display, even when
        // the previous panel was on a taller external monitor.
        let visible = Self.iconScreen(buttonWindow.screen, anchor: anchor)?.visibleFrame ?? .zero
        iconBounds = visible.isEmpty ? .infinite : visible
        heightLimit = Self.maxHeight(visible: visible, under: anchor)
        let hosting = NSHostingView(rootView: content)
        var size = hosting.fittingSize
        // The window grows to the content; only past the screen's bottom does the content scroll.
        size.height = Self.openingHeight(size.height, last: page.flatMap { heights[$0] }, limit: heightLimit)
        settlesAt = ProcessInfo.processInfo.systemUptime + Self.settleSeconds
        let panel = AOMStatusPanelWindow(contentRect: NSRect(origin: .zero, size: size),
                                         styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                                         backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        AOMHUDWindow.configure(panel)
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.title = "AOM Menu Bar Panel"
        panel.delegate = self
        panel.contentView = hosting
        panel.setFrame(Self.frame(size: size, under: anchor, visible: iconBounds), display: true)
        AOMHUDWindow.present(panel, makeKey: true)
        self.panel = panel
        // Less may have come in than the last time; then it takes its own height.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.settleSeconds) { [weak self, weak panel] in
            guard let self, let panel, self.panel === panel else { return }
            settlesAt = 0
            let height = fitToContent()
            if let page = self.page { heights[page] = height }
        }
        // The icon reads as pressed while its panel is open. After this
        // click's own mouse-up, which would clear it again.
        self.button = button
        AOMMain.async { [weak self, weak button] in
            guard self?.panel != nil else { return }
            button?.highlight(true)
        }
        // A display arriving or leaving, or a new resolution, moves the menu
        // bar; the panel closes like a menu instead of staying where it was.
        screenToken = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                             object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard event.keyCode == 53, let self, self.panel?.isKeyWindow == true else { return event }
            return MainActor.assumeIsolated {
                // An input method composing text cancels the composition first.
                if let editor = self.panel?.firstResponder as? NSTextView, editor.hasMarkedText() { return event }
                if self.escapeStep?() == true { return nil }
                self.close()
                return nil
            }
        }
    }

    private var fitIsDue = false

    /// A part of the panel came, went or changed its height. 9.18: once in a
    /// frame the whole panel is measured. Each of up to a dozen parts had it
    /// measured again, and the window set moving again, as the panel opened.
    func contentMayHaveChanged() {
        guard panel != nil, !fitIsDue else { return }
        fitIsDue = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.frameSeconds) { [weak self] in
            guard let self else { return }
            fitIsDue = false
            fitToContent()
        }
    }

    static let frameSeconds: TimeInterval = 1.0 / 60

    /// Grows or shrinks with its content (a session row appearing). Tells how
    /// high the content is.
    @discardableResult
    func fitToContent() -> CGFloat? {
        guard let panel, let hosting = panel.contentView else { return nil }
        var size = hosting.fittingSize
        size.height = min(size.height, heightLimit)
        let own = size.height
        let settling = ProcessInfo.processInfo.systemUptime < settlesAt
        if settling { size.height = max(size.height, panel.frame.height) }
        // fittingSize can return the full 360 pt even on a 300 pt screen.
        // Clamp the SwiftUI content and the window on every resize, not just show.
        let frame = Self.frame(size: size, under: anchor, visible: iconBounds)
        guard abs(frame.height - panel.frame.height) > 0.5 || abs(frame.width - panel.frame.width) > 0.5 else { return own }
        // 7.55: the panel grows and shrinks under its top edge, like Control
        // Center's modules (it jumped); Reduce Motion keeps the jump.
        // 9.18: nor does it move while it opens: what came late is simply there.
        guard panel.isVisible, !settling, Self.moves() else {
            panel.setFrame(frame, display: true)
            return own
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.resizeSeconds
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(frame, display: true)
        }
        return own
    }

    static let resizeSeconds: TimeInterval = 0.2
    /// Whether the window eases to a new height. The tests' machines reduce motion.
    static var moves: () -> Bool = { !AOMMotion.systemReduceMotion }

    /// What a press in the panel unfolds or folds goes with the window: the
    /// tiles under it move as the window's edge does, in one piece (9.18).
    static func unfold(_ change: () -> Void) {
        withAnimation(moves() ? .easeOut(duration: resizeSeconds) : nil, change)
    }

    /// True once when the panel was just closed by a press on the icon: the
    /// click that follows is that same press, so it closes, not reopens.
    func consumeIconPressClose() -> Bool {
        defer { reopenBlockedUntil = 0 }
        return ProcessInfo.processInfo.systemUptime < reopenBlockedUntil
    }

    /// Pure: a close happening while a button is held over the icon.
    static func isIconPress(pointer: CGPoint, anchor: CGRect, buttonsDown: Int) -> Bool {
        buttonsDown != 0 && !anchor.isNull && anchor.insetBy(dx: -3, dy: -3).contains(pointer)
    }

    func close() {
        // Left button only: a right-click opens the command menu, never the panel
        // (review 7.11). A trackpad tap may already be up when the panel resigns,
        // so the left mouse-down being handled counts too (swarm audit 7.11).
        let leftDown = NSEvent.pressedMouseButtons & 1 != 0 || NSApp.currentEvent?.type == .leftMouseDown
        if Self.isIconPress(pointer: NSEvent.mouseLocation, anchor: anchor, buttonsDown: leftDown ? 1 : 0) {
            reopenBlockedUntil = ProcessInfo.processInfo.systemUptime + 0.8
        }
        anchor = .null
        iconBounds = .infinite
        overlay.release()
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor); self.clickMonitor = nil }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        if let screenToken { NotificationCenter.default.removeObserver(screenToken); self.screenToken = nil }
        button?.highlight(false)
        button = nil
        escapeStep = nil
        AOMTileReads.shared.endAll()
        guard let panel else { return }
        self.panel = nil
        // 7.56: gone at once for input, faded out by the system (7.55 faded
        // the window itself and it took clicks and keys meanwhile).
        AOMHUDWindow.dismiss(panel) { panel.contentView = nil }
    }

    func windowDidResignKey(_ notification: Notification) {
        // Another app took the keyboard: the panel goes, like a menu.
        guard (notification.object as? NSWindow) === panel else { return }
        close()
    }
}
