import ApplicationServices
import CoreGraphics
import Foundation

/// 7.27: typed Accessibility reads with an answer limit. A dozen files kept
/// their own copy of "copy attribute, check CFGetTypeID, force-cast".
enum AOMAX {
    static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    static func string(_ element: AXUIElement, _ name: String) -> String? { attribute(element, name) as? String }

    static func element(_ element: AXUIElement, _ name: String) -> AXUIElement? { cast(attribute(element, name)) }

    /// The app's focused window, asked with a short answer limit.
    static func focusedWindow(pid: pid_t, timeout: Float = 0.1) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        return element(app, kAXFocusedWindowAttribute)
    }

    /// A CF value as an AXUIElement, checked (no force-cast).
    static func cast(_ ref: CFTypeRef?) -> AXUIElement? {
        guard let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        return unsafeBitCast(ref, to: AXUIElement.self)
    }

    private static func value<T>(_ ref: CFTypeRef?, _ type: AXValueType, _ empty: T) -> T? {
        guard let ref, CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        var out = empty
        let read = withUnsafeMutablePointer(to: &out) { AXValueGetValue(unsafeBitCast(ref, to: AXValue.self), type, $0) }
        return read ? out : nil
    }
}
