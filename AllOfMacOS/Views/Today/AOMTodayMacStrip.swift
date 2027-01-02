import AOMCore
import SwiftUI

// Charts share the live readings and expand in place on demand.

/// This Mac on one pane: processor, memory, free storage, battery and network,
/// each pressed on its own (9.10: five white cards in a row before).
/// Read only while the page is on screen. A press opens System Tools.
struct AOMTodayMacStrip: View {
    /// All in one row, or three to a row.
    let inOneRow: Bool
    let openPage: () -> Void
    private let monitor = SystemStatusMonitor.shared
    private let care = HardwareCareModel.shared
    /// Heard only while Today is on screen (9.3.1): with figures in the menu
    /// bar the line was drawn every two seconds behind another page.
    @StateObject private var observation = AOMPageObservation([SystemStatusMonitor.shared.aomChanges, HardwareCareModel.shared.aomChanges])
    /// Its own instrument listens to it (9.5.3): it reads every second, and
    /// had all five drawn again each time.
    @State private var network = NetworkThroughput()
    @State private var isVisible = false
    @AppStorage("AOMTodayShowsMacCharts") private var expanded = false

    /// The sensors and the battery are asked less often than the processor.
    private static let sensorsEvery = 10.0

    var body: some View {
        let cells = AOMMacInstrument.all(monitor, care, network)
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text("This Mac").aomText(AOMFont.section, AOMColor.text).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button(expanded ? "Hide Charts" : "Show Charts") { expanded.toggle() }.controlSize(.small)
                    Button("System Tools", action: openPage).controlSize(.small)
                }
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    Text("This Mac").aomText(AOMFont.section, AOMColor.text).accessibilityAddTraits(.isHeader)
                    HStack {
                        Button(expanded ? "Hide Charts" : "Show Charts") { expanded.toggle() }
                        Button("System Tools", action: openPage)
                    }.controlSize(.small)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AOMSpace.x2), count: inOneRow ? cells.count : 3),
                      spacing: AOMSpace.x2) {
                ForEach(cells) { button($0) }
            }
        }
        .padding(AOMSpace.x3)
        .aomCardBackground()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("This Mac")
        .aomOnPageVisibilityChange { visible in
            isVisible = visible
            guard !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
            monitor.follow("Today", visible)
            if visible { network.start() } else { network.stop() }
        }
        .aomObserving(observation)
        .task(id: isVisible) {
            while isVisible, !Task.isCancelled {
                care.read([.sensors, .battery])
                do { try await Task.sleep(for: .seconds(Self.sensorsEvery), tolerance: .seconds(2)) } catch { break }
            }
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("today.mac", ["cells": cells.count, "score": AOMPanelStatus.health(monitor).score])
#endif
    }

    @ViewBuilder private func button(_ cell: AOMMacInstrument) -> some View {
        if cell.id == AOMMacInstrument.networkID, !PresetManager.isUIPreview {
            AOMNetworkInstrument(network: network, name: AOMMacInstrument.networkName(monitor), expanded: expanded, openPage: openPage)
        } else {
            AOMMacInstrumentButton(cell: cell, expanded: expanded, openPage: openPage).equatable()
        }
    }
}

/// The network's, by the second.
private struct AOMNetworkInstrument: View {
    @ObservedObject var network: NetworkThroughput
    let name: String?
    let expanded: Bool
    let openPage: () -> Void

    var body: some View {
        AOMMacInstrumentButton(cell: .network(network.samples, name: name), expanded: expanded, openPage: openPage).equatable()
    }
}

/// One instrument to press. It is drawn again only for another reading.
private struct AOMMacInstrumentButton: View, Equatable {
    let cell: AOMMacInstrument
    let expanded: Bool
    let openPage: () -> Void

    static func == (one: Self, other: Self) -> Bool { one.cell == other.cell && one.expanded == other.expanded }

    var body: some View {
        Button(action: openPage) { AOMMacInstrumentView(cell: cell, expanded: expanded) }
            .buttonStyle(AOMRowButtonStyle(radius: AOMRadius.control, dips: true))
            .help("\(cell.help). Open System Tools")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(cell.spoken)
            .accessibilityHint("Opens System Tools")
            .accessibilityAddTraits(.isButton)
    }
}

/// One of them: what it is, what it says beside it, the figure and the ticks.
struct AOMMacInstrument: Identifiable, Equatable {
    /// What the ticks draw, all 0…1.
    enum Ticks: Equatable {
        case share(Double, limit: Double?)
        case history([Double])
        case flow(down: [Double], up: [Double])
    }

    let id: String
    let title: String
    let figure: String
    let note: String
    let ticks: Ticks
    var isHigh = false
    let help: String
    let spoken: String
}

extension AOMMacInstrument {
    /// The five of a running monitor; four on a Mac without a battery.
    @MainActor static func all(_ monitor: SystemStatusMonitor, _ care: HardwareCareModel, _ network: NetworkThroughput) -> [Self] {
        if PresetManager.isUIPreview { return sample }
        let battery: AOMPanelStatus.Battery? = if let percent = care.power?.percent {
            .init(percent: percent, charging: care.power?.isCharging == true, limit: care.nativeLimit, onPower: care.power?.externalConnected)
        } else {
            monitor.battery.map { .init(percent: $0.percent, charging: $0.isCharging, limit: care.nativeLimit, onPower: $0.onPower) }
        }
        return [cpu(monitor.cpuPercent, history: monitor.snapshot.cpuSamples.map(\.percent),
                    degrees: care.sample.sensors.first { $0.id == SensorMenuMetric.temperature.channel }?.value),
                memory(monitor.memory), storage(monitor.disk)]
            + [battery.map { Self.battery($0) }].compactMap { $0 } + [Self.network(network.samples, name: networkName(monitor))]
    }

    static let networkID = "network"

    /// How full its ring is; nil for the network, which has no whole.
    var share: Double? {
        switch ticks {
        case .share(let share, _): share
        case .history(let values): values.last ?? 0
        case .flow: nil
        }
    }

    var symbol: String {
        switch id {
        case Self.networkID: figure == "Offline" ? "wifi.slash" : "arrow.up.arrow.down"
        case "cpu": "cpu"
        case "memory": "memorychip"
        case "battery": "battery.75percent"
        default: "internaldrive"
        }
    }

    /// What the Mac is connected by; nil when it is offline.
    @MainActor static func networkName(_ monitor: SystemStatusMonitor) -> String? {
        monitor.address.map { SystemStatus.networkLabel(ssid: monitor.wifiSSID, kind: monitor.networkKind, interface: $0.interface) }
    }

    static func cpu(_ percent: Double?, history: [Double], degrees: Double?) -> Self {
        let meter = AOMPanelStatus.cpu(percent)
        let heat = degrees.flatMap { $0 > 0 && $0 < 130 ? "\(Int($0.rounded()))°" : nil }
        return Self(id: meter.id, title: meter.title, figure: meter.value, note: heat ?? meter.note,
                    ticks: .history(history.map { min(1, max(0, $0 / 100)) }), isHigh: meter.level != .normal,
                    help: "\(meter.note), the last minute" + (heat.map { ", the processor is at \($0)C" } ?? ""),
                    spoken: meter.spoken + (heat.map { ", \($0)C" } ?? ""))
    }

    static func memory(_ memory: SystemStatus.Memory?) -> Self {
        let meter = AOMPanelStatus.memory(memory)
        guard let memory, memory.total > 0 else {
            return Self(id: meter.id, title: meter.title, figure: meter.value, note: "", ticks: .share(0, limit: nil), help: meter.note, spoken: meter.spoken)
        }
        return Self(id: meter.id, title: meter.title, figure: SystemStatus.memorySize(memory.used),
                    note: meter.level == .normal ? "of \(SystemStatus.memorySize(memory.total))" : meter.note,
                    ticks: .share(meter.fraction ?? 0, limit: nil), isHigh: meter.level != .normal,
                    help: "\(meter.value) of memory in use, \(meter.note.lowercased())", spoken: meter.spoken)
    }

    static func storage(_ disk: SystemStatus.Disk?) -> Self {
        let meter = AOMPanelStatus.disk(disk)
        return Self(id: meter.id, title: "Storage", figure: meter.value,
                    note: meter.fraction == nil ? "" : meter.level == .normal ? "free" : meter.note,
                    ticks: .share(meter.fraction ?? 0, limit: nil), isHigh: meter.level != .normal,
                    help: "\(meter.value) \(meter.note.lowercased())", spoken: meter.spoken)
    }

    static func battery(_ battery: AOMPanelStatus.Battery) -> Self {
        let meter = AOMPanelStatus.battery(battery)
        return Self(id: meter.id, title: meter.title, figure: meter.value, note: meter.note,
                    ticks: .share(meter.fraction ?? 0, limit: battery.limit.map { Double($0) / 100 }), isHigh: meter.level != .normal,
                    help: "Battery at \(meter.value), \(meter.note.lowercased())", spoken: meter.spoken)
    }

    /// A quiet line stays low: under a quarter of a megabyte a second nothing
    /// reaches the top.
    static let quiet = 256.0 * 1_024

    static func network(_ samples: [NetworkThroughput.Sample], name: String?) -> Self {
        guard let name else {
            return Self(id: networkID, title: "Network", figure: "Offline", note: "", ticks: .flow(down: [], up: []), isHigh: true,
                        help: "No connection", spoken: "Network, offline")
        }
        // Nothing measured yet isn't nothing sent (9.6.2).
        guard let now = samples.last else {
            return Self(id: networkID, title: "Network", figure: AOMPanelStatus.measuring, note: "", ticks: .flow(down: [], up: []),
                        help: "\(name), measuring", spoken: "Network, \(name), measuring")
        }
        let top = max(quiet, samples.map { max($0.received, $0.sent) }.max() ?? 0)
        let down = NetworkThroughput.format(now.received), up = NetworkThroughput.format(now.sent)
        return Self(id: networkID, title: "Network", figure: down, note: "↑ \(up)",
                    ticks: .flow(down: samples.map { $0.received / top }, up: samples.map { $0.sent / top }),
                    help: "\(name), \(down) down and \(up) up", spoken: "Network, \(name), \(down) down, \(up) up")
    }

    /// Fixed readings for UI snapshots.
    static let sample: [Self] = [
        cpu(12, history: [9, 11, 10, 14, 22, 31, 27, 18, 13, 12, 10, 11, 16, 24, 38, 52, 44, 29, 19, 14, 12, 11, 10, 13, 17, 15, 12, 11, 12, 12], degrees: 47),
        memory(.init(used: 10_200_547_328, total: 17_179_869_184, pressureLevel: 1)),
        storage(.init(available: 214_000_000_000, total: 494_000_000_000)),
        battery(.init(percent: 76, charging: false, limit: 80)),
        network(sampleTraffic, name: "Wi-Fi"),
    ]

    private static let sampleTraffic: [NetworkThroughput.Sample] = (0..<40).map { second in
        let wave = sin(Double(second) / 5), answer = cos(Double(second) / 6)
        return NetworkThroughput.Sample(received: 90_000 + 1_100_000 * wave * wave * wave * wave, sent: 40_000 + 260_000 * answer * answer)
    }
}

private struct AOMMacInstrumentView: View {
    let cell: AOMMacInstrument
    let expanded: Bool
    /// As high as any reading, and it never changes.
    private static let blank = AOMMacInstrument(id: "", title: "0", figure: "0", note: "0", ticks: .share(0, limit: nil), help: "", spoken: "")

    /// 9.5.3: the reading lies over a blank one that holds its place. As the
    /// content itself, each new figure had the whole page and the window's
    /// smallest size laid out again, every one or two seconds.
    var body: some View {
        face(Self.blank).hidden().overlay { face(cell) }.contentShape(Rectangle())
    }

    @ViewBuilder private func face(_ cell: AOMMacInstrument) -> some View {
        if expanded {
            chart(cell)
        } else {
            HStack(spacing: AOMSpace.x2 + AOMSpace.x0_5) {
                ZStack {
                    if let share = cell.share { AOMRing(fraction: share, tint: cell.isHigh ? .orange : .gray, lineWidth: 5) }
                    else { Circle().fill(AOMColor.sunken) }
                    Image(systemName: cell.symbol).aomText(AOMFont.callout, cell.isHigh ? AOMColor.warningText : AOMColor.textGuide)
                }
                .frame(width: AOMSize.moduleDisc, height: AOMSize.moduleDisc)
                VStack(alignment: .leading, spacing: 0) {
                    Text(cell.title).aomText(AOMFont.callout, AOMColor.textGuide)
                    Text(cell.figure).aomText(AOMFont.section.monospacedDigit(), cell.isHigh ? AOMColor.warningText : AOMColor.text)
                    Text(cell.note).aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
                }
                Spacer(minLength: 0)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .padding(.horizontal, AOMSpace.x3)
            .padding(.vertical, AOMSpace.x2 + AOMSpace.x0_5)
            .frame(maxWidth: .infinity, minHeight: AOMSize.module + AOMSpace.x1)
        }
    }

    private func chart(_ cell: AOMMacInstrument) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            HStack(spacing: AOMSpace.x1) {
                Text(cell.title).aomText(AOMFont.callout.weight(.medium), AOMColor.textGuide)
                Spacer(minLength: 0)
                Text(cell.note).aomText(AOMFont.callout.monospacedDigit(), cell.isHigh ? AOMColor.warningText : AOMColor.textGuide)
            }
            .minimumScaleFactor(0.8)
            Text(cell.figure).aomText(AOMFont.display, AOMColor.text).minimumScaleFactor(0.6)
            AOMTickRow(ticks: cell.ticks, isHigh: cell.isHigh).padding(.top, AOMSpace.x1)
        }
        .lineLimit(1)
        .padding(.horizontal, AOMSpace.x3)
        .padding(.vertical, AOMSpace.x2 + AOMSpace.x0_5)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A row of ticks as on a ruler: the full ones are what there is.
struct AOMTickRow: View {
    let ticks: AOMMacInstrument.Ticks
    var isHigh = false

    /// Pure: how many stand in `width`.
    static func count(width: CGFloat) -> Int { max(1, Int((width + AOMSize.tickStep - AOMSize.tick) / AOMSize.tickStep)) }

    /// Pure: the last `count` readings, the newest at the end; nil where there
    /// are none yet.
    static func last(_ values: [Double], _ count: Int) -> [Double?] {
        let known = values.suffix(count)
        return Array(repeating: nil, count: count - known.count) + known.map { $0 }
    }

    var body: some View {
        let ink = isHigh ? AOMColor.warning : AOMColor.text, faint = AOMColor.openTick
        Canvas { context, size in
            let count = Self.count(width: size.width)
            func draw(_ index: Int, from top: CGFloat, height: CGFloat, _ color: Color) {
                let spot = CGRect(x: CGFloat(index) * AOMSize.tickStep, y: top, width: AOMSize.tick, height: height)
                context.fill(Path(roundedRect: spot, cornerRadius: AOMSize.tick / 2), with: .color(color))
            }
            switch ticks {
            case .share(let share, let limit):
                let full = Int((min(1, max(0, share)) * Double(count)).rounded())
                let stop = limit.map { min(count - 1, Int(($0 * Double(count)).rounded())) }
                for index in 0..<count {
                    let height = index == stop ? size.height : AOMSize.tickShare
                    draw(index, from: size.height - height, height: height, index < full ? ink : faint)
                }
            case .history(let values):
                for (index, value) in Self.last(values, count).enumerated() {
                    let height = value.map { max(AOMSize.tick, CGFloat($0) * size.height) } ?? AOMSize.tick
                    draw(index, from: size.height - height, height: height, value == nil ? faint : ink)
                }
            case .flow(let down, let up):
                let line = (size.height * 0.62).rounded()
                let ups = Self.last(up, count)
                for (index, value) in Self.last(down, count).enumerated() {
                    let height = value.map { max(AOMSize.tick, CGFloat($0) * line) } ?? AOMSize.tick
                    draw(index, from: line - height, height: height, value == nil ? faint : ink)
                    if let sent = ups[index], sent > 0 {
                        draw(index, from: line + 1, height: max(AOMSize.tick, CGFloat(sent) * (size.height - line - 1)), faint)
                    }
                }
            }
        }
        .frame(height: AOMSize.tickRow)
        .accessibilityHidden(true)
    }
}
