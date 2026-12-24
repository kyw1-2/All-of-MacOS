import AOMCore
import AppKit
import Combine
import SwiftUI

/// 7.6 (Codex M08; Ice Bar, Bartender Bar): every menu bar icon AOM can
/// reach, in one row just under the menu bar of the display you are on —
/// for when you don't know what to search for. Icons hidden behind the
/// notch or pushed off by the Menu Bar Hider come first. ← → moves, ↩
/// opens the item's own menu, esc closes and leaves the app you were in in
/// front. It reuses the Menu Bar Shelf's inventory and its one-match press,
/// shows app icons and item names (no Screen Recording), and moves nothing.
enum MenuBarStripPolicy {
    /// A display in Accessibility coordinates (top-left origin, y down) and its notch.
    struct Display: Equatable {
        let frame: CGRect
        var notch: CGRect?
    }

    /// Pure: AOM's own Hider dividers aren't something to open (Gemini 7.6 idea).
    static func isOwnDivider(_ item: AOMMenuShelfItem, ownPID: pid_t) -> Bool {
        item.pid == ownPID && item.title.localizedCaseInsensitiveContains("divider")
    }

    /// Pure: an AppKit screen rect (bottom-left origin) in Accessibility coordinates.
    static func axRect(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    static func displays() -> [Display] {
        let primary = NSScreen.screens.first?.frame.height ?? 0
        return NSScreen.screens.map { screen in
            Display(frame: axRect(screen.frame, primaryHeight: primary),
                    notch: GestureHUD.notchRect(screen).map { axRect($0, primaryHeight: primary) })
        }
    }
}

final class MenuBarStripPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    /// ← → ↩ esc, taken before any view sees them.
    var onKey: ((UInt16) -> Bool)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let onKey, onKey(event.keyCode) { return }
        super.sendEvent(event)
    }
}

/// 7.9: the Bartender Bar. A strip of the menu bar's own colour just under
/// it, right-aligned below the Hider's chevron (or under the pointer), with
/// each hidden item's picture and nothing else — hover names it, a click opens
/// its menu. Hidden items come back into the menu bar for that click and hide
/// again on the Hider's timer, which waits while their menu is open. ← → and
/// ↩ or 1–9 open one; esc or a click elsewhere closes. Without the Hider it
/// shows every item.
@MainActor
final class MenuBarStripController: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = MenuBarStripController()

    @Published var selection = 0
    @Published private(set) var hovered: String?
    /// Always Hidden icons too — ⌥-click or the bar's eye button (Gemini 7.9:
    /// the lane promises "only with ⌥-click or Show All").
    @Published var includeAlways = false
    private var panel: MenuBarStripPanel?
    private var observer: AnyCancellable?
    private var leaveWork: DispatchWorkItem?
    private var letGo: DispatchWorkItem?
    /// Where the pointer was when the bar opened. It stays there: with no hide
    /// arrow to hang from, it jumped to the pointer as the icons were read (9.3.1).
    private var openedAt = CGPoint.zero
    /// The icon chosen with the arrow keys, by itself and not by its place: a
    /// new read can put another one there (9.3.1).
    private var chosen: String?

    var isVisible: Bool { panel?.isVisible ?? false }

    /// What the bar lists: hidden then always-hidden (Bartender Bar), or
    /// everything when nothing is hidden; locked system items stay off it.
    var entries: [MenuBarLayoutItem] {
        let model = MenuBarLayoutModel.shared
        let lanes = model.lanes
        let hidden = (lanes[.hidden] ?? []) + (includeAlways ? (lanes[.alwaysHidden] ?? []) : [])
        let list = MenuBarHider.shared.isRunning || model.isSample ? hidden : (lanes[.shown] ?? [])
        // 7.29 (audit §3.2): AOM's own Hider dividers were filtered only in
        // the shown lane; the policy for them existed but nothing called it.
        let own = ProcessInfo.processInfo.processIdentifier
        return list.filter { ($0.lockedReason == nil || $0.section != .shown) && !MenuBarStripPolicy.isOwnDivider($0.item, ownPID: own) }
    }

    func toggle(includeAlways: Bool = false) { if isVisible { dismiss() } else { show(includeAlways: includeAlways) } }

    func show(includeAlways: Bool = false) {
        guard !ScreenLock.isLocked else { return }
        self.includeAlways = includeAlways
        let model = MenuBarLayoutModel.shared
        guard AXIsProcessTrusted() || model.isSample else {
            GestureHUD.shared.show(title: "Menu Bar", detail: "Needs Accessibility to read other apps' menu bar items: System Settings › Privacy & Security › Accessibility.")
            return
        }
        letGo?.cancel()
        letGo = nil
        let panel = self.panel ?? makePanel()
        self.panel = panel
        selection = 0
        chosen = nil
        openedAt = NSEvent.mouseLocation
        place(panel)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            panel.animator().alphaValue = 1
        }
        // The pictures come from the last full read (the Layout page); a
        // quick read here keeps the list current without revealing anything.
        if !model.isSample, !model.busy, Date().timeIntervalSince(model.lastRefresh ?? .distantPast) > 20 {
            model.refresh(reveal: false, onlyMissingPictures: true)
        }
        // 9.2: placed again for other icons or pictures, once for all that
        // came together, not for every word the model says.
        observer = model.$items.map { _ in }.merge(with: model.$images.map { _ in })
            .debounce(for: .milliseconds(20), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, let panel = self.panel, panel.isVisible else { return }
                let place = Self.selection(self.selection, of: self.chosen, in: self.entries.map(\.id))
                if place != self.selection { self.selection = place }
                self.place(panel)
            }
    }

    func dismiss() {
        observer = nil
        leaveWork?.cancel()
        // The pointer never "leaves" a bar that went from under it.
        setHovered(nil)
        guard let panel else { return }
        panel.orderOut(nil)
        letGo?.cancel()
        // 9.3.1: a closed bar's view stayed for the day and was drawn again
        // with every read of the menu bar. The next opening makes a new one.
        let work = DispatchWorkItem { [weak self] in
            guard let self, let panel = self.panel, !panel.isVisible else { return }
            panel.contentView = nil
            self.panel = nil
        }
        letGo = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: work)
    }

    func setIncludeAlways(_ on: Bool) {
        includeAlways = on
        selection = 0
        chosen = nil
        if let panel, panel.isVisible { place(panel) }
    }

    /// Bartender: the bar goes a moment after the pointer leaves it.
    func pointerInside(_ inside: Bool) {
        leaveWork?.cancel()
        // 7.10: Bartender's "Hide the bar when your pointer leaves it" and its delay.
        guard !inside, !PresetManager.isUIPreview, MenuBarPrefs.barAutohide else { return }
        let work = DispatchWorkItem { [weak self] in self?.dismiss() }
        leaveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + MenuBarPrefs.barLeaveDelay, execute: work)
    }

    /// Pure: each tile is its picture's width (28–44 pt) plus padding; the
    /// row ends with the bar's three buttons (Gemini 7.9: a fixed 34 pt a tile
    /// cut wide icons off).
    static func width(tiles: [CGFloat], screen: CGFloat) -> CGFloat {
        let icons = tiles.reduce(0) { $0 + min(44, max(28, $1)) + 6 }
        return min(max(160, icons + 12 + 3 * 26 + 10), screen - 16)
    }

    /// Pure (9.3.1): where the selection stands in a list read again: on the
    /// icon chosen with the keys, else at the same place, never past the end
    /// (where ↩ opened nothing).
    nonisolated static func selection(_ place: Int, of chosen: String?, in ids: [String]) -> Int {
        if let chosen, let now = ids.firstIndex(of: chosen) { return now }
        return min(max(0, place), max(0, ids.count - 1))
    }

    /// Right-aligned under the chevron on its display, else under where the
    /// pointer was.
    private func place(_ panel: MenuBarStripPanel) {
        let model = MenuBarLayoutModel.shared
        let shown = entries
        // An empty bar has room for its words (9.3.1): they were cut after "Not".
        let tiles: [CGFloat] = shown.isEmpty ? [44, 44, 44, 44] : shown.map { model.images[$0.imageKey]?.size.width ?? 28 }
        let height: CGFloat = 34
        // 7.10: "Show Bartender Bar at mouse" centres it under the pointer.
        let chevron = MenuBarHider.shared.isRunning && !MenuBarPrefs.barAtMouse ? MenuBarHider.shared.toggleWindowFrame : nil
        let anchorPoint = chevron.map { CGPoint(x: $0.maxX, y: $0.midY) } ?? openedAt
        guard let screen = NSScreen.containing(anchorPoint) else { return }
        // As wide as the display it hangs on allows, not the pointer's (9.3.1).
        let width = Self.width(tiles: tiles, screen: screen.frame.width)
        let menuBar = max(24, screen.frame.maxY - screen.visibleFrame.maxY)
        var x = (chevron?.maxX ?? anchorPoint.x + width / 2) - width
        x = min(max(screen.frame.minX + 8, x), screen.frame.maxX - width - 8)
        panel.setFrame(NSRect(x: x, y: screen.frame.maxY - menuBar - height - 4, width: width, height: height), display: true)
    }

    private func makePanel() -> MenuBarStripPanel {
        let panel = MenuBarStripPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        AOMHUDWindow.configure(panel)
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.contentView = NSHostingView(rootView: MenuBarStripView(controller: self))
        // Clicking anywhere else closes it (Gemini 7.6 review).
        panel.delegate = self
        panel.onKey = { [weak self] code in
            guard let self else { return false }
            switch code {
            case 123: self.move(-1)
            case 124: self.move(1)
            case 36, 76: self.open()
            case 53: self.dismiss()
            // 1–9 open the first nine.
            case 18, 19, 20, 21, 23, 22, 26, 28, 25:
                let order: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]
                self.open(order.firstIndex(of: code))
            default: return false
            }
            return true
        }
        return panel
    }

    func windowDidResignKey(_ notification: Notification) {
        guard !PresetManager.isUIPreview else { return }
        dismiss()
    }

    func setHovered(_ id: String?) { if hovered != id { hovered = id } }

    func move(_ delta: Int) {
        let ids = entries.map(\.id)
        guard !ids.isEmpty else { return }
        selection = (selection + delta + ids.count) % ids.count
        chosen = ids[selection]
    }

    func open(_ index: Int? = nil) {
        let list = entries
        let index = index ?? selection
        guard list.indices.contains(index) else { return }
        dismiss()
        openItem(list[index].item, section: list[index].section)
    }

    /// Opens an item's own menu; a hidden one first comes back into the
    /// menu bar (Bartender's "show and click"), and hides again later on the
    /// Hider's timer, which waits while its menu is open.
    func openItem(_ item: AOMMenuShelfItem, section: MenuBarSection, requireMenuID: Bool = false) {
        guard !requireMenuID || item.canOpenIdentifiedMenu else { return }
        MenuBarHider.shared.reveal(item, section: section) {
            let retry = requireMenuID ? "Choose Read Icons Again." : "Open the bar and pick it again."
            AOMMenuShelfController.shared.activate(item, retry: retry, requireMenuID: requireMenuID)
        }
    }
}
