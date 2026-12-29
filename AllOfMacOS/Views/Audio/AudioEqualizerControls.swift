import SwiftUI

/// 9.4 (U10): the ten bands as one curve. Drag a handle, or use the arrow keys;
/// ⌥ moves all of them and ⇧ goes by 0.1 dB. A double-click, or a handle's
/// menu, takes it back to 0 dB; the sheet's Flat button takes them all.
struct AudioEqualizerControls: View {
    let gains: [Float]
    let enabled: Bool
    let onChange: ([Float]) -> Void
    @State private var chosen = 5

    private static let rules = AOMCurveRules(x: 0...9, y: -12...12)

    var body: some View {
        AOMCurveGraph(points: points, rules: Self.rules, chosen: $chosen, isRound: true, rest: 0,
                      xMarks: points.map { .init(at: $0.x, title: Self.frequencyText(Int($0.x)), value: Self.gainText($0.y)) },
                      yMarks: [12, 6, 0, -6, -12].map { .init(at: $0, title: Self.gainText($0)) },
                      words: { "\(Self.frequencyText($0)) \(Self.gainText($1.y)) dB" },
                      name: { Self.spokenFrequency($0) },
                      onChange: { onChange($0.map { Float($0.y) }) })
            .frame(minWidth: AOMFeatureSize.curveMinimum)
            .frame(height: AOMFeatureSize.equalizer)
            .disabled(!enabled)
            .help("Drag a band. ⌥ moves all of them, ⇧ goes by 0.1 dB.")
            .accessibilityLabel("10-band equalizer")
    }

    private var points: [AOMCurvePoint] {
        // A gain is kept as a Float: 3.5999999 is 3.6.
        (0..<10).map { .init(x: Double($0), y: gains.indices.contains($0) ? (Double(gains[$0]) * 10).rounded() / 10 : 0) }
    }

    /// "+3.5", "0", "−12".
    static func gainText(_ gain: Double) -> String {
        let tenth = (gain * 10).rounded() / 10
        guard tenth != 0 else { return "0" }
        return (tenth > 0 ? "+" : "−") + abs(tenth).formatted(.number.precision(.fractionLength(0...1)))
    }

    /// "32 Hz" … "1 kHz" … "16 kHz".
    static func frequencyText(_ band: Int) -> String {
        let hz = AudioEQ.bandFrequencies[band]
        return hz >= 1000 ? "\(Int(hz / 1000)) kHz" : "\(Int(hz)) Hz"
    }

    /// The band for VoiceOver: "32 hertz", "1 kilohertz".
    private static func spokenFrequency(_ band: Int) -> String {
        let hz = AudioEQ.bandFrequencies[band]
        return hz >= 1000 ? "\(Int(hz / 1000)) kilohertz" : "\(Int(hz)) hertz"
    }
}
