import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// 7.27: typed Accessibility reads with an answer limit. A dozen files kept
/// their own copy of "copy attribute, check CFGetTypeID, force-cast".
public enum AOMAX {
    /// 9.5: called before an app is asked anything. One that rests
    /// (`AppRest`) has to be up to answer. AppRest installs and removes
    /// its hook on the main actor; AX workers take a snapshot under the
    /// lock, then run it without the lock so the hook may call back into AOM.
    private static let hook = AOMLocked<@Sendable (pid_t) -> Void>({ _ in })
    public static var willAsk: @Sendable (pid_t) -> Void {
        get { hook.value }
        set { hook.value = newValue }
    }

    /// The app as Accessibility knows it: the only place it is made.
    public static func app(_ pid: pid_t) -> AXUIElement {
        willAsk(pid)
        return AXUIElementCreateApplication(pid)
    }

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

    /// The focused element of the app that has the keys, or of `pid`, with a
    /// short answer limit. 9.2: for finding it too. macOS was asked for it
    /// system-wide, and waited its own seconds for an app that hangs.
    public static func focusedElement(timeout: Float, pid: pid_t? = nil) -> AXUIElement? {
        guard let app = pid.map({ app($0) })
                ?? element(AXUIElementCreateSystemWide(), kAXFocusedApplicationAttribute)
                ?? (NSWorkspace.shared.frontmostApplication?.processIdentifier).map({ app($0) }) else { return nil }
        AXUIElementSetMessagingTimeout(app, timeout)
        guard let element = element(app, kAXFocusedUIElementAttribute) else { return nil }
        AXUIElementSetMessagingTimeout(element, timeout)
        return element
    }

    /// 7.63: the focused text caret in global top-left coordinates, if the
    /// app tells: an empty range at the insertion point, else the character
    /// before it (some apps need one). The input source badge, the snippet
    /// form and the recorder's typing marks read it; two copies before.
    public static func caretRect(timeout: Float = 0.08, pid: pid_t? = nil) -> CGRect? {
        guard AXIsProcessTrusted(), let element = focusedElement(timeout: timeout, pid: pid),
              let selection = range(element, kAXSelectedTextRangeAttribute) else { return nil }
        var caret = CFRange(location: selection.location + selection.length, length: 0)
        for attempt in 0..<2 {
            if attempt == 1 { caret = CFRange(location: max(0, caret.location - 1), length: 1) }
            guard let parameter = AXValueCreate(.cfRange, &caret) else { continue }
            var bounds: CFTypeRef?
            guard AXUIElementCopyParameterizedAttributeValue(element, kAXBoundsForRangeParameterizedAttribute as CFString,
                                                             parameter, &bounds) == .success,
                  let rect = value(bounds, .cgRect, CGRect.zero), rect.height > 0,
                  rect.origin.x.isFinite, rect.origin.y.isFinite else { continue }
            return CGRect(x: attempt == 1 ? rect.maxX : rect.minX, y: rect.minY, width: max(1, rect.width), height: rect.height)
        }
        return nil
    }

    /// The caret read off the main thread, or nil when the app has none or
    /// hasn't answered after `limit` seconds.
    public static func caretRect(within limit: TimeInterval, pid: pid_t? = nil,
                                 read: @escaping @Sendable (Float, pid_t?) -> CGRect? = { caretRect(timeout: $0, pid: $1) }) async -> CGRect? {
        await withCheckedContinuation { continuation in
            let waiting = AOMLocked(true)
            let answer: @Sendable (CGRect?) -> Void = { rect in
                guard waiting.withValue({ value in defer { value = false }; return value }) else { return }
                continuation.resume(returning: rect)
            }
            DispatchQueue.global(qos: .userInteractive).async { answer(read(Float(limit), pid)) }
            DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + limit) { answer(nil) }
        }
    }

    /// The app's focused window, asked with a short answer limit.
    public static func focusedWindow(pid: pid_t, timeout: Float = 0.1) -> AXUIElement? {
        let app = self.app(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        return element(app, kAXFocusedWindowAttribute)
    }

    /// The title of the app's focused window, within twice the limit.
    public static func focusedWindowTitle(pid: pid_t, timeout: Float = 0.1) -> String? {
        guard let window = focusedWindow(pid: pid, timeout: timeout) else { return nil }
        AXUIElementSetMessagingTimeout(window, timeout)
        return string(window, kAXTitleAttribute)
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

    /// What tells one window from another, asked in one request.
    public struct WindowFacts: Equatable, Sendable {
        public var isMinimized = false
        public var isFullScreen = false
        public var subrole: String?
        public var title = ""
        public var identifier = ""
        public var frame: CGRect?
        public var isStandard: Bool { subrole == kAXStandardWindowSubrole as String }
    }

    public static func windowFacts(_ window: AXUIElement) -> WindowFacts? {
        guard let answers = values(window, [kAXMinimizedAttribute, "AXFullScreen", kAXSubroleAttribute, kAXTitleAttribute,
                                            kAXIdentifierAttribute, kAXPositionAttribute, kAXSizeAttribute]) else { return nil }
        return WindowFacts(isMinimized: answers[0] as? Bool == true, isFullScreen: answers[1] as? Bool == true,
                           subrole: answers[2] as? String, title: answers[3] as? String ?? "",
                           identifier: answers[4] as? String ?? "", frame: frame(position: answers[5], size: answers[6]))
    }

    /// Several attributes in one request, in the order asked. One the element
    /// hasn't comes as an error value, which is none of the types looked for.
    public static func values(_ element: AXUIElement, _ names: [String]) -> [AnyObject]? {
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &values) == .success,
              let answers = values as? [AnyObject], answers.count == names.count else { return nil }
        return answers
    }

    /// Position and size in one request (9.2: two).
    public static func frame(of element: AXUIElement) -> CGRect? {
        guard let pair = values(element, [kAXPositionAttribute, kAXSizeAttribute]) else { return nil }
        return frame(position: pair[0], size: pair[1])
    }
}
