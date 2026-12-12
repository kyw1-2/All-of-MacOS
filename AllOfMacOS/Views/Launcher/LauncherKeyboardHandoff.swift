import AppKit
import SwiftUI

/// An inactive app's nonactivating panel can report itself key while the
/// previous app still receives the text. Even an active panel may have
/// only its hosting view, not the search field, as first responder.
struct LauncherKeyboardHandoff {
    enum Step: Equatable { case wait, makeKey, focusQuery, reveal, cancel }
    enum Entry {
        case globalShortcut, open, hiddenCommand

        var requestsTyping: Bool { self != .hiddenCommand }

        var style: NSWindow.StyleMask {
            var style: NSWindow.StyleMask = [.borderless, .fullSizeContentView]
            if !requestsTyping { style.insert(.nonactivatingPanel) }
            return style
        }
    }

    let ticket: Int
    let origin: pid_t?
    let kept: Bool
    let entry: Entry
    var prepared = false
    private var requestedKey = false
    private var acquiredApp = false

    init(ticket: Int, origin: pid_t?, kept: Bool, entry: Entry = .globalShortcut) {
        self.ticket = ticket
        self.origin = origin
        self.kept = kept
        self.entry = entry
    }

    /// Activation, key-window and editor attachment may arrive in any order.
    /// The origin can briefly remain frontmost, but going back to it after
    /// AOM acquired the keyboard is a real switch. Do not fight a switch.
    mutating func step(current: Int, own: pid_t, front: pid_t?, active: Bool, ownsKey: Bool,
                       queryReady: Bool, blocked: Bool, expired: Bool = false) -> Step {
        guard entry.requestsTyping, current == ticket, !blocked, !expired else { return .cancel }
        if let front, front != own && (acquiredApp || front != origin) { return .cancel }
        guard active, front == own else { return .wait }
        acquiredApp = true
        if ownsKey { return queryReady ? .reveal : .focusQuery }
        guard !requestedKey else { return .wait }
        requestedKey = true
        return .makeKey
    }

    static func canFocusQuery(searchable: Bool, actions: Bool, editing: Bool, hasSheet: Bool) -> Bool {
        searchable && !actions && !editing && !hasSheet
    }

    /// Restrict the native lookup to the marked SwiftUI input's footprint.
    /// A second editor elsewhere in the launcher is never our search field.
    @MainActor static func queryField(in root: NSView, at marker: NSView) -> NSTextField? {
        guard marker.isDescendant(of: root), !marker.isHiddenOrHasHiddenAncestor, !marker.bounds.isEmpty else { return nil }
        let bounds = marker.convert(marker.bounds, to: root)
        var fields: [NSTextField] = []
        @MainActor func collect(_ view: NSView) {
            guard !view.isHidden, view.alphaValue > 0, fields.count < 2 else { return }
            if let field = view as? NSTextField, field.isEditable, field.isEnabled {
                let frame = field.convert(field.bounds, to: root)
                if !frame.isEmpty, bounds.contains(NSPoint(x: frame.midX, y: frame.midY)) { fields.append(field) }
            } else {
                for child in view.subviews { collect(child) }
            }
        }
        collect(root)
        return fields.count == 1 ? fields.first : nil
    }
}

/// A noninteractive marker behind only the query control. It follows the
/// SwiftUI field through late attachment, secure-field swaps and kept opens.
/// No query text, accessibility permission or key-event interception.
struct LauncherQueryAnchor: NSViewRepresentable {
    let wantsQuery: Bool
    @Binding var focused: Bool

    final class Marker: NSView {
        var wantsQuery = true
        var focus: (() -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            (window as? AOMLauncherPanel)?.queryMarker = self
        }
    }

    func makeNSView(context: Context) -> Marker { Marker() }
    func updateNSView(_ view: Marker, context: Context) {
        view.wantsQuery = wantsQuery
        view.focus = { if !focused { focused = true } }
    }

    static func dismantleNSView(_ view: Marker, coordinator: ()) {
        view.focus = nil
        if let panel = view.window as? AOMLauncherPanel, panel.queryMarker === view { panel.queryMarker = nil }
    }
}
