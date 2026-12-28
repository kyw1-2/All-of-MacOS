import AOMCore
import SwiftUI

/// 9.4, on System Tools › Displays: monitors that follow the built-in screen's
/// brightness (D4), and the built-in screen off while a monitor is connected (D1).
struct MonitorSections: View {
    private struct Monitor: Identifiable, Equatable { let id: String; let name: String }
    @State private var monitors: [Monitor] = []
    @State private var curves: [String: MatchBrightness.Curve] = [:]
    @ObservedObject private var all = AOMAllBrightness.shared

    var body: some View {
        AOMModuleSection("MacBook and Monitors",
                   help: "A monitor that you make brighter or darker yourself keeps that distance from then on. It takes its first level from the two sliders.") {
            if all.count > 1, let level = all.level {
                AOMSettingRow("All displays", detail: "Brighter or darker together, each by its share", symbol: "sun.max") {
                    AOMRowSlider("Brightness of all displays", value: Binding(get: { level }, set: { all.set($0) }), in: 0...1) { AOMRowSlider.percent($0) }
                }
            }
            AOMExtraSwitchRow(.matchBrightness)
            AOMExtraOptions(.matchBrightness) {
                if monitors.isEmpty {
                    AOMSettingRow("No monitor is connected", detail: "Its darkest and brightest level are set here", symbol: "display", indent: true) { EmptyView() }
                }
                ForEach(monitors) { monitor in
                    AOMSettingRow("\(monitor.name) at its darkest", symbol: "sun.min", indent: true) { slider("Darkest", monitor, \.darkest) }
                    AOMSettingRow("\(monitor.name) at its brightest", symbol: "sun.max", indent: true) { slider("Brightest", monitor, \.brightest) }
                    if let offset = curves[monitor.id]?.offset, abs(offset) > 0.01 {
                        AOMSettingRow("Changed by hand", detail: "\(offset > 0 ? "+" : "−")\(Int((abs(offset) * 100).rounded()))% from its sliders", symbol: "hand.draw", indent: true) {
                            Button("Undo the Change") { change(monitor) { $0.offset = 0 } }
                        }
                    }
                }
            }
            AOMExtraSwitchRow(.builtInDisplay,
                              help: "The built-in screen repeats the monitor and its light goes out, so no window can get lost on it. Without a monitor it comes back by itself, and before the Mac sleeps too.")
            AOMExtraOptions(.builtInDisplay) {
                AOMSettingRow("To get it back at once", detail: "Press ⌘ eight times, or close and open the lid", symbol: "command", indent: true) { EmptyView() }
            }
        }
        .onAppear { read() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in read() }
        .aomEvery(4) { readCurves() }
    }

    private func slider(_ title: String, _ monitor: Monitor, _ part: WritableKeyPath<MatchBrightness.Curve, Double>) -> some View {
        AOMRowSlider("\(title) level of \(monitor.name)", value: Binding(
            get: { (curves[monitor.id] ?? MatchBrightness.Curve())[keyPath: part] },
            set: { new in
                change(monitor) { curve in
                    curve[keyPath: part] = new
                    // Never upside down.
                    if part == \.darkest { curve.brightest = max(curve.brightest, new) } else { curve.darkest = min(curve.darkest, new) }
                }
            }), in: 0...1, step: 0.05) { AOMRowSlider.percent($0) }
    }

    private func change(_ monitor: Monitor, _ work: (inout MatchBrightness.Curve) -> Void) {
        var curve = curves[monitor.id] ?? MatchBrightness.Curve()
        work(&curve)
        curves[monitor.id] = curve
        MatchBrightness.set(curve, for: monitor.id)
        NotificationCenter.default.post(name: .aomSettingChanged, object: nil)
    }

    private func read() {
        all.read()
#if DEBUG || AOM_INTERNAL_PREVIEWS
        if PresetManager.isUIPreview {
            monitors = [Monitor(id: "sample", name: "Studio Display")]
            curves = ["sample": .init(darkest: 0.1, brightest: 0.8, offset: 0.1)]
            return
        }
#endif
        monitors = DisplayControlService.displays().filter { !$0.isBuiltIn }.map { Monitor(id: $0.id, name: $0.name) }
        readCurves()
    }

    private func readCurves() {
        guard !PresetManager.isUIPreview else { return }
        let now = MatchBrightness.curves()
        if now != curves { curves = now }
    }
}

/// 9.4 (D3), beside the battery: the lid closed and the Mac still working.
struct LidAwakeSection: View {
    @ObservedObject private var lid = LidAwake.shared
    @ObservedObject private var care = HardwareCareModel.shared
    @AppStorage(LidAwake.minutesKey) private var minutes = LidAwake.usualMinutes
    @AppStorage(LidAwake.floorKey) private var floor = LidAwake.usualFloor
    @AppStorage(AOMExtra.lidAwake.key) private var isOn = false

    /// Without the helper there is nothing that could do it.
    private var hasHelper: Bool { care.helperReady || PresetManager.isUIPreview }

    var body: some View {
        AOMModuleSection("Lid Closed",
                   help: "It ends with the time, a low battery, Low Power Mode or heat, and when AOM quits. If the lid is closed then, the Mac goes to sleep at once. Heat can’t be turned off here.") {
            AOMExtraSwitchRow(.lidAwake).disabled(!hasHelper && !isOn)
            if !hasHelper {
                AOMNotice(.info, "This needs the hardware helper",
                          detail: care.helperBundled ? "macOS keeps its switch for sleep to itself. The helper turns it off, and on again." : "This build of AOM comes without it.") {
                    if care.helperBundled { Button("Turn On Helper…") { care.installHelper() } }
                }
                .aomRowInset()
            }
            if isOn, let line = status {
                AOMSettingRow(line.title, detail: line.detail, symbol: line.symbol, indent: true) { EmptyView() }
            } else if case .ended(let why) = lid.state {
                AOMSettingRow("It ended", detail: why, symbol: "powersleep", indent: true) { EmptyView() }
            }
            AOMSettingRow("For", detail: "Then the lid puts the Mac to sleep again", symbol: "timer", indent: true) {
                AOMPopUp("For", selection: $minutes) {
                    ForEach(LidAwake.choices, id: \.self) { Text($0 < 60 ? "\($0) Minutes" : $0 == 60 ? "1 Hour" : "\($0 / 60) Hours").tag($0) }
                }
                .labelsHidden()
            }
            AOMSettingRow("End when the battery is under", symbol: "battery.25percent", indent: true) {
                AOMPopUp("End when the battery is under", selection: $floor) {
                    ForEach(LidAwake.floors, id: \.self) { Text("\($0)%").tag($0) }
                }
                .labelsHidden()
            }
        }
    }

    private var status: (title: String, detail: String, symbol: String)? {
        switch lid.state {
        case .on(let until):
            return ("Until \(until.formatted(date: .omitted, time: .shortened))",
                    LidAwake.isNeedless ? "With a monitor and the charger, macOS stays awake anyway" : "Don’t put it in a bag: it gets warm", "clock")
        case .asking: return ("Asking the helper", "It takes a moment", "clock")
        case .off, .ended: return nil
        }
    }
}
