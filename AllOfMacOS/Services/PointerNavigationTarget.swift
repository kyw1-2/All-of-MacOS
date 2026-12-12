import AOMCore
import AppKit
import ApplicationServices

/// 7.46: the window a mouse's Back/Forward is meant for — the one under the
/// pointer — and bringing it forward when it is not already the front app's
/// focused window. Before this the keys went to whatever app was in front:
/// with the chat app focused beside a browser, or a pinned KakaoTalk the
/// cursor had crossed, the side button did nothing where the user pointed.
struct PointerNavigationTarget {
    let pid: pid_t
    let window: AXUIElement?
    /// False when the pointer's window already is the front app's focused window.
    let needsFocus: Bool

    private static let queue = DispatchQueue(label: "com.kyw.allofmacos.pointer-navigation", qos: .userInitiated)

    /// Off the main thread. Nil over the desktop, the Dock, the menu bar and
    /// AOM's own windows (a pin, a panel): those leave the keys to the front app.
    static func resolve(at point: CGPoint) -> PointerNavigationTarget? {
        guard AXIsProcessTrusted(), let pid = ownerPID(at: point) else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.1)
        let window = windowElement(in: app, at: point)
        var focused: CFTypeRef?
        let focusedWindow: AXUIElement? = AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &focused) == .success
            ? axElement(focused) : nil
        let sameWindow = window.map { mine in focusedWindow.map { CFEqual(mine, $0) } ?? false } ?? true
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        return PointerNavigationTarget(pid: pid, window: window, needsFocus: front != pid || !sameWindow)
    }

    /// The app of the topmost normal window under `point` (global, top-left
    /// origin). Overlays of other apps above normal windows are looked through;
    /// AOM's own window on top means the pointer is on AOM (nil).
    static func ownerPID(at point: CGPoint) -> pid_t? {
        let own = ProcessInfo.processInfo.processIdentifier
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        for window in list {
            guard let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary), rect.contains(point),
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t else { continue }
            let layer = window[kCGWindowLayer as String] as? Int ?? 0
            if let decision = decide(layer: layer, isOwn: pid == own) { return decision ? pid : nil }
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

    /// Raises the window and brings its app forward, then reports on the main
    /// queue whether the app is in front (at most ~0.35 s).
    static func bringForward(_ target: PointerNavigationTarget, completion: @escaping (Bool) -> Void) {
        queue.async {
            let app = AXUIElementCreateApplication(target.pid)
            AXUIElementSetMessagingTimeout(app, 0.1)
            if let window = target.window {
                AXUIElementSetMessagingTimeout(window, 0.1)
                AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
                AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            }
            AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            DispatchQueue.main.async {
                if NSWorkspace.shared.frontmostApplication?.processIdentifier != target.pid {
                    _ = NSRunningApplication(processIdentifier: target.pid)?.activate(options: [])
                }
                let deadline = ProcessInfo.processInfo.systemUptime + 0.35
                func check() {
                    if NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid {
                        // One more turn so the raised window is key when the keys land.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { completion(true) }
                    } else if ProcessInfo.processInfo.systemUptime >= deadline {
                        completion(false)
                    } else {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.015) { check() }
                    }
                }
                check()
            }
        }
    }
}
