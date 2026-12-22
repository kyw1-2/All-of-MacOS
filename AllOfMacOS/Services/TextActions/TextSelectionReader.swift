import AOMCore
import AppKit
import ApplicationServices

/// A focused element in another app, kept to act on its selection later.
/// AXUIElement is a CF object, and Accessibility calls on it may come from
/// any thread.
final class TextSelectionElement: @unchecked Sendable, Hashable {
    static func == (lhs: TextSelectionElement, rhs: TextSelectionElement) -> Bool { lhs.isSame(as: rhs) }
    func hash(into hasher: inout Hasher) { hasher.combine(CFHash(element)) }
    let element: AXUIElement
    init(_ element: AXUIElement) { self.element = element }

    func isSame(as other: TextSelectionElement?) -> Bool {
        guard let other else { return false }
        return CFEqual(element, other.element)
    }
}

/// The selection the bar acts on.
struct TextSelection {
    enum Source: Equatable { case accessibility, copy }

    var text: String
    var traits: TextSelectionTraits
    var attributes: TextSelectionAttributes
    var element: TextSelectionElement?
    var pid: pid_t
    var bundleID: String?
    var appName: String?
    var source: Source

    var editability: TextEditability {
        switch source {
        case .copy: return .unknown
        case .accessibility: return attributes.isSettable ? .editable : .readOnly
        }
    }
}

/// What the focused element held at mouse down, so a drag that changed
/// nothing (a window, a scroll bar, a slider) is told from a selecting drag.
struct TextSelectionAnchor {
    var element: TextSelectionElement
    var range: TextSelectionRange?
    var selectedText: String? = nil
    var bounds: CGRect? = nil
    var isTextTarget = false
    var isVerifiedContext = false
    var isBlocked = false
    var role: String? = nil
}

/// Filled on the reader's queue at mouse down and read there at mouse up;
/// the queue is serial, so the mouse-down read always finishes first.
final class TextSelectionAnchorBox: @unchecked Sendable {
    var pid: pid_t = 0
    var anchor: TextSelectionAnchor?
    var focusedAnchor: TextSelectionAnchor?
}

/// 9.1 (survey 06-1): what one look at an app has learnt about its elements.
/// Each question is answered on that app's main thread, and the walk up from
/// the pointer passes most of what the walk up from the focused element did,
/// so an element is asked once a look. One that didn't answer is asked again.
final class TextSelectionMemo<Node: Hashable> {
    /// What an element is and what holds it; never its text.
    typealias Context = (attributes: TextSelectionAttributes, parent: Node?)
    private let readContext: (Node) -> Context
    private let readSelection: (Node, TextSelectionAttributes) -> (attributes: TextSelectionAttributes, answered: Bool)
    private var contexts: [Node: Context] = [:]
    private var selections: [Node: TextSelectionAttributes] = [:]

    init(context: @escaping (Node) -> Context,
         selection: @escaping (Node, TextSelectionAttributes) -> (attributes: TextSelectionAttributes, answered: Bool)) {
        readContext = context
        readSelection = selection
    }

    func metadata(_ node: Node) -> TextSelectionAttributes { context(node).attributes }
    func parent(_ node: Node) -> Node? { context(node).parent }

    private func context(_ node: Node) -> Context {
        if let known = contexts[node] { return known }
        let found = readContext(node)
        if found.attributes.role != nil { contexts[node] = found }
        return found
    }

    func selection(_ node: Node, _ attributes: TextSelectionAttributes) -> TextSelectionAttributes {
        if let known = selections[node] { return known }
        let found = readSelection(node, attributes)
        if found.answered { selections[node] = found.attributes }
        return found.attributes
    }
}

/// Accessibility reads of another app's focused element. Every call runs on
/// `queue`, never on the main thread, and every element asked gets a
/// messaging timeout. The system-wide element never gets one: that would
/// change the timeout of every Accessibility call AOM makes (AXUIElement.h).
enum TextSelectionReader {
    static let queue = DispatchQueue(label: "com.kyw.allofmacos.text-actions.accessibility", qos: .userInitiated)
    static let readTimeout: Float = 0.25
    static let anchorTimeout: Float = 0.1
    static let writeTimeout: Float = 0.5
    /// Bounds are asked only for selections up to this long (UTF-16 units).
    static let boundsLimit = 5_000

    /// Selection in browser-backed UIs is often exposed by the element under
    /// the mouse or by an AXWebArea ancestor, not by AXFocusedUIElement.
    /// A native selection bubble can even move focus to one of its buttons.
    /// Keep every AX operation on the reader queue and bound the parent walk.
    static let maxSelectionAncestors = 32
    typealias Read = (attributes: TextSelectionAttributes, element: TextSelectionElement)

    /// This is the actual AX walk, parameterized so nested web lists, media
    /// wrappers, cycles and exhausted budgets can be tested without other apps.
    static func probe<Node: Equatable>(start: Node, metadata: (Node) -> TextSelectionAttributes,
                                       selection: (Node, TextSelectionAttributes) -> TextSelectionAttributes,
                                       parent: (Node) -> Node?, expired: () -> Bool = { false })
        -> (attributes: TextSelectionAttributes, node: Node) {
        var current: Node? = start
        var visited: [Node] = []
        var first: (attributes: TextSelectionAttributes, node: Node)?
        var selected: (attributes: TextSelectionAttributes, node: Node)?
        var collection: (attributes: TextSelectionAttributes, node: Node)?
        var nonText: (attributes: TextSelectionAttributes, node: Node)?
        var textTarget = false
        var textEditor = false
        var document = false
        for _ in 0..<maxSelectionAncestors {
            guard let node = current else { break }
            guard !expired(), !visited.contains(node) else {
                return (TextSelectionAttributes(isBlocked: true), start)
            }
            visited.append(node)
            var attributes = metadata(node)
            let role = attributes.role ?? ""
            let isCollection = TextActionsGate.collectionRoles.contains(role)
            // Password/media metadata is evaluated BEFORE asking for text.
            if attributes.isBlocked || TextActionsGate.isPasswordField(role: attributes.role, subrole: attributes.subrole) ||
                TextActionsGate.mediaRoles.contains(role) {
                attributes.isBlocked = true
                return (attributes, node)
            }
            if !isCollection && TextActionsGate.fileListRoles.contains(role), nonText == nil {
                nonText = (attributes, node)
            }
            if visited.count == 1 { textTarget = TextActionsGate.textRoles.contains(role) }
            textEditor = textEditor || role == "AXTextField" || role == "AXTextArea"
            document = document || role == "AXWebArea" ||
                TextActionsGate.contentListSubroles.contains(attributes.subrole ?? "")
            if selected == nil && nonText == nil { attributes = selection(node, attributes) }
            if first == nil { first = (attributes, node) }
            if isCollection, collection == nil { collection = (attributes, node) }
            if selected == nil, let text = attributes.selectedText,
               !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                selected = (attributes, node)
            }
            // Continue past the selection to check secure/media ancestors.
            if role == "AXApplication" || role == "AXWindow" { current = nil; break }
            current = parent(node)
        }
        guard current == nil, !expired() else { return (TextSelectionAttributes(isBlocked: true), start) }
        if var nonText {
            nonText.attributes.isBlocked = true
            nonText.attributes.isVerifiedContext = true
            return nonText
        }
        // Collection roles alone mean neither files nor text. A real text
        // selection or web-document context distinguishes content collections.
        if var collection, selected == nil && !document && !textEditor {
            collection.attributes.isBlocked = true
            collection.attributes.isVerifiedContext = true
            return collection
        }
        var result = selected ?? first ?? (TextSelectionAttributes(), start)
        result.attributes.isTextTarget = textTarget
        result.attributes.isVerifiedContext = true
        return result
    }

    private static func selectedTextInAncestors(of start: AXUIElement, timeout: Float,
                                                memo: TextSelectionMemo<TextSelectionElement>) -> Read {
        let deadline = ProcessInfo.processInfo.systemUptime + (timeout == anchorTimeout ? 0.35 : 0.8)
        let result = probe(start: TextSelectionElement(start), metadata: memo.metadata, selection: memo.selection,
                           parent: memo.parent, expired: { ProcessInfo.processInfo.systemUptime >= deadline })
        return (result.attributes, result.node)
    }

    /// Everything the walk asks of an element before its text, in one
    /// question: seven used to cross to the other app and back.
    private static let contextNames = [kAXRoleAttribute, kAXSubroleAttribute, kAXParentAttribute, "AXDOMClassList",
                                       "AXDOMIdentifier", kAXIdentifierAttribute, "AXHTMLTag"] as CFArray

    private static func readContext(of node: AXUIElement, timeout: Float) -> TextSelectionMemo<TextSelectionElement>.Context {
        AXUIElementSetMessagingTimeout(node, timeout)
        var attributes = TextSelectionAttributes()
        var answers: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(node, contextNames, [], &answers) == .success,
              let values = answers as? [AnyObject], values.count == 7, let role = values[0] as? String else {
            attributes.isBlocked = true
            return (attributes, nil)
        }
        attributes.role = role
        attributes.subrole = values[1] as? String
        let parent = CFGetTypeID(values[2]) == AXUIElementGetTypeID() ? TextSelectionElement(values[2] as! AXUIElement) : nil
        if TextActionsGate.isPasswordField(role: role, subrole: attributes.subrole) {
            attributes.isBlocked = true
        } else if TextActionsGate.isMediaSurface(role: role, identifier: values[4] as? String ?? values[5] as? String,
                                                 htmlTag: values[6] as? String, domClasses: values[3] as? [String] ?? []) {
            attributes.role = "AXVideo"
            attributes.isBlocked = true
        }
        return (attributes, parent)
    }

    /// What one look at an app found.
    private struct Look {
        /// The focused element's selection.
        var focused: Read?
        /// The one to act on: the pointer's, or the focused element's.
        var target: Read?
    }

    static func readAttributes(pid: pid_t, pointer: CGPoint? = nil, primaryHeight: CGFloat = 0,
                               timeout: Float = readTimeout, dragAnchor: TextSelectionAnchor? = nil) -> Read? {
        look(at: pid, pointer: pointer, primaryHeight: primaryHeight, timeout: timeout, dragAnchor: dragAnchor).target
    }

    private static func look(at pid: pid_t, pointer: CGPoint?, primaryHeight: CGFloat, timeout: Float,
                             dragAnchor: TextSelectionAnchor?) -> Look {
        dispatchPrecondition(condition: .notOnQueue(.main))
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        let memo = TextSelectionMemo<TextSelectionElement>(context: { readContext(of: $0.element, timeout: timeout) },
                                                           selection: { readSelection(of: $0.element, metadata: $1) })
        let focused = element(app, kAXFocusedUIElementAttribute)
        // Includes the focused node itself, including Chromium media metadata.
        let initial = focused.map { node -> Read in
            var result = selectedTextInAncestors(of: node, timeout: timeout, memo: memo)
            // Focus alone never proves that a click landed on this text.
            result.attributes.isTextTarget = false
            return result
        }
        return Look(focused: initial, target: target(in: app, focused: initial, pointer: pointer, primaryHeight: primaryHeight,
                                                     timeout: timeout, dragAnchor: dragAnchor, memo: memo))
    }

    private static func target(in app: AXUIElement, focused initial: Read?, pointer: CGPoint?, primaryHeight: CGFloat,
                               timeout: Float, dragAnchor: TextSelectionAnchor?,
                               memo: TextSelectionMemo<TextSelectionElement>) -> Read? {
        if let initial, TextActionsGate.isPasswordField(role: initial.attributes.role, subrole: initial.attributes.subrole) ||
            TextActionsGate.mediaRoles.contains(initial.attributes.role ?? "") { return initial }

        if let pointer, primaryHeight > 0, pointer.x.isFinite, pointer.y.isFinite {
            var underPointer: AXUIElement?
            if AXUIElementCopyElementAtPosition(app, Float(pointer.x), Float(primaryHeight - pointer.y),
                                                &underPointer) == .success, let underPointer {
                let hit = selectedTextInAncestors(of: underPointer, timeout: timeout, memo: memo)
                // A verified selecting drag may finish just over an adjacent
                // image/list. Passwords, media and incomplete walks still win.
                if TextActionsGate.isBlocked(hit.attributes) {
                    if hit.attributes.isVerifiedContext, let initial, let dragAnchor,
                       TextActionsGate.mayUseFocusedDragSelection(initial.attributes,
                        sameElement: dragAnchor.element.isSame(as: initial.element),
                        initialText: dragAnchor.selectedText, initialRange: dragAnchor.range,
                        initialBounds: dragAnchor.bounds,
                        startedOnText: dragAnchor.isTextTarget && dragAnchor.isVerifiedContext && !dragAnchor.isBlocked,
                        endpointRole: hit.attributes.role) { return initial }
                    return hit
                }
                if TextActionsGate.check(hit.attributes) == nil { return hit }
                if let initial, TextActionsGate.check(initial.attributes) == nil { return initial }
                return hit
            }
        }
        return initial
    }

    /// An element's selection and where it is. A password field never gets
    /// here: not even its selection length is asked.
    private static func readSelection(of focused: AXUIElement,
                                      metadata: TextSelectionAttributes) -> (attributes: TextSelectionAttributes, answered: Bool) {
        var attributes = metadata

        var value: CFTypeRef?
        var answered = true
        switch AXUIElementCopyAttributeValue(focused, kAXSelectedTextAttribute as CFString, &value) {
        case .success: attributes.selectedText = (value as? String) ?? ""
        case .noValue: attributes.selectedText = ""
        case .attributeUnsupported: attributes.selectedText = nil
        default: (attributes.selectedText, answered) = (nil, false)
        }
        guard let text = attributes.selectedText, !text.isEmpty else { return (attributes, answered) }

        var settable: DarwinBoolean = false
        if AXUIElementIsAttributeSettable(focused, kAXSelectedTextAttribute as CFString, &settable) == .success {
            attributes.isSettable = settable.boolValue
        }
        var rangeRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(focused, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
           let rangeRef, CFGetTypeID(rangeRef) == AXValueGetTypeID() {
            let rangeValue = rangeRef as! AXValue
            var range = CFRange()
            if AXValueGetType(rangeValue) == .cfRange, AXValueGetValue(rangeValue, .cfRange, &range) {
                attributes.range = TextSelectionRange(location: range.location, length: range.length)
                if range.length > 0, range.length <= boundsLimit {
                    attributes.bounds = rect(parameterized: focused, kAXBoundsForRangeParameterizedAttribute, rangeValue)
                }
            }
        }
        // WebKit and Chromium answer with text markers instead of a range.
        if attributes.bounds == nil {
            var markers: CFTypeRef?
            if AXUIElementCopyAttributeValue(focused, "AXSelectedTextMarkerRange" as CFString, &markers) == .success, let markers {
                attributes.bounds = rect(parameterized: focused, "AXBoundsForTextMarkerRange", markers)
            }
        }
        return (attributes, true)
    }

    /// The focused element's snapshot.
    static func readAnchor(pid: pid_t) -> TextSelectionAnchor? {
        anchor(from: readAttributes(pid: pid, timeout: anchorTimeout))
    }

    /// Both snapshots of a mouse down, from one look: what the pointer is on,
    /// found as at the gesture's other end, and the focused element.
    static func readAnchors(pid: pid_t, pointer: CGPoint,
                            primaryHeight: CGFloat) -> (target: TextSelectionAnchor?, focused: TextSelectionAnchor?) {
        let found = look(at: pid, pointer: pointer, primaryHeight: primaryHeight, timeout: anchorTimeout, dragAnchor: nil)
        return (anchor(from: found.target), anchor(from: found.focused))
    }

    private static func anchor(from read: Read?) -> TextSelectionAnchor? {
        guard let read else { return nil }
        // A timed-out/cyclic first snapshot supplies no baseline. It must not
        // veto a later, fully verified text hit, unlike an actual secure target.
        if read.attributes.isBlocked && read.attributes.role == nil { return nil }
        return TextSelectionAnchor(element: read.element, range: read.attributes.range,
            selectedText: read.attributes.selectedText, bounds: read.attributes.bounds,
            isTextTarget: read.attributes.isTextTarget, isVerifiedContext: read.attributes.isVerifiedContext,
            isBlocked: TextActionsGate.isBlocked(read.attributes), role: read.attributes.role)
    }

    /// Replaces the selected text through Accessibility. True only when the
    /// app took it: some apps report success and change nothing, so the
    /// selection is read back.
    enum Replacement { case replaced, selectionChanged, rejected }

    /// 7.61 (line audit W17): writes only over the selection the action was
    /// made for. One that changed since is reported, so the caller doesn't
    /// paste over the new one either; `rejected` is the app refusing the write.
    static func setSelectedText(_ text: String, in handle: TextSelectionElement, replacing original: String) -> Replacement {
        guard string(handle.element, kAXSelectedTextAttribute) == original else { return .selectionChanged }
        guard insertText(text, in: handle) else { return .rejected }
        // Still selected and unchanged: the app ignored the write.
        return text == original || string(handle.element, kAXSelectedTextAttribute) != original ? .replaced : .rejected
    }

    /// For insertion at a caret, the selection can be empty before and
    /// after a successful edit. Fall back to paste only if AX rejected it.
    static func insertText(_ text: String, in handle: TextSelectionElement) -> Bool {
        dispatchPrecondition(condition: .notOnQueue(.main))
        AXUIElementSetMessagingTimeout(handle.element, writeTimeout)
        return AXUIElementSetAttributeValue(handle.element, kAXSelectedTextAttribute as CFString, text as CFString) == .success
    }

    // MARK: Helpers

    static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? { AX.element(element, attribute) }

    static func string(_ element: AXUIElement, _ attribute: String) -> String? { AX.string(element, attribute) }

    private static func rect(parameterized element: AXUIElement, _ attribute: String, _ parameter: CFTypeRef) -> CGRect? {
        var value: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, attribute as CFString, parameter, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        let axValue = value as! AXValue
        var rect = CGRect.zero
        guard AXValueGetType(axValue) == .cgRect, AXValueGetValue(axValue, .cgRect, &rect),
              rect.origin.x.isFinite, rect.origin.y.isFinite, rect.width.isFinite, rect.height.isFinite,
              rect.height > 0 else { return nil }
        return rect
    }
}
