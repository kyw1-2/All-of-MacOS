import AOMCore
import Charts
import SwiftUI

struct SensorsView: View {
    @ObservedObject private var history = SensorHistory.shared
    @ObservedObject private var hardware = HardwareCareModel.shared
    @State private var showsCurve = false

    var body: some View {
        // 8.3: the readings keep the card's padding; the setting rows below
        // bring their own row inset, like every other settings card.
        AOMSection("Sensors") {
            VStack(alignment: .leading, spacing: AOMSpace.x3) {
                if let latest = history.entries.last, !latest.readings.isEmpty {
                    let previous = history.entries.filter { latest.time.timeIntervalSince($0.time) <= 60 }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 3), spacing: AOMSpace.x3) {
                        ForEach(latest.readings) { reading in
                            readingCard(reading, time: latest.time, entries: previous)
                        }
                    }
                } else {
                    Text("Temperature, power and fan readings, where this Mac has them")
                        .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                }
                if hardware.sample.fanCount ?? 0 > 0 {
                    Button("Edit Fan Curve…") { showsCurve = true }.disabled(hardware.busy || !hardware.helperBundled)
                }
            }
            .padding(AOMSpace.cardPadding)
            AOMRowDivider()
            SensorSettingsView()
        }
        .sheet(isPresented: $showsCurve) {
            FanCurveEditor(hardware: hardware)
        }
    }

    private func readingCard(_ reading: SensorHistory.Reading, time: Date, entries: [SensorHistory.Entry]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(reading.title).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            Text(String(format: reading.id == "battery" ? "%+.1f %@" : "%.1f %@", reading.value, reading.unit))
                .monospacedDigit()
            Chart(entries) { entry in
                if let point = entry.readings.first(where: { $0.id == reading.id }) {
                    LineMark(x: .value("Time", entry.time), y: .value(reading.unit, point.value))
                    if entries.count == 1 {
                        PointMark(x: .value("Time", entry.time), y: .value(reading.unit, point.value))
                    }
                }
            }
            .chartXScale(domain: time.addingTimeInterval(-60)...time)
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(height: 30)
            .accessibilityLabel("\(reading.title) during the last minute")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct SensorSettingsView: View {
    @ObservedObject private var history = SensorHistory.shared
    @AppStorage(SensorHistory.menuKey) private var metric = SensorMenuMetric.off
    @AppStorage(SensorHistory.alertsKey) private var alerts = false
    @AppStorage(SensorHistory.thresholdKey) private var degrees = 95.0
    @AppStorage(SensorHistory.durationKey) private var seconds = 300.0

    var body: some View {
        // 8.3 (UI pass; iStat Menus' sensor menus): setting rows like the
        // rest of the page — the picker at its own width (it spanned the
        // card) and the alert a switch (it was the page's only checkbox).
        VStack(alignment: .leading, spacing: 0) {
            AOMSettingRow("Sensor on the menu bar", detail: Self.guidance(for: metric, latest: history.entries.last)) {
                Picker("Sensor on the menu bar", selection: $metric) {
                    ForEach(SensorMenuMetric.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            AOMSettingRow("Temperature and fan alerts", detail: "When the CPU stays hot, or a fan stops under manual control",
                          showsDivider: alerts) {
                Toggle("Temperature and fan alerts", isOn: $alerts)
            }
            if alerts {
                AOMSettingRow("CPU threshold", indent: true) {
                    Stepper("\(Int(degrees)) °C", value: $degrees, in: 60...110, step: 1)
                        .fixedSize()
                        .accessibilityLabel("CPU threshold, \(Int(degrees)) degrees")
                }
                AOMSettingRow("Above it for", indent: true, showsDivider: false) {
                    Stepper("\(Int(seconds / 60)) min", value: $seconds, in: 60...900, step: 60)
                        .fixedSize()
                        .accessibilityLabel("Above the threshold for \(Int(seconds / 60)) minutes")
                }
            }
        }
        .onChange(of: metric) { _, _ in SensorHistory.shared.refresh() }
        .onChange(of: alerts) { _, _ in SensorHistory.shared.refresh() }
        .onChange(of: degrees) { _, _ in SensorHistory.shared.refresh() }
        .onChange(of: seconds) { _, _ in SensorHistory.shared.refresh() }
    }

    static func guidance(for metric: SensorMenuMetric, latest: SensorHistory.Entry?) -> String {
        guard metric != .off else { return "A sensor appears as a separate item in the menu bar." }
        guard let latest else { return "Waiting for this Mac to report a reading." }
        if latest.readings.contains(where: { $0.id == metric.channel }) {
            return "Shown separately from the AOM icon. Choose Off to remove it."
        }
        switch metric {
        case .charging: return "Connect a power adapter that reports its input."
        case .fan: return "No fan speed reported. Some Macs have no fan."
        default: return "This Mac hasn’t reported a CPU temperature."
        }
    }
}

private struct FanCurveEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var hardware: HardwareCareModel
    @State private var curve = HardwareCareModel.savedFanCurve

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Fan Curve").font(AOMFont.title)
            Text("Enter five increasing temperatures and nondecreasing speeds. The helper bounds each target to that fan’s verified range and restores Auto during high thermal load.")
                .font(AOMFont.callout).foregroundStyle(AOMColor.textSecondary)
            ForEach(curve.points.indices, id: \.self) { index in
                HStack {
                    TextField("°C", value: $curve.points[index].temperature, format: .number)
                    Text("°C")
                    TextField("RPM", value: $curve.points[index].rpm, format: .number.grouping(.never))
                    Text("RPM")
                }
                .textFieldStyle(.roundedBorder)
            }
            HStack {
                Button("Reset Values") { curve = .standard }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save Curve") {
                    hardware.saveFanCurve(curve)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!curve.isValid || hardware.busy)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}
