import AppKit
import SwiftUI

// MARK: - 3. Single-accent volume with a 100% detent and labeled boost range

struct AOMOverdriveSlider: View {
    @FocusState private var sliderFocused: Bool
    @State private var dragStart: Double?
    @Environment(\.isEnabled) private var isEnabled
    @Binding var value: Double // 0.0 ... 4.0
    let isMuted: Bool
    /// Waiting and bypassed routes still accept edits, but do not light up.
    let isApplied: Bool

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let pos = AOMVolumeScale.position(for: value)
            let fillW = w * pos

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(AOMColor.chromeSelection)
                    .frame(height: 6)

                Capsule()
                    .fill(isMuted || !isEnabled || !isApplied ? AOMColor.textTertiary : AOMColor.accent)
                    .frame(width: fillW, height: 6)

                // Draw the unity marker last so a boosted fill cannot obscure it.
                Rectangle()
                    .fill(AOMColor.textSecondary)
                    .frame(width: 1.5, height: 12)
                    .offset(x: w * 0.6)

                // The knob always shows where the volume is, greyed where it
                // can't be moved (9.0-q; N013).
                Circle()
                    .fill(isEnabled ? Color.white : AOMColor.textTertiary)
                    .shadow(color: .black.opacity(isEnabled ? 0.22 : 0), radius: 2, y: 1)
                    .frame(width: 14, height: 14)
                    .offset(x: max(0, min(w - 14, w * pos - 7)))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        guard isEnabled else { return }
                        let start = dragStart ?? value
                        dragStart = start
                        let next = AOMVolumeScale.dragged(from: start, to: drag.location.x / max(1, w))
                        if (value <= 1.0 && next > 1.0) || (value > 1.0 && next == 1.0) {
                            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                        }
                        value = next
                    }
                    .onEnded { _ in dragStart = nil }
            )
        }
        .focusable(isEnabled)
        .focusEffectDisabled()
        .focused($sliderFocused)
        .aomFocusRing(sliderFocused, radius: AOMRadius.control)
        .onMoveCommand { direction in
            guard isEnabled else { return }
            switch direction {
            case .left, .down: value = AOMVolumeScale.stepped(value, up: false)
            case .right, .up: value = AOMVolumeScale.stepped(value, up: true)
            default: break
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Volume")
        .accessibilityValue(Text("\(AOMVolumeScale.percent(value))%, \(AOMVolumeScale.decibels(value))"))
        .accessibilityAdjustableAction { direction in
            guard isEnabled else { return }
            switch direction {
            case .increment: value = AOMVolumeScale.stepped(value, up: true)
            case .decrement: value = AOMVolumeScale.stepped(value, up: false)
            @unknown default: break
            }
        }
    }
}

enum AOMVolumeScale {
    static func clamped(_ value: Double) -> Double {
        value.isFinite ? max(0, min(4, value)) : 0
    }

    /// 9.4 (U15): up to 100 % the scale is as the ear hears it, 40 dB long.
    /// What is kept is the gain, as before, so a saved volume sounds the same:
    /// a gain of 0.5 is 6 dB less and reads 85 %, not 50 %.
    static let range = 40.0

    /// What is shown for a gain: 0…1 by ear, above that as it is.
    static func shown(_ gain: Double) -> Double {
        let gain = clamped(gain)
        guard gain > 0, gain < 1 else { return gain }
        return max(0.01, 1 + 20 * log10(gain) / range)
    }

    static func gain(shown: Double) -> Double {
        let shown = clamped(shown)
        guard shown > 0, shown < 1 else { return shown }
        return pow(10, (shown - 1) * range / 20)
    }

    static func percent(_ gain: Double) -> Int { Int((shown(gain) * 100).rounded()) }

    /// "−6 dB", "+3.5 dB", "Silent".
    static func decibels(_ gain: Double) -> String {
        let gain = clamped(gain)
        guard gain > 0 else { return "Silent" }
        let level = (20 * log10(gain) * 2).rounded() / 2
        let number = abs(level).formatted(.number.precision(.fractionLength(0...1)))
        return level == 0 ? "0 dB" : "\(level < 0 ? "−" : "+")\(number) dB"
    }

    /// Start from the displayed percent, not a Float readback like
    /// 104.999995%. One percent up to unity; the next five-percent mark
    /// beyond it. The table, channel fader and VoiceOver all use this.
    static func stepped(_ value: Double, up: Bool) -> Double {
        let percent = percent(value)
        let next: Int
        if up {
            next = percent < 100 ? percent + 1 : (percent / 5 + 1) * 5
        } else {
            next = percent <= 100 ? percent - 1 : (percent - 1) / 5 * 5
        }
        return gain(shown: Double(next) / 100)
    }

    /// 9.4: a drag stops at 100 % once. Only one that begins there, or above,
    /// goes on into the boost; the arrow keys go through.
    static func dragged(from start: Double, to position: Double) -> Double {
        let next = volume(for: position)
        return start < 0.9995 ? min(next, 1) : next
    }

    /// A drag between boost marks must show the same value the mixer keeps,
    /// even if it rounds to the existing setting and no reload is sent.
    static func stored(_ value: Double) -> Double {
        let split = AppAudioMixerService.volumeSplit(value)
        return Double(split.gain) * Double(split.overdrive)
    }

    /// 0~100%가 트랙의 60%, 100~400% 오버드라이브가 우측 40%를 차지하는 비선형 매핑
    static func position(for vol: Double) -> Double {
        let v = shown(vol)
        return v <= 1.0 ? v * 0.6 : 0.6 + ((v - 1.0) / 3.0) * 0.4
    }

    static func volume(for pos: Double) -> Double {
        let p = max(0, min(1, pos))
        if abs(p - 0.6) < 0.02 { return 1.0 } // 100% 자석 스냅(Detent)
        return p <= 0.6 ? gain(shown: p / 0.6) : 1.0 + ((p - 0.6) / 0.4) * 3.0
    }
}

// MARK: - 4. 10-Band EQ 스플라인 응답 커브 캔버스
