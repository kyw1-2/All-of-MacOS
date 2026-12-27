import AOMCore
import AppKit
import SwiftUI

/// 8.13 (the owner: "the panel still holds tools it doesn't need — if it looks
/// empty, put status there"): the Mac's state on the panel's first line, as
/// iStat Menus' combined dropdown and Control Center's own meters read it —
/// processor, memory, free disk and battery (the network on a Mac without
/// one). Pure parts here; the view is `AOMPanelStatusCard`.
enum AOMPanelStatus {
    enum Level: Equatable { case normal, high, critical }

    struct Meter: Equatable, Identifiable {
        let id: String
        let title: String
        let symbol: String
        /// The figure, always visible ("12%", "120 GB", "Wi-Fi").
        let value: String
        /// What VoiceOver reads ("CPU, 12 percent, light load").
        let spoken: String
        /// The bar's fill, 0…1; nil draws no bar (the network's name).
        let fraction: Double?
        let level: Level
        /// One short line under the bar: what the figure means.
        let note: String
    }

    struct Battery: Equatable {
        let percent: Int
        let charging: Bool
        let limit: Int?
        /// 9.6.2: the charger is connected; nil when nobody said. Full, or held
        /// back by macOS, it read "On battery".
        var onPower: Bool? = nil
    }

    /// The figure that waits for a second reading.
    static let measuring = "…"

    static func cpu(_ percent: Double?) -> Meter {
        guard let percent, percent.isFinite else {
            return Meter(id: "cpu", title: "CPU", symbol: "cpu", value: measuring, spoken: "CPU, measuring",
                         fraction: nil, level: .normal, note: "Measuring")
        }
        let clamped = min(100, max(0, percent))
        let rounded = Int(clamped.rounded())
        let note = clamped >= 90 ? "Very heavy load" : clamped >= 70 ? "Heavy load"
            : clamped >= 25 ? "Moderate load" : "Light load"
        return Meter(id: "cpu", title: "CPU", symbol: "cpu", value: "\(rounded)%",
                     spoken: "CPU, \(rounded) percent, " + note.lowercased(),
                     fraction: clamped / 100, level: clamped >= 90 ? .high : .normal, note: note)
    }

    /// A note inside a sentence: its first letter small and its units as they
    /// are ("free of 494 GB"; it read "494 gb").
    static func clause(_ note: String) -> String { note.prefix(1).lowercased() + note.dropFirst() }

    /// Memory used as Activity Monitor adds it up; the level is macOS's own
    /// memory pressure, not the share used (a full memory can be healthy).
    static func memory(_ memory: SystemStatus.Memory?) -> Meter {
        guard let memory, memory.total > 0 else {
            return Meter(id: "memory", title: "Memory", symbol: "memorychip", value: measuring,
                         spoken: "Memory, measuring", fraction: nil, level: .normal, note: "Measuring")
        }
        let share = min(1, Double(memory.used) / Double(memory.total))
        let rounded = Int((share * 100).rounded())
        let level: Level = memory.pressureLevel == 4 ? .critical : memory.pressureLevel == 2 ? .high : .normal
        let note = memory.pressureLevel == nil
            ? SystemStatus.memorySize(memory.used) + " used"
            : memory.pressure + " pressure"
        return Meter(id: "memory", title: "Memory", symbol: "memorychip", value: "\(rounded)%",
                     spoken: "Memory, \(rounded) percent used, " + clause(note),
                     fraction: share, level: level, note: note)
    }

    static func disk(_ disk: SystemStatus.Disk?) -> Meter {
        guard let disk, disk.total > 0 else {
            return Meter(id: "disk", title: "Disk", symbol: "internaldrive", value: measuring,
                         spoken: "Startup disk, measuring", fraction: nil, level: .normal, note: "Measuring")
        }
        let free = max(0, min(1, Double(disk.available) / Double(disk.total)))
        let size = SystemStatus.size(disk.available)
        let level: Level = free < 0.05 ? .critical : free < 0.10 ? .high : .normal
        let note = level == .normal ? "Free of " + SystemStatus.size(disk.total) : "Almost full"
        return Meter(id: "disk", title: "Disk", symbol: "internaldrive", value: size,
                     spoken: "Startup disk, \(size) free" + (level == .normal ? "" : ", almost full"),
                     fraction: 1 - free, level: level, note: note)
    }

    static func battery(_ battery: Battery) -> Meter {
        let percent = min(100, max(0, battery.percent))
        let level: Level = battery.charging || battery.onPower == true ? .normal : percent <= 10 ? .critical : percent <= 20 ? .high : .normal
        let note: String
        if battery.charging { note = "Charging" }
        else if battery.onPower == false { note = "On battery" }
        else if let limit = battery.limit { note = "Limit \(limit)%" }
        else if battery.onPower == true { note = percent >= 100 ? "Fully charged" : "Not charging" }
        else { note = "On battery" }
        return Meter(id: "battery", title: "Battery", symbol: batterySymbol(percent, charging: battery.charging),
                     value: "\(percent)%", spoken: "Battery, \(percent) percent, " + note.lowercased(),
                     fraction: Double(percent) / 100, level: level, note: note)
    }

    /// A Mac without a battery shows its connection instead.
    static func network(_ name: String, address: String?) -> Meter {
        let offline = name == "Offline"
        return Meter(id: "network", title: "Network", symbol: offline ? "wifi.slash" : "network", value: name,
                     spoken: "Network, \(name)", fraction: nil, level: offline ? .high : .normal,
                     note: offline ? "No connection" : (address ?? "Connected"))
    }

    static func batterySymbol(_ percent: Int, charging: Bool) -> String {
        if charging { return "battery.100percent.bolt" }
        switch percent {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    /// The four meters, in one order: processor, memory, disk, then the
    /// battery or, on a Mac without one, the network.
    static func meters(cpu: Double?, memory: SystemStatus.Memory?, disk: SystemStatus.Disk?,
                       battery: Battery?, network: String, address: String? = nil) -> [Meter] {
        [Self.cpu(cpu), Self.memory(memory), Self.disk(disk),
         battery.map(Self.battery) ?? Self.network(network, address: address)]
    }

    /// The meters of a running monitor: the panel's System page and Today's
    /// This Mac card read the same four.
    @MainActor static func meters(_ monitor: SystemStatusMonitor, _ care: HardwareCareModel) -> [Meter] {
        if PresetManager.isUIPreview { return sample }
        let battery: Battery? = if let percent = care.power?.percent {
            .init(percent: percent, charging: care.power?.isCharging == true, limit: care.nativeLimit, onPower: care.power?.externalConnected)
        } else {
            monitor.battery.map { .init(percent: $0.percent, charging: $0.isCharging, limit: care.nativeLimit, onPower: $0.onPower) }
        }
        let network = monitor.address.map {
            SystemStatus.networkLabel(ssid: monitor.wifiSSID, kind: monitor.networkKind, interface: $0.interface)
        } ?? "Offline"
        return meters(cpu: monitor.cpuPercent, memory: monitor.memory, disk: monitor.disk, battery: battery,
                      network: network, address: monitor.address?.address)
    }

    /// The Mac Health score of the same monitor's last reading.
    @MainActor static func health(_ monitor: SystemStatusMonitor) -> AOMMacHealth {
        if PresetManager.isUIPreview {
            return AOMMacHealth.assess(.init(diskFree: 0.43, memoryPressure: 1, batteryHealth: 91, uptime: 16 * 86_400))
        }
        let disk = monitor.disk.flatMap { $0.total > 0 ? Double($0.available) / Double($0.total) : nil }
        return AOMMacHealth.assess(.init(diskFree: disk, memoryPressure: monitor.memory?.pressureLevel,
                                         thermal: monitor.snapshot.thermal.rawValue,
                                         batteryHealth: monitor.battery?.healthPercent, uptime: monitor.uptime))
    }

    /// Fixed readings for UI snapshots, so a picture never depends on the
    /// runner's load, disk or (absent) battery.
    static let sample: [Meter] = meters(
        cpu: 12,
        memory: .init(used: 10_200_547_328, total: 17_179_869_184, pressureLevel: 1),
        disk: .init(available: 214_000_000_000, total: 494_000_000_000),
        battery: .init(percent: 76, charging: false, limit: 80),
        network: "Wi-Fi")

    /// Two meters a row: the panel is 360 pt wide, and four in one row
    /// would shrink the figures and notes under 12 pt.
    static func rows(_ meters: [Meter]) -> [[Meter]] {
        stride(from: 0, to: meters.count, by: 2).map { Array(meters[$0 ..< min($0 + 2, meters.count)]) }
    }

    /// A line under the meters only while macOS slows the Mac to cool it.
    static func thermalNote(_ state: ProcessInfo.ThermalState) -> String? {
        switch state {
        case .serious: return "Running hot, so macOS is slowing the Mac down"
        case .critical: return "Very hot, so macOS is slowing the Mac down a lot"
        default: return nil
        }
    }
}

/// The card: four meters, two a row, each a button. CPU, memory and disk
/// open System Tools; the battery opens its charging choices. The monitor
/// samples every 2 s only while the panel is on screen.
struct AOMPanelStatusCard: View {
    @ObservedObject private var monitor = SystemStatusMonitor.shared
    @ObservedObject private var battery = HardwareCareModel.shared
    let onOpenSystemTools: () -> Void
    var resized: () -> Void = {}
    /// Why the last charging choice wasn't taken (9.3.1).
    @State private var refusal = ""

    var body: some View {
        let meters = AOMPanelStatus.meters(monitor, battery)
        let health = AOMPanelStatus.health(monitor)
        VStack(alignment: .leading, spacing: AOMMenuBarPanelStyle.tileGap) {
            Button(action: onOpenSystemTools) {
                HStack(spacing: AOMSpace.x3) {
                    // 9.4 (U16): a colour only once something needs a look.
                    AOMTitleMark("heart.fill", color: health.score >= 75 ? AOMColor.textGuide : health.score >= 55 ? AOMColor.warning : AOMColor.danger)
                        .frame(width: AOMSpace.x10)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Mac Health").aomText(AOMFont.caption.weight(.medium), AOMColor.textGuide)
                        Text(health.word).aomText(AOMFont.section, AOMColor.text)
                        // What cost the most points, not only how many are left.
                        if let first = health.findings.first {
                            Text(health.findings.count > 1 ? "\(first.brief), \(health.findings.count - 1) more" : first.brief)
                                .aomText(AOMFont.caption.monospacedDigit(), health.score >= 75 ? AOMColor.textGuide : AOMColor.warningText)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    Text("\(health.score)").aomText(AOMFont.display, AOMColor.text)
                }
                .padding(AOMSpace.x3)
                .aomPanelTile()
                .contentShape(Rectangle())
            }
            .buttonStyle(AOMPanelPressStyle(scale: AOMMenuBarPanelStyle.tilePressScale))
            .focusable(false)
            .help(health.findings.first.map { "\($0.title). \($0.detail)" } ?? "Nothing needs attention")
            .accessibilityLabel(["Mac Health, \(health.score) of 100, \(health.word)", health.findings.first?.brief].compactMap { $0 }.joined(separator: ", "))
            .aomActionMenu(ring: AOMMenuBarPanelStyle.tileRadius) { [.settings("Mac Health", at: SettingsCategory.menuBar.rawValue)] }
            ForEach(Array(AOMPanelStatus.rows(meters).enumerated()), id: \.offset) { _, row in
                HStack(spacing: AOMMenuBarPanelStyle.tileGap) {
                    ForEach(row) { meter in
                        Button { open(meter) } label: { AOMPanelMeterCell(meter: meter) }
                            .buttonStyle(AOMPanelPressStyle(scale: AOMMenuBarPanelStyle.tilePressScale))
                            .focusable(false)
                            .help(help(meter))
                            .accessibilityLabel(meter.spoken)
                            .accessibilityHint(meter.id == "battery" ? "Shows the charging choices" : "Opens System Tools")
                            .aomActionMenu(ring: AOMMenuBarPanelStyle.tileRadius) { [.settings(meter.title, at: SettingsCategory.menuBar.rawValue)] }
                    }
                }
            }
            if let note = AOMPanelStatus.thermalNote(monitor.snapshot.thermal) {
                Label(note, systemImage: "thermometer.high")
                    .aomText(AOMFont.caption, AOMColor.warningText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, AOMSpace.x2)
            }
            if !refusal.isEmpty {
                Label(refusal, systemImage: "exclamationmark.triangle")
                    .aomText(AOMFont.caption, AOMColor.warningText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, AOMSpace.x2)
            }
        }
        .onChange(of: refusal) { _, _ in DispatchQueue.main.async(execute: resized) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Status")
        // Never in tests or snapshots (they show `AOMPanelStatus.sample`).
        .aomTileReads("Panel status") { if !PresetManager.isRunningTests, !PresetManager.isUIPreview { monitor.follow($0, true) } }
            end: { monitor.follow($0, false) }
    }

    private func help(_ meter: AOMPanelStatus.Meter) -> String {
        let reading = meter.title + ": " + meter.value + ", " + AOMPanelStatus.clause(meter.note)
        return reading + (meter.id == "battery" ? ". Click for charging choices" : ". Click to open System Tools")
    }

    private func open(_ meter: AOMPanelStatus.Meter) {
        guard meter.id == "battery" else { onOpenSystemTools(); return }
        batteryMenu().popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    /// The charging choices the battery row held before 8.13, and the page.
    private func batteryMenu() -> NSMenu {
        let menu = NSMenu()
        let model = battery
        func item(_ title: String, enabled: Bool = true, checked: Bool = false, _ run: @escaping () -> Void) {
            let entry = SystemToolMenuItem(title: title, handler: run)
            entry.isEnabled = enabled
            entry.state = checked ? .on : .off
            menu.addItem(entry)
        }
        // 9.3.1: a refusal is said, under the meters while they show: a limit
        // macOS didn't take, or a discharge without the helper, looked like a
        // click that missed.
        func said(_ took: Bool, _ text: String) {
            refusal = took ? "" : text
            guard took || !AOMStatusPanelController.shared.isShown else { return }
            GestureHUD.shared.show(title: "Battery", detail: text, kind: took ? .completed : .failure)
        }
        let limited: (String) -> Void = { said(!model.busy && model.refusedNativeLimit == nil, $0) }
        menu.autoenablesItems = false
        item("Hold Here") { model.holdHere(done: limited) }
        item("Top Up to 100%", enabled: model.canTopUp) { model.topUp(done: limited) }
        menu.addItem(.separator())
        for limit in HardwareCareModel.limits {
            item("Limit \(limit)%", checked: model.nativeLimit == limit) { model.setLimit(limit, done: limited) }
        }
        item("No Limit", checked: model.nativeLimit == nil) { model.setLimit(nil, done: limited) }
        menu.addItem(.separator())
        if model.dischargeTarget != nil {
            item("Stop Discharge") { model.stopDischarge() }
        } else {
            for target in [80, 60] {
                item("Discharge to \(target)%") { model.discharge(to: target) { said(model.dischargeTarget != nil, $0) } }
            }
        }
        menu.addItem(.separator())
        item("Open System Tools") { onOpenSystemTools() }
        return menu
    }
}

/// One meter: a ring with the reading's glyph, then its name, the figure
/// large and what it means. Status colours come with a glyph and words.
struct AOMPanelMeterCell: View {
    let meter: AOMPanelStatus.Meter

    /// Grey for a reading that is fine (9.4, U16; N004: the disk was orange
    /// next to a warning in orange), orange when high, red when critical.
    static func tint(_ meter: AOMPanelStatus.Meter) -> AOMTint {
        switch meter.level {
        case .normal: .gray
        case .high: .orange
        case .critical: .red
        }
    }

    private var ink: Color {
        switch meter.level {
        case .normal: return AOMColor.textGuide
        case .high: return AOMColor.warningText
        case .critical: return AOMColor.dangerText
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack(spacing: AOMSpace.x2) {
                ZStack {
                    AOMRing(fraction: meter.fraction ?? 0, tint: Self.tint(meter), lineWidth: 5)
                    Image(systemName: meter.level == .normal ? meter.symbol : "exclamationmark.triangle.fill")
                        .font(AOMFont.callout).foregroundStyle(ink)
                }
                .frame(width: AOMSpace.x10, height: AOMSpace.x10)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(meter.title).aomText(AOMFont.caption.weight(.medium), AOMColor.textGuide).lineLimit(1)
                    Text(meter.value).aomText(AOMFont.metricLarge, AOMColor.text).lineLimit(1).minimumScaleFactor(0.7)
                        .contentTransition(.numericText())
                }
            }
            Text(meter.note).aomText(AOMFont.caption, ink).lineLimit(1).truncationMode(.middle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(AOMSpace.x3)
        .aomPanelTile()
        .contentShape(RoundedRectangle(cornerRadius: AOMMenuBarPanelStyle.tileRadius, style: .continuous))
    }
}
