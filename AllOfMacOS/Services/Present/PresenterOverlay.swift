import AOMCore
import AppKit
import Combine
import ScreenCaptureKit

/// 7.28 (DeepSeek roadmap-16 §2.6, Presentify): draw on the live screen,
/// spotlight or highlight the pointer while presenting. One panel per
/// display at the screen-saver level, so it shows over full-screen slides
/// and in a screen share. Drawing takes the mouse; the pointer effects let
/// clicks through. Esc ends everything. Nothing runs until it is used, and
/// the panels and timer go away when nothing is left on screen.
///
/// 7.64 (Ghidra report §2 #9, Presentify): a magnifier lens — the screen
/// under the pointer, twice as large, in a circle the size of the
/// spotlight. ScreenCaptureKit takes one picture at a time, at most 30 a
/// second, with these panels left out so the lens never shows itself.
///
/// 9.2 (re-review 09-8): strokes and effects are layers. An effect that
/// follows the pointer only moves them, and nothing is drawn while the pointer
/// stands still; every display was drawn anew 30 times a second.
@MainActor
final class PresenterOverlay {
    static let shared = PresenterOverlay()
    static let fadeKey = "AOMPresenterFadeSeconds"
    static let fadeChoices: [Double] = [0, 2, 5, 10]
    static let spotlightRadiusKey = "AOMPresenterSpotlightRadius"
    /// 7.29: Spotlight darkens displays without the pointer too (default off).
    static let dimOthersKey = "AOMPresenterSpotlightDimsOthers"
    static let colors: [NSColor] = [.systemRed, .systemYellow, .systemGreen, .systemBlue, .white]

    enum Pointer: String, CaseIterable {
        case none, spotlight, highlight, magnifier
    }
    static let lensZoom: CGFloat = 2

    private(set) var drawing = false
    private(set) var pointer: Pointer = .none
    var whiteboard = false { didSet { views.forEach { $0.showsBoard = whiteboard } } }
    var colorIndex = 0
    var lineWidth: CGFloat = 4

    private var panels: [PresenterPanel] = []
    private var views: [PresenterCanvasView] { panels.compactMap { $0.contentView as? PresenterCanvasView } }
    private var escapeMonitor: Any?
    private var screens: NSObjectProtocol?
    private var space: NSObjectProtocol?
    private var lensWaiting = false
    private var screenUse: AnyCancellable?
    private var inUse = true
    /// While an effect is on: the pointer's moves, and a slow look for those
    /// nobody tells of, over AOM's own windows.
    private var moves: [Any] = []
    private var look: Timer?
    private var lastMouse = CGPoint.zero
    private var fades: Timer?
    private var lensTask: Task<Void, Never>?
    /// The lens's rest between two pictures that were the same.
    private var lensNap: Task<Void, Never>?

    var fadeSeconds: Double {
        let stored = UserDefaults.standard.double(forKey: Self.fadeKey)
        return Self.fadeChoices.contains(stored) ? stored : 0
    }

    var spotlightRadius: CGFloat {
        let stored = UserDefaults.standard.double(forKey: Self.spotlightRadiusKey)
        return CGFloat(stored == 0 ? 140 : min(400, max(60, stored))).rounded()
    }

    var color: NSColor { Self.colors[colorIndex % Self.colors.count] }
    var isActive: Bool { drawing || pointer != .none || views.contains { !$0.strokes.isEmpty } }

    // MARK: Commands

    func toggleDrawing() {
        if drawing { setDrawing(false) } else { setDrawing(true) }
    }

    func setDrawing(_ on: Bool) {
        drawing = on
        ensurePanels()
        for panel in panels { panel.ignoresMouseEvents = !on }
        if on {
            let mouse = NSEvent.mouseLocation
            let target = panel(under: mouse) ?? panels.first
            target?.makeKeyAndOrderFront(nil)
            if let view = target?.contentView { target?.makeFirstResponder(view) }
            GestureHUD.shared.show(title: "Drawing on screen",
                                   detail: "1–5 color · [ ] width · Z undo · Delete clear · W whiteboard · Esc end",
                                   icon: "pencil.tip")
        }
        settle()
    }

    func togglePointer(_ effect: Pointer) {
        if effect == .magnifier, pointer != .magnifier, !ScreenCaptureService.hasPermission {
            GestureHUD.shared.show(title: "Screen Recording Needed",
                                   detail: "The lens reads the screen. Allow All of MacOS in System Settings › Privacy & Security › \(AOMPermission.screenRecording.title), then try again.",
                                   icon: "plus.magnifyingglass")
            return
        }
        pointer = pointer == effect ? .none : effect
        ensurePanels()
        settle()
    }

    // 9.5: the keys that are pressed, at the bottom of the display. They were
    // there for a link alone.

    static let keysTooKey = "AOMPresenterShowsKeys"
    /// Shown by the drawing or the pointer, and gone with them.
    private var broughtKeys = false

    /// `shortcutsOnly` nil: no keys.
    func showKeys(_ shortcutsOnly: Bool?) {
        broughtKeys = false
        KeystrokeOverlay.shared.stop()
        if let shortcutsOnly, !KeystrokeOverlay.shared.start(shortcutsOnly: shortcutsOnly) {
            GestureHUD.shared.show(title: "Keystrokes Not Shown", detail: AOMPermission.accessibility.recoveryHint)
        }
    }

    func toggleKeys() {
        let keys = KeystrokeOverlay.shared
        showKeys(keys.isActive ? nil : keys.shortcutsOnly)
        if keys.isActive {
            AOMExtraNotice.say("Showing Your Keys", keys.shortcutsOnly ? "Shortcuts only" : "Never in a password field", symbol: "keyboard", key: "pressedKeys")
        }
    }

    func clear() {
        views.forEach { $0.removeStrokes() }
        settle()
    }

    func undo() {
        (panel(under: NSEvent.mouseLocation)?.contentView as? PresenterCanvasView)?.removeLastStroke()
        settle()
    }

    /// 9.3.1: `contains` leaves out a display's upper edge, where the pointer
    /// rests at the top: Undo did nothing there, and drawing took the keys on
    /// the display above.
    private func panel(under mouse: CGPoint) -> PresenterPanel? {
        panels.first { NSMouseInRect(mouse, $0.frame, false) }
    }

    /// Esc: drawing, effects and strokes all go.
    func end() {
        drawing = false
        pointer = .none
        whiteboard = false
        views.forEach { $0.removeStrokes() }
        settle()
    }

    // MARK: Panels

    private func ensurePanels() {
        guard panels.isEmpty else { return }
        if screenUse == nil {
            inUse = AOMScreenUse.shared.isInUse
            screenUse = AOMScreenUse.shared.$isInUse.dropFirst().sink { [weak self] active in
                self?.inUse = active
                self?.settle()
            }
        }
        fitPanels()
        // A recording that shows the keys puts them into the movie itself.
        if UserDefaults.standard.bool(forKey: Self.keysTooKey), !KeystrokeOverlay.shared.isActive, !PresetManager.isUIPreview, !PresetManager.isRunningTests,
           !(ScreenRecordingService.shared.isRecording && CaptureSettings.recordingKeystrokeOverlay) {
            broughtKeys = KeystrokeOverlay.shared.start(shortcutsOnly: KeystrokeOverlay.shared.shortcutsOnly)
        }
        if escapeMonitor == nil {
            escapeMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { event in
                guard event.keyCode == 53 else { return }
                MainActor.assumeIsolated { PresenterOverlay.shared.end() }
            }
        }
        if screens == nil {
            space = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification,
                                                                      object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.pointer == .magnifier else { return }
                    self.stopLens()
                    self.settle()
                }
            }
            screens = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                             object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    guard PresenterOverlay.shared.screens != nil else { return }
                    PresenterOverlay.shared.stopLens()
                    PresenterOverlay.shared.fitPanels()
                    PresenterOverlay.shared.settle()
                }
            }
        }
    }

    /// A panel for every display there is now. One connected while presenting
    /// had none until everything was started again (9.2, re-review 09-18).
    private func fitPanels() {
        let screens = NSScreen.screens
        panels.removeAll { panel in
            guard !screens.contains(where: { $0.displayID == panel.displayID }) else { return false }
            panel.orderOut(nil)
            return true
        }
        for screen in screens {
            if let panel = panels.first(where: { $0.displayID == screen.displayID }) {
                if panel.frame != screen.frame { panel.setFrame(screen.frame, display: false) }
            } else {
                panels.append(makePanel(for: screen))
            }
        }
    }

    private func makePanel(for screen: NSScreen) -> PresenterPanel {
        let panel = PresenterPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered, defer: false)
        panel.displayID = screen.displayID
        panel.level = .screenSaver
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.acceptsMouseMovedEvents = true
        panel.ignoresMouseEvents = !drawing
        panel.setAccessibilityLabel("Screen drawing")
        let view = PresenterCanvasView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.owner = self
        view.showsBoard = whiteboard
        panel.contentView = view
        panel.setFrame(screen.frame, display: false)
        panel.orderFrontRegardless()
        return panel
    }

    /// Shows what is on, and closes the panels when nothing is left to show.
    private func settle() {
        runLens()
        guard isActive || whiteboard else { tearDown(); return }
        followPointer(inUse && pointer != .none && !lensWaiting)
        if inUse && !lensWaiting { placeEffect() }
        planFades()
    }

    private func tearDown() {
        screenUse = nil
        if broughtKeys { showKeys(nil) }
        followPointer(false)
        fades?.invalidate(); fades = nil
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = nil
        if let screens { NotificationCenter.default.removeObserver(screens) }
        screens = nil
        if let space { NSWorkspace.shared.notificationCenter.removeObserver(space) }
        space = nil
        panels.forEach { $0.orderOut(nil) }
        panels.removeAll()
    }

    // MARK: The effect around the pointer

    private func followPointer(_ on: Bool) {
        if on, look == nil {
            let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
            let elsewhere = NSEvent.addGlobalMonitorForEvents(matching: mask) { _ in
                MainActor.assumeIsolated { PresenterOverlay.shared.placeEffect() }
            }
            let here = NSEvent.addLocalMonitorForEvents(matching: mask) { event in
                MainActor.assumeIsolated { PresenterOverlay.shared.placeEffect() }
                return event
            }
            moves = [elsewhere, here].compactMap { $0 }
            let look = Timer(timeInterval: 0.1, repeats: true) { _ in
                MainActor.assumeIsolated { PresenterOverlay.shared.placeEffect() }
            }
            look.tolerance = 0.03
            RunLoop.main.add(look, forMode: .common)
            self.look = look
        } else if !on {
            moves.forEach(NSEvent.removeMonitor)
            moves.removeAll()
            look?.invalidate(); look = nil
        }
    }

    private func placeEffect() {
        let mouse = NSEvent.mouseLocation
        if mouse != lastMouse {
            lastMouse = mouse
            lensNap?.cancel()
        }
        let radius = spotlightRadius
        // 7.29 (DeepSeek D10): other displays stay as they are unless
        // "Darken other displays" is on.
        let darkens = pointer == .spotlight && UserDefaults.standard.bool(forKey: Self.dimOthersKey)
        for panel in panels {
            // The pointer's topmost place is the display's upper edge itself.
            let here = NSMouseInRect(mouse, panel.frame, false)
            (panel.contentView as? PresenterCanvasView)?.show(
                pointer, at: here ? CGPoint(x: mouse.x - panel.frame.minX, y: mouse.y - panel.frame.minY) : nil,
                radius: radius, darkens: darkens)
        }
    }

    // MARK: Strokes that fade

    fileprivate func strokeEnded() { settle() }

    /// One timer for the next stroke that starts to fade.
    private func planFades() {
        fades?.invalidate(); fades = nil
        guard let next = views.flatMap(\.strokes).compactMap(\.fadesAt).min() else { return }
        let timer = Timer(timeInterval: max(0.02, next - ProcessInfo.processInfo.systemUptime), repeats: false) { _ in
            MainActor.assumeIsolated { PresenterOverlay.shared.fadeStrokes() }
        }
        RunLoop.main.add(timer, forMode: .common)
        fades = timer
    }

    private func fadeStrokes() {
        let now = ProcessInfo.processInfo.systemUptime
        views.forEach { $0.fadeStrokes(dueAt: now) { PresenterOverlay.shared.settle() } }
        planFades()
    }

    // MARK: The lens

    private func stopLens() {
        lensTask?.cancel(); lensTask = nil
        lensNap?.cancel(); lensNap = nil
        lensWaiting = false
        views.forEach { $0.showInLens(nil) }
    }

    /// Starts or stops reading the screen for the magnifier.
    private func runLens() {
        guard inUse, pointer == .magnifier else { stopLens(); return }
        guard lensTask == nil else { return }
        lensTask = Task {
            var content: SCShareableContent?
            var last: Data?
            var same = 0
            var checkAt = ContinuousClock.now
            while !Task.isCancelled, pointer == .magnifier {
                let started = ContinuousClock.now
                if content == nil || started >= checkAt {
                    guard ScreenCaptureService.hasPermission else {
                        if !lensWaiting {
                            lensWaiting = true
                            followPointer(false)
                            views.forEach { $0.showInLens(nil) }
                            content = nil; last = nil; same = 0
                        }
                        try? await Task.sleep(for: .seconds(2))
                        continue
                    }
                    checkAt = started + .seconds(1)
                    if lensWaiting { lensWaiting = false; followPointer(true); placeEffect() }
                }
                if content == nil { content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) }
                guard !Task.isCancelled else { break }
                var image: CGImage?
                if let current = content { image = try? await lensPicture(current) }
                guard !Task.isCancelled else { break }
                if let image {
                    let pixels = image.dataProvider?.data as Data?
                    same = pixels != nil && pixels == last ? same + 1 : 0
                    last = pixels
                    if same == 0 { views.forEach { $0.showInLens(image) } }
                } else {
                    content = nil   // a display came or went, or the panels aren't listed yet
                    try? await Task.sleep(for: .milliseconds(250))
                }
                try? await Task.sleep(until: started + .milliseconds(33), clock: .continuous)
                // 9.2: the same picture over and over. Five looks a second are
                // enough until it changes or the pointer moves.
                guard same >= 3, !Task.isCancelled else { continue }
                let nap = Task { _ = try? await Task.sleep(for: .milliseconds(170)) }
                lensNap = nap
                await nap.value
            }
        }
    }

    /// The square under the pointer that the lens shows, from the display
    /// it is on; kept inside that display at its edges.
    private func lensPicture(_ content: SCShareableContent) async throws -> CGImage? {
        let mouse = NSEvent.mouseLocation
        let point = CGPoint(x: mouse.x, y: (NSScreen.screens.first?.frame.height ?? 0) - mouse.y)
        let overlay = Set(panels.map { CGWindowID($0.windowNumber) })
        guard let display = content.displays.first(where: { $0.frame.contains(point) }),
              content.windows.contains(where: { overlay.contains($0.windowID) }) else { return nil }
        let frame = display.frame
        let side = min(spotlightRadius * 2 / Self.lensZoom, frame.width, frame.height)
        let config = SCStreamConfiguration()
        config.sourceRect = CGRect(x: min(max(point.x - side / 2, frame.minX), frame.maxX - side) - frame.minX,
                                   y: min(max(point.y - side / 2, frame.minY), frame.maxY - side) - frame.minY,
                                   width: side, height: side)
        let scale = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }?.backingScaleFactor ?? 2
        config.width = Int(side * scale)
        config.height = Int(side * scale)
        config.showsCursor = false
        let filter = SCContentFilter(display: display, excludingWindows: content.windows.filter { overlay.contains($0.windowID) })
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
}

final class PresenterPanel: NSPanel {
    var displayID: CGDirectDisplayID = 0
    override var canBecomeKey: Bool { true }
}

/// One display's strokes and the pointer effect.
final class PresenterCanvasView: NSView {
    struct Stroke {
        let layer: CAShapeLayer
        var path: CGMutablePath
        let start: CGPoint
        /// When a stroke that doesn't stay starts to fade.
        var fadesAt: TimeInterval?
    }

    static let fadeOut: TimeInterval = 0.5
    weak var owner: PresenterOverlay?
    private(set) var strokes: [Stroke] = []
    private var isStroking = false
    private let ink = CALayer()
    private var effect: PresenterEffect?

    var showsBoard = false {
        didSet { DarkScreen.atOnce { layer?.backgroundColor = showsBoard ? CGColor(gray: 0.98, alpha: 0.96) : nil } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(ink)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: The effect

    @MainActor
    func show(_ kind: PresenterOverlay.Pointer, at pointer: CGPoint?, radius: CGFloat, darkens: Bool) {
        if effect?.kind != kind, effect != nil || kind != .none {
            effect?.root.removeFromSuperlayer()
            effect = kind == .none ? nil : PresenterEffect(kind, scale: window?.backingScaleFactor ?? 2)
            if let effect { layer?.addSublayer(effect.root) }
        }
        effect?.place(at: pointer, radius: radius, darkens: darkens, in: bounds)
    }

    @MainActor
    func showInLens(_ image: CGImage?) { effect?.show(image) }

    // MARK: Strokes

    func beginStroke(at point: CGPoint, color: NSColor, width: CGFloat) {
        let layer = CAShapeLayer()
        effectiveAppearance.performAsCurrentDrawingAppearance { layer.strokeColor = color.cgColor }
        layer.fillColor = nil
        layer.lineWidth = width
        layer.lineCap = .round
        layer.lineJoin = .round
        layer.contentsScale = window?.backingScaleFactor ?? 2
        let path = CGMutablePath()
        path.move(to: point)
        path.addLine(to: CGPoint(x: point.x + 0.1, y: point.y))
        strokes.append(Stroke(layer: layer, path: path, start: point))
        isStroking = true
        DarkScreen.atOnce {
            layer.path = path
            ink.addSublayer(layer)
        }
    }

    /// `straight`: Shift, a line from where the stroke began.
    func extendStroke(to point: CGPoint, straight: Bool) {
        guard isStroking, !strokes.isEmpty else { return }
        let last = strokes.count - 1
        if straight {
            strokes[last].path = CGMutablePath()
            strokes[last].path.move(to: strokes[last].start)
        }
        strokes[last].path.addLine(to: point)
        DarkScreen.atOnce { strokes[last].layer.path = strokes[last].path }
    }

    /// `fade`: seconds until it starts to go; 0 lets it stay.
    func endStroke(fade: Double) -> Bool {
        guard isStroking, !strokes.isEmpty else { return false }
        isStroking = false
        if fade > 0 { strokes[strokes.count - 1].fadesAt = ProcessInfo.processInfo.systemUptime + fade }
        return true
    }

    func removeStrokes() {
        isStroking = false
        strokes.forEach { $0.layer.removeFromSuperlayer() }
        strokes.removeAll()
    }

    func removeLastStroke() {
        isStroking = false
        strokes.popLast()?.layer.removeFromSuperlayer()
    }

    /// Core Animation fades them; `gone` comes when they are.
    @MainActor
    func fadeStrokes(dueAt now: TimeInterval, gone: @escaping @MainActor () -> Void) {
        var leaving: [CAShapeLayer] = []
        for index in strokes.indices where strokes[index].fadesAt.map({ $0 <= now + 0.02 }) ?? false {
            strokes[index].fadesAt = nil
            leaving.append(strokes[index].layer)
        }
        guard !leaving.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(Self.fadeOut)
        CATransaction.setCompletionBlock { [weak self] in
            // Core Animation calls back on the thread that committed.
            MainActor.assumeIsolated {
                self?.strokes.removeAll { stroke in leaving.contains { $0 === stroke.layer } }
                leaving.forEach { $0.removeFromSuperlayer() }
                gone()
            }
        }
        leaving.forEach { $0.opacity = 0 }
        CATransaction.commit()
    }

    override func mouseDown(with event: NSEvent) {
        MainActor.assumeIsolated {
            guard let owner, owner.drawing else { return }
            window?.makeKey()
            beginStroke(at: convert(event.locationInWindow, from: nil), color: owner.color, width: owner.lineWidth)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        extendStroke(to: convert(event.locationInWindow, from: nil), straight: event.modifierFlags.contains(.shift))
    }

    override func mouseUp(with event: NSEvent) {
        MainActor.assumeIsolated {
            if let owner, endStroke(fade: owner.fadeSeconds) { owner.strokeEnded() }
        }
    }

    override func keyDown(with event: NSEvent) {
        MainActor.assumeIsolated {
            guard let owner else { return }
            let key = AOMKeyLetter.of(event)
            switch (event.keyCode, key) {
            case (53, _): owner.end()
            case (51, _), (117, _), (_, "c"): owner.clear()
            case (_, "z"): owner.undo()
            case (_, "w"): owner.whiteboard.toggle()
            case (_, "["): owner.lineWidth = max(1, owner.lineWidth - 2)
            case (_, "]"): owner.lineWidth = min(40, owner.lineWidth + 2)
            case (_, let digit) where Int(digit).map({ (1...PresenterOverlay.colors.count).contains($0) }) == true:
                owner.colorIndex = (Int(digit) ?? 1) - 1
            default: break
            }
        }
    }
}

/// What goes with the pointer on one display: a ring, a lens, or a dark screen
/// with a hole. Its layers are only moved.
@MainActor
final class PresenterEffect {
    private struct Place: Equatable {
        let pointer: CGPoint?
        let radius: CGFloat
        let darkens: Bool
        let bounds: CGRect
    }

    static let ring: CGFloat = 56
    let kind: PresenterOverlay.Pointer
    var root: CALayer { dark?.root ?? mark }
    /// The ring or the lens.
    private let mark: CALayer
    private let dark: DarkScreen?
    private var place: Place?

    init(_ kind: PresenterOverlay.Pointer, scale: CGFloat) {
        self.kind = kind
        dark = kind == .spotlight ? DarkScreen(alpha: 0.6, scale: scale) : nil
        if kind == .magnifier {
            mark = CALayer()
            mark.backgroundColor = CGColor(gray: 0, alpha: 1)
            mark.masksToBounds = true
            mark.contentsGravity = .resize
            mark.borderColor = CGColor(gray: 1, alpha: 0.9)
            mark.borderWidth = 3
        } else {
            let ring = CAShapeLayer()
            ring.path = CGPath(ellipseIn: CGRect(x: 0, y: 0, width: Self.ring, height: Self.ring), transform: nil)
            ring.fillColor = NSColor.systemYellow.withAlphaComponent(0.35).cgColor
            ring.strokeColor = NSColor.systemYellow.withAlphaComponent(0.8).cgColor
            ring.lineWidth = 2
            mark = ring
        }
        mark.contentsScale = scale
    }

    /// `pointer`: nil while it is on another display.
    func place(at pointer: CGPoint?, radius: CGFloat, darkens: Bool, in bounds: CGRect) {
        let next = Place(pointer: pointer, radius: radius, darkens: darkens, bounds: bounds)
        guard next != place else { return }
        place = next
        DarkScreen.atOnce {
            root.isHidden = pointer == nil && !darkens
            let reach = kind == .highlight ? Self.ring / 2 : radius
            // Whole points: no seam shows between the dark parts.
            let around = pointer.map {
                CGRect(x: ($0.x - reach).rounded(), y: ($0.y - reach).rounded(), width: reach * 2, height: reach * 2)
            }
            if let dark {
                dark.show(hole: around, radius: reach, in: bounds)
            } else if let around {
                mark.frame = around
                if kind == .magnifier { mark.cornerRadius = reach }
            }
        }
    }

    func show(_ image: CGImage?) {
        guard kind == .magnifier else { return }
        DarkScreen.atOnce { mark.contents = image }
    }
}
