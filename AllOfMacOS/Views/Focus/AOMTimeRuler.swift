import AOMCore
import AppKit
import SwiftUI

/// A length of time as a ruler under a line (9.4): pull it, press a tick, use
/// ← and → (⇧ for five), or type the minutes. The fives hold it and the
/// trackpad says so. Sixteen buttons with six lengths came before, and none of
/// them was 37 minutes.
struct AOMTimeRuler: View {
    let title: String
    @Binding var minutes: Int
    let range: ClosedRange<Int>
    /// Return, on the ruler.
    var submit: () -> Void = {}

    @State private var width: CGFloat = 400
    /// Where the ruler was when the pull began, and where it is now.
    @State private var start: Double?
    @State private var place: Double?
    @State private var digits = ""
    @State private var typedAt = Date.distantPast
    @FocusState private var focused: Bool
    @Environment(\.aomReduceMotion) private var reduceMotion

    private static let step = AOMSize.timeTick

    var body: some View {
        AOMTimeScale(value: place ?? Double(minutes), range: range)
            .animation(place != nil || reduceMotion ? nil : AOMMotion.quickCurve, value: minutes)
            .frame(height: AOMSize.timeRuler)
            .overlay {
                Capsule().fill(AOMTint.indigo.tile).frame(width: AOMSize.dayNow)
                    .padding(.bottom, AOMSpace.x5)
                    .allowsHitTesting(false)
            }
            .overlay {
                // Which part of the page the arrow keys move.
                if focused { RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous).inset(by: -AOMSpace.x1).strokeBorder(AOMColor.focusRing, lineWidth: 2) }
            }
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width = $0 }
            .contentShape(Rectangle())
            .gesture(pull)
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .onKeyPress(keys: [.leftArrow, .rightArrow], phases: [.down, .repeat]) { press in
                set(AOMTimeRulerModel.moved(minutes, forward: press.key == .rightArrow, byFive: press.modifiers.contains(.shift), range: range))
                return .handled
            }
            .onKeyPress(characters: .decimalDigits, phases: .down) { press in
                guard press.modifiers.isEmpty || press.modifiers == .numericPad, let digit = press.characters.first else { return .ignored }
                let now = Date()
                let next = AOMTimeRulerModel.typed(now.timeIntervalSince(typedAt) < AOMTimeRulerModel.typing ? digits : "", digit, range: range)
                (digits, typedAt) = (next.digits, now)
                if let value = next.minutes { set(value) }
                return .handled
            }
            .onKeyPress(keys: [.return], phases: .down) { press in
                guard press.modifiers.isEmpty else { return .ignored }
                submit()
                return .handled
            }
            .help("Pull the ruler, use the arrow keys, or type the minutes")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue(FocusDurationFormat.spoken(TimeInterval(minutes * 60)))
            .accessibilityAdjustableAction { direction in
                set(AOMTimeRulerModel.moved(minutes, forward: direction == .increment, byFive: true, range: range))
            }
    }

    private var pull: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let from = start ?? Double(minutes)
                start = from
                guard abs(value.translation.width) > 2 || place != nil else { return }
                let at = AOMTimeRulerModel.position(start: from, moved: Double(value.translation.width), step: Double(Self.step), range: range)
                let minute = AOMTimeRulerModel.minute(at, range: range)
                // Held by a five, else where the finger is.
                place = abs(at - Double(minute)) <= AOMTimeRulerModel.hold && minute % 5 == 0 ? Double(minute) : at
                set(minute)
            }
            .onEnded { value in
                if place == nil {
                    // A press on a tick brings it under the line.
                    set(AOMTimeRulerModel.minute(Double(minutes) + Double((value.location.x - width / 2) / Self.step), range: range))
                }
                (start, place) = (nil, nil)
                focused = true
            }
    }

    private func set(_ next: Int) {
        guard next != minutes else { return }
        minutes = next
        if next % 5 == 0 { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
    }
}

/// The ticks around `value`, each fainter the further it is from the line, and
/// a figure at every fifth.
private struct AOMTimeScale: View, Animatable {
    @Environment(\.aomContrast) private var contrast
    var value: Double
    let range: ClosedRange<Int>

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let step = AOMSize.timeTick, middle = size.width / 2, foot = size.height - AOMSpace.x5
            let reach = Int((middle / step).rounded(.up))
            let first = max(range.lowerBound, Int(value) - reach), last = min(range.upperBound, Int(value) + reach + 1)
            guard first <= last else { return }
            for minute in first...last {
                let x = middle + CGFloat(Double(minute) - value) * step
                let five = minute % 5 == 0
                let height = five ? foot * 0.62 : foot * 0.34
                var tick = context
                tick.opacity = contrast == .increased || five ? 1 : max(0.3, 1 - Double(abs(x - middle) / max(1, middle)) * 0.7)
                tick.fill(Path(roundedRect: CGRect(x: x - AOMSize.tick / 2, y: foot - height, width: AOMSize.tick, height: height), cornerRadius: AOMSize.tick / 2),
                          with: .color(five ? AOMColor.text : AOMColor.openTick))
                // A figure cut in half at the edge read as another number.
                if five, x >= AOMSpace.x3, x <= size.width - AOMSpace.x3 {
                    let near = abs(Double(minute) - value) < 0.5
                    tick.draw(Text("\(minute)").font(near ? AOMFont.metric : AOMFont.callout.monospacedDigit()).foregroundStyle(near ? AOMColor.text : AOMColor.textGuide),
                              at: CGPoint(x: x, y: size.height - AOMSpace.x2), anchor: .center)
                }
            }
        }
    }
}
