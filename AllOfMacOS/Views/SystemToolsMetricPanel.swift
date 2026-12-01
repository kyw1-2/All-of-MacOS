import Charts
import SwiftUI

/// 7.36 (docs/AOM-7.33-Redesign-Spec-KO.md §07): System Tools opens on one
/// large instrument — the metric chosen above it, drawn from what AOM really
/// has: the processor's last minute of readings (30 samples, 2 s apart), the
/// memory in use against the total with its pressure, the startup disk's used
/// and free space. Before the first readings it says it is collecting; it
/// never draws a trend it hasn't measured.
struct SystemMetricPanel: View {
    @ObservedObject var monitor: SystemStatusMonitor
    @AppStorage("AOMSystemToolsMetric") private var metricRaw = Metric.cpu.rawValue

    enum Metric: String, CaseIterable, Identifiable {
        case cpu, memory, disk
        var id: String { rawValue }
        var title: String {
            switch self {
            case .cpu: return "Processor"
            case .memory: return "Memory"
            case .disk: return "Startup Disk"
            }
        }
    }

    /// Seconds between the processor readings (SystemStatusMonitor's sampling).
    static let sampleSeconds = 2.0

    private var metric: Metric { Metric(rawValue: metricRaw) ?? .cpu }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            HStack(alignment: .firstTextBaseline) {
                Picker("Metric", selection: $metricRaw) {
                    ForEach(Metric.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .aomSegmented()
                .labelsHidden()
                .fixedSize()
                Spacer(minLength: AOMSpace.x2)
                Text(reading)
                    .font(AOMFont.metricLarge)
                    .foregroundStyle(AOMColor.text)
                    .contentTransition(.numericText())
            }
            switch metric {
            case .cpu: cpu
            case .memory: memory
            case .disk: disk
            }
        }
        .padding(AOMSpace.cardPadding)
        .background(AOMColor.surface, in: RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous).strokeBorder(AOMColor.hairline, lineWidth: 0.5))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(metric.title): \(reading)")
    }

    /// The figure at the top right, in the metric's own unit.
    private var reading: String {
        switch metric {
        case .cpu: return monitor.cpuPercent.map { "\(Int($0.rounded())) %" } ?? "Measuring…"
        case .memory:
            guard let memory = monitor.memory, memory.total > 0 else { return "Measuring…" }
            return "\(SystemStatus.size(Int64(memory.used))) of \(SystemStatus.size(Int64(memory.total)))"
        case .disk:
            guard let disk = monitor.disk, disk.total > 0 else { return "Measuring…" }
            return "\(SystemStatus.size(disk.available)) free"
        }
    }

    @ViewBuilder private var cpu: some View {
        let history = monitor.snapshot.cpuHistory
        if history.count < 2 {
            AOMInlineEmpty(symbol: "waveform.path.ecg", message: "Collecting the processor's first readings.")
                .frame(height: Self.chartHeight)
        } else {
            Chart {
                ForEach(Array(Self.points(history).enumerated()), id: \.offset) { _, point in
                    AreaMark(x: .value("Seconds ago", point.secondsAgo), y: .value("Processor", point.percent))
                        .foregroundStyle(AOMModule.systemTools.hue.opacity(0.18))
                    LineMark(x: .value("Seconds ago", point.secondsAgo), y: .value("Processor", point.percent))
                        .foregroundStyle(AOMModule.systemTools.hue)
                }
            }
            .chartXScale(domain: Self.points(history).map(\.secondsAgo).min()!...0)
            .chartYScale(domain: 0...100)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisValueLabel {
                        if let seconds = value.as(Double.self) {
                            Text(seconds == 0 ? "now" : "\(Int(-seconds)) s ago").font(AOMFont.caption.monospacedDigit())
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: [0, 50, 100]) { value in
                    AxisGridLine()
                    AxisValueLabel { Text("\(value.as(Int.self) ?? 0) %").font(AOMFont.caption.monospacedDigit()) }
                }
            }
            .frame(height: Self.chartHeight)
            .accessibilityLabel("Processor over the last \(Int(Double(history.count - 1) * Self.sampleSeconds)) seconds")
        }
    }

    @ViewBuilder private var memory: some View {
        if let memory = monitor.memory, memory.total > 0 {
            let used = Double(memory.used) / Double(memory.total)
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                Self.bar(used, tint: memory.pressureLevel == 4 ? AOMColor.danger : (memory.pressureLevel == 2 ? AOMColor.warning : AOMModule.systemTools.hue))
                Text("\(Int((used * 100).rounded())) % in use, pressure \(memory.pressure.lowercased())")
                    .font(AOMFont.callout).foregroundStyle(AOMColor.textSecondary)
            }
            .frame(height: Self.chartHeight, alignment: .top)
        } else {
            AOMInlineEmpty(symbol: "memorychip", message: "Reading the memory in use.").frame(height: Self.chartHeight)
        }
    }

    @ViewBuilder private var disk: some View {
        if let disk = monitor.disk, disk.total > 0 {
            let used = 1 - Double(disk.available) / Double(disk.total)
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                Self.bar(used, tint: used >= 0.97 ? AOMColor.danger : (used >= 0.9 ? AOMColor.warning : AOMModule.systemTools.hue))
                Text("\(SystemStatus.size(disk.total - disk.available)) used of \(SystemStatus.size(disk.total))")
                    .font(AOMFont.callout).foregroundStyle(AOMColor.textSecondary)
            }
            .frame(height: Self.chartHeight, alignment: .top)
        } else {
            AOMInlineEmpty(symbol: "internaldrive", message: "Reading the startup disk.").frame(height: Self.chartHeight)
        }
    }

    static let chartHeight: CGFloat = 150

    private static func bar(_ fraction: Double, tint: Color) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(AOMColor.track)
                Capsule().fill(tint).frame(width: proxy.size.width * min(1, max(0, fraction)))
            }
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }

    /// Pure: the readings as (seconds before now, percent), oldest first.
    static func points(_ history: [Double], every seconds: Double = sampleSeconds) -> [(secondsAgo: Double, percent: Double)] {
        history.enumerated().map { index, value in
            (Double(index - (history.count - 1)) * seconds, min(100, max(0, value)))
        }
    }
}
