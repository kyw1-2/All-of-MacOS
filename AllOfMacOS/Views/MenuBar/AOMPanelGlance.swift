import AOMCore
import SwiftUI

/// 9.6.1: this Mac on one line of Now, under the agents: how long the battery
/// lasts, the room left on the disk, and the emptiest connected device or, with
/// none, the memory. It took the place of the line that said when an agent's
/// limit begins anew; that stands in the agent's own details.
struct AOMGlance: Identifiable, Equatable {
    /// What a press does.
    enum Target: Equatable { case system, bluetooth }

    let id: String
    let symbol: String
    let value: String
    /// What the figure is, always in words.
    let note: String
    var isHigh = false
    var target = Target.system
    let spoken: String

    /// A connected device, as far as the line needs to know it.
    struct Device: Equatable { let name: String, symbol: String, percent: Int }

    static func battery(_ battery: SystemStatus.Battery) -> Self {
        let isLow = !battery.onPower && battery.percent <= 20
        let note = battery.isCharging ? "Charging" : battery.onPower ? "Plugged in"
            : battery.minutesRemaining.map { duration($0) + " left" } ?? "On battery"
        return Self(id: "battery", symbol: AOMPanelStatus.batterySymbol(battery.percent, charging: battery.isCharging),
                    value: "\(battery.percent)%", note: note, isHigh: isLow, spoken: "Battery, \(battery.percent) percent, \(note)")
    }

    static func storage(_ disk: SystemStatus.Disk?) -> Self {
        let meter = AOMPanelStatus.disk(disk)
        return Self(id: "storage", symbol: meter.symbol, value: meter.value, note: meter.level == .normal ? "Storage free" : "Almost full",
                    isHigh: meter.level != .normal, spoken: meter.spoken)
    }

    static func memory(_ memory: SystemStatus.Memory?) -> Self {
        let meter = AOMPanelStatus.memory(memory)
        return Self(id: "memory", symbol: meter.symbol, value: meter.value, note: meter.level == .normal ? "Memory used" : "Memory is tight",
                    isHigh: meter.level != .normal, spoken: meter.spoken)
    }

    static func device(_ device: Device) -> Self {
        Self(id: "device", symbol: device.symbol, value: "\(device.percent)%", note: device.name, isHigh: device.percent <= 20,
             target: .bluetooth, spoken: "\(device.name), battery, \(device.percent) percent")
    }

    /// Three at most, always in this order. Memory that runs short comes before
    /// a device with charge to spare; without a battery both have room.
    static func line(battery: SystemStatus.Battery?, disk: SystemStatus.Disk?, memory: SystemStatus.Memory?, device: Device?) -> [Self] {
        let mac = Self.memory(memory), other = device.map(Self.device)
        let last: [Self] = if let other { battery == nil ? [mac, other] : mac.isHigh && !other.isHigh ? [mac] : [other] } else { [mac] }
        return [battery.map(Self.battery)].compactMap { $0 } + [storage(disk)] + last
    }

    /// "45 min", "4 h 10 min", "3 h".
    static func duration(_ minutes: Int) -> String {
        if minutes < 60 { return "\(max(1, minutes)) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }

    /// The connected device with the least left. A case doesn't count while
    /// what it holds tells its own.
    @MainActor static func emptiest(_ devices: [BluetoothBatteries.Device]) -> Device? { Self.devices(devices).first }

    /// Every connected device that tells its battery, the emptiest first.
    @MainActor static func devices(_ devices: [BluetoothBatteries.Device]) -> [Device] {
        devices.filter(\.connected).compactMap { device -> Device? in
            let worn = device.levels.filter { $0.part != "Case" }
            guard let percent = (worn.isEmpty ? device.levels : worn).map(\.percent).min() else { return nil }
            return Device(name: device.name, symbol: BluetoothBatteries.symbol(device.kind), percent: percent)
        }
        .sorted { ($0.percent, $0.name) < ($1.percent, $1.name) }
    }

    static let sampleDevices: [BluetoothBatteries.Device] = [
        .init(name: "AirPods Pro", address: "", kind: "Headphones", connected: true, levels: [.init(part: "Left", percent: 18), .init(part: "Right", percent: 22)]),
        .init(name: "Magic Keyboard", address: "", kind: "Keyboard", connected: true, levels: [.init(part: "", percent: 64)]),
    ]

    /// Fixed readings for UI snapshots.
    static let sample = line(battery: .init(percent: 76, isCharging: false, onPower: false, cycleCount: nil, healthPercent: nil, minutesRemaining: 250),
                             disk: .init(available: 214_000_000_000, total: 494_000_000_000), memory: nil,
                             device: .init(name: "AirPods Pro", symbol: "airpods", percent: 18))
}

/// Reads the Mac once as the line comes on the screen, then once a minute
/// while it is seen. The last figures stay for the next opening.
@MainActor
final class AOMGlanceReader: ObservableObject {
    static let shared = AOMGlanceReader()
    struct Reading: Equatable, Sendable { var battery: SystemStatus.Battery?, disk: SystemStatus.Disk?, memory: SystemStatus.Memory? }
    @Published private(set) var reading = Reading()
    private var loop: Task<Void, Never>?

    func start() {
        guard loop == nil, !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        // Both answer at once, so the first opening has its three figures too.
        if reading == Reading() { reading = Reading(battery: SystemStatus.battery(), disk: nil, memory: SystemStatus.memory()) }
        // Asked at an opening only, and seldom: it starts a system tool.
        if BluetoothBatteries.isStale(BluetoothBatteries.shared.lastRead, maxAge: 300) { BluetoothBatteries.shared.refresh() }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                let next = await Task.detached(priority: .userInitiated) {
                    Reading(battery: SystemStatus.battery(), disk: SystemStatus.startupDisk(), memory: SystemStatus.memory())
                }.value
                guard let self, !Task.isCancelled else { return }
                if reading != next { reading = next }
                do { try await Task.sleep(for: .seconds(60), tolerance: .seconds(5)) } catch { return }
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }
}

struct AOMGlanceLine: View {
    let showSystem: () -> Void
    let close: () -> Void
    @ObservedObject private var reader = AOMGlanceReader.shared
    @ObservedObject private var bluetooth = BluetoothBatteries.shared

    var body: some View {
        let reading = reader.reading
        let cells = PresetManager.isUIPreview ? AOMGlance.sample
            : AOMGlance.line(battery: reading.battery, disk: reading.disk, memory: reading.memory, device: AOMGlance.emptiest(bluetooth.devices))
        HStack(spacing: 0) {
            ForEach(Array(cells.enumerated()), id: \.element.id) { index, cell in
                if index > 0 { AOMDivider(axis: .vertical).padding(.vertical, AOMSpace.x2) }
                Button { press(cell) } label: { face(cell) }
                    .buttonStyle(AOMRowButtonStyle(radius: AOMRadius.control, dips: true))
                    .help(cell.target == .system ? "\(cell.spoken). Show System" : "\(cell.spoken). Open Bluetooth Settings")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(cell.spoken)
                    .accessibilityHint(cell.target == .system ? "Shows the System page" : "Opens Bluetooth Settings")
                    .accessibilityAddTraits(.isButton)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .aomPanelTile()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("This Mac")
        .aomTileReads("Panel glance") { _ in reader.start() } end: { _ in reader.stop() }
    }

    private func face(_ cell: AOMGlance) -> some View {
        VStack(spacing: AOMSpace.x0_5) {
            HStack(spacing: AOMSpace.x1) {
                Image(systemName: cell.symbol).aomText(AOMFont.body, cell.isHigh ? AOMColor.warningText : AOMColor.textGuide)
                Text(cell.value).aomText(AOMFont.metric, cell.isHigh ? AOMColor.warningText : AOMColor.text)
            }
            Text(cell.note).aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide).truncationMode(.middle)
        }
        .lineLimit(1)
        .padding(.horizontal, AOMSpace.x1)
        .frame(maxWidth: .infinity, minHeight: AOMSize.actionRow)
        .contentShape(Rectangle())
    }

    private func press(_ cell: AOMGlance) {
        guard cell.target == .bluetooth else { return showSystem() }
        close()
        if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") { NSWorkspace.shared.open(url) }
    }
}
