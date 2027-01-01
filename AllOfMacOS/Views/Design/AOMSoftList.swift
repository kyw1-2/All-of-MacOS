import AppKit
import SwiftUI

// 9.0: a list row's selection as a soft, round plate in the page's colour,
// where the system draws a solid bar with near-square corners. The list stays
// the system's: arrow keys, type-to-select, dragging and VoiceOver work as
// they do in Mail.
//
//     List(selection: $id) {
//         ForEach(items) { row($0).aomRowPlate(id == $0.id) }
//     }
//     .aomSoftSelection()

extension View {
    /// On the list: the system's highlight off, so the rows' plates show.
    func aomSoftSelection() -> some View { background(AOMListHighlightOff().accessibilityHidden(true)) }

    /// On a row: the plate behind it while it is selected. `ringed`: its menu
    /// is open although it isn't, or the keys are on it while others are picked.
    func aomRowPlate(_ selected: Bool, ringed: Bool = false, tint: AOMTint? = nil, inset: CGFloat = AOMSpace.x2) -> some View {
        listRowBackground(AOMRowPlate(selected: selected, ringed: ringed, tint: tint, inset: inset))
    }
}

/// The plate itself, for custom lists too.
struct AOMRowPlate: View {
    let selected: Bool
    var ringed = false
    /// The page's own colour unless the row stands for another one.
    var tint: AOMTint?
    var inset: CGFloat = 0
    var radius: CGFloat = AOMRadius.well
    @Environment(\.colorScheme) private var scheme
    @Environment(\.aomContrast) private var contrast
    // A semantic tint can be supplied explicitly. Selection does not
    // inherit the module icon’s colour.
    static func fill(_ tint: AOMTint?, dark: Bool) -> Color {
        guard let tint else { return AOMColor.chromeSelection }
        // Nearly black on a dark sidebar: plain light instead.
        if dark, tint == .ink { return Color.white.opacity(0.14) }
        return dark ? tint.bottomColor.opacity(0.24) : tint.topColor.opacity(0.16)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if selected || ringed {
            shape.fill(selected ? Self.fill(tint, dark: scheme == .dark) : .clear)
                .overlay {
                    if ringed { shape.strokeBorder(AOMColor.strongLine, lineWidth: 1) }
                    else if contrast == .increased { shape.strokeBorder(AOMColor.strongLine, lineWidth: 1) }
                }
                .padding(.horizontal, inset)
                .padding(.vertical, 1)
        } else {
            Color.clear
        }
    }
}

/// Turns the enclosing table's own selection drawing off. If AppKit ever
/// builds the list another way, the system's highlight simply stays.
private struct AOMListHighlightOff: NSViewRepresentable {
    func makeNSView(context: Context) -> Finder { Finder() }
    func updateNSView(_ view: Finder, context: Context) { view.apply() }

    final class Finder: NSView {
        private weak var table: NSTableView?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); apply() }
        override func layout() { super.layout(); apply() }

        private var isWaiting = false

        /// 9.16: this is called in the middle of SwiftUI's own update. A table
        /// changed there selects its rows again, and SwiftUI wrote the selection
        /// back while it was drawing: "Publishing changes from within view
        /// updates is not allowed", six times for one visit to Folder Rules. It
        /// is changed on the next turn, before anybody sees it.
        func apply() {
            guard window != nil, !isWaiting else { return }
            if table?.window == nil { table = nearestTable() }
            guard let table, table.selectionHighlightStyle != .none || table.floatsGroupRows else { return }
            isWaiting = true
            DispatchQueue.main.async { [weak self] in
                self?.isWaiting = false
                self?.change()
            }
        }

        private func change() {
            guard window != nil, let table else { return }
            if table.selectionHighlightStyle != .none { table.selectionHighlightStyle = .none }
            // A header that stays at the top is a grey strip with a hard line,
            // across the round corners of the card the list is in.
            if table.floatsGroupRows { table.floatsGroupRows = false }
        }

        /// The table drawn where this view sits behind the list.
        private func nearestTable() -> NSTableView? {
            let place = convert(bounds, to: nil).insetBy(dx: 2, dy: 2)
            guard !place.isEmpty else { return nil }
            var ancestor = superview
            while let view = ancestor {
                if let hit = Self.table(in: view, over: place) { return hit }
                ancestor = view.superview
            }
            return nil
        }

        private static func table(in view: NSView, over place: NSRect) -> NSTableView? {
            if let table = view as? NSTableView {
                guard let scroll = table.enclosingScrollView else { return nil }
                return scroll.convert(scroll.bounds, to: nil).intersects(place) ? table : nil
            }
            for child in view.subviews {
                if let hit = table(in: child, over: place) { return hit }
            }
            return nil
        }
    }
}
