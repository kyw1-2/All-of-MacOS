import AOMCore
import AppKit
import ApplicationServices

/// 7.46: the window a mouse's Back/Forward is meant for — the one under the
/// pointer — and bringing it forward when it is not already the front app's
/// focused window. Before this the keys went to whatever app was in front:
/// with the chat app focused beside a browser, or a pinned KakaoTalk the
/// cursor had crossed, the side button did nothing where the user pointed.
struct PointerNavigationTarget {
    struct Owner: Equatable {
        let pid: pid_t
        let number: CGWindowID
        let frontPID: pid_t

        /// The target may come forward while the AX hit test runs. Focus
        /// is not window identity, and this transition is directional.
        func accepts(_ next: Owner?) -> Bool {
            guard let next, next.pid == pid, next.number == number else { return false }
            return canActivate(from: next.frontPID)
        }

        /// A new third app took focus after the press. Do not steal it back.
        func canActivate(from current: pid_t?) -> Bool {
            current == frontPID || current == pid
        }
    }

    let owner: Owner
    var pid: pid_t { owner.pid }
    let window: AXUIElement

    private static let queue = DispatchQueue(label: "com.kyw.allofmacos.pointer-navigation", qos: .userInitiated)

    /// Off the main thread. A missing window is not permission to send a key to
    /// the front app. Reject a different window occupying the same point, too.
    static func resolve(at point: CGPoint, expected: Owner) -> PointerNavigationTarget? {
        guard AXIsProcessTrusted(), let owner = Self.owner(at: point), expected.accepts(owner) else { return nil }
        let app = AXUIElementCreateApplication(owner.pid)
        AXUIElementSetMessagingTimeout(app, 0.1)
        var windowPID: pid_t = 0
        guard let window = windowElement(in: app, at: point),
              AXUIElementGetPid(window, &windowPID) == .success, windowPID == owner.pid,
              owner.accepts(Self.owner(at: point)) else { return nil }
        // Never replace the press-time activation policy with a later observation.
        return PointerNavigationTarget(owner: expected, window: window)
    }

    /// The app of the topmost normal window under `point` (global, top-left
    /// origin). Overlays of other apps above normal windows are looked through;
    /// AOM's own window on top means the pointer is on AOM (nil).
    static func owner(at point: CGPoint) -> Owner? {
        let own = ProcessInfo.processInfo.processIdentifier
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        for window in list {
            guard let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary), rect.contains(point),
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t else { continue }
            let layer = window[kCGWindowLayer as String] as? Int ?? 0
            if let decision = decide(layer: layer, isOwn: pid == own) {
                guard decision, let number = window[kCGWindowNumber as String] as? CGWindowID,
                      number != kCGNullWindowID,
                      let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
                return Owner(pid: pid, number: number, frontPID: frontPID)
            }
        }
        return nil
    }

    /// Pure: for a window under the pointer, from the top — true takes its app,
    /// false stops (nothing to navigate), nil looks further down.
    static func decide(layer: Int, isOwn: Bool) -> Bool? {
        if isOwn { return (0...8).contains(layer) ? false : nil }
        return layer == 0 ? true : nil
    }

    private static func windowElement(in app: AXUIElement, at point: CGPoint) -> AXUIElement? {
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit) == .success,
              var current = hit else { return nil }
        for _ in 0..<24 {
            AXUIElementSetMessagingTimeout(current, 0.1)
            var role: CFTypeRef?
            if AXUIElementCopyAttributeValue(current, kAXRoleAttribute as CFString, &role) == .success,
               role as? String == (kAXWindowRole as String) { return current }
            var window: CFTypeRef?
            if AXUIElementCopyAttributeValue(current, kAXWindowAttribute as CFString, &window) == .success,
               let element = axElement(window) { return element }
            var parent: CFTypeRef?
            guard AXUIElementCopyAttributeValue(current, kAXParentAttribute as CFString, &parent) == .success,
                  let next = axElement(parent) else { return nil }
            current = next
        }
        return nil
    }

    private static func axElement(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement) // swiftlint:disable:this force_cast
    }

    /// Check the front process on both sides of the potentially blocking AX
    /// request. PID equality alone cannot distinguish two documents in one app.
    static func focusMatches(pid: pid_t, frontPID: () -> pid_t?, focusedWindowMatches: () -> Bool) -> Bool {
        frontPID() == pid && focusedWindowMatches() && frontPID() == pid
    }

    /// Only call on a worker queue. Unknown or unavailable focus fails closed.
    func isFocused() -> Bool {
        Self.focusMatches(pid: pid, frontPID: { NSWorkspace.shared.frontmostApplication?.processIdentifier }) {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.08)
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &value) == .success,
                  let focused = Self.axElement(value) else { return false }
            return CFEqual(window, focused)
        }
    }

    /// Completion runs on the worker queue. A successful raise merely starts a
    /// bounded wait; only the exact focused AX window authorizes delivery.
    static func bringForward(_ target: PointerNavigationTarget, completion: @escaping (Bool) -> Void) {
        queue.async {
            if target.isFocused() { completion(true); return }
            guard target.owner.canActivate(from: NSWorkspace.shared.frontmostApplication?.processIdentifier) else {
                completion(false); return
            }
            AXUIElementSetMessagingTimeout(target.window, 0.1)
            guard AXUIElementPerformAction(target.window, kAXRaiseAction as CFString) == .success else {
                completion(false); return
            }
            AXUIElementSetAttributeValue(target.window, kAXMainAttribute as CFString, kCFBooleanTrue)
            let deadline = ProcessInfo.processInfo.systemUptime + 0.35
            func check() {
                guard ProcessInfo.processInfo.systemUptime < deadline,
                      target.owner.canActivate(from: NSWorkspace.shared.frontmostApplication?.processIdentifier)
                else { completion(false); return }
                if target.isFocused() { completion(true); return }
                queue.asyncAfter(deadline: .now() + 0.015) { check() }
            }
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid {
                check()
            } else {
                DispatchQueue.main.async {
                    guard target.owner.canActivate(from: NSWorkspace.shared.frontmostApplication?.processIdentifier) else {
                        queue.async { completion(false) }; return
                    }
                    _ = NSRunningApplication(processIdentifier: target.pid)?.activate(options: [])
                    queue.async { check() }
                }
            }
        }
    }
}
