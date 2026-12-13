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
    /// The status item's frame on screen while the panel is open.
    private var anchor: CGRect = .null
    /// 7.11 (spec §4): a press on the icon itself can close the panel before
    /// its click arrives (the panel resigns key on mouse-down); that click
    /// must not open it again. Uptime until which a reopen is refused.
    private var reopenBlockedUntil: TimeInterval = 0

    var isShown: Bool { panel?.isVisible == true }

    /// 7.42.2 (N02): the panel's own step back for Esc (clear the search,
    /// close a tool's choices, …); true when it took one. Asked before the
    /// window closes, so the key has one owner and does one thing.
    var escapeStep: (() -> Bool)?

    /// 7.42.2 (N08): the visible frame of the screen the icon is on, so the
    /// panel's body scrolls by the same height the window is held to.
    private(set) var screenVisibleFrame: CGRect = NSScreen.main?.visibleFrame ?? .zero

    /// Pure: under the status item, centred on it, kept inside the screen.
    static func frame(size: CGSize, under button: CGRect, visible: CGRect) -> CGRect {
        let x = min(max(visible.minX + 8, button.midX - size.width / 2), visible.maxX - size.width - 8)
        let y = max(visible.minY + 8, button.minY - 6 - size.height)
        return CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
    }

    /// 7.24.1 (agy §6.1-2): the app in front when the panel opened — where a
    /// copy from the panel is pasted, even though the panel holds the keys.
    private(set) var destination: NSRunningApplication?

    /// 7.25.1 (your request): the panel grows down as its content grows —
    /// an open tile menu, more copies — and scrolls only past the bottom of
    /// the screen (7.24.1 capped it at 560 pt and scrolled inside, which
    /// felt cramped). The space below the menu bar less the gaps above and below.
    static let screenGaps: CGFloat = 6 + 8
    static func maxHeight(visible: CGRect) -> CGFloat {
        guard visible.height > 0 else { return 560 }
        return (visible.height - screenGaps).rounded(.down)
    }

    func show<Content: View>(_ content: Content, under button: NSStatusBarButton) {
        close()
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
        // The first SwiftUI layout must use this icon's display, even when
        // the previous panel was on a taller external monitor.
        let visible = (buttonWindow.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        screenVisibleFrame = visible
        let hosting = NSHostingView(rootView: content)
        var size = hosting.fittingSize
        // The window grows to the content; only past the screen's bottom does the content scroll.
        size.height = min(size.height, Self.maxHeight(visible: visible))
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
        let anchor = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        self.anchor = anchor
        let screen = buttonWindow.screen ?? NSScreen.main
        panel.setFrame(Self.frame(size: size, under: anchor, visible: screen?.visibleFrame ?? anchor), display: true)
        AOMHUDWindow.present(panel, makeKey: true)
        self.panel = panel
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

    /// Grows or shrinks with its content (a session row appearing).
    func fitToContent() {
        guard let panel, let hosting = panel.contentView else { return }
        var size = hosting.fittingSize
        size.height = min(size.height, Self.maxHeight(visible: (panel.screen ?? NSScreen.main)?.visibleFrame ?? .zero))
        guard abs(size.height - panel.frame.height) > 0.5 else { return }
        var frame = panel.frame
        frame.origin.y += frame.height - size.height
        frame.size = size
        // 7.55: the panel grows and shrinks under its top edge, like Control
        // Center's modules (it jumped); Reduce Motion keeps the jump.
        guard panel.isVisible, !AOMMotion.systemReduceMotion else {
            panel.setFrame(frame, display: true)
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.resizeSeconds
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(frame, display: true)
        }
    }

    static let resizeSeconds: TimeInterval = 0.2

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
        overlay.release()
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor); self.clickMonitor = nil }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        escapeStep = nil
        guard let panel else { return }
        self.panel = nil
        // 7.55: it fades out as it faded in (it vanished at once).
        AOMHUDWindow.dismiss(panel) { panel.contentView = nil }
    }

    func windowDidResignKey(_ notification: Notification) {
        // Another app took the keyboard: the panel goes, like a menu.
        guard (notification.object as? NSWindow) === panel else { return }
        close()
    }
}
