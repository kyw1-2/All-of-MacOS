import AOMCore
import AppKit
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
    var whiteboard = false { didSet { views.forEach { $0.needsDisplay = true } } }
    var colorIndex = 0
    var lineWidth: CGFloat = 4

    private var panels: [PresenterPanel] = []
    private var views: [PresenterCanvasView] { panels.compactMap { $0.contentView as? PresenterCanvasView } }
    private var timer: Timer?
    private var escapeMonitor: Any?
    /// The lens's latest picture of the screen under the pointer.
    fileprivate private(set) var lensImage: CGImage?
    private var lensTask: Task<Void, Never>?

    var fadeSeconds: Double {
        let stored = UserDefaults.standard.double(forKey: Self.fadeKey)
        return Self.fadeChoices.contains(stored) ? stored : 0
    }

    var spotlightRadius: CGFloat {
        let stored = UserDefaults.standard.double(forKey: Self.spotlightRadiusKey)
        return CGFloat(stored == 0 ? 140 : min(400, max(60, stored)))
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
            let target = panels.first { $0.frame.contains(mouse) } ?? panels.first
            target?.makeKeyAndOrderFront(nil)
            if let view = target?.contentView { target?.makeFirstResponder(view) }
            GestureHUD.shared.show(title: "Drawing on screen",
                                   detail: "1–5 color · [ ] width · Z undo · Delete clear · W whiteboard · Esc end",
                                   icon: "pencil.tip")
        }
        settle()
    }

    func togglePointer(_ effect: Pointer) {
        pointer = pointer == effect ? .none : effect
        ensurePanels()
        settle()
    }

    func clear() {
        views.forEach { $0.strokes.removeAll(); $0.needsDisplay = true }
        settle()
    }

    func undo() {
        let mouse = NSEvent.mouseLocation
        let view = panels.first { $0.frame.contains(mouse) }?.contentView as? PresenterCanvasView
        if let view, !view.strokes.isEmpty { view.strokes.removeLast(); view.needsDisplay = true }
        settle()
    }

    /// Esc: drawing, effects and strokes all go.
    func end() {
        drawing = false
        pointer = .none
        whiteboard = false
        views.forEach { $0.strokes.removeAll() }
        settle()
    }

    // MARK: Panels and timer

    private func ensurePanels() {
        guard panels.isEmpty else { return }
        panels = NSScreen.screens.map { screen in
            let panel = PresenterPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                       backing: .buffered, defer: false)
            panel.level = .screenSaver
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.animationBehavior = .none
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel.acceptsMouseMovedEvents = true
            panel.ignoresMouseEvents = true
            panel.setAccessibilityLabel("Screen drawing")
            let view = PresenterCanvasView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.owner = self
            panel.contentView = view
            panel.setFrame(screen.frame, display: false)
            panel.orderFrontRegardless()
            return panel
        }
        if escapeMonitor == nil {
            escapeMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { event in
                guard event.keyCode == 53 else { return }
                MainActor.assumeIsolated { PresenterOverlay.shared.end() }
            }
        }
    }

    /// Starts or stops the frame timer, and closes the panels when nothing
    /// is left to show.
    private func settle() {
        runLens()
        views.forEach { $0.needsDisplay = true }
        let needsFrames = pointer != .none || (fadeSeconds > 0 && views.contains { !$0.strokes.isEmpty })
        if needsFrames, timer == nil {
            let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { _ in
                MainActor.assumeIsolated { PresenterOverlay.shared.tick() }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else if !needsFrames {
            timer?.invalidate(); timer = nil
        }
        if !isActive && !whiteboard { tearDown() }
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        let fade = fadeSeconds
        var changed = false
        for view in views {
            if fade > 0 {
                let before = view.strokes.count
                view.strokes.removeAll { stroke in
                    guard let ended = stroke.endedAt else { return false }
                    return now - ended > fade + PresenterCanvasView.fadeOut
                }
                if view.strokes.count != before { changed = true }
            }
            view.needsDisplay = true
        }
        if changed || pointer == .none { settle() }
    }

    /// Starts or stops reading the screen for the magnifier.
    private func runLens() {
        guard pointer == .magnifier else {
            lensTask?.cancel(); lensTask = nil; lensImage = nil
            return
        }
        guard lensTask == nil else { return }
        guard ScreenCaptureService.hasPermission else {
            pointer = .none
            GestureHUD.shared.show(title: "Screen Recording Needed",
                                   detail: "The lens reads the screen. Allow All of MacOS in System Settings › Privacy & Security › \(AOMPermission.screenRecording.title), then try again.",
                                   icon: "plus.magnifyingglass")
            return
        }
        lensTask = Task {
            var content: SCShareableContent?
            while !Task.isCancelled, pointer == .magnifier {
                let started = ContinuousClock.now
                if content == nil { content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) }
                var image: CGImage?
                if let current = content { image = try? await lensPicture(current) }
                guard !Task.isCancelled else { break }
                if let image {
                    lensImage = image
                } else {
                    content = nil   // a display came or went, or the panels aren't listed yet
                    try? await Task.sleep(for: .milliseconds(250))
                }
                try? await Task.sleep(until: started + .milliseconds(33), clock: .continuous)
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
        let scale = NSScreen.screens.first { $0.frame.contains(mouse) }?.backingScaleFactor ?? 2
        config.width = Int(side * scale)
        config.height = Int(side * scale)
        config.showsCursor = false
        let filter = SCContentFilter(display: display, excludingWindows: content.windows.filter { overlay.contains($0.windowID) })
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    private func tearDown() {
        timer?.invalidate(); timer = nil
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = nil
        panels.forEach { $0.orderOut(nil) }
        panels.removeAll()
    }

    fileprivate func strokeEnded() { settle() }
}

final class PresenterPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// One display's strokes and the pointer effect, drawn in AppKit.
final class PresenterCanvasView: NSView {
    struct Stroke {
        var points: [CGPoint]
        var color: NSColor
        var width: CGFloat
        var endedAt: TimeInterval?
    }

    static let fadeOut: TimeInterval = 0.5
    weak var owner: PresenterOverlay?
    var strokes: [Stroke] = []

    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        bounds.fill()
        MainActor.assumeIsolated {
            guard let owner else { return }
            if owner.whiteboard {
                NSColor(white: 0.98, alpha: 0.96).setFill()
                bounds.fill()
            }
            let now = ProcessInfo.processInfo.systemUptime
            let fade = owner.fadeSeconds
            for stroke in strokes {
                var alpha: CGFloat = 1
                if fade > 0, let ended = stroke.endedAt, now - ended > fade {
                    alpha = CGFloat(max(0, 1 - (now - ended - fade) / Self.fadeOut))
                }
                Self.path(stroke).stroke(color: stroke.color.withAlphaComponent(alpha), width: stroke.width)
            }
            drawPointer(owner.pointer, radius: owner.spotlightRadius)
        }
    }

    private func drawPointer(_ pointer: PresenterOverlay.Pointer, radius: CGFloat) {
        guard pointer != .none, let window else { return }
        let mouse = NSEvent.mouseLocation
        let local = CGPoint(x: mouse.x - window.frame.minX, y: mouse.y - window.frame.minY)
        let here = bounds.contains(local)
        switch pointer {
        case .spotlight:
            // 7.29 (DeepSeek D10): other displays stay as they are unless
            // "Darken other displays" is on.
            guard here || UserDefaults.standard.object(forKey: PresenterOverlay.dimOthersKey) as? Bool ?? false else { return }
            let path = NSBezierPath(rect: bounds)
            if here {
                path.append(NSBezierPath(ovalIn: NSRect(x: local.x - radius, y: local.y - radius, width: radius * 2, height: radius * 2)))
                path.windingRule = .evenOdd
            }
            NSColor.black.withAlphaComponent(0.6).setFill()
            path.fill()
        case .highlight:
            guard here else { return }
            let ring = NSRect(x: local.x - 28, y: local.y - 28, width: 56, height: 56)
            NSColor.systemYellow.withAlphaComponent(0.35).setFill()
            NSBezierPath(ovalIn: ring).fill()
            NSColor.systemYellow.withAlphaComponent(0.8).setStroke()
            let outline = NSBezierPath(ovalIn: ring)
            outline.lineWidth = 2
            outline.stroke()
        case .magnifier:
            guard here else { return }
            let lens = NSRect(x: local.x - radius, y: local.y - radius, width: radius * 2, height: radius * 2)
            let circle = NSBezierPath(ovalIn: lens)
            NSGraphicsContext.saveGraphicsState()
            circle.addClip()
            NSColor.black.setFill()
            lens.fill()
            if let image = owner?.lensImage { NSGraphicsContext.current?.cgContext.draw(image, in: lens) }
            NSGraphicsContext.restoreGraphicsState()
            NSColor.white.withAlphaComponent(0.9).setStroke()
            circle.lineWidth = 3
            circle.stroke()
        case .none:
            break
        }
    }

    static func path(_ stroke: Stroke) -> NSBezierPath {
        let path = NSBezierPath()
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        guard let first = stroke.points.first else { return path }
        path.move(to: first)
        if stroke.points.count == 1 {
            path.line(to: CGPoint(x: first.x + 0.1, y: first.y))
        } else {
            for point in stroke.points.dropFirst() { path.line(to: point) }
        }
        return path
    }

    override func mouseDown(with event: NSEvent) {
        MainActor.assumeIsolated {
            guard let owner, owner.drawing else { return }
            window?.makeKey()
            strokes.append(Stroke(points: [convert(event.locationInWindow, from: nil)], color: owner.color,
                                  width: owner.lineWidth, endedAt: nil))
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard !strokes.isEmpty, strokes[strokes.count - 1].endedAt == nil else { return }
        let point = convert(event.locationInWindow, from: nil)
        // Shift: a straight line from where the stroke began.
        if event.modifierFlags.contains(.shift), let first = strokes[strokes.count - 1].points.first {
            strokes[strokes.count - 1].points = [first, point]
        } else {
            strokes[strokes.count - 1].points.append(point)
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard !strokes.isEmpty, strokes[strokes.count - 1].endedAt == nil else { return }
        strokes[strokes.count - 1].endedAt = ProcessInfo.processInfo.systemUptime
        MainActor.assumeIsolated { owner?.strokeEnded() }
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        MainActor.assumeIsolated {
            guard let owner else { return }
            let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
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

private extension NSBezierPath {
    func stroke(color: NSColor, width: CGFloat) {
        lineWidth = width
        color.setStroke()
        stroke()
    }
}
