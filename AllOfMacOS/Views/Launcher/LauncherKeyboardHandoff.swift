import AppKit
import SwiftUI

/// 7.53: the launcher takes the keyboard the way Raycast and Alfred do — a
/// nonactivating panel that becomes key at once, without waiting for AOM to
/// become the active app. 7.47.1 made the panel activating and showed it only
/// after activation, key and editor had all agreed, with a one-second expiry
/// that hid it otherwise: activation that came late (a busy main thread, the
/// main window reordering) or stole the key from the panel left the person
/// typing into the app behind, or into nothing ("most of the time typing
/// doesn't go in"). Now the panel owns the keys from the first moment, keys
/// typed before the query's editor is live are held and replayed into it, and
/// only a real switch to another app or a click elsewhere ends the opening.
struct LauncherKeyboardHandoff {
    enum Step: Equatable { case wait, makeKey, focusQuery, reveal, cancel }
    enum Entry {
        case globalShortcut, open, hiddenCommand

        var requestsTyping: Bool { self != .hiddenCommand }

        /// Every entry is a nonactivating panel: keys route to it while the
        /// app in front stays active, and AOM's main window never comes up.
        var style: NSWindow.StyleMask { [.borderless, .nonactivatingPanel, .fullSizeContentView] }
    }

    /// AppKit can hand the key to another window while the panel appears;
    /// the panel takes it back this many times before it stops insisting.
    static let keyAttempts = 6

    let ticket: Int
    let origin: pid_t?
    let kept: Bool
    let entry: Entry
    var prepared = false
    private var keyRequests = 0
    /// Once the deadline has passed it stays passed: a later probe (the
    /// query check after a reveal is prepared) must not start waiting again.
    private var pastDeadline = false

    init(ticket: Int, origin: pid_t?, kept: Bool, entry: Entry = .globalShortcut) {
        self.ticket = ticket
        self.origin = origin
        self.kept = kept
        self.entry = entry
    }

    /// Key, editor attachment and (when policy asks) activation may arrive in
    /// any order. The app that was in front staying in front is expected; a
    /// third app coming forward is the person switching away. Running out of
    /// time reveals a panel that has the key rather than hiding it.
    mutating func step(current: Int, own: pid_t, front: pid_t?, ownsKey: Bool,
                       queryReady: Bool, blocked: Bool, expired: Bool = false) -> Step {
        guard entry.requestsTyping, current == ticket, !blocked else { return .cancel }
        if let front, front != own, front != origin { return .cancel }
        if expired { pastDeadline = true }
        if ownsKey { return queryReady || pastDeadline ? .reveal : .focusQuery }
        if pastDeadline { return .cancel }
        guard keyRequests < Self.keyAttempts else { return .wait }
        keyRequests += 1
        return .makeKey
    }

    /// What happens to a key that reaches the panel before the query's
    /// editor is confirmed live (7.53, Astra's review):
    /// - `text`: a character, held and typed into the query once it owns the
    ///   editor;
    /// - `erase`: Delete, which only takes back the last held character (it
    ///   never reaches an empty query, where it would act);
    /// - `drop`: Return, Tab, arrows and other keys that run or move: thrown
    ///   away, never replayed onto a list the person has not seen;
    /// - `pass`: ⌘/⌃ shortcuts and Esc, which act at once.
    enum EarlyKey: Equatable { case text, erase, drop, pass }

    static func earlyKey(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, characters: String?) -> EarlyKey {
        if !modifiers.intersection([.command, .control]).isEmpty || keyCode == 53 { return .pass }
        if keyCode == 51 { return .erase }
        guard let characters, !characters.isEmpty,
              characters.unicodeScalars.allSatisfy({ scalar in
                  !CharacterSet.controlCharacters.contains(scalar) && !(0xF700...0xF8FF).contains(scalar.value)
              }) else { return .drop }
        return .text
    }

    /// 7.53.6: after a deadline reveal, frames (1/30 s) to keep holding
    /// while the query's editor attaches: one second.
    static let lateHoldTries = 30

    /// 7.53.6 (Astra 7.53.5 review): what the launcher says when the late
    /// hold ends. Nil when the query took the keys and nothing was lost.
    static func lateHoldNotice(dropped: Int, editorLive: Bool) -> String? {
        if dropped > 0 {
            return dropped == 1 ? "The key you typed didn't reach the search field. Click the field and type again."
                                : "The \(dropped) keys you typed didn't reach the search field. Click the field and type again."
        }
        return editorLive ? nil : "The search field isn't taking keys yet. Click it to type."
    }

    /// At most this many held keys (a held-down key repeats).
    static let heldLimit = 64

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
/// No cached editor contents or global event interception.
struct LauncherQueryAnchor: NSViewRepresentable {
    let wantsQuery: Bool
    @Binding var focused: Bool
    var prepareReturn: AOMComposition.Prepare? = nil

    final class Marker: NSView {
        var wantsQuery = true
        var focus: (() -> Void)?
        var prepareReturn: AOMComposition.Prepare?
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
        view.prepareReturn = prepareReturn
    }

    static func dismantleNSView(_ view: Marker, coordinator: ()) {
        view.focus = nil
        view.prepareReturn = nil
        if let panel = view.window as? AOMLauncherPanel, panel.queryMarker === view { panel.queryMarker = nil }
    }
}

/// 7.53: the keys typed before the query's editor is live. Pure, so the
/// order, what is dropped and what is never replayed can be checked without
/// a window; `AOMLauncherPanel` holds `NSEvent`s in one.
struct LauncherEarlyKeys<Key> {
    private(set) var held: [Key] = []

    /// A key while holding. Returns what goes to the query now, in order:
    /// nothing until the editor is live, then the held keys and this one.
    mutating func receive(_ key: Key, _ kind: LauncherKeyboardHandoff.EarlyKey, editorLive: Bool) -> [Key] {
        switch kind {
        case .pass, .drop:
            return []
        case .text, .erase:
            if editorLive {
                let out = held + [key]
                held.removeAll()
                return out
            }
            if kind == .erase {
                if !held.isEmpty { held.removeLast() }
            } else if held.count < LauncherKeyboardHandoff.heldLimit {
                held.append(key)
            }
            return []
        }
    }

    /// The opening is done. Held keys go to the query only if it owns the
    /// editor; otherwise (a reveal past the deadline, a closed launcher) they
    /// are dropped, never sent to whatever else would receive them.
    mutating func finish(editorLive: Bool) -> [Key] {
        let out = editorLive ? held : []
        held.removeAll()
        return out
    }

    mutating func discard() { held.removeAll() }
}
