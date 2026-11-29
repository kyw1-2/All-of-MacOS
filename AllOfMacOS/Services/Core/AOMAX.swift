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
    static func bool(_ element: AXUIElement, _ name: String) -> Bool? { attribute(element, name) as? Bool }

    static func element(_ element: AXUIElement, _ name: String) -> AXUIElement? { cast(attribute(element, name)) }

    static func elements(_ element: AXUIElement, _ name: String) -> [AXUIElement] {
        (attribute(element, name) as? [AnyObject])?.compactMap { cast($0) } ?? []
    }

    static func point(_ element: AXUIElement, _ name: String = kAXPositionAttribute) -> CGPoint? {
        value(attribute(element, name), .cgPoint, CGPoint.zero)
    }

    static func size(_ element: AXUIElement, _ name: String = kAXSizeAttribute) -> CGSize? {
        value(attribute(element, name), .cgSize, CGSize.zero)
    }

    /// Position and size together, in AX (top-left) coordinates.
    static func frame(_ element: AXUIElement) -> CGRect? {
        guard let origin = point(element), let size = size(element) else { return nil }
        return CGRect(origin: origin, size: size)
    }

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
        return AXValueGetValue(unsafeBitCast(ref, to: AXValue.self), type, &out) ? out : nil
    }
}
