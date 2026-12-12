import AppKit

/// A global launcher key is an explicit request to type into AOM. An inactive
/// app's nonactivating panel can report itself key while the previous app
/// still receives the text. Don't present a search UI on that evidence.
struct LauncherKeyboardHandoff {
    enum Step: Equatable { case wait, makeKey, reveal, cancel }

    let ticket: Int
    let origin: pid_t?
    let kept: Bool
    private var requestedKey = false

    init(ticket: Int, origin: pid_t?, kept: Bool) {
        self.ticket = ticket
        self.origin = origin
        self.kept = kept
    }

    static func style(globalShortcut: Bool) -> NSWindow.StyleMask {
        var style: NSWindow.StyleMask = [.borderless, .fullSizeContentView]
        if !globalShortcut { style.insert(.nonactivatingPanel) }
        return style
    }

    /// Activation and key-window notifications may arrive in either order.
    /// Only the original app and AOM may be involved in this handoff. A
    /// different app, a sheet, dismissal or timeout ends it without a retry.
    mutating func step(current: Int, own: pid_t, front: pid_t?, active: Bool, ownsKey: Bool,
                       blocked: Bool, expired: Bool = false) -> Step {
        guard current == ticket, !blocked, !expired else { return .cancel }
        if let front, front != own && front != origin { return .cancel }
        guard active, front == own else { return .wait }
        if ownsKey { return .reveal }
        guard !requestedKey else { return .wait }
        requestedKey = true
        return .makeKey
    }

    static func canFocusQuery(searchable: Bool, actions: Bool, editing: Bool, hasSheet: Bool) -> Bool {
        searchable && !actions && !editing && !hasSheet
    }

    /// SwiftUI can still believe its field is focused when AppKit has left
    /// the responder on the hosting view. Only use an unambiguous editable
    /// field in this panel; never choose a label, a second editor or a sheet.
    @MainActor static func queryField(in root: NSView) -> NSTextField? {
        var fields: [NSTextField] = []
        @MainActor func collect(_ view: NSView) {
            guard !view.isHidden, view.alphaValue > 0, fields.count < 2 else { return }
            if let field = view as? NSTextField, field.isEditable, field.isEnabled {
                fields.append(field)
            } else {
                for child in view.subviews { collect(child) }
            }
        }
        collect(root)
        return fields.count == 1 ? fields.first : nil
    }
}
