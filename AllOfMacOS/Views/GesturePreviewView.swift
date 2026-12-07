import AOMCore
import SwiftUI

private struct ThemeColorKey: EnvironmentKey {
    static let defaultValue: Color = .accentColor
}

extension EnvironmentValues {
    var themeColor: Color {
        get { self[ThemeColorKey.self] }
        set { self[ThemeColorKey.self] = newValue }
    }
}

/// The preview of a trackpad gesture. It stops while the Automation page is
/// hidden; only this wrapper's content observes the page's activity.
struct GesturePreviewView: View {
    let gesture: TrackpadGesture
    @Environment(\.aomPageActivity) private var pageActivity

    var body: some View {
        GesturePreviewContent(gesture: gesture, activity: pageActivity)
    }
}

private struct GesturePreviewContent: View {
    let gesture: TrackpadGesture
    @ObservedObject var activity: AOMPageActivity
    @EnvironmentObject var appState: AppState
    /// 3.4.33 audit: this preview looped forever at 30 fps. On an otherwise
    /// idle machine the Gestures page measured 30 % CPU against 7 % on Home,
    /// purely from that loop. It now plays for a few seconds and then rests,
    /// and restarts while the pointer is on it.
    @State private var autoPhase = false
    @State private var hovering = false
    private static let autoPhaseSeconds: UInt64 = 8
    private var animating: Bool { (autoPhase || hovering) && pageActive }
    /// Bumped when the preview comes to rest. A `repeatForever` animation keeps
    /// running after its value turns false (3.6.1: the Automation page held
    /// ~35 % CPU on the main thread, which also delays every keystroke through
    /// AOM's keyboard tap), so the resting preview is rebuilt without it.
    @State private var restGeneration = 0
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 3.4.32 audit: `scenePhase` stays `.active` for an ordered-out
    /// `WindowGroup` window, so this preview used to animate at 30 fps with
    /// nothing on screen. Gate it on real visibility instead.
    @ObservedObject private var uiVisibility = AOMUIVisibility.shared
    /// The Automation page can be kept alive behind another page.
    private var pageActive: Bool { activity.isActive }

    private var animationKey: String { "\(gesture.rawValue)-\(isOnScreen)-\(reduceMotion)" }
    private var isOnScreen: Bool { scenePhase == .active && uiVisibility.anyWindowVisible && pageActive }

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                // Trackpad body
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color(nsColor: .darkGray).opacity(0.3))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .stroke(Color.gray.opacity(0.4), lineWidth: 1)
                    )

                // Gesture animation, drawn at the original trackpad scale and
                // proportionally downscaled with the body
                gestureAnimation
                    .scaleEffect(2.0 / 3.0)
                    .id("\(animationKey)-\(restGeneration)")
            }
            .frame(width: 120, height: 92)
            .clipped()
            .task(id: animationKey) {
                autoPhase = false
                guard isOnScreen, !reduceMotion else { return }
                do {
                    try await Task.sleep(nanoseconds: 200_000_000)
                    try Task.checkCancellation()
                    autoPhase = true
                    try await Task.sleep(nanoseconds: Self.autoPhaseSeconds * 1_000_000_000)
                    try Task.checkCancellation()
                    autoPhase = false
                } catch { /* The preview disappeared or its configuration changed. */ }
            }
            .onHover { inside in hovering = inside }
            .onChange(of: animating) { _, now in if !now { restGeneration += 1 } }
            .onDisappear { autoPhase = false; hovering = false }

            Text(gesture.rawValue)
                .font(AOMFont.caption)
                .foregroundStyle(AOMColor.textSecondary)
        }
        .padding(8)
        .environment(\.themeColor, appState.accentColorChoice.color)
    }

    /// Leading digit of the gesture name is its finger count.
    private var pinchFingerCount: Int {
        Int(gesture.rawValue.prefix(1)) ?? 2
    }
    private var rotateFingerCount: Int {
        Int(gesture.rawValue.prefix(1)) ?? 2
    }

    @ViewBuilder
    private var gestureAnimation: some View {
        switch GesturePreviewKind.of(gesture) {
        case .swipe(let fingers, let direction): SwipeAnimation(fingerCount: fingers, direction: direction, animating: animating)
        case .position(let position): PositionClickAnimation(position: position, animating: animating)
        case .tap(let fingers, let click): TapAnimation(fingerCount: fingers, animating: animating, isClick: click)
        case .doubleTap(let fingers): DoubleTapAnimation(fingerCount: fingers, animating: animating)
        case .pinch(let inward): PinchAnimation(fingerCount: pinchFingerCount, pinchIn: inward, animating: animating)
        case .rotate(let clockwise): RotateAnimation(fingerCount: rotateFingerCount, clockwise: clockwise, animating: animating)
        case .tipTap(let direction): TipTapAnimation(direction: direction, animating: animating)
        case .circle(let clockwise): CircleAnimation(clockwise: clockwise, animating: animating)
        case .triangle: TriangleDrawAnimation(animating: animating)
        case .edgeDrag(let edge, let direction): EdgeDragAnimation(edge: edge, direction: direction, animating: animating)
        }
    }
}

// MARK: - Finger dot

struct FingerDot: View {
    var size: CGFloat = 18
    var opacity: Double = 1.0
    var isClick: Bool = false
    @Environment(\.themeColor) private var themeColor

    var body: some View {
        Circle()
            .fill(
                RadialGradient(
                    colors: [
                        themeColor.opacity(0.9),
                        themeColor.opacity(0.4)
                    ],
                    center: .center,
                    startRadius: 0,
                    endRadius: size / 2
                )
            )
            .frame(width: size, height: size)
            .overlay(
                Circle()
                    .stroke(themeColor, lineWidth: isClick ? 2 : 0.5)
            )
            .shadow(color: themeColor.opacity(0.5), radius: 4)
            .opacity(opacity)
    }
}

// MARK: - Swipe Animation

struct SwipeAnimation: View {
    let fingerCount: Int
    let direction: SwipeDir
    let animating: Bool
    @Environment(\.themeColor) private var themeColor

    enum SwipeDir { case up, down, left, right }

    var body: some View {
        let spacing: CGFloat = 14
        let totalWidth = CGFloat(fingerCount - 1) * spacing

        ZStack {
            ForEach(0..<fingerCount, id: \.self) { i in
                let baseX = -totalWidth / 2 + CGFloat(i) * spacing
                FingerDot()
                    .offset(
                        x: baseX + (animating ? offsetX : 0),
                        y: animating ? offsetY : 0
                    )
            }

            // Arrow trail
            Image(systemName: arrowName)
                .font(.system(.title2, weight: .light))
                .foregroundColor(themeColor.opacity(animating ? 0.6 : 0))
                .offset(
                    x: animating ? offsetX * 0.4 : 0,
                    y: animating ? offsetY * 0.4 : 0
                )
        }
        .animation(
            animating ? AOMMotion.resolve(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) : nil,
            value: animating
        )
    }

    private var offsetX: CGFloat {
        switch direction {
        case .left: return -30
        case .right: return 30
        default: return 0
        }
    }

    private var offsetY: CGFloat {
        switch direction {
        case .up: return -30
        case .down: return 30
        default: return 0
        }
    }

    private var arrowName: String {
        switch direction {
        case .up: return "arrow.up"
        case .down: return "arrow.down"
        case .left: return "arrow.left"
        case .right: return "arrow.right"
        }
    }
}

// MARK: - Tap Animation

struct TapAnimation: View {
    let fingerCount: Int
    let animating: Bool
    var isClick: Bool = false
    @Environment(\.themeColor) private var themeColor

    var body: some View {
        let spacing: CGFloat = 14
        let totalWidth = CGFloat(fingerCount - 1) * spacing

        ZStack {
            // Ripple
            ForEach(0..<fingerCount, id: \.self) { i in
                let x = -totalWidth / 2 + CGFloat(i) * spacing
                Circle()
                    .stroke(themeColor.opacity(animating ? 0 : 0.4), lineWidth: 1.5)
                    .frame(width: animating ? 40 : 18, height: animating ? 40 : 18)
                    .offset(x: x)
            }

            ForEach(0..<fingerCount, id: \.self) { i in
                let x = -totalWidth / 2 + CGFloat(i) * spacing
                FingerDot(opacity: animating ? 1.0 : 0.3, isClick: isClick)
                    .scaleEffect(animating ? 1.0 : 0.6)
                    .offset(x: x)
            }
        }
        .animation(
            animating ? AOMMotion.resolve(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) : nil,
            value: animating
        )
    }
}

// MARK: - Double Tap Animation

struct DoubleTapAnimation: View {
    let fingerCount: Int
    let animating: Bool
    @Environment(\.themeColor) private var themeColor
    @State private var phase: Int = 0
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let spacing: CGFloat = 14
        let totalWidth = CGFloat(fingerCount - 1) * spacing

        ZStack {
            ForEach(0..<fingerCount, id: \.self) { i in
                let x = -totalWidth / 2 + CGFloat(i) * spacing
                FingerDot(opacity: phase > 0 ? 1.0 : 0.3)
                    .scaleEffect(phase > 0 ? 1.0 : 0.6)
                    .offset(x: x)
            }

            // "x2" badge
            Text("x2")
                .font(.system(.subheadline, design: .rounded, weight: .bold))
                .foregroundColor(themeColor)
                .offset(y: 28)
                .opacity(phase == 2 ? 1 : 0)
        }
        .task(id: "\(animating)-\(scenePhase == .active)-\(reduceMotion)") {
            phase = 0
            guard animating, scenePhase == .active, !reduceMotion else { return }
            do {
                while !Task.isCancelled {
                    for (delay, next) in [(300, 1), (200, 0), (200, 2), (200, 0), (600, 0)] {
                        try await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000)
                        try Task.checkCancellation()
                        withAnimation(AOMMotion.resolve(.easeInOut(duration: 0.15))) { phase = next }
                    }
                }
            } catch { /* View disappeared or preview changed: stop the loop. */ }
        }
    }
}

// MARK: - Pinch Animation

struct PinchAnimation: View {
    var fingerCount: Int = 2
    let pinchIn: Bool
    let animating: Bool

    var body: some View {
        let open: CGFloat = pinchIn ? 30 : 10
        let closed: CGFloat = pinchIn ? 10 : 30
        let radius: CGFloat = animating ? closed : open

        ZStack {
            // Fingers are placed evenly on a circle, so the same animation
            // reads correctly for two through five fingers.
            ForEach(0..<fingerCount, id: \.self) { index in
                let angle = Double(index) / Double(fingerCount) * 2 * .pi - .pi / 2
                FingerDot()
                    .offset(x: radius * CGFloat(cos(angle)), y: radius * CGFloat(sin(angle)))
            }
        }
        .animation(
            animating ? AOMMotion.resolve(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) : nil,
            value: animating
        )
    }
}

// MARK: - Rotate Animation

struct RotateAnimation: View {
    var fingerCount: Int = 2
    let clockwise: Bool
    let animating: Bool

    var body: some View {
        ZStack {
            ForEach(0..<fingerCount, id: \.self) { index in
                let angle = Double(index) / Double(fingerCount) * 2 * .pi - .pi / 2
                FingerDot()
                    .offset(x: 18 * CGFloat(cos(angle)), y: 18 * CGFloat(sin(angle)))
            }
        }
        .rotationEffect(.degrees(animating ? (clockwise ? 45 : -45) : 0))
        .animation(
            animating ? AOMMotion.resolve(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) : nil,
            value: animating
        )
    }
}

// MARK: - TipTap Animation

struct TipTapAnimation: View {
    enum TipTapDir { case left, right, middle }
    let direction: TipTapDir
    let animating: Bool
    @State private var tapping = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            switch direction {
            case .left:
                // Right finger rests, left taps
                FingerDot(size: 16, opacity: 0.5)
                    .offset(x: 16)
                FingerDot(opacity: tapping ? 1.0 : 0.2)
                    .scaleEffect(tapping ? 1.0 : 0.5)
                    .offset(x: -16, y: tapping ? 0 : -12)
            case .right:
                // Left finger rests, right taps
                FingerDot(size: 16, opacity: 0.5)
                    .offset(x: -16)
                FingerDot(opacity: tapping ? 1.0 : 0.2)
                    .scaleEffect(tapping ? 1.0 : 0.5)
                    .offset(x: 16, y: tapping ? 0 : -12)
            case .middle:
                // Two fingers rest, one taps between
                FingerDot(size: 16, opacity: 0.5)
                    .offset(x: -22)
                FingerDot(size: 16, opacity: 0.5)
                    .offset(x: 22)
                FingerDot(opacity: tapping ? 1.0 : 0.2)
                    .scaleEffect(tapping ? 1.0 : 0.5)
                    .offset(y: tapping ? 0 : -12)
            }
        }
        .task(id: "\(animating)-\(scenePhase == .active)-\(reduceMotion)") {
            tapping = reduceMotion
            guard animating, scenePhase == .active, !reduceMotion else { return }
            do {
                while !Task.isCancelled {
                    withAnimation(AOMMotion.resolve(.easeOut(duration: 0.2))) { tapping = true }
                    try await Task.sleep(nanoseconds: 350_000_000)
                    try Task.checkCancellation()
                    withAnimation(AOMMotion.resolve(.easeIn(duration: 0.2))) { tapping = false }
                    try await Task.sleep(nanoseconds: 650_000_000)
                    try Task.checkCancellation()
                }
            } catch { /* Cancellation stops offscreen previews. */ }
        }
    }
}

// MARK: - Circle Animation

struct CircleAnimation: View {
    let clockwise: Bool
    let animating: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        // `animating` is already false off screen (GesturePreviewView gates it),
        // so this clock stops with the window.
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !animating || reduceMotion)) { timeline in
            CircleAnimationContent(
                clockwise: clockwise,
                date: timeline.date
            )
        }
    }
}

private struct CircleAnimationContent: View {
    let clockwise: Bool
    let date: Date
    @Environment(\.themeColor) private var themeColor

    var body: some View {
        let t = date.timeIntervalSinceReferenceDate
        let period: Double = 2.0
        let progress = t.truncatingRemainder(dividingBy: period) / period
        let p = CGFloat(progress)
        let radius: CGFloat = 30

        ZStack {
            circlePath(radius: radius)
            circleTrail(p: p, radius: radius)
            directionArrow
            fingerDot(p: p, radius: radius)
        }
    }

    private func circlePath(radius: CGFloat) -> some View {
        Circle()
            .stroke(themeColor.opacity(0.15), lineWidth: 2)
            .frame(width: radius * 2, height: radius * 2)
    }

    private func circleTrail(p: CGFloat, radius: CGFloat) -> some View {
        let trimFrom = max(0, p - 0.25)
        let scaleX: CGFloat = clockwise ? 1 : -1
        return Circle()
            .trim(from: trimFrom, to: p)
            .stroke(
                themeColor.opacity(0.4),
                style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
            )
            .frame(width: radius * 2, height: radius * 2)
            .rotationEffect(.degrees(-90))
            .scaleEffect(x: scaleX, y: 1)
    }

    private var directionArrow: some View {
        let name = clockwise ? "arrow.clockwise" : "arrow.counterclockwise"
        return Image(systemName: name)
            .font(.system(.title3, weight: .light))
            .foregroundColor(themeColor.opacity(0.3))
    }

    private func fingerDot(p: CGFloat, radius: CGFloat) -> some View {
        let dir: CGFloat = clockwise ? 1 : -1
        let angle = .pi * 2 * p * dir - .pi / 2
        let x = radius * cos(angle)
        let y = radius * sin(angle)
        return FingerDot(size: 16)
            .offset(x: x, y: y)
    }
}

// MARK: - Triangle Draw Animation

struct TriangleDrawAnimation: View {
    let animating: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !animating || reduceMotion)) { timeline in
            TriangleDrawContent(date: timeline.date)
        }
    }
}

private struct TriangleDrawContent: View {
    let date: Date
    @Environment(\.themeColor) private var themeColor

    // Triangle vertices (centered, fits inside trackpad preview)
    private let vertices: [CGPoint] = [
        CGPoint(x: 0, y: -22),   // top
        CGPoint(x: 25, y: 18),   // bottom-right
        CGPoint(x: -25, y: 18),  // bottom-left
    ]

    var body: some View {
        let t = date.timeIntervalSinceReferenceDate
        let period: Double = 2.5
        let progress = CGFloat(t.truncatingRemainder(dividingBy: period) / period)

        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let pts = vertices.map { CGPoint(x: center.x + $0.x, y: center.y + $0.y) }

            // Triangle outline (faint)
            var outline = Path()
            outline.move(to: pts[0])
            outline.addLine(to: pts[1])
            outline.addLine(to: pts[2])
            outline.closeSubpath()
            context.stroke(outline, with: .color(themeColor.opacity(0.15)), lineWidth: 2)

            // Animated trail
            let trailLen: CGFloat = 0.2
            let start = max(0, progress - trailLen)
            var trail = Path()
            let steps = 20
            for i in 0...steps {
                let t = start + (progress - start) * CGFloat(i) / CGFloat(steps)
                let pt = pointOnTriangle(min(t, 1.0), center: center)
                if i == 0 { trail.move(to: pt) }
                else { trail.addLine(to: pt) }
            }
            context.stroke(trail, with: .color(themeColor.opacity(0.5)),
                          style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))

            // Finger dot
            let fp = pointOnTriangle(min(progress, 1.0), center: center)
            let dotRect = CGRect(x: fp.x - 8, y: fp.y - 8, width: 16, height: 16)
            context.fill(Circle().path(in: dotRect), with: .color(themeColor))
            let glowRect = CGRect(x: fp.x - 11, y: fp.y - 11, width: 22, height: 22)
            context.fill(Circle().path(in: glowRect), with: .color(themeColor.opacity(0.3)))
        }
    }

    private func pointOnTriangle(_ t: CGFloat, center: CGPoint) -> CGPoint {
        let segment = t * 3
        let idx = min(Int(segment), 2)
        let frac = segment - CGFloat(idx)
        let a = vertices[idx]
        let b = vertices[(idx + 1) % 3]
        return CGPoint(
            x: center.x + a.x + (b.x - a.x) * frac,
            y: center.y + a.y + (b.y - a.y) * frac
        )
    }
}

// MARK: - Edge Drag Animation

struct EdgeDragAnimation: View {
    enum Edge { case left, right }
    enum Direction { case up, down }
    let edge: Edge
    let direction: Direction
    let animating: Bool
    @Environment(\.themeColor) private var themeColor
    private var progress: CGFloat { animating || AOMMotion.systemReduceMotion ? 1 : 0 }

    var body: some View {
        let edgeX: CGFloat = edge == .left ? -65 : 65
        let startY: CGFloat = direction == .up ? 30 : -30
        let endY: CGFloat = direction == .up ? -30 : 30

        ZStack {
            // Edge zone highlight
            RoundedRectangle(cornerRadius: AOMRadius.keycap, style: .continuous)
                .fill(themeColor.opacity(0.08))
                .frame(width: 24, height: 110)
                .offset(x: edgeX)

            // Arrow indicator
            Image(systemName: direction == .up ? "arrow.up" : "arrow.down")
                .font(.system(.callout, weight: .light))
                .foregroundColor(themeColor.opacity(0.3))
                .offset(x: edgeX, y: 0)

            // Finger dot
            FingerDot(size: 16)
                .offset(x: edgeX, y: startY + (endY - startY) * progress)
        }
        .animation(animating ? AOMMotion.resolve(.easeInOut(duration: 1.0).repeatForever(autoreverses: false)) : nil,
                   value: animating)
    }
}

// MARK: - Position Click Animation

struct PositionClickAnimation: View {
    enum Position {
        case topLeft, topRight, bottomLeft, bottomRight, middleTop, middleBottom
    }
    let position: Position
    let animating: Bool
    @Environment(\.themeColor) private var themeColor
    @State private var pressing = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            // Zone highlight
            RoundedRectangle(cornerRadius: AOMRadius.keycap, style: .continuous)
                .fill(themeColor.opacity(pressing ? 0.25 : 0.08))
                .frame(width: zoneW, height: zoneH)
                .offset(x: zoneX, y: zoneY)

            // Finger
            FingerDot(opacity: pressing ? 1.0 : 0.4)
                .scaleEffect(pressing ? 1.0 : 0.7)
                .offset(x: dotX, y: dotY)

            // Press ripple
            Circle()
                .stroke(themeColor.opacity(pressing ? 0 : 0.3), lineWidth: 1.5)
                .frame(width: pressing ? 36 : 16, height: pressing ? 36 : 16)
                .offset(x: dotX, y: dotY)
        }
        .task(id: "\(animating)-\(scenePhase == .active)-\(reduceMotion)") {
            pressing = reduceMotion
            guard animating, scenePhase == .active, !reduceMotion else { return }
            do {
                while !Task.isCancelled {
                    withAnimation(AOMMotion.resolve(.easeOut(duration: 0.25))) { pressing = true }
                    try await Task.sleep(nanoseconds: 500_000_000)
                    try Task.checkCancellation()
                    withAnimation(AOMMotion.resolve(.easeIn(duration: 0.25))) { pressing = false }
                    try await Task.sleep(nanoseconds: 700_000_000)
                    try Task.checkCancellation()
                }
            } catch { /* Cancellation stops offscreen previews. */ }
        }
    }


    private var dotX: CGFloat {
        switch position {
        case .topLeft, .bottomLeft: return -55
        case .topRight, .bottomRight: return 55
        case .middleTop, .middleBottom: return 0
        }
    }

    private var dotY: CGFloat {
        switch position {
        case .topLeft, .topRight, .middleTop: return -40
        case .bottomLeft, .bottomRight, .middleBottom: return 40
        }
    }

    private var zoneX: CGFloat { dotX }
    private var zoneY: CGFloat { dotY }

    private var zoneW: CGFloat {
        switch position {
        case .middleTop, .middleBottom: return 80
        default: return 40
        }
    }

    private var zoneH: CGFloat { 30 }
}

/// 7.32: the ten drawings of the gesture preview (`GesturePreviewKind.of`).
enum GesturePreviewKind: Equatable {
    case swipe(Int, SwipeAnimation.SwipeDir)
    case position(PositionClickAnimation.Position)
    case tap(Int, click: Bool)
    case doubleTap(Int)
    case pinch(inward: Bool)
    case rotate(clockwise: Bool)
    case tipTap(TipTapAnimation.TipTapDir)
    case circle(clockwise: Bool)
    case triangle
    case edgeDrag(EdgeDragAnimation.Edge, EdgeDragAnimation.Direction)
}

extension GesturePreviewKind {
    /// 7.32 (code health): what draws each gesture, as data. The view switches
    /// over ten drawings; the hundred-case ViewBuilder took 1.4 s to type-check.
    static func of(_ gesture: TrackpadGesture) -> GesturePreviewKind {
        switch gesture {
        case .twoFingerSwipeUp, .twoFingerSwipeFromBottomEdge, .scrollUp: return .swipe(2, .up)
        case .twoFingerSwipeDown, .twoFingerSwipeFromTopEdge, .scrollDown: return .swipe(2, .down)
        case .twoFingerSwipeLeft, .twoFingerSwipeFromRightEdge, .twoFingerPressDragLeft: return .swipe(2, .left)
        case .twoFingerSwipeRight, .twoFingerSwipeFromLeftEdge, .twoFingerPressDragRight: return .swipe(2, .right)
        case .threeFingerSwipeUp: return .swipe(3, .up)
        case .threeFingerSwipeDown: return .swipe(3, .down)
        case .threeFingerSwipeLeft: return .swipe(3, .left)
        case .threeFingerSwipeRight: return .swipe(3, .right)
        case .fourFingerSwipeUp: return .swipe(4, .up)
        case .fourFingerSwipeDown: return .swipe(4, .down)
        case .fourFingerSwipeLeft: return .swipe(4, .left)
        case .fourFingerSwipeRight: return .swipe(4, .right)
        case .fiveFingerSwipeUp: return .swipe(5, .up)
        case .fiveFingerSwipeDown: return .swipe(5, .down)
        case .fiveFingerSwipeLeft: return .swipe(5, .left)
        case .fiveFingerSwipeRight: return .swipe(5, .right)
        case .oneFingerTapTopLeft, .cornerClickTopLeft, .cornerForceClickTopLeft: return .position(.topLeft)
        case .oneFingerTapTopRight, .cornerClickTopRight, .cornerForceClickTopRight: return .position(.topRight)
        case .oneFingerTapTopMiddle, .oneFingerTapLeftSideMiddle, .oneFingerTapRightSideMiddle, .middleClickTop, .forceClick: return .position(.middleTop)
        case .oneFingerTapBottomLeft, .cornerClickBottomLeft, .cornerForceClickBottomLeft: return .position(.bottomLeft)
        case .oneFingerTapBottomRight, .cornerClickBottomRight, .cornerForceClickBottomRight: return .position(.bottomRight)
        case .oneFingerTapBottomMiddle, .middleClickBottom, .forceClickTwoFinger, .forceClickThreeFinger: return .position(.middleBottom)
        case .oneFingerSwipeUpOnLeftEdge, .oneFingerSwipeUpOnRightEdge: return .swipe(1, .up)
        case .oneFingerSwipeDownOnLeftEdge, .oneFingerSwipeDownOnRightEdge: return .swipe(1, .down)
        case .oneFingerSwipeLeftOnTopEdge, .oneFingerSwipeLeftOnBottomEdge: return .swipe(1, .left)
        case .oneFingerSwipeRightOnTopEdge, .oneFingerSwipeRightOnBottomEdge: return .swipe(1, .right)
        case .oneFingerTap, .releaseLastFingerAfter1, .releaseLastFingerRegardless: return .tap(1, click: false)
        case .oneFingerDoubleTap: return .doubleTap(1)
        case .twoFingerTap, .releaseLastFingerAfter2: return .tap(2, click: false)
        case .twoFingerDoubleTap: return .doubleTap(2)
        case .threeFingerTap, .releaseLastFingerAfter3, .threeFingerTapTop, .threeFingerTapBottom: return .tap(3, click: false)
        case .threeFingerDoubleTap: return .doubleTap(3)
        case .fourFingerTap, .releaseLastFingerAfter4: return .tap(4, click: false)
        case .fourFingerDoubleTap: return .doubleTap(4)
        case .fiveFingerTap, .releaseLastFingerAfter5: return .tap(5, click: false)
        case .twoFingerClick: return .tap(2, click: true)
        case .threeFingerClick: return .tap(3, click: true)
        case .fourFingerClick: return .tap(4, click: true)
        case .fiveFingerClick: return .tap(5, click: true)
        case .twoFingerPinchIn, .threeFingerPinchIn, .fourFingerPinchIn, .fiveFingerPinchIn: return .pinch(inward: true)
        case .twoFingerPinchOut, .threeFingerPinchOut, .fourFingerPinchOut, .fiveFingerPinchOut: return .pinch(inward: false)
        case .twoFingerRotateLeft, .threeFingerRotateLeft, .fourFingerRotateLeft, .fiveFingerRotateLeft: return .rotate(clockwise: false)
        case .twoFingerRotateRight, .threeFingerRotateRight, .fourFingerRotateRight, .fiveFingerRotateRight: return .rotate(clockwise: true)
        case .tipTapLeft: return .tipTap(.left)
        case .tipTapRight: return .tipTap(.right)
        case .tipTapMiddle: return .tipTap(.middle)
        case .circleClockwise: return .circle(clockwise: true)
        case .circleCounterClockwise: return .circle(clockwise: false)
        case .drawTriangle: return .triangle
        case .leftEdgeSlideUp: return .edgeDrag(.left, .up)
        case .leftEdgeSlideDown: return .edgeDrag(.left, .down)
        case .rightEdgeSlideUp: return .edgeDrag(.right, .up)
        case .rightEdgeSlideDown: return .edgeDrag(.right, .down)
        case .oneFingerTouchStart, .twoFingerTouchStart, .threeFingerTouchStart, .fourFingerTouchStart, .fiveFingerTouchStart: return .tap(gesture.touchHoldFingerCount ?? 1, click: false)
        case .oneFingerLongTouch, .twoFingerLongTouch, .threeFingerLongTouch, .fourFingerLongTouch, .fiveFingerLongTouch: return .tap(gesture.touchHoldFingerCount ?? 1, click: true)
        }
    }
}
