import AOMCore
import AppKit

extension WindowGeometry {
    /// Frame for Move / Resize Window (BTT's "Custom Move/Resize").
    ///
    /// Offsets are measured inward from the anchored edge: with a right anchor,
    /// `x` is the gap to the display's right edge; with a center anchor, positive
    /// `x` moves right of center. Width/height of nil keep the window's current
    /// size. The result is clamped to stay inside `visible`.
    static func customFrame(current: CGRect, visible: CGRect, unit: String, anchor: String,
                            x: Double, y: Double, width: Double?, height: Double?) -> CGRect? {
        guard [x, y].allSatisfy({ $0.isFinite }), (width ?? 1).isFinite, (height ?? 1).isFinite,
              visible.width > 0, visible.height > 0,
              ActionParameterValidation.anchors.contains(anchor), ["percent", "pixels"].contains(unit) else { return nil }
        let percent = unit == "percent"
        func length(_ value: Double, of whole: CGFloat) -> CGFloat { percent ? whole * CGFloat(value) / 100 : CGFloat(value) }
        let w = width.map { length($0, of: visible.width) } ?? current.width
        let h = height.map { length($0, of: visible.height) } ?? current.height
        guard w > 0, h > 0 else { return nil }
        let size = CGSize(width: min(w, visible.width), height: min(h, visible.height))
        let ox = length(x, of: visible.width), oy = length(y, of: visible.height)

        let horizontal: String, vertical: String
        switch anchor {
        case "topLeft": (horizontal, vertical) = ("left", "top")
        case "top": (horizontal, vertical) = ("center", "top")
        case "topRight": (horizontal, vertical) = ("right", "top")
        case "left": (horizontal, vertical) = ("left", "center")
        case "right": (horizontal, vertical) = ("right", "center")
        case "bottomLeft": (horizontal, vertical) = ("left", "bottom")
        case "bottom": (horizontal, vertical) = ("center", "bottom")
        case "bottomRight": (horizontal, vertical) = ("right", "bottom")
        default: (horizontal, vertical) = ("center", "center")
        }
        let originX: CGFloat
        switch horizontal {
        case "left": originX = visible.minX + ox
        case "right": originX = visible.maxX - ox - size.width
        default: originX = visible.midX + ox - size.width / 2
        }
        let originY: CGFloat
        switch vertical {
        case "top": originY = visible.minY + oy
        case "bottom": originY = visible.maxY - oy - size.height
        default: originY = visible.midY + oy - size.height / 2
        }
        return CGRect(x: min(max(originX, visible.minX), visible.maxX - size.width),
                      y: min(max(originY, visible.minY), visible.maxY - size.height),
                      width: size.width, height: size.height)
    }

    static func topHalf(of visible: CGRect) -> CGRect {
        CGRect(x: visible.minX, y: visible.minY, width: visible.width, height: visible.height / 2)
    }
    static func bottomHalf(of visible: CGRect) -> CGRect {
        CGRect(x: visible.minX, y: visible.midY, width: visible.width, height: visible.height / 2)
    }
}

/// Frame math for "window follows the pointer". Coordinates are top-left (AX/CG).
enum WindowDragMath {
    static let minimumSize = CGSize(width: 120, height: 80)

    static func moved(start: CGRect, pointerStart: CGPoint, pointer: CGPoint) -> CGRect {
        CGRect(x: start.minX + (pointer.x - pointerStart.x), y: start.minY + (pointer.y - pointerStart.y),
               width: start.width, height: start.height)
    }

    /// The pointer drags the nearest edge on each axis: grabbing the right half
    /// moves the right edge, the left half the left edge, likewise top/bottom.
    static func resized(start: CGRect, pointerStart: CGPoint, pointer: CGPoint) -> CGRect {
        let dx = pointer.x - pointerStart.x, dy = pointer.y - pointerStart.y
        var frame = start
        if pointerStart.x >= start.midX {
            frame.size.width = max(minimumSize.width, start.width + dx)
        } else {
            let width = max(minimumSize.width, start.width - dx)
            frame.origin.x = start.maxX - width; frame.size.width = width
        }
        if pointerStart.y >= start.midY {
            frame.size.height = max(minimumSize.height, start.height + dy)
        } else {
            let height = max(minimumSize.height, start.height - dy)
            frame.origin.y = start.maxY - height; frame.size.height = height
        }
        return frame
    }

    enum Mode: Equatable { case moving, resizing }
    enum Outcome: Equatable { case start(Mode), stop, none }

    /// What Start / Stop / Toggle should do given what is running now.
    static func outcome(active: Mode?, requested: Mode, verb: String) -> Outcome {
        switch (verb, active) {
        case ("start", _): return .start(requested)
        case ("stop", let current): return current == requested ? .stop : .none
        default: return active == requested ? .stop : .start(requested) // toggle
        }
    }

    static func verb(for type: ActionType) -> (verb: String, mode: Mode)? {
        switch type {
        case .startMovingWindow: return ("start", .moving)
        case .stopMovingWindow: return ("stop", .moving)
        case .toggleMovingWindow: return ("toggle", .moving)
        case .startResizingWindow: return ("start", .resizing)
        case .stopResizingWindow: return ("stop", .resizing)
        case .toggleResizingWindow: return ("toggle", .resizing)
        default: return nil
        }
    }
}

/// Sends a window to its newest place only, on a queue of its own (9.2,
/// re-review 09-14): an app that is slow to answer misses the places in between
/// and doesn't hold up the main thread.
final class WindowPlaceSender: @unchecked Sendable {
    private let queue = DispatchQueue(label: "aom.window-follows-pointer", qos: .userInteractive)
    private let state = AOMLocked((next: CGRect?.none, isSending: false))
    private let put: (CGRect) -> Void

    init(put: @escaping (CGRect) -> Void) { self.put = put }

    func send(_ frame: CGRect) {
        let starts = state.withValue { state -> Bool in
            state.next = frame
            defer { state.isSending = true }
            return !state.isSending
        }
        guard starts else { return }
        // Kept until the last place is sent: that is where the window stays.
        queue.async { [self] in
            while let frame = takeNext() { put(frame) }
        }
    }

    private func takeNext() -> CGRect? {
        state.withValue { state in
            defer { state.next = nil }
            if state.next == nil { state.isSending = false }
            return state.next
        }
    }
}

/// Moves or resizes the window under the pointer by following the pointer,
/// until stopped, until a mouse button is pressed (which commits the placement),
/// or until the safety timeout. Looks at ~60 Hz on the main run loop, and does
/// something only when the pointer moved; it needs only Accessibility, not an
/// event tap.
final class WindowDragController {
    static let shared = WindowDragController()
    private(set) var mode: WindowDragMath.Mode?
    private var timer: Timer?
    private var pid: pid_t = 0
    private var sender: WindowPlaceSender?
    private var startFrame = CGRect.zero
    private var pointerStart = CGPoint.zero
    private var pointer = CGPoint.zero
    private var deadline = Date.distantFuture
    func perform(_ type: ActionType, timeout: Double?, target: WindowManager.Target?) -> Bool {
        guard let (verb, requested) = WindowDragMath.verb(for: type) else { return false }
        switch WindowDragMath.outcome(active: mode, requested: requested, verb: verb) {
        case .start(let mode): return start(mode, timeout: timeout ?? 60, target: target)
        case .stop: stop(); return true
        case .none: return true
        }
    }

    private func pointerLocation() -> CGPoint {
        let location = NSEvent.mouseLocation
        return CGPoint(x: location.x, y: AOMScreenCoords.primaryHeight - location.y)
    }

    private func start(_ newMode: WindowDragMath.Mode, timeout: Double, target explicit: WindowManager.Target?) -> Bool {
        stop()
        guard timeout.isFinite, (1...600).contains(timeout),
              let window = WindowManager.shared.captureTarget(atMousePoint: NSEvent.mouseLocation) ?? explicit,
              let frame = WindowManager.shared.frame(of: window, within: WindowManager.patience) else { return false }
        // 7.27: an answer limit; an app that stopped responding was waited for
        // 6 s at each step. A quarter of a second since the steps wait off main.
        AXUIElementSetMessagingTimeout(window.window, 0.25)
        pid = window.pid; startFrame = frame; pointerStart = pointerLocation(); pointer = pointerStart
        sender = WindowPlaceSender { Self.put(window.window, at: $0, from: frame, resizes: newMode == .resizing) }
        mode = newMode; deadline = Date().addingTimeInterval(timeout)
        let wasPressed = NSEvent.pressedMouseButtons != 0
        var sawRelease = !wasPressed
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            guard let self else { return }
            let pressed = NSEvent.pressedMouseButtons != 0
            if !pressed { sawRelease = true }
            // A fresh click commits the placement; a button already down when we started does not.
            if pressed && sawRelease || Date() >= self.deadline { self.stop(); return }
            self.step()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        return true
    }

    private func step() {
        guard let sender, let mode else { return }
        let now = pointerLocation()
        guard now != pointer else { return }
        pointer = now
        // Its app quit.
        guard kill(pid, 0) == 0 || errno != ESRCH else { stop(); return }
        sender.send(mode == .moving ? WindowDragMath.moved(start: startFrame, pointerStart: pointerStart, pointer: now)
                                    : WindowDragMath.resized(start: startFrame, pointerStart: pointerStart, pointer: now))
    }

    private static func put(_ window: AXUIElement, at frame: CGRect, from start: CGRect, resizes: Bool) {
        var position = frame.origin, size = frame.size
        guard let p = AXValueCreate(.cgPoint, &position), let s = AXValueCreate(.cgSize, &size) else { return }
        guard resizes else {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, p)
            return
        }
        // 7.27: growing from the left or top moves the origin first, so
        // the size is never applied at the old origin (a jitter of the
        // opposite edge); the size is then set, and the origin again
        // in case the app clamped it to a minimum size.
        let movesOrigin = frame.origin != start.origin
        if movesOrigin { AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, p) }
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, s)
        if movesOrigin { AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, p) }
    }

    /// The place sent last is still on its way; the window stays there.
    func stop() {
        timer?.invalidate(); timer = nil
        mode = nil; sender = nil
    }
}
