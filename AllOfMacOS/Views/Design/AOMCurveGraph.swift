import AppKit
import SwiftUI

struct AOMCurvePoint: Equatable {
    var x: Double
    var y: Double
}

/// 9.4 (U10): where the points of a curve may go. The equalizer and the fans
/// share it. Pure.
struct AOMCurveRules: Equatable {
    var x: ClosedRange<Double>
    var y: ClosedRange<Double>
    var xStep = 1.0
    var yStep = 1.0
    /// With ⇧.
    var fineStep = 0.1
    /// Points keep this distance and push each other; nil: each stays where it is across.
    var gap: Double?
    /// None is lower than the one before it.
    var rises = false
    /// Nothing goes under it.
    var floor: Double?

    private var low: Double { min(max(y.lowerBound, floor ?? y.lowerBound), y.upperBound) }

    func moved(_ points: [AOMCurvePoint], _ index: Int, to target: AOMCurvePoint, all: Bool = false) -> [AOMCurvePoint] {
        guard points.indices.contains(index), target.x.isFinite, target.y.isFinite else { return points }
        var next = points
        if all {
            let ys = points.map(\.y), xs = points.map(\.x)
            let dy = max(min(target.y - points[index].y, y.upperBound - (ys.max() ?? 0)), low - (ys.min() ?? 0))
            let dx = gap == nil ? 0 : max(min(target.x - points[index].x, x.upperBound - (xs.max() ?? 0)), x.lowerBound - (xs.min() ?? 0))
            for place in next.indices {
                next[place].x += dx
                next[place].y += dy
            }
            return next
        }
        if let gap {
            let room = x.lowerBound + gap * Double(index)...x.upperBound - gap * Double(points.count - 1 - index)
            next[index].x = min(max(target.x, room.lowerBound), room.upperBound)
            for place in next.indices where place > index { next[place].x = max(next[place].x, next[place - 1].x + gap) }
            for place in next.indices.reversed() where place < index { next[place].x = min(next[place].x, next[place + 1].x - gap) }
        }
        next[index].y = min(max(target.y, low), y.upperBound)
        if rises {
            for place in next.indices where place > index { next[place].y = max(next[place].y, next[place - 1].y) }
            for place in next.indices.reversed() where place < index { next[place].y = min(next[place].y, next[place + 1].y) }
        }
        return next
    }

    /// The nearest step, so that a value reads as a number a person would type.
    func rounded(_ point: AOMCurvePoint, fine: Bool) -> AOMCurvePoint {
        let step = fine ? fineStep : yStep
        // 0.1 isn't a number a Double holds: divide by ten, not multiply.
        let y = step < 1 ? (point.y / step).rounded() / (1 / step) : (point.y / step).rounded() * step
        return .init(x: gap == nil ? point.x : (point.x / xStep).rounded() * xStep, y: y)
    }
}

/// A curve with handles. Drag one and its neighbours make room; ⌥ moves all of
/// them, ⇧ goes in small steps. Every handle takes the arrow keys as well.
struct AOMCurveGraph: View {
    struct Mark {
        let at: Double
        let title: String
        var value: String?
    }

    let points: [AOMCurvePoint]
    let rules: AOMCurveRules
    @Binding var chosen: Int
    /// Rounded between the points, or straight as it is worked out.
    var isRound = false
    /// Where nothing is changed. A handle goes back there with a double-click.
    var rest: Double?
    /// What is measured now.
    var now: AOMCurvePoint?
    let xMarks: [Mark]
    let yMarks: [Mark]
    /// "1 kHz +3.5 dB".
    let words: (Int, AOMCurvePoint) -> String
    /// What the handle is called.
    let name: (Int) -> String
    let onChange: ([AOMCurvePoint]) -> Void
    var onEnd: () -> Void = {}

    private struct Grip {
        let index: Int
        let start: [AOMCurvePoint]
        var raw: AOMCurvePoint
        var last: CGPoint
    }

    @State private var grip: Grip?
    @FocusState private var focused: Int?
    @Environment(\.isEnabled) private var isEnabled
    private static let inset = AOMSpace.x3

    var body: some View {
        VStack(spacing: AOMSpace.x1) {
            HStack(alignment: .top, spacing: AOMSpace.x1) {
                GeometryReader { proxy in
                    ForEach(yMarks, id: \.at) { mark in
                        Text(mark.title)
                            .frame(width: proxy.size.width, alignment: .trailing)
                            .position(x: proxy.size.width / 2, y: place(.init(x: rules.x.lowerBound, y: mark.at), proxy.size).y)
                    }
                }
                .frame(width: AOMFeatureSize.curveScale)
                GeometryReader { proxy in plot(proxy.size) }
            }
            HStack(spacing: AOMSpace.x1) {
                Color.clear.frame(width: AOMFeatureSize.curveScale)
                GeometryReader { proxy in
                    ForEach(xMarks, id: \.at) { mark in
                        VStack(spacing: 0) {
                            Text(mark.title)
                            if let value = mark.value { Text(value).foregroundStyle(AOMColor.text) }
                        }
                        .fixedSize()
                        .position(x: place(.init(x: mark.at, y: rules.y.lowerBound), proxy.size).x, y: proxy.size.height / 2)
                    }
                }
            }
            .frame(height: xMarks.contains { $0.value != nil } ? AOMFeatureSize.curveLabels * 2 : AOMFeatureSize.curveLabels)
        }
        .aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide)
        .opacity(isEnabled ? 1 : AOMRowControlMetrics.dependentOpacity)
        .accessibilityElement(children: .contain)
    }

    private func place(_ point: AOMCurvePoint, _ size: CGSize) -> CGPoint {
        let across = (point.x - rules.x.lowerBound) / max(rules.x.upperBound - rules.x.lowerBound, 0.0001)
        let up = (point.y - rules.y.lowerBound) / max(rules.y.upperBound - rules.y.lowerBound, 0.0001)
        return CGPoint(x: Self.inset + CGFloat(across) * max(0, size.width - 2 * Self.inset),
                       y: Self.inset + CGFloat(1 - min(max(up, 0), 1)) * max(0, size.height - 2 * Self.inset))
    }

    private func plot(_ size: CGSize) -> some View {
        ZStack {
            Canvas { context, size in draw(context, size) }
                .accessibilityHidden(true)
            ForEach(points.indices, id: \.self) { index in
                handle(index).position(place(points[index], size))
            }
            if let index = grip?.index ?? focused, points.indices.contains(index) { plate(index, size) }
        }
        .contentShape(Rectangle())
        .gesture(drag(size))
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize) {
        for mark in yMarks {
            let y = place(.init(x: rules.x.lowerBound, y: mark.at), size).y
            context.fill(Path(CGRect(x: 0, y: y - 0.5, width: size.width, height: 1)), with: .color(AOMColor.hairline))
        }
        if let floor = rules.floor, floor > rules.y.lowerBound {
            let y = place(.init(x: rules.x.lowerBound, y: floor), size).y
            context.fill(Path(CGRect(x: 0, y: y - 0.5, width: size.width, height: 1)), with: .color(AOMColor.strongLine))
        }
        let line = curve(size)
        if let first = points.first, let last = points.last {
            // Between the curve and where nothing is changed.
            let base = place(.init(x: first.x, y: rest ?? rules.y.lowerBound), size).y
            // A line that runs level to both sides is filled to both sides.
            let ends = isRound ? (first.x, last.x) : (rules.x.lowerBound, rules.x.upperBound)
            var area = line
            area.addLine(to: CGPoint(x: place(.init(x: ends.1, y: 0), size).x, y: base))
            area.addLine(to: CGPoint(x: place(.init(x: ends.0, y: 0), size).x, y: base))
            area.closeSubpath()
            context.fill(area, with: .color(AOMColor.dropWash))
        }
        context.stroke(line, with: .color(AOMColor.accent), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        if let now, rules.x.contains(now.x) {
            let point = place(now, size)
            context.fill(Path(CGRect(x: point.x - 0.5, y: 0, width: 1, height: size.height)), with: .color(AOMColor.textGuide))
            context.fill(Path(ellipseIn: CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)), with: .color(AOMColor.text))
        }
    }

    private func curve(_ size: CGSize) -> Path {
        Path { path in
            let places = points.map { place($0, size) }
            guard let first = places.first, let last = places.last else { return }
            if !isRound {
                // As the fans follow it: level before the first point and after the last.
                path.move(to: CGPoint(x: place(.init(x: rules.x.lowerBound, y: 0), size).x, y: first.y))
                places.forEach { path.addLine(to: $0) }
                path.addLine(to: CGPoint(x: place(.init(x: rules.x.upperBound, y: 0), size).x, y: last.y))
                return
            }
            path.move(to: first)
            for (from, to) in zip(places, places.dropFirst()) {
                let middle = (from.x + to.x) / 2
                path.addCurve(to: to, control1: CGPoint(x: middle, y: from.y), control2: CGPoint(x: middle, y: to.y))
            }
        }
    }

    private func handle(_ index: Int) -> some View {
        Circle()
            .fill(chosen == index || focused == index ? AOMColor.accent : AOMColor.object)
            .overlay(Circle().strokeBorder(AOMColor.accent, lineWidth: 2))
            .frame(width: AOMFeatureSize.curveHandle, height: AOMFeatureSize.curveHandle)
            .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
            .contentShape(Rectangle())
            .focusable(isEnabled)
            .focused($focused, equals: index)
            .focusEffectDisabled()
            .aomFocusRing(focused == index, radius: AOMRadius.control)
            .onChange(of: focused) { _, next in if next == index { chosen = index } }
            .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow], phases: [.down, .repeat]) { key($0, index) }
            .simultaneousGesture(TapGesture(count: 2).onEnded { reset(index) })
            .contextMenu {
                if let rest {
                    Button("Reset \(name(index))") { reset(index) }.disabled(points[index].y == rest)
                }
            }
            .accessibilityElement()
            .accessibilityLabel(name(index))
            .accessibilityValue(words(index, points[index]))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: step(index, up: 1)
                case .decrement: step(index, up: -1)
                @unknown default: break
                }
            }
    }

    private func plate(_ index: Int, _ size: CGSize) -> some View {
        let point = place(points[index], size)
        return Text(words(index, points[index]))
            .aomText(AOMFont.callout.weight(.semibold).monospacedDigit(), AOMColor.text)
            .padding(.horizontal, AOMSpace.x2)
            .padding(.vertical, AOMSpace.x0_5)
            .background(AOMColor.object, in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous).strokeBorder(AOMColor.hairline))
            .fixedSize()
            // Beside the handle, inside the graph.
            .position(x: min(max(point.x, AOMSpace.x12), max(AOMSpace.x12, size.width - AOMSpace.x12)),
                      y: point.y < AOMSpace.x10 ? point.y + AOMSpace.x6 : point.y - AOMSpace.x6)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    // MARK: Moving

    private func drag(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard isEnabled, !points.isEmpty else { return }
                var now = grip ?? begin(at: value.startLocation, size)
                let flags = NSEvent.modifierFlags, isFine = flags.contains(.shift)
                let part = isFine ? 0.2 : 1.0
                let wide = max(1, size.width - 2 * Self.inset), high = max(1, size.height - 2 * Self.inset)
                now.raw.x += Double((value.location.x - now.last.x) / wide) * (rules.x.upperBound - rules.x.lowerBound) * part
                now.raw.y -= Double((value.location.y - now.last.y) / high) * (rules.y.upperBound - rules.y.lowerBound) * part
                // Coming back from beyond the edge starts at the edge.
                now.raw.x = min(max(now.raw.x, rules.x.lowerBound), rules.x.upperBound)
                now.raw.y = min(max(now.raw.y, rules.y.lowerBound), rules.y.upperBound)
                now.last = value.location
                grip = now
                send(rules.moved(now.start, now.index, to: rules.rounded(now.raw, fine: isFine), all: flags.contains(.option)))
            }
            .onEnded { _ in
                let moved = grip.map { $0.start != points } ?? false
                grip = nil
                if moved { onEnd() }
            }
    }

    private func begin(at location: CGPoint, _ size: CGSize) -> Grip {
        let index = points.indices.min { distance($0, location, size) < distance($1, location, size) } ?? 0
        chosen = index
        return Grip(index: index, start: points, raw: points[index], last: location)
    }

    private func distance(_ index: Int, _ location: CGPoint, _ size: CGSize) -> CGFloat {
        let point = place(points[index], size)
        return rules.gap == nil ? abs(point.x - location.x) : hypot(point.x - location.x, point.y - location.y)
    }

    private func key(_ press: KeyPress, _ index: Int) -> KeyPress.Result {
        guard isEnabled else { return .ignored }
        let all = press.modifiers.contains(.option), fine = press.modifiers.contains(.shift)
        switch press.key {
        case .upArrow: step(index, up: 1, fine: fine, all: all)
        case .downArrow: step(index, up: -1, fine: fine, all: all)
        case .leftArrow, .rightArrow:
            let way = press.key == .rightArrow ? 1 : -1
            guard rules.gap != nil else {
                // Where points stand still across, the keys go to the next one.
                guard points.indices.contains(index + way) else { return .ignored }
                focused = index + way
                return .handled
            }
            step(index, across: Double(way), all: all)
        default: return .ignored
        }
        return .handled
    }

    private func step(_ index: Int, up: Double = 0, across: Double = 0, fine: Bool = false, all: Bool = false) {
        guard isEnabled, points.indices.contains(index) else { return }
        chosen = index
        var target = points[index]
        target.y += up * (fine ? rules.fineStep : rules.yStep)
        target.x += across * rules.xStep
        if up != 0 { target.y = rules.rounded(target, fine: fine || rules.fineStep < rules.yStep && target.y != target.y.rounded()).y }
        let next = rules.moved(points, index, to: target, all: all)
        guard next != points else { return }
        onChange(next)
        onEnd()
    }

    private func reset(_ index: Int) {
        guard isEnabled, let rest, points.indices.contains(index), points[index].y != rest else { return }
        onChange(rules.moved(points, index, to: .init(x: points[index].x, y: rest)))
        onEnd()
    }

    private func send(_ next: [AOMCurvePoint]) {
        if next != points { onChange(next) }
    }
}
