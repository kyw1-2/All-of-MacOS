import ApplicationServices
import CoreGraphics
import Foundation

/// 7.27: typed Accessibility reads with an answer limit. A dozen files kept
/// their own copy of "copy attribute, check CFGetTypeID, force-cast".
public enum AOMAX {
    public static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    public static func string(_ element: AXUIElement, _ name: String) -> String? { attribute(element, name) as? String }

    public static func element(_ element: AXUIElement, _ name: String) -> AXUIElement? { cast(attribute(element, name)) }

    /// A point or range attribute (position, selected text range), checked.
    public static func point(_ element: AXUIElement, _ name: String) -> CGPoint? { value(attribute(element, name), .cgPoint, CGPoint.zero) }
    public static func range(_ element: AXUIElement, _ name: String) -> CFRange? { value(attribute(element, name), .cfRange, CFRange()) }

    /// The system-wide focused element, with a short answer limit.
    public static func focusedElement(timeout: Float) -> AXUIElement? {
        guard let element = element(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute) else { return nil }
        AXUIElementSetMessagingTimeout(element, timeout)
        return element
    }

    /// The app's focused window, asked with a short answer limit.
    public static func focusedWindow(pid: pid_t, timeout: Float = 0.1) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        return element(app, kAXFocusedWindowAttribute)
    }

    /// A CF value as an AXUIElement, checked (no force-cast).
    public static func cast(_ ref: CFTypeRef?) -> AXUIElement? {
        guard let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        return unsafeBitCast(ref, to: AXUIElement.self)
    }

    private static func value<T>(_ ref: CFTypeRef?, _ type: AXValueType, _ empty: T) -> T? {
        guard let ref, CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        var out = empty
        let read = withUnsafeMutablePointer(to: &out) { AXValueGetValue(unsafeBitCast(ref, to: AXValue.self), type, $0) }
        return read ? out : nil
    }

    public static func frame(position: CFTypeRef?, size: CFTypeRef?) -> CGRect? {
        guard let origin = value(position, .cgPoint, CGPoint.zero),
              let extent = value(size, .cgSize, CGSize.zero) else { return nil }
        return CGRect(origin: origin, size: extent)
    }

    public static func frame(of element: AXUIElement) -> CGRect? {
        var position: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &position) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size) == .success else { return nil }
        return frame(position: position, size: size)
    }
}
