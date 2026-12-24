import AOMCore
import SwiftUI

/// The fans' curve on the graph the equalizer uses (9.4, U10). Pure.
enum FanCurveGraph {
    static let temperatures = 25.0...90.0

    /// The helper keeps every fan above what the Mac says is its slowest, so
    /// the graph doesn't offer less. 500 RPM where it says nothing.
    static func floor(_ heat: AOMMacHeat) -> Double { min(max(heat.slowest ?? 500, 500), 20_000) }

    static func rules(_ heat: AOMMacHeat, curve: FanCurve) -> AOMCurveRules {
        let floor = floor(heat)
        let most = max(heat.fastest ?? 6_000, Double(curve.points.map(\.rpm).max() ?? 0), floor + 1_000)
        return AOMCurveRules(x: temperatures, y: 0...min(20_000, (most / 1_000).rounded(.up) * 1_000), xStep: 1, yStep: 50, fineStep: 10,
                             gap: 1, rises: true, floor: floor)
    }

    static func points(_ curve: FanCurve) -> [AOMCurvePoint] { curve.points.map { .init(x: Double($0.temperature), y: Double($0.rpm)) } }

    static func curve(_ points: [AOMCurvePoint]) -> FanCurve {
        FanCurve(points: points.map { .init(temperature: Int($0.x.rounded()), rpm: Int($0.y.rounded())) })
    }

    /// At most six lines across, at round numbers.
    static func speeds(_ rules: AOMCurveRules) -> [Double] {
        let step = [1_000.0, 2_000, 5_000].first { rules.y.upperBound / $0 <= 6 } ?? 5_000
        return Array(stride(from: 0, through: rules.y.upperBound, by: step))
    }
}

/// Opened from the Mac's fans: how fast they turn at each temperature. A
/// point is dragged, moved with the arrows or typed, and saved as it is let go.
struct FanCurveCard: View {
    @ObservedObject private var hardware = HardwareCareModel.shared
    @State private var curve = HardwareCareModel.savedFanCurve
    @State private var chosen = 2

    private var canChange: Bool { hardware.helperBundled || PresetManager.isUIPreview }

    var body: some View {
        let heat = AOMMacHeat.now(hardware), rules = FanCurveGraph.rules(heat, curve: curve)
        AOMSection("Fan Curve", detail: hardware.fan == .curve ? "The fans follow it now" : "Used while Fans is set to Curve") {
            Button("Restore Defaults") { put(.standard); save() }
                .buttonStyle(AOMSoftButtonStyle()).disabled(curve == .standard || !canChange)
        } content: {
            VStack(alignment: .leading, spacing: AOMSpace.x3) {
                AOMCurveGraph(points: FanCurveGraph.points(curve), rules: rules, chosen: $chosen,
                              now: heat.celsius.flatMap { celsius in heat.rpm.map { AOMCurvePoint(x: celsius, y: $0) } },
                              xMarks: stride(from: 30.0, through: 90, by: 10).map { .init(at: $0, title: "\(Int($0))°") },
                              yMarks: FanCurveGraph.speeds(rules).map { .init(at: $0, title: Int($0).formatted()) },
                              words: { _, point in "\(Int(point.x)) °C, \(Int(point.y).formatted()) RPM" },
                              name: { "Point \($0 + 1)" }, onChange: { put(FanCurveGraph.curve($0)) }, onEnd: save)
                    .frame(minWidth: AOMFeatureSize.curveMinimum).frame(height: AOMFeatureSize.fanCurve)
                    .disabled(!canChange)
                HStack(spacing: AOMSpace.x2) {
                    Text("Point \(chosen + 1)").aomText(AOMFont.body, AOMColor.text)
                    number("Temperature of point \(chosen + 1)", \.temperature)
                    Text("°C").aomText(AOMFont.body, AOMColor.textGuide)
                    number("Speed of point \(chosen + 1)", \.rpm)
                    Text("RPM").aomText(AOMFont.body, AOMColor.textGuide)
                    Spacer(minLength: AOMSpace.x2)
                    AOMPopUp("Fans", selection: Binding(get: { hardware.fan }, set: hardware.setFan)) {
                        Text("Auto").tag(FanPreset.auto)
                        Text("Quiet").tag(FanPreset.quiet)
                        Text("Max").tag(FanPreset.max)
                        Text("Curve").tag(FanPreset.curve)
                    }
                    .fixedSize().disabled(hardware.busy || !hardware.helperBundled)
                }
                Text("⌥ moves the whole curve, ⇧ goes in small steps. At 90 °C the fans go back to Auto.")
                    .aomText(AOMFont.caption, AOMColor.textGuide).fixedSize(horizontal: false, vertical: true)
            }
            .aomRowInset()
        }
        // What was drawn while the helper was busy with something else.
        .onChange(of: hardware.busy) { _, busy in if !busy { save() } }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("tools.fanCurve", ["points": curve.points.count, "canChange": canChange, "floor": Int(FanCurveGraph.floor(heat))])
#endif
    }

    private func number(_ title: String, _ path: WritableKeyPath<FanCurve.Point, Int>) -> some View {
        TextField(title, value: Binding(get: { curve.points[min(chosen, curve.points.count - 1)][keyPath: path] }, set: { type($0, path) }),
                  format: .number.grouping(.never))
            .textFieldStyle(.roundedBorder).labelsHidden().multilineTextAlignment(.trailing).monospacedDigit()
            .frame(width: AOMFeatureSize.barPickerNarrow).disabled(!canChange).accessibilityLabel(title)
    }

    private func type(_ value: Int, _ path: WritableKeyPath<FanCurve.Point, Int>) {
        guard curve.points.indices.contains(chosen), curve.points[chosen][keyPath: path] != value else { return }
        var point = curve.points[chosen]
        point[keyPath: path] = value
        let rules = FanCurveGraph.rules(.now(hardware), curve: curve)
        put(FanCurveGraph.curve(rules.moved(FanCurveGraph.points(curve), chosen, to: .init(x: Double(point.temperature), y: Double(point.rpm)))))
        save()
    }

    private func put(_ next: FanCurve) { if next.isValid { curve = next } }

    private func save() {
        guard curve != HardwareCareModel.savedFanCurve, !PresetManager.isUIPreview else { return }
        hardware.saveFanCurve(curve)
    }
}
