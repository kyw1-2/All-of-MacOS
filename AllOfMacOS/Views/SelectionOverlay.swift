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

private struct WindowCandidate {
    let localRect: CGRect
    let appName: String
    let title: String
}

/// Shared drag state for all overlay windows.
private final class SelectionState: ObservableObject {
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

/// Draws the dim layer, the live selection rectangle, its dimensions, and the
/// crosshair guides, plus CleanShot X-style window highlight when Space is pressed.
private struct SelectionView: View {
    @ObservedObject var state: SelectionState
    let screen: NSScreen
    let onCommit: (CGRect) -> Void
    let onCancel: () -> Void
    let onPointer: () -> Void

    /// Tracks the pointer for the crosshair, magnifier, and window detection.
    @State private var pointer: CGPoint = .zero
    /// 8.0.2: the windows under the overlay, refreshed at most twice a second.
    @State private var windowSnapshot: WindowHitSnapshot?
    @State private var pointerInside = false
    /// Set when a drag started inside the pending selection (move, not redraw).
    @State private var moveOrigin: CGRect?
    /// The pending selection when a handle drag started.
    @State private var resizeOrigin: CGRect?

    private var selectionRect: CGRect? { state.rect.map { localRect(for: $0) } }
    private var pendingLocal: CGRect? {
        guard let pending = state.pendingRect, pending.intersects(screen.sckFrame) else { return nil }
        return localRect(for: pending)
    }
    private var hoveredTarget: WindowCandidate? {
        guard let target = state.hoveredWindow else { return nil }
        let frame = state.part.flatMap { $0.window == target.identity ? $0.frame : nil } ?? target.frame
        return WindowCandidate(localRect: localRect(for: frame), appName: target.appName, title: target.title)
    }
    /// Less than the whole window is picked.
    private var showsPart: Bool { state.part.map { !$0.isWindow } ?? false }
    private var showsToolbar: Bool { state.integrated && state.activeDisplayID == screen.displayID }
    private var showsCrosshair: Bool {
        state.mode == .area && !state.isDragging && pendingLocal == nil && pointerInside
            && CaptureSettings.crosshairMode.showsCrosshair(commandPressed: state.commandDown)
    }
    private var showsMagnifier: Bool {
        state.mode == .area && pointerInside && moveOrigin == nil
            && (CaptureSettings.showsMagnifier || state.shiftDown)
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .top) {
                canvas(size: geometry.size)

                // Controls sit above the gesture layer so clicks and typing in
                // the toolbar never start a new selection.
                if showsToolbar {
                    let position = toolbarPosition(in: geometry.size)
                    AllInOneToolbar(state: state, screen: screen, opensUpward: position.y > geometry.size.height / 2,
                                    onCancel: onCancel)
                        .fixedSize()
                        .position(position)
                } else if !state.integrated {
                    instructionBadge
                }
            }
        }
    }

    private func canvas(size: CGSize) -> some View {
            ZStack(alignment: .top) {
                backdropLayer(size: size)
                dimLayer(size: size)

                // CleanShot X: Window selection highlight when Space is pressed
                if state.mode == .window, let target = hoveredTarget {
                    windowHighlight(target: target)
                }

                // Area drag selection / All-In-One pending selection
                if state.mode == .area, let rect = activeRect {
                    border(rect: rect, showsHandles: state.integrated && !(state.isDragging && moveOrigin == nil)
                                                     && pendingLocal != nil)
                }
                if state.mode == .area, let rect = pendingLocal, !state.marks.isEmpty || state.markInHand != nil {
                    CaptureMarksView(marks: state.marks + [state.markInHand].compactMap { $0 }, origin: screen.sckFrame.origin, clip: rect)
                }
                if state.mode == .area, state.isDragging, moveOrigin == nil, let rect = selectionRect {
                    dimensionLabel(rect: rect)
                }
                if state.mode == .area, state.activeHandle != nil, let rect = pendingLocal {
                    dimensionLabel(rect: rect)
                }

                // Crosshairs & cursor UI
                if showsCrosshair {
                    crosshair(size: size)
                } else if state.mode == .window && pointerInside {
                    windowCursor(size: size)
                }

                if showsMagnifier, let backdrop = state.backdrops[screen.displayID] {
                    MagnifierView(image: backdrop, pointer: pointer, screen: screen)
                        .position(magnifierPosition(in: size))
                        .allowsHitTesting(false)
                }
            }
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
            .gesture(state.mode == .area ? dragGesture : nil)
            .onTapGesture(coordinateSpace: .local) { point in
                if state.mode == .window { confirmWindowUnderPointer(localPoint: point) }
            }
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    pointer = point
                    pointerInside = true
                    onPointer()
                    if state.activeDisplayID != screen.displayID, state.pendingRect == nil {
                        state.activeDisplayID = screen.displayID
                    }
                    if state.mode == .window {
                        detectWindowUnderPointer(localPoint: point)
                    } else {
                        updateCursor(at: point)
                    }
                case .ended:
                    pointerInside = false
                }
            }
            .onChange(of: [state.mode == .window, state.picksParts]) { _, _ in
                // 9.3.1: a mode chosen with a handle in hand takes the drag
                // away before it ends; the next one went on with it.
                if state.mode == .window { moveOrigin = nil; resizeOrigin = nil; state.activeHandle = nil }
                let mouse = NSEvent.mouseLocation
                if state.mode == .window, NSMouseInRect(mouse, screen.frame, false) {
                    let point = CGPoint(x: mouse.x - screen.frame.minX, y: screen.frame.maxY - mouse.y)
                    detectWindowUnderPointer(localPoint: point)
                }
            }
    }

    /// The rectangle currently drawn: the live drag, else the pending selection.
    private var activeRect: CGRect? {
        if state.isDragging, moveOrigin == nil, let rect = selectionRect { return rect }
        return pendingLocal
    }

    // MARK: - Layers

    @ViewBuilder
    private func backdropLayer(size: CGSize) -> some View {
        if state.showsBackdrop, let backdrop = state.backdrops[screen.displayID] {
            Image(decorative: backdrop, scale: screen.backingScaleFactor)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: size.width, height: size.height)
                .clipped()
                .ignoresSafeArea()
        }
    }

    private func dimLayer(size: CGSize) -> some View {
        Group {
            if state.mode == .area, let rect = activeRect {
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: size))
                    path.addRect(rect)
                }
                .fill(Color.black.opacity(0.38), style: FillStyle(eoFill: true))
            } else if state.mode == .window, let target = hoveredTarget {
                // Cut out the hovered window from the dimming layer
                let radius = showsPart ? 2 : AOMRadius.control
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: size))
                    path.addRoundedRect(in: target.localRect, cornerSize: CGSize(width: radius, height: radius),
                                        style: .continuous)
                }
                .fill(Color.black.opacity(0.42), style: FillStyle(eoFill: true))
            } else {
                Color.black.opacity(0.32)
                    .ignoresSafeArea()
            }
        }
        .allowsHitTesting(false)
    }

    // MARK: - CleanShot X Window Selection UI

    @ViewBuilder
    private func windowHighlight(target: WindowCandidate) -> some View {
        // A part is captured to its edge, so its frame doesn't cover it.
        let radius = showsPart ? 2 : AOMRadius.well
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Color.accentColor.opacity(showsPart ? 0.08 : 0.18))
                .frame(width: target.localRect.width, height: target.localRect.height)
                .position(x: target.localRect.midX, y: target.localRect.midY)

            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .stroke(Color.accentColor, lineWidth: 2.5)
                .frame(width: target.localRect.width, height: target.localRect.height)
                .position(x: target.localRect.midX, y: target.localRect.midY)

            // Window Information Pill (App Name, Window Title, Dimensions)
            HStack(spacing: 6) {
                Image(systemName: showsPart ? "cursorarrow.and.square.on.square.dashed" : "macwindow")
                    .aomText(.system(.callout, weight: .semibold), Color.accentColor)

                Text(target.appName)
                    .aomText(.system(.callout, weight: .bold), .white)

                if !target.title.isEmpty, !showsPart {
                    Text(target.title)
                        .font(.system(.callout, weight: .medium))
                        .lineLimit(1)
                        .foregroundStyle(.white.opacity(0.9))
                }

                windowDimensions(target.localRect.size)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.black.opacity(0.85), in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.25), lineWidth: 0.8))
            .shadow(color: .black.opacity(0.4), radius: 6, y: 2)
            .position(
                x: target.localRect.midX,
                y: max(30, target.localRect.minY - 18)
            )
        }
        .allowsHitTesting(false)
    }

    private func windowDimensions(_ size: CGSize) -> some View {
        // The overlay's global-to-local transform translates only: the
        // displayed window dimensions remain in ScreenCaptureKit points.
        let width: Int = Int(size.width)
        let height: Int = Int(size.height)
        let label: LocalizedStringKey = "\(width) × \(height)"
        return Text(label)
            .font(.system(.subheadline, design: .rounded, weight: .semibold).monospacedDigit())
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(Color.white.opacity(0.2), in: Capsule())
            .foregroundStyle(.white)
    }

    private func windowCursor(size: CGSize) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "camera.fill")
                .font(.system(.body, weight: .bold))
            Text("Click to capture")
                .font(.system(.callout, weight: .semibold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.accentColor, in: Capsule())
        .shadow(color: Color.black.opacity(0.4), radius: 4, y: 2)
        .position(x: min(pointer.x + 65, size.width - 70), y: min(pointer.y + 24, size.height - 20))
        .allowsHitTesting(false)
    }

    private func border(rect: CGRect, showsHandles: Bool) -> some View {
        ZStack {
            Rectangle()
                .stroke(Color.white, lineWidth: 1.5)
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
                .shadow(color: Color.black.opacity(0.5), radius: 2, x: 0, y: 1)

            if showsHandles {
                // Eight resize handles (corners + edge midpoints) on the pending
                // All-In-One selection. Hit testing lives in the canvas gesture
                // (`SelectionHandle.hit`) so a handle drag never starts a new area.
                ForEach(SelectionHandle.allCases, id: \.self) { handle in
                    let point = handle.position(in: rect)
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(Color.white)
                        .overlay(RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .strokeBorder(Color.black.opacity(0.35), lineWidth: 0.5))
                        .frame(width: handle.isCorner ? 9 : 8, height: handle.isCorner ? 9 : 8)
                        .scaleEffect(state.activeHandle == handle ? 1.3 : 1)
                        .shadow(color: Color.black.opacity(0.6), radius: 1)
                        .position(point)
                        .accessibilityLabel(handle.accessibilityName)
                        .accessibilityHint("Drag to resize. Shift keeps the ratio, Option resizes from the center.")
                }
            } else {
                // Corner marks while a new area is being dragged.
                ForEach([-1.0, 1.0], id: \.self) { hX in
                    ForEach([-1.0, 1.0], id: \.self) { hY in
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(Color.white)
                            .frame(width: 6, height: 6)
                            .shadow(color: Color.black.opacity(0.6), radius: 1)
                            .position(
                                x: rect.midX + hX * (rect.width / 2),
                                y: rect.midY + hY * (rect.height / 2)
                            )
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }

    private var instructionBadge: some View {
        HStack(spacing: 7) {
            if state.mode == .window {
                Image(systemName: "camera.fill")
                    .aomText(.system(.callout, weight: .semibold), Color.accentColor)
                Text(state.picksParts ? "Click a part to capture it." : "Click a window to capture it.")
                    .font(.system(.body, weight: .semibold))
                Text(state.picksParts ? "Scroll for larger or smaller · ⇥ for the window · Esc to cancel"
                     : state.offersParts ? "⇥ for one part of it · Space for area · Esc to cancel" : "Space for area · Esc to cancel")
                    .aomText(.system(.callout), .white.opacity(0.85))
            } else {
                Image(systemName: "viewfinder")
                    .aomText(.system(.callout, weight: .semibold), Color.accentColor)
                Text(state.scope.areaInstruction)
                    .font(.system(.body, weight: .semibold))
                Text(state.scope.areaShortcuts)
                    .aomText(.system(.callout), .white.opacity(0.85))
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
        .environment(\.colorScheme, .dark)
        .overlay(RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous).stroke(Color.white.opacity(0.25), lineWidth: 0.5))
        .shadow(color: Color.black.opacity(0.35), radius: 10, y: 3)
        .padding(.top, 24)
        .allowsHitTesting(false)
    }

    /// W × H readout that follows the cursor while dragging.
    private func dimensionLabel(rect: CGRect) -> some View {
        let pixels = pixelSize(for: rect)
        return Text("\(Int(pixels.width)) × \(Int(pixels.height))")
            .font(.system(.callout, design: .rounded, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.black.opacity(0.78), in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous).stroke(Color.white.opacity(0.2), lineWidth: 0.5))
            .position(cursorLabelPosition())
            .allowsHitTesting(false)
    }

    private func crosshair(size: CGSize) -> some View {
        ZStack {
            Path { path in
                path.move(to: CGPoint(x: pointer.x, y: 0))
                path.addLine(to: CGPoint(x: pointer.x, y: size.height))
                path.move(to: CGPoint(x: 0, y: pointer.y))
                path.addLine(to: CGPoint(x: size.width, y: pointer.y))
            }
            .stroke(Color.white.opacity(0.5), lineWidth: 0.5)

            // A small coordinate readout beside the cursor
            Text("\(Int((pointer.x * screen.backingScaleFactor).rounded())), \(Int((pointer.y * screen.backingScaleFactor).rounded()))")
                .font(.system(.subheadline, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
                // 9.3.1: on the pointer's other side near the edges, where it
                // was cut off.
                .position(x: pointer.x + 92 > size.width ? pointer.x - 52 : pointer.x + 52,
                          y: pointer.y + 28 > size.height ? pointer.y - 16 : pointer.y + 16)
        }
        .allowsHitTesting(false)
    }

    // MARK: - Interaction

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if state.ratioMenuOpen { state.ratioMenuOpen = false }
                if draws(value) { return }
                if state.anchor == nil && moveOrigin == nil && resizeOrigin == nil {
                    if state.integrated, let pending = state.pendingRect,
                       let handle = SelectionHandle.hit(value.startLocation, in: localRect(for: pending)) {
                        // A handle on the pending selection resizes it.
                        resizeOrigin = pending
                        state.activeHandle = handle
                    } else if state.integrated, let pending = state.pendingRect,
                       localRect(for: pending).contains(value.startLocation) {
                        // In All-In-One, dragging inside the pending selection moves it.
                        moveOrigin = pending
                        NSCursor.closedHand.set()
                    } else {
                        // Another area: its marks are its own.
                        if !state.marks.isEmpty { state.marks = [] }
                        state.anchor = state.snapping(globalRect(for: CGRect(origin: value.startLocation, size: .zero)).origin)
                    }
                }
                if let origin = resizeOrigin, let handle = state.activeHandle {
                    let flags = NSEvent.modifierFlags
                    // A ratio lock always applies; ⇧ keeps the current ratio otherwise.
                    let ratio = state.aspectRatio.value
                        ?? (flags.contains(.shift) && origin.height > 0 ? origin.width / origin.height : nil)
                    let point = globalRect(for: CGRect(origin: value.location, size: .zero)).origin
                    state.pendingRect = SelectionGeometry.resize(origin, handle: handle, to: point, ratio: ratio,
                                                                 fromCenter: flags.contains(.option),
                                                                 bounds: clampBounds(for: origin))
                    pointer = value.location
                    handle.cursor.set()
                    return
                }
                if let origin = moveOrigin {
                    let moved = origin.offsetBy(dx: value.translation.width, dy: value.translation.height)
                    state.pendingRect = AllInOneSelection.clamped(moved, within: clampBounds(for: origin))
                    return
                }
                let mouse = NSEvent.mouseLocation
                // 9.2: told when they change; each one told draws the overlay
                // of every display.
                let option = NSEvent.modifierFlags.contains(.option)
                if state.optionDown != option { state.optionDown = option }
                let point = state.snapping(CGPoint(x: mouse.x, y: (NSScreen.screens.first?.frame.height ?? 0) - mouse.y))
                if state.current != point { state.current = point }
                if !state.isDragging { state.isDragging = true }
                pointer = value.location
            }
            .onEnded { _ in
                if let mark = state.markInHand {
                    state.markInHand = nil
                    if mark.isDrawn { state.marks.append(mark) }
                    return
                }
                if resizeOrigin != nil {
                    resizeOrigin = nil
                    state.activeHandle = nil
                    return
                }
                if moveOrigin != nil {
                    moveOrigin = nil
                    NSCursor.openHand.set()
                    return
                }
                let committed = state.rect
                state.isDragging = false
                state.anchor = nil
                state.current = nil
                guard let rect = committed, rect.width >= 2, rect.height >= 2 else { return }
                if state.integrated {
                    // CleanShot AIO keeps the area; a mode or Return captures it.
                    state.pendingRect = rect
                    state.activeDisplayID = screen.displayID
                } else {
                    onCommit(rect)
                }
            }
    }

    /// With 1, 2 or 3 a drag inside the selection draws in place of moving it.
    private func draws(_ value: DragGesture.Value) -> Bool {
        let point = globalRect(for: CGRect(origin: value.location, size: .zero)).origin
        if state.markInHand != nil {
            state.markInHand?.end = point
            pointer = value.location
            return true
        }
        guard state.anchor == nil, moveOrigin == nil, resizeOrigin == nil, state.canBeMarked, let kind = state.markKind,
              let pending = state.pendingRect, localRect(for: pending).contains(value.startLocation) else { return false }
        state.markInHand = CaptureMark(kind: kind, start: globalRect(for: CGRect(origin: value.startLocation, size: .zero)).origin, end: point)
        return true
    }

    /// Moving and resizing stay on the display(s) the selection already occupies.
    private func clampBounds(for rect: CGRect) -> CGRect {
        NSScreen.span(under: rect) ?? screen.sckFrame
    }

    /// Resize / move / crosshair cursor for the pointer over the pending selection.
    private func updateCursor(at point: CGPoint) {
        guard state.integrated, state.mode == .area, !state.isDragging, state.activeHandle == nil,
              moveOrigin == nil else { return }
        guard let pending = pendingLocal else { return }
        if state.markKind != nil, pending.contains(point) {
            NSCursor.crosshair.set()
        } else if let handle = SelectionHandle.hit(point, in: pending) {
            handle.cursor.set()
        } else if pending.contains(point) {
            NSCursor.openHand.set()
        } else {
            NSCursor.crosshair.set()
        }
    }

    // MARK: - Window Detection (CleanShot X style)

    private func detectWindowUnderPointer(localPoint: CGPoint) {
        let global = globalRect(for: CGRect(origin: localPoint, size: .zero)).origin
        let now = ProcessInfo.processInfo.systemUptime
        if windowSnapshot.map({ !$0.isFresh(at: now) }) ?? true {
            // A failed query clears the highlight, and still observes the
            // hover rate limit instead of retrying on every pointer event.
            windowSnapshot = WindowHitSnapshot.current(at: now) ?? .init(candidates: [], takenAt: now)
        }
        updateHoveredWindow(windowSnapshot?.hit(global))
        if state.picksParts, let window = state.hoveredWindow { state.partReader?.ask(window, at: global) }
    }

    private func confirmWindowUnderPointer(localPoint: CGPoint) {
        let shown = state.hoveredWindow
        let global = globalRect(for: CGRect(origin: localPoint, size: .zero)).origin
        let now = ProcessInfo.processInfo.systemUptime
        let fresh = WindowHitSnapshot.current(at: now) ?? .init(candidates: [], takenAt: now)
        windowSnapshot = fresh
        let hit = fresh.hit(global)
        updateHoveredWindow(hit)
        // If another window replaced the highlight, show it without acting.
        // A new click is required for that different target.
        guard let selected = WindowHitSnapshot.confirmed(shown, freshlyHit: hit) else { return }
        if let part = state.part, part.window == selected.identity, !part.isWindow {
            // From here on it is an area like one that was drawn.
            state.picksParts = false
            state.captureMode = .area
            state.mode = .area
            if state.integrated {
                state.pendingRect = part.frame
                state.activeDisplayID = screen.displayID
            } else {
                onCommit(part.frame)
            }
            return
        }
        state.confirmedWindow = selected.identity
        onCommit(selected.frame)
    }

    private func updateHoveredWindow(_ hit: WindowHitSnapshot.Candidate?) {
        if state.part != nil, state.part?.window != hit?.identity { state.part = nil }
        if state.hoveredWindow != hit { state.hoveredWindow = hit }
    }

    private func localRect(for sck: CGRect) -> CGRect {
        let frame = screen.sckFrame
        return CGRect(x: sck.minX - frame.minX, y: sck.minY - frame.minY, width: sck.width, height: sck.height)
    }

    // MARK: - Geometry

    /// Converts a view-local rect to a global top-left-origin rect in points
    /// matching ScreenCaptureKit / SCDisplay coordinates.
    private func globalRect(for local: CGRect) -> CGRect {
        let frame = screen.sckFrame
        return CGRect(x: frame.minX + local.minX, y: frame.minY + local.minY,
                      width: local.width, height: local.height)
    }

    /// Converts a local rect's size into device pixels.
    private func pixelSize(for rect: CGRect) -> CGSize {
        let scale = NSScreen.touching(globalRect(for: rect)).map(\.backingScaleFactor).max() ?? screen.backingScaleFactor
        return CGSize(width: (rect.width * scale).rounded(), height: (rect.height * scale).rounded())
    }

    private func cursorLabelPosition() -> CGPoint {
        // Bottom-right of the cursor, flipped to stay on screen near the edges.
        let size = screen.frame.size
        let x = pointer.x + 58 > size.width - 8 ? pointer.x - 50 : pointer.x + 50
        let y = pointer.y + 30 > size.height - 8 ? pointer.y - 22 : pointer.y + 26
        return CGPoint(x: x, y: y)
    }

    private func toolbarPosition(in size: CGSize) -> CGPoint {
        // Half the bar: with a selection it also has the marks and the four ends.
        let half = min(state.canBeMarked ? AllInOneToolbar.fullWidth / 2 : 260, size.width / 2)
        let clampX: (CGFloat) -> CGFloat = { min(max($0, half), size.width - half) }
        if let rect = pendingLocal {
            // Below the selection when there is room, else above, else inside.
            if rect.maxY + 72 < size.height { return CGPoint(x: clampX(rect.midX), y: rect.maxY + 40) }
            if rect.minY - 72 > 0 { return CGPoint(x: clampX(rect.midX), y: rect.minY - 40) }
            // 9.3.1: of this display: a selection that goes on below it took
            // the toolbar off the screen.
            return CGPoint(x: clampX(rect.midX), y: min(rect.maxY, size.height) - 48)
        }
        return CGPoint(x: size.width / 2, y: size.height - 120)
    }

    private func magnifierPosition(in size: CGSize) -> CGPoint {
        // Keep the loupe away from the edges it would otherwise hang off.
        let x = pointer.x + 200 > size.width ? pointer.x - 100 : pointer.x + 100
        let y = pointer.y + 200 > size.height ? pointer.y - 100 : pointer.y + 100
        return CGPoint(x: min(max(x, 80), size.width - 80), y: min(max(y, 90), size.height - 90))
    }
}

/// CleanShot-style All-In-One control bar: seven mode buttons, W × H fields
/// for the pending selection, a hint line and cancel.
private struct AllInOneToolbar: View {
    @ObservedObject var state: SelectionState
    let screen: NSScreen
    var opensUpward = false
    let onCancel: () -> Void
    @State private var widthText = ""
    @State private var heightText = ""
    @FocusState private var focusedField: SizeField?
    private enum SizeField { case width, height }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 2) {
                ForEach(Array(IntegratedCaptureMode.allCases.enumerated()), id: \.element) { index, mode in
                    if index == 1 || index == 3 || index == 6 { separator }
                    modeButton(mode)
                }
                separator
                sizeFields
                ratioButton
                if state.canBeMarked { marksAndEnds }
                separator
                ToolbarIconButton(symbol: "xmark", label: "Cancel", help: "Cancel (Esc)", selected: false,
                                  action: onCancel)
            }
            .padding(6)
            .aomFloatingSurface(.bar, radius: AOMRadius.card, systemGlass: true)
            // Overlaid so opening the list never moves the toolbar itself.
            .overlay(alignment: opensUpward ? .bottomTrailing : .topTrailing) {
                if state.ratioMenuOpen {
                    SelectionRatioList(state: state)
                        .offset(x: -44, y: opensUpward ? -50 : 50)
                }
            }

            Text(hint)
                .aomText(.system(.callout, weight: .medium), .white)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(.black.opacity(0.66), in: Capsule())
                .allowsHitTesting(false)
        }
        .environment(\.colorScheme, .dark)
        .controlSize(.regular)
        .onAppear(perform: syncFields)
        .onChange(of: state.pendingRect) { _, _ in if focusedField == nil { syncFields() } }
    }

    private var hint: String {
        if state.picksParts { return "Click a part to select it. Scroll for larger or smaller, ⇥ for the window." }
        if state.captureMode == .window {
            return "Click a window to capture it. Press Space for area\(state.offersParts ? ", ⇥ for one part of it" : "")."
        }
        if let kind = state.markKind, state.pendingRect != nil {
            return "Drag inside to draw: \(kind.title). ⌘Z takes the last one back, \(kind.rawValue) or Esc puts it away."
        }
        if state.pendingRect != nil {
            return CaptureFinish.words(CaptureSettings.afterCapture) + ". Drag inside to move, handles to resize (⇧ ratio, ⌥ center)."
        }
        switch state.captureMode {
        case .recording: return "Drag to select the area to record."
        case .scrolling: return SelectionOverlayScope.scrollingArea.areaInstruction
        case .text: return "Drag to select the text to recognize."
        case .timer: return "Drag to select capture area. The timer starts after you confirm."
        default: return "Drag to select capture area."
        }
    }

    /// The bar with a selection; measured from its parts, all of a fixed width.
    static let fullWidth: CGFloat = 830

    /// 9.4 (U17): marks to draw right here, then what the picture becomes.
    @ViewBuilder private var marksAndEnds: some View {
        separator
        ForEach(CaptureMark.Kind.allCases) { kind in
            ToolbarIconButton(symbol: kind.symbol, label: "Draw: \(kind.title)", help: "\(kind.title) (\(kind.rawValue))", selected: state.markKind == kind) {
                state.markKind = state.markKind == kind ? nil : kind
            }
        }
        separator
        let usual = CaptureFinish.usual(CaptureSettings.afterCapture)
        ForEach(CaptureFinish.allCases) { end in
            ToolbarIconButton(symbol: end.symbol, label: end.title, help: "\(end.title) (\(end == usual ? "↩ or " : "")⌘\(end.key.uppercased()))",
                              selected: false, mark: end == usual ? "↩" : nil) { state.commit?(end) }
        }
    }

    private var separator: some View {
        Rectangle().fill(Color.white.opacity(0.18)).frame(width: 1, height: 22).padding(.horizontal, 4)
    }

    private func modeButton(_ mode: IntegratedCaptureMode) -> some View {
        ToolbarIconButton(symbol: mode.icon, label: mode.title, help: mode.tooltip,
                          selected: state.captureMode == mode) {
            state.activate?(mode)
        }
    }

    /// The capture's: that of the sharpest display the selection is on.
    private var scale: CGFloat {
        state.pendingRect.flatMap { NSScreen.touching($0).map(\.backingScaleFactor).max() } ?? screen.backingScaleFactor
    }

    private var sizeFields: some View {
        HStack(spacing: 4) {
            TextField("W", text: $widthText)
                .focused($focusedField, equals: .width)
                .accessibilityLabel("Selection width in pixels")
                .help("Width in pixels")
            Text("×").foregroundStyle(.aomGuide)
            TextField("H", text: $heightText)
                .focused($focusedField, equals: .height)
                .accessibilityLabel("Selection height in pixels")
                .help("Height in pixels")
        }
        .textFieldStyle(.roundedBorder)
        .font(.system(.body).monospacedDigit())
        .multilineTextAlignment(.center)
        .frame(width: 136)
        .disabled(state.pendingRect == nil)
        // 9.3.1: and the keys go back to the overlay, so the next Return
        // captures, as the line below says; it set the size over again.
        .onSubmit { applyFields(); focusedField = nil }
        .onChange(of: focusedField) { old, _ in if old != nil { applyFields() } }
    }

    private func syncFields() {
        guard let rect = state.pendingRect else { widthText = ""; heightText = ""; return }
        widthText = "\(Int((rect.width * scale).rounded()))"
        heightText = "\(Int((rect.height * scale).rounded()))"
    }

    /// Ratio lock button beside W × H (CleanShot `OneSizeControl` ratio button).
    private var ratioButton: some View {
        let locked = !state.aspectRatio.isFreeform
        return Button { state.toggleRatioMenu() } label: {
            HStack(spacing: 3) {
                Image(systemName: locked ? "lock.fill" : "aspectratio")
                    .font(.system(.callout, weight: .semibold))
                Text(locked ? state.aspectRatio.title : "Ratio")
                    .font(.system(.callout, weight: .semibold).monospacedDigit())
                Image(systemName: "chevron.down").font(.system(.caption2, weight: .bold))
            }
            .foregroundStyle(locked ? Color.white : Color.primary)
            .padding(.horizontal, 7).frame(height: 26)
            .background(locked ? Color.accentColor : Color.white.opacity(state.ratioMenuOpen ? 0.16 : 0.08),
                        in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.leading, 4)
        .help("Aspect ratio (⌘R): \(state.aspectRatio.menuTitle)")
        .accessibilityLabel("Aspect ratio")
        .accessibilityValue(state.aspectRatio.menuTitle)
        .accessibilityHint("Opens the ratio list. Shortcut Command-R.")
    }

    private func applyFields() {
        guard let rect = state.pendingRect else { return }
        let currentPixels = CGSize(width: (rect.width * scale).rounded(), height: (rect.height * scale).rounded())
        let typedW = Int(widthText.trimmingCharacters(in: .whitespaces)).map { CGFloat($0) }
        let typedH = Int(heightText.trimmingCharacters(in: .whitespaces)).map { CGFloat($0) }
        let size = SelectionGeometry.lockedSize(width: typedW, height: typedH, current: currentPixels,
                                                ratio: state.aspectRatio.value)
        // Looked at and left as it was.
        guard size != currentPixels else { syncFields(); return }
        state.pendingRect = AllInOneSelection.resized(
            rect, pixelWidth: size.width > 0 ? Int(size.width) : nil,
            pixelHeight: size.height > 0 ? Int(size.height) : nil,
            scale: scale, within: NSScreen.span(under: rect) ?? screen.sckFrame)
        syncFields()
    }
}

/// The inline aspect-ratio list (Freeform, presets, Custom…). Rows are buttons;
/// ↑/↓ + Return and Esc work through the overlay's key monitor.
private struct SelectionRatioList: View {
    @ObservedObject var state: SelectionState
    @State private var customWidth = ""
    @State private var customHeight = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(state.ratioChoices.enumerated()), id: \.element) { index, ratio in
                row(title: ratio.title, selected: state.aspectRatio == ratio, highlighted: state.ratioHighlight == index) {
                    state.choose(ratio: ratio)
                }
                if index == 0 { Divider().padding(.vertical, 2) }
            }
            Divider().padding(.vertical, 2)
            row(title: state.aspectRatio.isCustom ? "Custom (\(state.aspectRatio.title))…" : "Custom…",
                selected: state.aspectRatio.isCustom,
                highlighted: state.ratioHighlight == state.ratioChoices.count) {
                state.showsCustomRatio.toggle()
            }
            if state.showsCustomRatio {
                HStack(spacing: 4) {
                    TextField("W", text: $customWidth)
                        .accessibilityLabel("Custom ratio width")
                    Text(":").foregroundStyle(.aomGuide)
                    TextField("H", text: $customHeight)
                        .accessibilityLabel("Custom ratio height")
                    Button("Set") { applyCustom() }
                        .disabled(customRatio == nil)
                        .help("Lock the selection to this custom ratio")
                }
                .textFieldStyle(.roundedBorder)
                .font(.system(.callout).monospacedDigit())
                .frame(width: 168)
                .padding(.horizontal, 6).padding(.vertical, 4)
                .onSubmit(applyCustom)
                .onAppear {
                    let seed = state.aspectRatio.isFreeform ? SelectionAspectRatio(width: 16, height: 9) : state.aspectRatio
                    // 9.3.1: 2.35:1 came back as 2:1.
                    customWidth = SelectionAspectRatio.format(seed.width)
                    customHeight = SelectionAspectRatio.format(seed.height)
                }
            }
        }
        .padding(6)
        .frame(width: 184)
        .aomFloatingSurface(.bar, radius: AOMRadius.card)
        .shadow(color: .black.opacity(0.35), radius: 10, y: 3)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Aspect ratio list")
    }

    private var customRatio: SelectionAspectRatio? {
        guard let w = Double(customWidth.trimmingCharacters(in: .whitespaces)),
              let h = Double(customHeight.trimmingCharacters(in: .whitespaces)) else { return nil }
        return SelectionAspectRatio.custom(width: w, height: h)
    }

    private func applyCustom() {
        guard let ratio = customRatio else { return }
        state.choose(ratio: ratio)
    }

    private func row(title: String, selected: Bool, highlighted: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark").font(.system(.caption2, weight: .bold)).opacity(selected ? 1 : 0)
                Text(title).font(.system(.callout, weight: .medium).monospacedDigit())
                Spacer(minLength: 0)
            }
            .foregroundStyle(highlighted ? Color.white : Color.primary)
            .padding(.horizontal, 6).frame(height: 22)
            .background(highlighted ? Color.accentColor : Color.clear,
                        in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.aomSelected(selected))
    }
}

private struct ToolbarIconButton: View {
    let symbol: String
    let label: String
    let help: String
    let selected: Bool
    /// The key that does it without a choice (↩).
    var mark: String?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                Image(systemName: symbol).font(.system(.title3, weight: .medium))
                if let mark { Text(mark).font(.system(.callout, weight: .semibold)).padding(.leading, 4) }
            }
                .frame(width: mark == nil ? 34 : 50, height: 30)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .background(selected ? Color.accentColor : hovering ? Color.white.opacity(0.12) : .clear,
                            in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(label)
        .accessibilityHint(help)
        .accessibilityAddTraits(.aomSelected(selected))
    }
}

/// Pixel loupe next to the pointer (Show Magnifier setting, or hold Shift).
private struct MagnifierView: View {
    let image: CGImage
    let pointer: CGPoint
    let screen: NSScreen

    private let side: CGFloat = 120
    /// Odd so the centre pixel is well defined.
    private let pixelCount = 15

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                if let crop = croppedPixels {
                    Image(decorative: crop, scale: 1)
                        .resizable()
                        .interpolation(.none)
                        .frame(width: side, height: side)
                } else {
                    Color.black.opacity(0.85)
                }
                // Centre pixel outline marks the exact pixel under the pointer.
                let cell = side / CGFloat(pixelCount)
                Rectangle()
                    .stroke(Color.white, lineWidth: 1)
                    .frame(width: cell, height: cell)
                    .shadow(color: .black.opacity(0.8), radius: 0.5)
            }
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous).stroke(Color.white.opacity(0.35), lineWidth: 1))

            Text("\(Int((pointer.x * screen.backingScaleFactor).rounded())), \(Int((pointer.y * screen.backingScaleFactor).rounded()))")
                .aomText(.system(.subheadline, design: .rounded, weight: .medium).monospacedDigit(), .white)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(.black.opacity(0.8), in: Capsule())
        }
        .padding(4)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
        .accessibilityHidden(true)
    }

    /// `pixelCount × pixelCount` device pixels centred on the pointer, clamped
    /// to the display so the loupe never stretches a partial crop.
    private var croppedPixels: CGImage? {
        let scale = CGFloat(image.width) / max(1, screen.frame.width)
        let count = CGFloat(pixelCount)
        let px = (pointer.x * scale).rounded(.down) - (count - 1) / 2
        let py = (pointer.y * scale).rounded(.down) - (count - 1) / 2
        let x = min(max(0, px), CGFloat(image.width) - count)
        let y = min(max(0, py), CGFloat(image.height) - count)
        return image.cropping(to: CGRect(x: x, y: y, width: count, height: count))
    }
}
