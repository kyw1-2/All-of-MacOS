import AppKit
import SwiftUI

/// 9.3 (U8): F6 goes round the parts of the window: the sidebar, the list, the
/// inspector and the action bar; ⇧F6 goes back. A part with nothing that takes
/// keys is passed over.
@MainActor
enum AOMWindowParts {
    enum Part: Int, CaseIterable { case sidebar, list, inspector, bar }

    /// Lies behind a part and says where it is.
    final class Marker: NSView {
        var part = Part.list
        /// How it takes the keys, where nothing of AppKit's stands in it.
        var take: (() -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        var place: NSRect { convert(bounds, to: nil) }
    }

    private static var last: (window: ObjectIdentifier, part: Part)?

    /// Pure: the parts to try, from the one after `current`.
    static func order(from current: Part?, backwards: Bool) -> [Part] {
        let all = backwards ? Array(Part.allCases.reversed()) : Part.allCases
        guard let current, let at = all.firstIndex(of: current) else { return all }
        return Array(all[(at + 1)...] + all[..<at])
    }

    static func move(in window: NSWindow?, backwards: Bool = false) {
        guard let window else { return }
        for part in order(from: current(in: window), backwards: backwards) where take(part, in: window) { return }
    }

    @discardableResult
    static func take(_ part: Part, in window: NSWindow) -> Bool {
        guard let content = window.contentView else { return false }
        let views = tree(content), found = markers(views)
        // A page that says how comes before the frame it stands in.
        for marker in found.filter({ $0.part == part }).sorted(by: { $0.take != nil && $1.take == nil }) {
            if let own = marker.take {
                own()
            } else {
                let elsewhere = found.filter { $0.part != part && marker.place.contains($0.place) }.map(\.place)
                guard let view = responder(in: marker.place, except: elsewhere, of: views), window.makeFirstResponder(view) else { continue }
            }
            last = (ObjectIdentifier(window), part)
            return true
        }
        return false
    }

    /// Where the keys are. SwiftUI's own focus says only the whole window: then
    /// it is the part F6 went to last.
    static func current(in window: NSWindow) -> Part? {
        let remembered = last.flatMap { $0.window == ObjectIdentifier(window) ? $0.part : nil }
        guard let content = window.contentView else { return remembered }
        var view = window.firstResponder as? NSView
        if let text = view as? NSText, text.isFieldEditor { view = text.delegate as? NSView ?? view }
        guard let view, view !== content, view.window === window else { return remembered }
        let place = shown(view)
        // The smallest one it is in: the inspector lies in the page.
        return markers(tree(content)).filter { $0.place.contains(NSPoint(x: place.midX, y: place.midY)) }
            .min { $0.place.width * $0.place.height < $1.place.width * $1.place.height }?.part ?? remembered
    }

    /// Its own part that shows, in the window: since macOS 14 `visibleRect` can
    /// reach past a view's bounds.
    private static func shown(_ view: NSView) -> NSRect { view.convert(view.visibleRect.intersection(view.bounds), to: nil) }

    private static func responder(in place: NSRect, except elsewhere: [NSRect], of views: [NSView]) -> NSView? {
        let inside = views.filter { view in
            guard view.acceptsFirstResponder, !(view is Marker), view is NSTableView || view is NSTextView || view.canBecomeKeyView else { return false }
            let rect = shown(view), middle = NSPoint(x: rect.midX, y: rect.midY)
            return !rect.isEmpty && place.contains(middle) && !elsewhere.contains { $0.contains(middle) }
        }
        return inside.first { $0 is NSTableView } ?? inside.first
    }

    private static func markers(_ views: [NSView]) -> [Marker] { views.compactMap { $0 as? Marker }.filter { !$0.place.isEmpty } }

    /// What is shown, from the window down.
    private static func tree(_ view: NSView) -> [NSView] { view.isHidden ? [] : [view] + view.subviews.flatMap(tree) }
}

private struct AOMWindowPartMarker: NSViewRepresentable {
    let part: AOMWindowParts.Part
    let take: (() -> Void)?

    func makeNSView(context: Context) -> AOMWindowParts.Marker { AOMWindowParts.Marker() }
    func updateNSView(_ view: AOMWindowParts.Marker, context: Context) { (view.part, view.take) = (part, take) }
}

extension View {
    /// Where F6 stops. `take` puts the keys there, for what SwiftUI draws itself.
    func aomWindowPart(_ part: AOMWindowParts.Part, take: (() -> Void)? = nil) -> some View {
        background { AOMWindowPartMarker(part: part, take: take).accessibilityHidden(true) }
    }
}
