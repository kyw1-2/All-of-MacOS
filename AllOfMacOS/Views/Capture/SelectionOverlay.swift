import AOMCore
import AppKit
import SwiftUI

extension NSScreen {
    /// The `CGDirectDisplayID` backing this screen.
    ///
    /// AppKit only exposes it inside `deviceDescription`, and the key is not a
    /// public constant, so the lookup lives here rather than being repeated.
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    /// This screen's frame in global top-left-origin (ScreenCaptureKit) points.
    var sckFrame: CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? frame.height
        return CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
    }

    /// The screens a rect of global top-left points lies on.
    static func touching(_ rect: CGRect) -> [NSScreen] { screens.filter { $0.sckFrame.intersects(rect) } }

    /// What a selection may be moved and sized within: the display it is on, or
    /// all it reaches over. 9.3.1: an arrow key, a drag or a typed size cut one
    /// over two displays down to one of them.
    static func span(under rect: CGRect) -> CGRect? {
        let frames = touching(rect).map(\.sckFrame)
        return frames.isEmpty ? nil : frames.reduce(CGRect.null) { $0.union($1) }
    }
}

/// The dimmed full-screen overlay the user drags a capture rectangle on.
///
/// It covers every display at once with one window per screen, so a selection
/// can start on one display and the crosshair still reads correctly. A single
/// window spanning the union of all screens would be simpler, but macOS will not
/// let a window draw across displays with different backing scales without
/// resampling, which makes the dim layer visibly soft on one of them.
///
/// In All-In-One (`integrated`) mode a finished drag becomes a *pending*
/// selection: it can be moved (drag inside, arrow keys), sized via the W × H
/// fields, and is captured with Return or by choosing a mode (A F W S T O R).
@MainActor
final class SelectionOverlayController {
    private(set) static var activeController: SelectionOverlayController? {
        didSet { KeyTap.set(.selection, takesKeys: activeController != nil) }
    }
    static var isActive: Bool { activeController != nil }
    static func cancelActive() {
        activeController?.finish(nil)
    }

    private var windows: [SelectionWindow] = []
    private let state = SelectionState()
    private var localKeyMonitor: Any?
    var selectedMode: IntegratedCaptureMode { state.captureMode }
    var selectedWindow: WindowHitSnapshot.Identity? { state.confirmedWindow }
    /// 9.4: chosen at the end of the bar in place of what Return does.
    var finish: CaptureFinish? { state.finish }
    var marks: [CaptureMark] { state.marks }
    /// The desktop the selection was made on, with Freeze Screen on.
    var frozen: FrozenDesktop? {
        guard state.showsBackdrop, !state.backdrops.isEmpty else { return nil }
        return FrozenDesktop(displays: NSScreen.screens.compactMap { screen in
            state.backdrops[screen.displayID].map { ($0, screen.sckFrame) }
        }, at: presentedAt)
    }
    private var presentedAt = Date()
    private let completion: (CGRect?) -> Void
    private var didFinish = false
    private var globalKeyMonitor: Any?
    /// The app that was frontmost when the overlay took activation, if any.
    ///
    /// Stored as a pid + bundle id rather than an `NSRunningApplication` so a
    /// terminated app is never kept alive and is not reactivated.
    private var previousFrontmost: SelectionOverlayFocusPolicy.Snapshot?
    private var screensObserver: NSObjectProtocol?
    /// ⇧ is still held from the shortcut (⇧⌘4), not to ask for the magnifier.
    private var shiftIsTheShortcuts = false

    /// 9.4: `picksParts` false where only a whole window will do.
    init(integrated: Bool = false, startInWindowMode: Bool = false,
         scope: SelectionOverlayScope = .areaOrWindow, picksParts: Bool = true,
         completion: @escaping (CGRect?) -> Void) {
        self.completion = completion
        state.offersParts = picksParts && scope.allowsWindow && CaptureSettings.picksParts
        state.integrated = integrated
        state.scope = scope
        if startInWindowMode && scope.allowsWindow {
            state.mode = .window
            state.captureMode = .window
        }
    }

    func present() {
        Self.activeController = self
        AOMOverlayActivation.beginCapture()
        // The display query overlaps the user's drag instead of following it.
        ScreenCaptureService.shared.prewarm()
        if state.integrated { TextRecognitionEngine.prewarm() }
        let screens = NSScreen.screens
        guard !screens.isEmpty else { finish(nil); return }

        state.activate = { [weak self] mode in self?.activate(mode) }
        state.commitPending = { [weak self] in self?.commitPending() }
        state.commit = { [weak self] in self?.commit($0) }
        state.activeDisplayID = (NSScreen.underPointer ?? screens[0]).displayID
        state.desktopBounds = screens.map(\.sckFrame).reduce(CGRect.null) { $0.union($1) }
        if CaptureSettings.snapsSelection { state.snapGuides = Self.snapGuides(screens: screens) }

        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            if event.keyCode == 53 {
                MainActor.assumeIsolated {
                    self?.finish(nil)
                }
            }
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .scrollWheel]) { [weak self] event in
            guard let self else { return event }
            return self.handleLocal(event)
        }

        // The frozen desktop is photographed before the dimming goes up. The
        // magnifier's picture may come after it (9.2), without the overlay.
        presentedAt = Date()
        if CaptureSettings.freezeScreen {
            state.showsBackdrop = true
            state.backdrops = Self.freezeBackdrops(for: screens)
        }

        for (index, screen) in screens.enumerated() {
            let window = SelectionWindow(screen: screen, state: state)
            window.onCommit = { [weak self] rect in self?.finish(rect) }
            window.onCancel = { [weak self] in self?.finish(nil) }
            windows.append(window)
            window.present(initiallyActive: index == 0)
        }
        // Remember who owned the keyboard before the overlay takes it, so a
        // cancelled selection can hand it back. Captured before `activate`.
        previousFrontmost = SelectionOverlayFocusPolicy.frontmostOtherApp()
        // 7.43.1: the panel is key before AOM activates, so the activation
        // has a key window of its own and doesn't make the main window key.
        // 8.19: the nonactivating panel takes the keys (Esc, arrows, the
        // size fields) without activating AOM, as the launcher has since
        // 7.53 and as the capture apps studied do; activating raised AOM's
        // main window over the screen being captured. The old activation
        // stays behind a setting (`AOMCaptureActivatesApp`) for a Mac where
        // the crosshair or the keys don't reach an inactive overlay.
        windows.first?.makeKey()
        if SelectionOverlayFocusPolicy.activatesApp {
            AOMOverlayActivation.activateForOverlay()
            windows.first?.makeKey()
        }
        if CaptureSettings.showsMagnifier { loadMagnifierBackdrops() }
        // 9.3.1: with ⌘ let go before ⇧, the magnifier flashed up at half the
        // captures, and each display was photographed for it.
        shiftIsTheShortcuts = NSEvent.modifierFlags.contains(.shift)
        let arranged = Self.arrangement()
        screensObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.screensChanged(from: arranged) }
            }
        CaptureCoordinator.textLog.info("selection overlay presented")
    }

    /// 9.3.1: the overlay is drawn for the displays there were. One that came,
    /// went or changed its size left dimmed windows in the wrong places and a
    /// selection measured on the old ones.
    private func screensChanged(from arranged: [String]) {
        // The Dock and the menu bar are told the same way; they move nothing.
        guard !didFinish, Self.arrangement() != arranged else { return }
        finish(nil)
        GestureHUD.shared.show(title: "Capture Cancelled", detail: "The displays changed. Start the capture again.", kind: .failure)
    }

    private static func arrangement() -> [String] {
        NSScreen.screens.map { "\($0.displayID) \($0.frame) \($0.backingScaleFactor)" }
    }

    /// Displays whose picture for the magnifier was asked for.
    private var askedBackdrops = Set<CGDirectDisplayID>()

    /// What the magnifier enlarges: each display as it is under the overlay.
    /// 9.2: also when ⇧ alone brings the magnifier; it showed a black square
    /// then, because only the setting had a picture taken.
    private func loadMagnifierBackdrops() {
        let own = Set(windows.map { CGWindowID($0.windowNumber) })
        for display in NSScreen.screens.map(\.displayID) where state.backdrops[display] == nil && askedBackdrops.insert(display).inserted {
            Task { @MainActor [weak self] in
                let picture = try? await ScreenCaptureService.shared.displayPicture(display, excludingWindowIDs: own)
                guard let self, !self.didFinish, let picture else { return }
                self.state.backdrops[display] = picture
            }
        }
    }

    /// Edges of other apps' visible windows plus every display frame.
    private static func snapGuides(screens: [NSScreen]) -> SelectionGeometry.SnapGuides {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let windows = info.compactMap { window -> CGRect? in
            // 6.8: AOM's own normal windows snap too (its overlays are not layer 0).
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  (window[kCGWindowOwnerPID as String] as? pid_t) != nil,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  rect.width >= 50, rect.height >= 50 else { return nil }
            return rect
        }
        return SelectionGeometry.SnapGuides(rects: windows + screens.map(\.sckFrame))
    }

    private func handleLocal(_ event: NSEvent) -> NSEvent? {
        if event.type == .scrollWheel {
            guard state.picksParts, event.window is SelectionWindow else { return event }
            state.scrollParts(event.scrollingDeltaY, isPrecise: event.hasPreciseScrollingDeltas, isStart: event.phase == .began)
            return nil
        }
        if event.type == .flagsChanged {
            state.commandDown = event.modifierFlags.contains(.command)
            let shift = event.modifierFlags.contains(.shift)
            if !shift { shiftIsTheShortcuts = false }
            state.shiftDown = shift && !shiftIsTheShortcuts
            if state.shiftDown { loadMagnifierBackdrops() }
            state.optionDown = event.modifierFlags.contains(.option)
            return event
        }
        // The inline ratio list owns arrows / Return / Esc while it is open.
        if state.ratioMenuOpen, !(NSApp.keyWindow?.firstResponder is NSText) {
            switch event.keyCode {
            case 53: state.ratioMenuOpen = false; return nil
            case 125: state.moveRatioHighlight(by: 1); return nil
            case 126: state.moveRatioHighlight(by: -1); return nil
            case 36, 76: state.chooseHighlightedRatio(); return nil
            default: break
            }
        }
        // The mark in the hand goes first, then the selection.
        if event.keyCode == 53, state.markKind != nil { state.markKind = nil; return nil }
        if event.keyCode == 53 { finish(nil); return nil }
        // Typing into the W × H fields must not switch modes.
        if NSApp.keyWindow?.firstResponder is NSText { return event }
        guard !state.isDragging else { return event }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control])
        // ⌘R opens the aspect-ratio list (Space/Return are taken by the overlay).
        if state.integrated, modifiers == .command, AOMKeyLetter.of(event) == "r" {
            state.toggleRatioMenu()
            return nil
        }
        if state.canBeMarked, modifiers == .command {
            let letter = AOMKeyLetter.of(event)
            if letter == "z" { _ = state.marks.popLast(); return nil }
            if let chosen = CaptureFinish.forKey(letter) { commit(chosen); return nil }
        }
        guard modifiers.isEmpty else { return event }
        if state.canBeMarked, let kind = CaptureMark.Kind.forKey(event.charactersIgnoringModifiers ?? "") {
            state.markKind = state.markKind == kind ? nil : kind
            return nil
        }

        if event.keyCode == 49 { // Space: window ↔ area, only when supported
            if let next = state.scope.spaceTarget(from: state.captureMode) { activate(next) }
            return nil
        }
        // ⇥: a part of a window; again: the whole window. In All-In-One it
        // otherwise goes through the size fields.
        if event.keyCode == 48, state.offersParts, state.captureMode == .window || !state.integrated {
            pickParts(!state.picksParts)
            return nil
        }
        if state.picksParts, event.keyCode == 126 || event.keyCode == 125 {
            state.moveParts(by: event.keyCode == 126 ? 1 : -1)
            return nil
        }
        if state.integrated {
            if let mode = IntegratedCaptureMode.forKey(AOMKeyLetter.of(event)) {
                activate(mode)
                return nil
            }
            if event.keyCode == 36 || event.keyCode == 76 { // Return / Enter
                commitPending()
                return nil
            }
            if let pending = state.pendingRect,
               let moved = AllInOneSelection.nudged(pending, keyCode: event.keyCode,
                                                    large: event.modifierFlags.contains(.shift),
                                                    within: NSScreen.span(under: pending) ?? pending) {
                state.pendingRect = moved
                return nil
            }
        }
        return event
    }

    /// Mode buttons and single-letter keys share this path. With a pending
    /// selection an area-based mode captures immediately (CleanShot AIO).
    private func pickParts(_ picks: Bool) {
        guard picks else { state.picksParts = false; return }
        guard WindowPartReader.isAllowed else {
            GestureHUD.shared.show(title: "Parts need Accessibility", detail: "Allow AOM in System Settings › Privacy & Security", icon: "hand.raised")
            return
        }
        if state.partReader == nil {
            let reader = WindowPartReader()
            reader.found = { [weak state] window, steps in state?.show(steps, of: window) }
            state.partReader = reader
        }
        state.captureMode = .window
        state.pendingRect = nil
        state.mode = .window
        state.picksParts = true
    }

    private func activate(_ mode: IntegratedCaptureMode) {
        state.picksParts = false
        switch mode {
        case .fullscreen:
            guard let screen = NSScreen.underPointer ?? NSScreen.screens.first else { return }
            state.captureMode = .fullscreen
            finish(screen.sckFrame)
        case .window:
            guard state.scope.allowsWindow else { return }
            state.captureMode = .window
            state.mode = .window
            state.pendingRect = nil
        default:
            state.captureMode = mode
            state.mode = .area
            if let pending = state.pendingRect { finish(pending) }
        }
    }

    /// Copy, Save, Annotate or Pin: a picture of the area, whatever the bar was set to.
    private func commit(_ chosen: CaptureFinish) {
        guard state.pendingRect != nil else { return }
        state.finish = chosen
        state.captureMode = .area
        commitPending()
    }

    private func commitPending() {
        guard let pending = state.pendingRect else { return }
        if state.captureMode == .window || state.captureMode == .fullscreen { state.captureMode = .area }
        finish(pending)
    }

    private func finish(_ rect: CGRect?) {
        guard !didFinish else { return }
        didFinish = true
        if let monitor = localKeyMonitor { NSEvent.removeMonitor(monitor); localKeyMonitor = nil }
        if let monitor = globalKeyMonitor {
            NSEvent.removeMonitor(monitor)
            globalKeyMonitor = nil
        }
        if let screensObserver { NotificationCenter.default.removeObserver(screensObserver) }
        screensObserver = nil
        if Self.activeController === self {
            Self.activeController = nil
        }
        state.activate = nil
        state.commitPending = nil
        state.commit = nil
        state.partReader?.stop()
        state.partReader = nil
        NSCursor.arrow.set()
        // Tear the overlays down before handing the rect back: the capture that
        // follows must not photograph the selection UI itself.
        let toClose = windows
        windows = []
        for window in toClose { window.orderOut(nil) }
        if rect == nil {
            // Hand activation back to the app the overlay took it from. This
            // runs after the windows are ordered out so the previous app is not
            // asked to become active while a screen-saver-level panel still
            // covers it. It is a no-op when the user has since switched apps.
            restorePreviousFrontmostIfNeeded()
            // Cancellation does not start a capture. Notify immediately instead
            // of leaving Escape waiting on an already-busy main queue.
            completion(nil)
        } else {
            // 7.43.1: after the capture, the app it was taken over gets the
            // keyboard back unless AOM showed a window of its own for it (the
            // editor, a save panel). Kept in front, AOM handed the typing to a
            // main window hidden behind that app.
            let previous = previousFrontmost
            previousFrontmost = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.returnFocusDelay) {
                guard Self.returnsFocusAfterCapture(
                    keyWindowIsAOMs: AOMOverlayActivation.keyWindow.map { $0 !== AOMOverlayActivation.mainWindow } ?? false) else { return }
                SelectionOverlayFocusPolicy.restore(previous)
            }
            // A successful capture requires one runloop turn for the selection
            // windows to disappear before ScreenCaptureKit reads any pixels.
            DispatchQueue.main.async { [completion] in
                completion(rect)
            }
        }
    }

    /// 7.43.1: how long after a capture AOM waits to see whether it opened a
    /// window of its own before handing the keyboard back.
    static let returnFocusDelay: TimeInterval = 0.3

    /// Pure: after a capture the previous app gets the keyboard back unless an
    /// AOM window (other than the main window) is key.
    static func returnsFocusAfterCapture(keyWindowIsAOMs: Bool) -> Bool { !keyWindowIsAOMs }

    /// Reactivates the app the overlay took activation from, if it is still the
    /// right thing to do. Consumes the snapshot so it runs at most once.
    private func restorePreviousFrontmostIfNeeded() {
        let previous = previousFrontmost
        previousFrontmost = nil
        SelectionOverlayFocusPolicy.restore(previous)
    }

    /// A still image of each display, used as the overlay's backdrop.
    ///
    /// This runs before the dim windows exist, so the image contains the desktop
    /// and not the overlay. A failure here degrades to a live backdrop rather
    /// than blocking the capture.
    ///
    /// 9.2: all displays at once. One after the other, each more display kept
    /// the overlay waiting.
    private static func freezeBackdrops(for screens: [NSScreen]) -> [CGDirectDisplayID: CGImage] {
        let displays = screens.map(\.displayID), result = AOMLocked<[CGDirectDisplayID: CGImage]>([:])
        DispatchQueue.concurrentPerform(iterations: displays.count) { index in
            guard let image = CGDisplayCreateImage(displays[index]) else { return }
            result.withValue { $0[displays[index]] = image }
        }
        return result.value
    }
}

/// The live side, shared by the selection overlay and the screen ruler
/// (7.60, Oracle function review E049).
extension SelectionOverlayFocusPolicy {
    /// The app in front now; nil when it is AOM, so nothing is handed back.
    static func frontmostOtherApp() -> Snapshot? {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        return Snapshot(processIdentifier: front.processIdentifier, bundleIdentifier: front.bundleIdentifier)
    }

    /// Reactivates the app an overlay took the keyboard from, if that is still
    /// right. The exact process first; another instance of the same bundle only
    /// if it has quit; never a terminated one.
    static func restore(_ previous: Snapshot?) {
        guard let previous else { return }
        let current = NSWorkspace.shared.frontmostApplication.map {
            Snapshot(processIdentifier: $0.processIdentifier, bundleIdentifier: $0.bundleIdentifier)
        }
        guard shouldRestore(previous: previous, current: current,
                            ownProcessIdentifier: ProcessInfo.processInfo.processIdentifier) else { return }
        let app = NSRunningApplication(processIdentifier: previous.processIdentifier)
            ?? previous.bundleIdentifier.flatMap {
                NSRunningApplication.runningApplications(withBundleIdentifier: $0).first { !$0.isTerminated }
            }
        guard let app, !app.isTerminated else { return }
        _ = app.activate(options: [])
    }
}

/// Pure decision logic for returning keyboard focus after a cancelled
/// selection. Kept free of AppKit objects so it can be unit-tested
/// deterministically; the controller supplies the live snapshots.
enum SelectionOverlayFocusPolicy {
    /// 8.19: off by default; on brings back the activation at capture start.
    static let activatesAppKey = "AOMCaptureActivatesApp"
    static var activatesApp: Bool { UserDefaults.standard.bool(forKey: activatesAppKey) }

    /// A frontmost application, identified by process and bundle.
    struct Snapshot: Equatable {
        let processIdentifier: pid_t
        let bundleIdentifier: String?
    }

    /// Whether a cancelled overlay should reactivate `previous`.
    ///
    /// Restore only when the overlay actually took activation from another app,
    /// the user has not switched away in the meantime (AOM is still frontmost),
    /// and we are not already back on the previous app — the last case would be
    /// a duplicate activation.
    static func shouldRestore(previous: Snapshot?, current: Snapshot?,
                              ownProcessIdentifier: pid_t) -> Bool {
        guard let previous else { return false }
        guard previous.processIdentifier != ownProcessIdentifier else { return false }
        guard let current else { return false }
        return current.processIdentifier == ownProcessIdentifier
    }
}

/// Pure helpers for the All-In-One selection, kept AppKit-free for tests.
enum AllInOneSelection {
    /// Arrow-key nudge (1 pt, 10 pt with Shift), clamped inside `bounds`.
    /// Returns nil for keys that are not arrows.
    static func nudged(_ rect: CGRect, keyCode: UInt16, large: Bool, within bounds: CGRect) -> CGRect? {
        let step: CGFloat = large ? 10 : 1
        var moved = rect
        switch keyCode {
        case 123: moved.origin.x -= step   // ←
        case 124: moved.origin.x += step   // →
        case 125: moved.origin.y += step   // ↓ (top-left origin)
        case 126: moved.origin.y -= step   // ↑
        default: return nil
        }
        return clamped(moved, within: bounds)
    }

    /// Keeps the rectangle's size where possible and its origin inside `bounds`.
    static func clamped(_ rect: CGRect, within bounds: CGRect) -> CGRect {
        guard bounds.width > 0, bounds.height > 0 else { return rect }
        let width = min(max(1, rect.width), bounds.width)
        let height = min(max(1, rect.height), bounds.height)
        let x = min(max(bounds.minX, rect.minX), bounds.maxX - width)
        let y = min(max(bounds.minY, rect.minY), bounds.maxY - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// Applies W × H pixel values typed into the toolbar, anchored at the origin.
    static func resized(_ rect: CGRect, pixelWidth: Int?, pixelHeight: Int?,
                        scale: CGFloat, within bounds: CGRect) -> CGRect {
        let s = max(1, scale)
        var result = rect
        if let pixelWidth, pixelWidth > 0 { result.size.width = CGFloat(pixelWidth) / s }
        if let pixelHeight, pixelHeight > 0 { result.size.height = CGFloat(pixelHeight) / s }
        return clamped(result, within: bounds)
    }
}

/// One display's worth of selection overlay.
private final class SelectionWindow: NSPanel {
    var onCommit: ((CGRect) -> Void)?
    var onCancel: (() -> Void)?

    /// Named `hostScreen` rather than `screen` because `NSPanel` already has a
    /// `screen` property that means something else.
    private let hostScreen: NSScreen
    private let state: SelectionState

    init(screen: NSScreen, state: SelectionState) {
        self.state = state
        self.hostScreen = screen
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        // Presenting over a full-screen app or a game is the common case for a
        // screenshot, so this must not be suppressed by app activation rules.
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        setAccessibilityLabel("Capture selection")

        let view = SelectionView(state: state, screen: hostScreen,
                                 onCommit: { [weak self] rect in self?.onCommit?(rect) },
                                 onCancel: { [weak self] in self?.onCancel?() },
                                 onPointer: { [weak self] in self?.takeKeysUnderPointer() })
        contentView = FirstMouseHostingView(rootView: view)
    }

    /// 9.0: while another app is in front macOS draws only the cursor that
    /// AOM's key window asks for (seen on macOS 27 with two overlays side by
    /// side: a crosshair over the key one, an arrow over the other). So the
    /// display under the pointer has the keys, unless a size is being typed.
    private func takeKeysUnderPointer() {
        guard !isKeyWindow, !(NSApp.keyWindow?.firstResponder is NSText) else { return }
        makeKey()
    }

    /// The overlay appears over another app without activating AOM. The very
    /// first press must start the drag instead of only focusing the panel.
    private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    // The overlay is a tool, not a document window: it must be able to take key
    // focus to receive Escape and arrow keys.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            onCancel?()
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }

    func present(initiallyActive: Bool) {
        setFrame(hostScreen.frame, display: true)
        orderFrontRegardless()
    }
}

/// All-In-One toolbar modes, in CleanShot's order with its single-letter keys.
enum IntegratedCaptureMode: String, CaseIterable {
    case area = "Area"
    case fullscreen = "Fullscreen"
    case window = "Window"
    case scrolling = "Scrolling"
    case timer = "Self-Timer"
    case text = "Text"
    case recording = "Record"

    var icon: String { aomIconMetadata.icon }

    private var aomIconMetadata: (icon: String, title: String, keyLabel: String) {
        switch self {
        case .area: return ("viewfinder", "Capture Area", "A")
        case .fullscreen: return ("display", "Capture Full Screen", "F")
        case .window: return ("macwindow", "Capture Window", "Space/W")
        case .scrolling: return ("arrow.up.and.down.text.horizontal", "Scrolling Capture", "S")
        case .timer: return ("timer", "Self-Timer", "T")
        case .text: return ("text.viewfinder", "Capture Text", "O")
        case .recording: return ("record.circle", "Record Screen", "R")
        }
    }

    var title: String { aomIconMetadata.title }

    var keyLabel: String { aomIconMetadata.keyLabel }

    /// Tooltip text, e.g. "Capture Window (Space/W)".
    var tooltip: String { "\(title) (\(keyLabel))" }

    static func forKey(_ characters: String) -> IntegratedCaptureMode? {
        switch characters.lowercased() {
        case "a": return .area
        case "f": return .fullscreen
        case "w": return .window
        case "s": return .scrolling
        case "t": return .timer
        case "o": return .text
        case "r": return .recording
        default: return nil
        }
    }

}

/// CleanShot X style selection modes: drag rectangle area or press Space to select a window.
enum SelectionOverlayMode {
    case area
    case window
}

/// Tools that keep reading a fixed region cannot follow a window.
/// Keep their keyboard routing and instructions in sync.
enum SelectionOverlayScope {
    case areaOrWindow, scrollingArea, textTriggerRegion

    var allowsWindow: Bool { self == .areaOrWindow }
    var areaInstruction: String {
        switch self {
        case .areaOrWindow: return "Drag to select capture area."
        case .scrollingArea: return "Drag to select the scrolling area."
        case .textTriggerRegion: return "Drag to select a fixed region to watch for text."
        }
    }
    var areaShortcuts: String {
        allowsWindow ? "Space to select a window · \(CaptureSettings.picksParts ? "⇥ for one part of it · " : "")Esc to cancel" : "Esc to cancel"
    }

    func spaceTarget(from mode: IntegratedCaptureMode) -> IntegratedCaptureMode? {
        guard allowsWindow else { return nil }
        return mode == .window ? .area : .window
    }
}

struct WindowCandidate {
    let localRect: CGRect
    let appName: String
    let title: String
}

/// Shared drag state for all overlay windows.
final class SelectionState: ObservableObject {
    @Published var captureMode: IntegratedCaptureMode = .area
    var integrated = false
    var scope: SelectionOverlayScope = .areaOrWindow
    /// Each display's picture: the frozen desktop, shown under the selection,
    /// or only what the magnifier enlarges.
    @Published var backdrops: [CGDirectDisplayID: CGImage] = [:]
    var showsBackdrop = false
    @Published var mode: SelectionOverlayMode = .area
    @Published var hoveredWindow: WindowHitSnapshot.Candidate?
    var confirmedWindow: WindowHitSnapshot.Identity?
    /// 9.4: ⇥ may pick a part of a window, and does.
    var offersParts = false
    @Published var picksParts = false { didSet { if !picksParts { part = nil } } }
    @Published var part: WindowPartReader.Found?
    var partReader: WindowPartReader?
    private var partScroll: CGFloat = 0
    @Published var anchor: CGPoint?
    @Published var current: CGPoint?
    @Published var isDragging = false
    /// All-In-One: a finished drag awaiting a mode / Return (global SCK points).
    @Published var pendingRect: CGRect?
    @Published var commandDown = false
    @Published var shiftDown = false
    @Published var optionDown = false
    /// All-In-One aspect-ratio lock, remembered across sessions.
    @Published var aspectRatio: SelectionAspectRatio = SelectionAspectRatioStore.load()
    /// The inline ratio list under the toolbar (an NSMenu would open below the
    /// screen-saver-level overlay, so the list is drawn in the overlay itself).
    @Published var ratioMenuOpen = false
    @Published var ratioHighlight = 0
    /// Set while a pending-selection handle is being dragged.
    @Published var activeHandle: SelectionHandle?
    /// The display whose window shows the All-In-One toolbar.
    @Published var activeDisplayID: CGDirectDisplayID = 0
    var activate: ((IntegratedCaptureMode) -> Void)?
    var commitPending: (() -> Void)?
    /// 9.4: one of the four at the end of the bar.
    var commit: ((CaptureFinish) -> Void)?
    var finish: CaptureFinish?
    /// Drawn on the selection; `markKind` is the one a drag draws now.
    @Published var marks: [CaptureMark] = []
    @Published var markKind: CaptureMark.Kind?
    @Published var markInHand: CaptureMark?
    var canBeMarked: Bool { integrated && pendingRect != nil }
    /// Union of every display, in global top-left points.
    var desktopBounds: CGRect = .infinite
    /// Window and display edges an area selection snaps to (empty = off).
    var snapGuides = SelectionGeometry.SnapGuides()

    /// The parts under the pointer, with the one picked before when it is among them.
    func show(_ steps: [CGRect], of window: WindowHitSnapshot.Candidate) {
        guard picksParts, hoveredWindow?.identity == window.identity else { return }
        let before = part?.window == window.identity ? part?.frame : nil
        let found = WindowPartReader.Found(window: window.identity, steps: steps, index: WindowParts.kept(before, in: steps))
        if part != found { part = found }
    }

    func moveParts(by steps: Int) {
        guard var changed = part else { return }
        changed.index = WindowParts.moved(changed.index, by: steps, of: changed.steps.count)
        if changed != part { part = changed }
    }

    /// Up for a larger part: a notch of a wheel or a short way on a trackpad.
    func scrollParts(_ delta: CGFloat, isPrecise: Bool, isStart: Bool) {
        if isStart || partScroll * delta < 0 { partScroll = 0 }
        partScroll += delta
        let notch: CGFloat = isPrecise ? 28 : 0.5
        guard abs(partScroll) >= notch else { return }
        moveParts(by: partScroll > 0 ? 1 : -1)
        partScroll = 0
    }

    /// Snapping applies to free-form drags only: never with a ratio lock, from
    /// the centre (⌥) or while ⌃ is held.
    func snapping(_ point: CGPoint) -> CGPoint {
        guard aspectRatio.value == nil, !optionDown,
              !NSEvent.modifierFlags.contains(.control) else { return point }
        return SelectionGeometry.snapped(point, to: snapGuides)
    }

    /// Freeform, presets, then the custom entry (current custom ratio or 16:9 seed).
    var ratioChoices: [SelectionAspectRatio] { [.freeform] + SelectionAspectRatio.presets }

    /// The rectangle the user has drawn so far, normalized so a drag in any
    /// direction produces a positive-size rect. The ratio lock and ⌥ (from
    /// centre) apply while dragging.
    var rect: CGRect? {
        guard let anchor, let current else { return nil }
        return SelectionGeometry.dragRect(anchor: anchor, current: current, ratio: aspectRatio.value,
                                          fromCenter: optionDown, bounds: desktopBounds)
    }

    func toggleRatioMenu() {
        ratioMenuOpen.toggle()
        if ratioMenuOpen {
            ratioHighlight = ratioChoices.firstIndex(of: aspectRatio) ?? ratioChoices.count
        }
    }

    func moveRatioHighlight(by delta: Int) {
        // The last row (index == choices.count) is "Custom…".
        ratioHighlight = min(max(0, ratioHighlight + delta), ratioChoices.count)
    }

    func chooseHighlightedRatio() {
        if ratioHighlight < ratioChoices.count {
            choose(ratio: ratioChoices[ratioHighlight])
        } else {
            showsCustomRatio = true
        }
    }

    @Published var showsCustomRatio = false

    /// Locks the ratio, remembers it, and reshapes a pending selection.
    func choose(ratio: SelectionAspectRatio) {
        aspectRatio = ratio
        SelectionAspectRatioStore.save(ratio)
        ratioMenuOpen = false
        showsCustomRatio = false
        if let pending = pendingRect {
            pendingRect = SelectionGeometry.applying(ratio: ratio.value, to: pending,
                                                     within: NSScreen.span(under: pending) ?? desktopBounds)
        }
    }
}
