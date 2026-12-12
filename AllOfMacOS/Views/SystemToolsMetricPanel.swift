import Charts
import SwiftUI

/// 7.36 (docs/AOM-7.33-Redesign-Spec-KO.md §07): System Tools opens on one
/// large instrument — the metric chosen beside it, drawn from what AOM really
/// has: the processor's last minute of readings, the memory in use against
/// the total with its pressure, the startup disk's used and free space.
/// Before the first readings it says it is collecting; it never draws a trend
/// it hasn't measured. 7.37 (D2): each reading sits at the time it was
/// measured, and the line breaks where nothing was (a hidden page, a stalled
/// read, sleep) instead of joining the readings on either side.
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

    private var metric: Metric { Metric(rawValue: metricRaw) ?? .cpu }

    let scanning: Bool
    let inspect: (Metric) -> Void
    @State private var wide = false
    @Environment(\.controlActiveState) private var active

    var body: some View {
        let points = metric == .cpu ? SystemCPUChart.points(monitor.snapshot.cpuSamples,
                                                           now: monitor.snapshot.cpuSampledAt ?? Date()) : []
        let arrangement = wide ? AnyLayout(HStackLayout(spacing: AOMSpace.x5))
                               : AnyLayout(VStackLayout(alignment: .leading, spacing: AOMSpace.x3))
        arrangement {
            if wide {
                VStack(spacing: AOMSpace.x1) {
                    ForEach(Metric.allCases) { choice in metricButton(choice) }
                }
                .frame(width: 184)
            } else {
                Picker("Metric", selection: $metricRaw) {
                    ForEach(Metric.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .aomSegmented()
                .labelsHidden()
            }
            VStack(alignment: .leading, spacing: AOMSpace.x3) {
                HStack(spacing: AOMSpace.x2) {
                    VStack(alignment: .leading, spacing: AOMSpace.x1) {
                        Text(wide ? metric.title : reading(for: metric))
                            .font(wide ? AOMFont.section : AOMFont.focusNumber)
                            .foregroundStyle(AOMColor.text)
                            .accessibilityAddTraits(.isHeader)
                        if let range = SystemCPUChart.rangeLabel(points) {
                            Text(range)
                                .font(AOMFont.callout.monospacedDigit())
                                .foregroundStyle(AOMColor.textGuide)
                                .accessibilityHidden(true)
                        }
                    }
                    Spacer(minLength: 0)
                    inspectButton
                }
                switch metric {
                case .cpu: cpu(points)
                case .memory: memory
                case .disk: disk
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(AOMSpace.x4)
        .aomObjectCard()
        .onGeometryChange(for: Bool.self) { $0.size.width >= 668 } action: { wide = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(metric.title): \(reading(for: metric))")
    }

    private var inspectButton: some View {
        let disk = metric == .disk
        let busy = !disk && scanning
        return Button { inspect(metric) } label: {
            if busy {
                ProgressView().controlSize(.small).accessibilityLabel("Reading processes")
            } else {
                Label(disk ? "View Storage…" : "View Processes…",
                      systemImage: disk ? "internaldrive" : "list.bullet.rectangle")
            }
        }
        .aomPrimaryButton()
        .controlSize(.regular)
        .disabled(busy || PresetManager.isUIPreview)
        .help(disk ? "Review startup disk usage" : "See which apps use the most \(metric == .cpu ? "CPU" : "memory")")
    }

    /// The current value doubles as a selector. A check marks the active
    /// graph even without color, and readings stay visible when switching.
    private func metricButton(_ choice: Metric) -> some View {
        let chosen = metric == choice
        let ink = chosen ? AOMColor.selectionInk(active: active != .inactive) : AOMColor.text
        return Button { metricRaw = choice.rawValue } label: {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                HStack {
                    Text(choice.title).font(AOMFont.callout.weight(.medium))
                        .foregroundStyle(chosen ? ink : AOMColor.textGuide)
                    Spacer()
                    if chosen {
                        Image(systemName: "checkmark")
                            .foregroundStyle(ink)
                            .accessibilityHidden(true)
                    }
                }
                Text(reading(for: choice))
                    .font(AOMFont.metricLarge)
                    .foregroundStyle(ink)
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(.horizontal, AOMSpace.x3)
            .padding(.vertical, AOMSpace.x2)
            .background(chosen ? AOMColor.selectionFill(active: active != .inactive) : Color.clear,
                        in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(AOMRowButtonStyle(radius: AOMRadius.well))
        .accessibilityLabel(choice.title)
        .accessibilityValue(reading(for: choice))
        .accessibilityAddTraits(.aomSelected(chosen))
    }

    private func reading(for choice: Metric) -> String {
        switch choice {
        case .cpu: return monitor.cpuPercent.map { "\(Int($0.rounded())) %" } ?? "Measuring…"
        case .memory:
            guard let memory = monitor.memory, memory.total > 0 else { return "Measuring…" }
            return "\(SystemStatus.size(Int64(memory.used))) of \(SystemStatus.size(Int64(memory.total)))"
        case .disk:
            guard let disk = monitor.disk, disk.total > 0 else { return "Measuring…" }
            return "\(SystemStatus.size(disk.available)) free"
        }
    }

    @ViewBuilder private func cpu(_ points: [SystemCPUChart.Point]) -> some View {
        let span = SystemCPUChart.visibleSpan(points)
        let ticks: [Double] = [-span, -span * 2 / 3, -span / 3, 0]
        let runLengths = Dictionary(points.map { ($0.run, 1) }, uniquingKeysWith: +)
        if points.isEmpty {
            HStack(spacing: AOMSpace.x3) {
                ProgressView().controlSize(.small)
                Text("Reading processor usage").font(AOMFont.body).foregroundStyle(AOMColor.textGuide)
            }
            .frame(maxWidth: .infinity, minHeight: Self.chartHeight)
        } else {
            Chart {
                ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                    AreaMark(x: .value("Seconds ago", point.secondsAgo), y: .value("Processor", point.percent),
                             series: .value("Run", "run \(point.run)"), stacking: .unstacked)
                        .foregroundStyle(AOMModule.systemTools.hue.opacity(0.18))
                    LineMark(x: .value("Seconds ago", point.secondsAgo), y: .value("Processor", point.percent),
                             series: .value("Run", "run \(point.run)"))
                        .foregroundStyle(AOMModule.systemTools.hue)
                    if runLengths[point.run] == 1 || point.secondsAgo == 0 {
                        // A reading alone between gaps is a dot, not a line.
                        PointMark(x: .value("Seconds ago", point.secondsAgo), y: .value("Processor", point.percent))
                            .symbolSize(32)
                            .foregroundStyle(AOMModule.systemTools.hue)
                    }
                }
            }
            .chartXScale(domain: -span...0)
            .chartYScale(domain: 0...100)
            .chartXAxis {
                AxisMarks(values: ticks) { value in
                    AxisGridLine()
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
            .accessibilityLabel(SystemCPUChart.accessibilityLabel(points, window: span))
        }
    }

    @ViewBuilder private var memory: some View {
        if let memory = monitor.memory, memory.total > 0 {
            let used = Double(memory.used) / Double(memory.total)
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                Self.bar(used, tint: SystemMetricTint.memory(memory.pressureLevel, hue: AOMModule.systemTools.hue))
                Text("\(Int((used * 100).rounded())) % in use, pressure \(memory.pressure.lowercased())")
                    .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
            }
        } else {
            AOMInlineEmpty(symbol: "memorychip", message: "Reading the memory in use.")
        }
    }

    @ViewBuilder private var disk: some View {
        if let disk = monitor.disk, disk.total > 0 {
            let used = 1 - Double(disk.available) / Double(disk.total)
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                Self.bar(used, tint: used >= 0.97 ? AOMColor.danger : (used >= 0.9 ? AOMColor.warning : AOMModule.systemTools.hue))
                Text("\(SystemStatus.size(disk.total - disk.available)) used of \(SystemStatus.size(disk.total))")
                    .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
            }
        } else {
            AOMInlineEmpty(symbol: "internaldrive", message: "Reading the startup disk.")
        }
    }

    static let chartHeight: CGFloat = 142

    private static func bar(_ fraction: Double, tint: Color) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(AOMColor.track)
                Capsule().fill(tint).frame(width: proxy.size.width * min(1, max(0, fraction)))
            }
        }
        .frame(height: 22)
        .accessibilityHidden(true)
    }
}

/// Pure (7.37, D2): the processor chart's points and what VoiceOver reads.
enum SystemCPUChart {
    struct Point: Equatable {
        /// Seconds before the newest read (negative; 0 is "now").
        let secondsAgo: Double
        let percent: Double
        /// Readings that follow each other without a gap share a run; the
        /// line is drawn per run.
        let run: Int
    }

    /// The readings within `window` of `now`, oldest first, each at the time
    /// it ended. A reading that does not start where the previous one ended
    /// (within `tolerance`) starts a new run.
    static func points(_ samples: [SystemStatusMonitor.CPUSample], now: Date,
                       window: TimeInterval = SystemStatusMonitor.cpuWindow, tolerance: TimeInterval = 1) -> [Point] {
        var points: [Point] = []
        var run = 0
        var previousEnd: Date?
        for sample in samples.sorted(by: { $0.end < $1.end }) {
            let age = now.timeIntervalSince(sample.end)
            guard age >= 0, age <= window else { continue }
            if let previousEnd, abs(sample.start.timeIntervalSince(previousEnd)) > tolerance { run += 1 }
            points.append(Point(secondsAgo: -age, percent: min(100, max(0, sample.percent)), run: run))
            previousEnd = sample.end
        }
        return points
    }

    /// Use the smallest labelled span that contains every retained point.
    /// Do not stretch across gaps or treat missing time as 0% usage.
    static func visibleSpan(_ points: [Point]) -> TimeInterval {
        let age = -(points.first?.secondsAgo ?? 0)
        if age <= 15 { return 15 }
        if age <= 30 { return 30 }
        return SystemStatusMonitor.cpuWindow
    }

    /// Samples only. An unmeasured part of the window never counts as zero.
    static func rangeLabel(_ points: [Point]) -> String? {
        guard points.count > 1 else { return nil }
        let values = points.map(\.percent)
        guard let low = values.min(), let peak = values.max() else { return nil }
        let range = "Low \(Int(low.rounded())) %, peak \(Int(peak.rounded())) %"
        return points.last?.run == 0 ? range : "\(range), with gaps"
    }

    /// The chart's period, the readings' span and range, and any gap.
    static func accessibilityLabel(_ points: [Point], window: TimeInterval = SystemStatusMonitor.cpuWindow) -> String {
        guard let first = points.first, let last = points.last else { return "Processor: no readings yet" }
        if points.count == 1 { return "Processor: one reading, \(Int(first.percent.rounded())) %" }
        let percents = points.map(\.percent)
        var label = "Processor over the last \(Int(window)) seconds: \(Int(last.percent.rounded())) % now, "
            + "peak \(Int((percents.max() ?? 0).rounded())) %, low \(Int((percents.min() ?? 0).rounded())) %"
        let measured = Int((last.secondsAgo - first.secondsAgo).rounded())
        if measured < Int(window) - 5 { label += ", measured for the last \(measured) seconds" }
        if let lastRun = points.last?.run, lastRun > 0 { label += ", with gaps while it wasn't measured" }
        return label
    }
}

/// Pure (7.37, C2, moved from 7.32's SystemInstrumentHeader): memory takes
/// macOS's pressure colour, not how full it is (a full Mac is a normal Mac).
enum SystemMetricTint {
    static func memory(_ level: Int?, hue: Color) -> Color {
        switch level {
        case 2: return AOMColor.warning
        case 4: return AOMColor.danger
        default: return hue
        }
    }
}
