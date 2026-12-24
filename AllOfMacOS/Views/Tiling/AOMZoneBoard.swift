import AOMCore
import AppKit
import SwiftUI

/// A display's zones drawn together (9.4). Drag the border two zones share and
/// both move, with no gap; click the chosen zone and it is two; the arrows move
/// a border the Tab key is on. One zone at a time in two squares came before,
/// with a grip in one corner and numbers for the rest.
struct AOMZoneBoard: View {
    @Binding var zones: [CustomSnapZone]
    @Binding var selectedID: UUID?
    /// Where windows go, or where they are let go.
    let goes: Bool
    /// The usable display in points, for steps that mean points.
    let display: CGSize
    /// Called before a change, so it can be undone.
    let willChange: () -> Void
    let most: Int

    @State private var drag: Drag?
    /// Where the chosen zone would be divided, under the pointer.
    @State private var cut: Cut?
    @State private var borderID: String?
    @FocusState private var focused: Bool
    @Environment(\.aomReduceMotion) private var reduceMotion

    private struct Drag { let zones: [CustomSnapZone]; let rects: [CGRect]; let border: AOMZoneGrid.Border? }
    private struct Cut: Equatable { let at: CGPoint; let isUpright: Bool }

    /// Snapping within this many points of the drawing.
    private static let reach: CGFloat = 8
    private static let space = "aom.zones"

    private var chosen: Int? { zones.firstIndex { $0.id == selectedID } }

    /// What is drawn: the chosen zone's own layout, or every drop area.
    private var shown: [Int] {
        guard goes else { return zones.indices.filter { zones[$0].isEnabled || $0 == chosen } }
        let on = zones.indices.filter { zones[$0].isEnabled && zones[$0].targetDisplay == (chosen.map { zones[$0].targetDisplay } ?? "pointer") || $0 == chosen }
        guard let first = chosen.flatMap(on.firstIndex(of:)) ?? on.indices.first else { return [] }
        return AOMZoneGrid.company(of: first, in: on.map { zones[$0].target }).map { on[$0] }
    }

    private func rect(_ index: Int) -> CGRect { goes ? zones[index].target : zones[index].drop }

    var body: some View {
        let shown = shown, rects = shown.map(rect)
        // Drop areas are apart on purpose; only the places windows go share borders.
        let borders = goes ? AOMZoneGrid.borders(rects) : []
        GeometryReader { proxy in
            let size = proxy.size
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous).fill(AOMTint.color(AOMTint.desktop))
                ForEach(shown, id: \.self) { index in
                    if zones.indices.contains(index) { zone(index, in: size, shown: shown) }
                }
                ForEach(borders) { border in handle(border, in: size, shown: shown) }
                if let cut, let chosen { line(cut, in: rect(chosen), size: size) }
            }
            .coordinateSpace(.named(Self.space))
        }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onChange(of: focused) { _, now in if !now { borderID = nil } }
        .onChange(of: selectedID) { _, _ in cut = nil }
        .onKeyPress(phases: [.down, .repeat]) { press($0, borders: borders, shown: shown) }
        .overlay {
            RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
                .strokeBorder(focused ? AnyShapeStyle(AOMColor.accent) : AnyShapeStyle(AOMColor.hairline), lineWidth: focused ? 2 : 1)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(goes ? "Where windows go" : "Where windows are dropped")
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("tiling.zones", ["shown": shown.count, "borders": borders.count])
#endif
    }

    // MARK: A zone

    private func zone(_ index: Int, in size: CGSize, shown: [Int]) -> some View {
        let zone = zones[index], isChosen = zone.id == selectedID, part = rect(index)
        let frame = CGRect(x: part.minX * size.width, y: part.minY * size.height, width: part.width * size.width, height: part.height * size.height).insetBy(dx: 2, dy: 2)
        let shape = RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
        return shape.fill(.white.opacity(isChosen ? AOMDim.hover : AOMDim.off))
            .overlay { shape.strokeBorder(.white.opacity(isChosen ? 1 : AOMDim.behind), lineWidth: 1) }
            .overlay {
                VStack(spacing: 0) {
                    Text(zone.name).font(AOMFont.callout.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                    if frame.height > 44, zone.name != CustomSnapZone.sizeText(part) {
                        Text(CustomSnapZone.sizeText(part)).font(AOMFont.caption.monospacedDigit())
                    }
                }
                .foregroundStyle(.black.opacity(isChosen ? 0.86 : 0.78))
                .padding(.horizontal, AOMSpace.x1)
            }
            .overlay(alignment: .bottomTrailing) { if isChosen { corner(index, in: size) } }
            .opacity(zone.isEnabled ? 1 : AOMRowControlMetrics.dependentOpacity)
            .contentShape(shape)
            .frame(width: max(8, frame.width), height: max(8, frame.height))
            .onContinuousHover(coordinateSpace: .named(Self.space)) { hover in
                guard case .active(let at) = hover, isChosen, goes, drag == nil, zones.count < most else { cut = nil; return }
                cut = cutting(index, at: at, size: size)
            }
            .gesture(moving(index, in: size, shown: shown))
            .offset(x: frame.minX, y: frame.minY)
            .zIndex(isChosen ? 1 : 0)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(zone.name), \(Int((part.width * 100).rounded())) by \(Int((part.height * 100).rounded())) percent")
            .accessibilityAddTraits(.aomSelected(isChosen, base: .isButton))
            .accessibilityAction { selectedID = zone.id }
            .accessibilityActions {
                if goes, zones.count < most {
                    Button("Split into Columns") { divide(index, Cut(at: CGPoint(x: part.midX, y: part.midY), isUpright: true)) }
                    Button("Split into Rows") { divide(index, Cut(at: CGPoint(x: part.midX, y: part.midY), isUpright: false)) }
                }
            }
    }

    /// A press chooses the zone, or divides the one chosen; a drag moves it.
    private func moving(_ index: Int, in size: CGSize, shown: [Int]) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
            .onChanged { value in
                focused = true
                guard drag != nil || hypot(value.translation.width, value.translation.height) > 3, zones.indices.contains(index) else { return }
                if drag == nil { begin(nil, shown: shown); selectedID = zones[index].id; cut = nil }
                guard let start = drag?.zones[index] else { return }
                let from = goes ? start.target : start.drop
                var to = from.offsetBy(dx: value.translation.width / size.width, dy: value.translation.height / size.height)
                to.origin.x = snapped(edges: (to.minX, to.maxX), isUpright: true, except: index, size: size) ?? to.minX
                to.origin.y = snapped(edges: (to.minY, to.maxY), isUpright: false, except: index, size: size) ?? to.minY
                put(to, at: index, from: start)
            }
            .onEnded { value in
                defer { drag = nil }
                guard drag == nil, zones.indices.contains(index) else { return }
                if selectedID != zones[index].id { selectedID = zones[index].id; return }
                if goes, let cut = cutting(index, at: value.location, size: size) { divide(index, cut) }
            }
    }

    private func corner(_ index: Int, in size: CGSize) -> some View {
        Image(systemName: "arrow.up.left.and.arrow.down.right")
            .font(AOMFont.badge.weight(.bold)).foregroundStyle(.white)
            .frame(width: AOMIcon.row, height: AOMIcon.row)
            .background(.black.opacity(0.6), in: Circle())
            .padding(AOMSpace.x1)
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space))
                .onChanged { value in
                    if drag == nil { begin(nil, shown: []); cut = nil }
                    guard let start = drag?.zones[index] else { return }
                    let from = goes ? start.target : start.drop
                    let right = snap(from.maxX + value.translation.width / size.width, isUpright: true, except: index, size: size)
                    let bottom = snap(from.maxY + value.translation.height / size.height, isUpright: false, except: index, size: size)
                    let least = AOMZoneGrid.smallest
                    put(CGRect(x: from.minX, y: from.minY, width: min(1 - from.minX, max(least, right - from.minX)), height: min(1 - from.minY, max(least, bottom - from.minY))),
                        at: index, from: start)
                }
                .onEnded { _ in drag = nil })
            .help("Drag to resize this zone alone")
            .accessibilityHidden(true)
    }

    private func put(_ rect: CGRect, at index: Int, from start: CustomSnapZone) {
        guard zones.indices.contains(index), zones[index].id == start.id else { return }
        if goes { zones[index] = start.moved(to: rect) } else { zones[index].drop = rect }
    }

    // MARK: Dividing

    private func cutting(_ index: Int, at: CGPoint, size: CGSize) -> Cut? {
        guard size.width > 0, size.height > 0 else { return nil }
        let zone = rect(index)
        let wide = zone.width * display.width >= zone.height * display.height
        let isUpright = wide != NSEvent.modifierFlags.contains(.shift)
        let point = CGPoint(x: snap(at.x / size.width, isUpright: true, except: nil, size: size),
                            y: snap(at.y / size.height, isUpright: false, except: nil, size: size))
        guard AOMZoneGrid.split(zone, at: point, isUpright: isUpright) != nil else { return nil }
        return Cut(at: point, isUpright: isUpright)
    }

    private func divide(_ index: Int, _ cut: Cut) {
        guard zones.count < most, zones.indices.contains(index), let (one, two) = zones[index].divided(at: cut.at, isUpright: cut.isUpright) else { return }
        willChange()
        zones[index] = one
        zones.insert(two, at: index + 1)
        selectedID = two.id
        self.cut = nil
    }

    private func line(_ cut: Cut, in zone: CGRect, size: CGSize) -> some View {
        Path { path in
            if cut.isUpright {
                path.move(to: CGPoint(x: cut.at.x * size.width, y: zone.minY * size.height + 4))
                path.addLine(to: CGPoint(x: cut.at.x * size.width, y: zone.maxY * size.height - 4))
            } else {
                path.move(to: CGPoint(x: zone.minX * size.width + 4, y: cut.at.y * size.height))
                path.addLine(to: CGPoint(x: zone.maxX * size.width - 4, y: cut.at.y * size.height))
            }
        }
        .stroke(.black.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
        .zIndex(2)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: A border

    private func handle(_ border: AOMZoneGrid.Border, in size: CGSize, shown: [Int]) -> some View {
        let isKeyed = focused && borderID == border.id
        let long = (border.to - border.from) * (border.isUpright ? size.height : size.width)
        let grip = min(28, long * 0.5)
        return Capsule().fill(isKeyed ? AnyShapeStyle(AOMColor.accent) : AnyShapeStyle(.white))
            .overlay { Capsule().strokeBorder(.black.opacity(0.25), lineWidth: 0.5) }
            .frame(width: border.isUpright ? (isKeyed ? 6 : 4) : grip, height: border.isUpright ? grip : (isKeyed ? 6 : 4))
            .frame(width: border.isUpright ? 14 : max(1, long), height: border.isUpright ? max(1, long) : 14)
            .contentShape(Rectangle())
            .aomResizeCursor(isUpright: border.isUpright)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space))
                .onChanged { value in
                    if drag == nil { begin(border, shown: shown); borderID = border.id; focused = true }
                    let along = border.isUpright ? value.location.x / size.width : value.location.y / size.height
                    // The two zones it parts are no guide to themselves.
                    let own = Set((border.before + border.after).map { shown[$0] })
                    move(to: snap(along, isUpright: border.isUpright, excluding: own, size: size), shown: shown)
                }
                .onEnded { _ in drag = nil })
            .position(x: border.isUpright ? border.position * size.width : (border.from + border.to) / 2 * size.width,
                      y: border.isUpright ? (border.from + border.to) / 2 * size.height : border.position * size.height)
            .zIndex(3)
            .help("Drag to move both sides")
            .accessibilityElement()
            .accessibilityLabel(border.isUpright ? "Upright border" : "Level border")
            .accessibilityValue("\(Int((border.position * 100).rounded())) percent")
            .accessibilityAdjustableAction { direction in step(border, by: direction == .increment ? 10 : -10, shown: shown) }
    }

    private func begin(_ border: AOMZoneGrid.Border?, shown: [Int]) {
        willChange()
        drag = Drag(zones: zones, rects: shown.map { zones[$0].target }, border: border)
    }

    private func move(to position: Double, shown: [Int]) {
        guard let drag, let border = drag.border else { return }
        lay(AOMZoneGrid.moved(border, to: position, in: drag.rects), over: drag.zones, shown: shown)
    }

    private func lay(_ rects: [CGRect], over before: [CustomSnapZone], shown: [Int]) {
        for (place, index) in shown.enumerated() where zones.indices.contains(index) && before.indices.contains(index) && rects.indices.contains(place) {
            zones[index] = before[index].moved(to: rects[place])
        }
    }

    private func step(_ border: AOMZoneGrid.Border, by points: CGFloat, shown: [Int]) {
        willChange()
        let share = points / max(1, border.isUpright ? display.width : display.height)
        lay(AOMZoneGrid.moved(border, to: border.position + share, in: shown.map { zones[$0].target }), over: zones, shown: shown)
    }

    // MARK: Snapping and keys

    /// To the thirds, halves and quarters and the other zones' edges; ⌘ held lets it go anywhere.
    private func snap(_ value: Double, isUpright: Bool, excluding: Set<Int>, size: CGSize) -> Double {
        let others = zones.indices.filter { !excluding.contains($0) && zones[$0].isEnabled }.map(rect)
        let guides = AOMZoneGrid.guides(others, isUpright: isUpright)
        return AOMZoneGrid.snapped(value, to: guides, reach: Self.reach / max(1, isUpright ? size.width : size.height), isOff: NSEvent.modifierFlags.contains(.command))
    }

    private func snap(_ value: Double, isUpright: Bool, except index: Int?, size: CGSize) -> Double {
        snap(value, isUpright: isUpright, excluding: index.map { [$0] } ?? [], size: size)
    }

    /// Where a zone moved whole begins, once either of its edges snaps.
    private func snapped(edges: (CGFloat, CGFloat), isUpright: Bool, except index: Int, size: CGSize) -> CGFloat? {
        let length = edges.1 - edges.0
        let near = snap(edges.0, isUpright: isUpright, except: index, size: size), far = snap(edges.1, isUpright: isUpright, except: index, size: size)
        let start = near != edges.0 ? near : far != edges.1 ? far - length : edges.0
        return min(max(0, start), 1 - length)
    }

    private func press(_ press: KeyPress, borders: [AOMZoneGrid.Border], shown: [Int]) -> KeyPress.Result {
        let at = borders.firstIndex { $0.id == borderID }
        switch press.key {
        case .tab:
            let back = press.modifiers.contains(.shift)
            let next = at.map { back ? $0 - 1 : $0 + 1 } ?? (back ? -1 : 0)
            // Past the last border the keys go on through the sheet.
            guard borders.indices.contains(next) else { borderID = nil; return .ignored }
            borderID = borders[next].id
        case .leftArrow, .rightArrow, .upArrow, .downArrow:
            let isLevel = press.key == .leftArrow || press.key == .rightArrow
            let points: CGFloat = (press.modifiers.contains(.command) ? 1 : 10) * (press.key == .leftArrow || press.key == .upArrow ? -1 : 1)
            if let at {
                guard borders[at].isUpright == isLevel else { return .handled }
                step(borders[at], by: points, shown: shown)
            } else if let chosen {
                willChange()
                let by = points / max(1, isLevel ? display.width : display.height)
                var to = rect(chosen)
                if isLevel { to.origin.x = min(max(0, to.minX + by), 1 - to.width) } else { to.origin.y = min(max(0, to.minY + by), 1 - to.height) }
                put(to, at: chosen, from: zones[chosen])
            } else { return .ignored }
        default: return .ignored
        }
        return .handled
    }
}

private extension View {
    /// The pointer over a border: the two-headed arrow of a split view.
    func aomResizeCursor(isUpright: Bool) -> some View {
        onHover { inside in
            if inside { (isUpright ? NSCursor.resizeLeftRight : .resizeUpDown).push() } else { NSCursor.pop() }
        }
    }
}
