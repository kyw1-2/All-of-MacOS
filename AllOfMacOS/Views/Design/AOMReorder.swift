import AOMCore
import AppKit
import SwiftUI

/// 9.3 (U3): a short list whose order means something. The handle at a row's
/// start drags it; the arrow keys on the handle, Move Up and Move Down in the
/// row's menu, and VoiceOver do the same without a pointer.
struct AOMReorderStack<Item: Identifiable, Row: View>: View {
    let items: [Item]
    var spacing: CGFloat = 0
    /// For one that can have hundreds of rows, in a scroll view of its own.
    var isLong = false
    /// False: it stays where it is, after those that can be moved.
    var canMove: (Item) -> Bool = { _ in true }
    /// What VoiceOver and the handle's help call the row.
    let name: (Item) -> String
    /// `to`: its index in the list as it is afterwards.
    let move: (_ from: Int, _ to: Int) -> Void
    /// `moves`: Move Up and Move Down for the row's own menu.
    @ViewBuilder let row: (_ item: Item, _ index: Int, _ handle: AOMReorderHandle) -> Row

    @State private var heights: [Item.ID: CGFloat] = [:]
    @State private var held: (id: Item.ID, offset: CGFloat)?

    var body: some View {
        // Rows that stay: those that can be moved come first.
        let free = items.prefix(while: canMove).count
        let plan = held.flatMap { held in
            items.firstIndex { $0.id == held.id }.flatMap { index in
                AOMReorderPlan(from: index, heights: rowHeights(free), spacing: spacing)
            }
        }
        let rows = ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
            let isHeld = held?.id == item.id
            row(item, index, handle(item, at: index, of: free))
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { heights[item.id] = $0 }
                .background { if isHeld { RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous).fill(AOMColor.raised) } }
                .offset(y: index < free ? plan?.shift(index, offset: held?.offset ?? 0) ?? 0 : 0)
                .zIndex(isHeld ? 1 : 0)
                .animation(isHeld || held == nil ? nil : AOMMotion.quick, value: plan?.target(held?.offset ?? 0))
                .accessibilityElement(children: .contain)
                .accessibilityActions {
                    if index < free {
                        if index > 0 { Button("Move Up") { move(index, index - 1) } }
                        if index + 1 < free { Button("Move Down") { move(index, index + 1) } }
                    }
                }
        }
        if isLong {
            LazyVStack(alignment: .leading, spacing: spacing) { rows }
        } else {
            VStack(alignment: .leading, spacing: spacing) { rows }
        }
    }

    /// A row that was never on the screen is taken to be as high as the others.
    private func rowHeights(_ count: Int) -> [CGFloat] {
        let usual = heights.values.sorted().dropFirst(heights.count / 2).first ?? 0
        return items.prefix(count).map { heights[$0.id] ?? usual }
    }

    private func handle(_ item: Item, at index: Int, of count: Int) -> AOMReorderHandle {
        AOMReorderHandle(name: name(item), index: index, count: count, move: move, held: { offset in
            // The list has changed under the pointer: the drag is over.
            guard items.indices.contains(index), items[index].id == item.id else { return held = nil }
            held = offset.map { (item.id, $0) }
        }, drop: { offset in
            defer { held = nil }
            guard items.indices.contains(index), items[index].id == item.id,
                  let plan = AOMReorderPlan(from: index, heights: rowHeights(count), spacing: spacing) else { return }
            let to = plan.target(offset)
            if to != index { move(index, to) }
        })
    }
}

/// The grip. Drags with 4 points, and scrolls the page it is on near its ends.
struct AOMReorderHandle: View {
    let name: String
    let index: Int
    let count: Int
    let move: (_ from: Int, _ to: Int) -> Void
    /// How far the row is from its place, nil when it is let go of.
    let held: (CGFloat?) -> Void
    let drop: (CGFloat) -> Void
    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled

    private var isAlone: Bool { index >= count || count < 2 }

    var body: some View {
        Image(systemName: "line.3.horizontal")
            .font(AOMFont.callout.weight(.medium))
            .foregroundStyle(isHovering && isEnabled ? AOMColor.text : AOMColor.textGuide)
            .frame(width: AOMIcon.row, height: AOMIcon.hitArea)
            .accessibilityHidden(true)
            .overlay {
                if !isAlone, isEnabled {
                    AOMReorderGrip(label: "Reorder \(name)", held: held, drop: drop) { step in
                        if (0..<count).contains(index + step) { move(index, index + step) }
                    }
                }
            }
            .opacity(isAlone || !isEnabled ? AOMDim.off : 1)
            .onHover { isHovering = $0 }
            .help(isAlone ? "" : "Drag to change the order")
    }

    /// For the row's own menu.
    var actions: [AOMBarAction] {
        guard !isAlone else { return [] }
        var up = AOMBarAction.choice("Move Up", symbol: "arrow.up", startsGroup: true) { move(index, index - 1) }
        up.isEnabled = index > 0
        var down = AOMBarAction.choice("Move Down", symbol: "arrow.down") { move(index, index + 1) }
        down.isEnabled = index + 1 < count
        return [up, down]
    }
    /// The same with the row's own way out at the end.
    func actions(remove title: String, _ run: @escaping @MainActor () -> Void) -> [AOMBarAction] {
        actions + [.choice(title, symbol: "minus.circle", startsGroup: !isAlone, run: run)]
    }
}

/// AppKit's own mouse, so that the page can scroll under a pointer that rests.
private struct AOMReorderGrip: NSViewRepresentable {
    let label: String
    let held: (CGFloat?) -> Void
    let drop: (CGFloat) -> Void
    let step: (Int) -> Void

    func makeNSView(context: Context) -> Grip { Grip() }

    func updateNSView(_ view: Grip, context: Context) {
        (view.held, view.drop, view.step) = (held, drop, step)
        view.setAccessibilityLabel(label)
    }

    final class Grip: NSView {
        var held: (CGFloat?) -> Void = { _ in }
        var drop: (CGFloat) -> Void = { _ in }
        var step: (Int) -> Void = { _ in }
        /// Where the pointer went down, in what scrolls.
        private var start: CGFloat?
        private var isDragging = false
        private var last: NSEvent?
        private var scrolls: Timer?

        override var acceptsFirstResponder: Bool { true }
        override var focusRingMaskBounds: NSRect { bounds }
        override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: AOMRadius.control, yRadius: AOMRadius.control).fill() }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func isAccessibilityElement() -> Bool { true }
        override func accessibilityRole() -> NSAccessibility.Role? { .handle }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

        /// Down is more, whatever way the page counts.
        private func place(_ event: NSEvent) -> CGFloat {
            guard let page = enclosingScrollView?.documentView else { return -event.locationInWindow.y }
            let y = page.convert(event.locationInWindow, from: nil).y
            return page.isFlipped ? y : -y
        }

        override func mouseDown(with event: NSEvent) {
            (start, isDragging, last) = (place(event), false, event)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start else { return }
            last = event
            let offset = place(event) - start
            guard isDragging || abs(offset) >= AOMReorderPlan.threshold else { return }
            if !isDragging { NSCursor.closedHand.push(); isDragging = true }
            held(offset)
            watchEdge(event)
        }

        override func mouseUp(with event: NSEvent) {
            guard isDragging, let start else { return end() }
            let offset = place(event) - start
            end()
            drop(offset)
        }

        override func viewWillMove(toWindow window: NSWindow?) {
            super.viewWillMove(toWindow: window)
            if window == nil { end() }
        }

        private func end() {
            if isDragging { NSCursor.pop(); held(nil) }
            (start, isDragging, last) = (nil, false, nil)
            scrolls?.invalidate(); scrolls = nil
        }

        /// 1: the pointer rests at the lower end of what is shown, -1: at the upper.
        private func edge(_ event: NSEvent) -> CGFloat {
            guard let clip = enclosingScrollView?.contentView else { return 0 }
            let shown = clip.convert(clip.bounds, to: nil), y = event.locationInWindow.y
            if y < shown.minY + AOMReorderPlan.edge { return 1 }
            return y > shown.maxY - AOMReorderPlan.edge ? -1 : 0
        }

        private func watchEdge(_ event: NSEvent) {
            guard edge(event) != 0 else { scrolls?.invalidate(); scrolls = nil; return }
            guard scrolls == nil else { return }
            let timer = Timer(fire: Date(timeIntervalSinceNow: AOMReorderPlan.edgeDelay), interval: 1 / 30, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.scroll() }
            }
            RunLoop.main.add(timer, forMode: .common)
            scrolls = timer
        }

        private func scroll() {
            guard let last, let start, let page = enclosingScrollView, let document = page.documentView else { return end() }
            let clip = page.contentView, way = edge(last) * (document.isFlipped ? 1 : -1)
            let limit = max(0, document.frame.height - clip.bounds.height)
            let y = min(max(clip.bounds.minY + way * 6, 0), limit)
            guard y != clip.bounds.minY else { return }
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y))
            page.reflectScrolledClipView(clip)
            held(place(last) - start)
        }

        override func keyDown(with event: NSEvent) {
            switch event.keyCode {
            case 126: step(-1)
            case 125: step(1)
            default: super.keyDown(with: event)
            }
        }
    }
}
