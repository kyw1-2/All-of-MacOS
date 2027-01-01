import AOMCore
import AppKit
import SwiftUI

// 9.10: the System page under its meters. It told four shares and left the
// questions that follow them open: what is it that uses the processor, how
// fast is the connection, how long does the battery last, what is hot.

/// What an app, with all its helpers, takes now. Pure.
struct AOMBusyApp: Identifiable, Equatable, Sendable {
    /// Its bundle's path, or the name of a tool without one.
    let id: String
    let name: String
    /// Of the whole processor, 0…100, as the CPU meter over it.
    let cpu: Double
    let bytes: UInt64

    var isApp: Bool { id.hasSuffix(".app") }
    var cpuWords: String { cpu < 0.95 ? "<1%" : "\(Int(cpu.rounded()))%" }

    struct Part: Sendable {
        let group: String
        let cpu: Double
        let bytes: UInt64
    }

    /// CPU orders the groups before footprint does. Read each process's path to
    /// group it, but only ask the kernel for its footprint if that group can
    /// appear. All groups tied at the cutoff must be probed: RSS cannot decide
    /// a physical-footprint tie. Idle systems can therefore still need all PIDs.
    static func sampled(_ samples: [ProcessTools.Sample], cores: Int, count: Int, least: Int = 3,
                        group: (ProcessTools.Sample) -> String, footprint: (pid_t) -> UInt64?,
                        name: (String) -> String) -> [Self] {
        guard count > 0 else { return [] }
        let divisor = Double(max(1, cores))
        var cpus: [String: Double] = [:]
        let groups = samples.map { sample in
            let id = group(sample)
            cpus[id, default: 0] += sample.cpu
            return id
        }
        let highest = cpus.values.map { $0 / divisor }.sorted(by: >).prefix(count)
        var lastShown: Double?
        for (index, cpu) in highest.enumerated() where index < least || cpu >= 0.5 { lastShown = cpu }
        guard let cutoff = lastShown else { return [] }
        let candidates = Set(cpus.compactMap { id, cpu in cpu / divisor >= cutoff ? id : nil })
        let parts = zip(samples, groups).compactMap { sample, id -> Part? in
            guard candidates.contains(id) else { return nil }
            return Part(group: id, cpu: sample.cpu, bytes: footprint(sample.pid) ?? UInt64(max(0, sample.memory)))
        }
        return busiest(parts, cores: cores, count: count, least: least, name: name)
    }

    /// The ones that take most, the processor first. `ps` counts one core as
    /// 100 %. A helper's share goes to the app it is in. Nobody under half a
    /// percent is called busy, unless there would be fewer than `least`.
    static func busiest(_ parts: [Part], cores: Int, count: Int, least: Int = 3, name: (String) -> String) -> [Self] {
        var totals: [String: (cpu: Double, bytes: UInt64)] = [:]
        for part in parts {
            let old = totals[part.group] ?? (0, 0)
            totals[part.group] = (old.cpu + part.cpu, old.bytes &+ part.bytes)
        }
        // The tile asks for four rows, even when ps reports hundreds.
        // Keep only contenders and resolve display names after selection.
        typealias Row = (id: String, cpu: Double, bytes: UInt64)
        func earlier(_ a: Row, _ b: Row) -> Bool {
            (a.cpu, a.bytes, b.id) > (b.cpu, b.bytes, a.id)
        }
        guard count > 0 else { return [] }
        let divisor = Double(max(1, cores))
        var sorted: [Row] = []
        if count <= 16 {
            for (id, value) in totals {
                let row = (id, value.cpu / divisor, value.bytes)
                if sorted.count == count {
                    guard earlier(row, sorted[count - 1]) else { continue }
                    sorted.removeLast()
                }
                let index = sorted.firstIndex { earlier(row, $0) } ?? sorted.count
                sorted.insert(row, at: index)
            }
        } else {
            sorted = totals.map { ($0.key, $0.value.cpu / divisor, $0.value.bytes) }.sorted(by: earlier)
        }
        return sorted.prefix(count).enumerated().filter { $0.offset < least || $0.element.cpu >= 0.5 }
            .map { Self(id: $0.element.id, name: name($0.element.id), cpu: min(100, $0.element.cpu), bytes: $0.element.bytes) }
    }
}

/// A figure with what it is, two lines of three. Pure.
struct AOMMacFact: Identifiable, Equatable {
    var id: String { title }
    let title: String
    let figure: String
    var isHigh = false

    static func all(battery: SystemStatus.Battery?, power: BatteryTelemetry?, degrees: Double?, uptime: TimeInterval) -> [Self] {
        var facts: [Self] = []
        if let battery {
            if let minutes = battery.minutesRemaining {
                facts.append(Self(title: battery.isCharging ? "Until full" : "Battery left", figure: AOMGlance.duration(minutes)))
            } else {
                facts.append(Self(title: "Power", figure: battery.isCharging ? "Charging" : battery.onPower ? "Plugged in" : "On battery"))
            }
        }
        if let watts = power?.systemWatts, watts > 0 {
            facts.append(Self(title: "Mac uses", figure: String(format: watts < 10 ? "%.1f W" : "%.0f W", watts)))
        }
        if let watts = power?.adapterWatts, watts > 0, power?.externalConnected == true {
            facts.append(Self(title: "Adapter gives", figure: String(format: watts < 10 ? "%.1f W" : "%.0f W", watts)))
        }
        if let degrees, degrees > 0, degrees < 130 {
            facts.append(Self(title: "Processor", figure: "\(Int(degrees.rounded()))°C", isHigh: degrees >= 95))
        }
        if let health = battery?.healthPercent ?? power?.health {
            facts.append(Self(title: "Battery health", figure: "\(min(100, health))%", isHigh: health < 80))
        }
        if let cycles = battery?.cycleCount ?? power?.cycleCount { facts.append(Self(title: "Charge cycles", figure: "\(cycles)")) }
        if uptime > 0 { facts.append(Self(title: "On for", figure: SystemStatus.uptimeText(uptime))) }
        return facts
    }

    /// Full lines of three where there are enough.
    static func shown(_ facts: [Self]) -> [Self] { facts.count >= 6 ? Array(facts.prefix(6)) : facts.count >= 3 ? Array(facts.prefix(3)) : facts }

    static let sample = all(battery: .init(percent: 76, isCharging: false, onPower: false, cycleCount: 214, healthPercent: 91, minutesRemaining: 250),
                            power: { var power = BatteryTelemetry(); power.systemWatts = 8.2; return power }(), degrees: 47, uptime: 3 * 86_400 + 4 * 3_600)
}

/// Reads for the page while it is seen, and nothing after it.
@MainActor
final class AOMPanelSystemReader: ObservableObject {
    static let shared = AOMPanelSystemReader()
    @Published private(set) var busy: [AOMBusyApp] = []
    let network = NetworkThroughput()
    private var viewers: Set<String> = []
    private var loop: Task<Void, Never>?

    nonisolated static let count = 4
    /// `ps` averages over about a minute: more often tells nothing new.
    /// 9.18 (AOM-PERF-06): after each failure in a row it waits twice as long,
    /// up to a minute; a `ps` that can't run was started again every 5 s. Pure.
    nonisolated static func wait(after failures: Int) -> Double { min(60, 5 * pow(2, Double(min(max(0, failures), 4)))) }

    func follow(_ viewer: String, _ on: Bool) {
        if on { viewers.insert(viewer) } else { viewers.remove(viewer) }
        guard !viewers.isEmpty, !PresetManager.isRunningTests, !PresetManager.isUIPreview else {
            loop?.cancel()
            loop = nil
            network.stop()
            return
        }
        guard loop == nil else { return }
        network.start()
        let bluetooth = BluetoothBatteries.shared
        if BluetoothBatteries.isStale(bluetooth.lastRead, maxAge: 300) { bluetooth.refresh(reason: .periodic) }
        loop = Task { [weak self] in
            var round = 0, failures = 0
            while !Task.isCancelled {
                if round.isMultiple(of: 2) { HardwareCareModel.shared.read([.sensors, .battery]) }
                round += 1
                let next = await Task.detached(priority: .utility) { Self.read() }.value
                guard let self, !Task.isCancelled else { return }
                failures = next == nil ? failures + 1 : 0
                if let next, busy != next { busy = next }
                do { try await Task.sleep(for: .seconds(Self.wait(after: failures)), tolerance: .seconds(1)) } catch { return }
            }
        }
    }

    /// nil when `ps` failed: the last list stays.
    nonisolated private static func read() -> [AOMBusyApp]? {
        guard let samples = try? ProcessTools.samples() else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        return AOMBusyApp.sampled(samples, cores: ProcessInfo.processInfo.activeProcessorCount, count: count, group: { sample in
            let path = proc_pidpath(sample.pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : ""
            return path.isEmpty ? sample.name : MemoryWatch.group(of: path)
        }, footprint: { FocusSystemProbes.footprint(of: $0) }) { id in
            guard id.hasSuffix(".app") else { return id }
            return (FileManager.default.displayName(atPath: id) as NSString).deletingPathExtension
        }
    }

    /// Fixed for UI snapshots.
    static let sample: [AOMBusyApp] = [
        .init(id: "/Applications/Safari.app", name: "Safari", cpu: 6.4, bytes: 1_840_000_000),
        .init(id: "/System/Applications/Music.app", name: "Music", cpu: 2.1, bytes: 412_000_000),
        .init(id: "WindowServer", name: "WindowServer", cpu: 1.8, bytes: 690_000_000),
        .init(id: "/System/Applications/Mail.app", name: "Mail", cpu: 0.6, bytes: 356_000_000),
    ]
}

// MARK: - Views

/// The connection, what is busy, the figures and what is connected.
struct AOMPanelSystemMore: View {
    let close: () -> Void
    let resized: () -> Void
    @ObservedObject private var reader = AOMPanelSystemReader.shared
    @ObservedObject private var bluetooth = BluetoothBatteries.shared

    var body: some View {
        let busy = PresetManager.isUIPreview ? AOMPanelSystemReader.sample : reader.busy
        let devices = AOMGlance.devices(PresetManager.isUIPreview ? AOMGlance.sampleDevices : bluetooth.devices)
        VStack(alignment: .leading, spacing: AOMMenuBarPanelStyle.tileGap) {
            AOMPanelNetworkTile(network: reader.network) { open(.network) }
            if !busy.isEmpty { busyTile(busy) }
            AOMPanelFacts { open(.battery) }
            if !devices.isEmpty { devicesTile(devices) }
        }
        .onChange(of: busy.count) { _, _ in resized() }
        .onChange(of: devices.count) { _, _ in resized() }
        .aomTileReads("Panel system") { AOMPanelSystemReader.shared.follow($0, true) } end: { AOMPanelSystemReader.shared.follow($0, false) }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("menu.system", ["busy": busy.count, "devices": devices.count])
#endif
    }

    private func open(_ part: AOMMacPart) {
        close()
        DispatchQueue.main.async { AOMSetupRoute.systemTools.open(part: part) }
    }

    // MARK: Busy

    private func busyTile(_ apps: [AOMBusyApp]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Busiest Now").aomText(AOMFont.callout.weight(.medium), AOMColor.textGuide).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Text("CPU · Memory").aomText(AOMFont.caption, AOMColor.textGuide).accessibilityHidden(true)
            }
            .padding(.horizontal, AOMSpace.x2)
            .padding(.vertical, AOMSpace.x1)
            ForEach(apps) { app in
                Button { press(app) } label: { row(app) }
                    .buttonStyle(AOMRowButtonStyle(radius: AOMRadius.control, dips: true))
                    .help(app.isApp ? "Show \(app.name)" : "\(app.name) is part of macOS or a tool. Open System Tools")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(app.name), \(app.cpuWords) of the processor, \(SystemStatus.memorySize(app.bytes)) of memory")
                    .accessibilityHint(app.isApp ? "Shows the app" : "Opens System Tools")
                    .accessibilityAddTraits(.isButton)
                    .aomActionMenu(ring: AOMRadius.control) { actions(app) }
            }
        }
        .padding(AOMSpace.x1)
        .aomPanelTile()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Busiest Now")
    }

    private func row(_ app: AOMBusyApp) -> some View {
        HStack(spacing: AOMSpace.x2 + AOMSpace.x0_5) {
            Group {
                if app.isApp {
                    Image(nsImage: AOMIconCache.file(app.id)).resizable()
                } else {
                    Image(systemName: "gearshape").aomText(AOMFont.section, AOMColor.textGuide)
                }
            }
            .frame(width: AOMIcon.tileBadge, height: AOMIcon.tileBadge)
            Text(app.name).aomText(AOMFont.body.weight(.medium), AOMColor.text).truncationMode(.middle)
            Spacer(minLength: AOMSpace.x2)
            Text(app.cpuWords).aomText(AOMFont.body.weight(.semibold).monospacedDigit(), AOMColor.text)
            Text(SystemStatus.memorySize(app.bytes)).aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
                .frame(minWidth: AOMSpace.x12 + AOMSpace.x3, alignment: .trailing)
        }
        .lineLimit(1)
        .padding(.horizontal, AOMSpace.x2)
        .frame(maxWidth: .infinity, minHeight: AOMSize.rowStandard)
        .contentShape(Rectangle())
    }

    /// The app as it runs now; its bundle may run more than once.
    private func running(_ app: AOMBusyApp) -> NSRunningApplication? {
        let all = NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.path == app.id }
        return all.first { $0.activationPolicy == .regular } ?? all.first
    }

    private func press(_ app: AOMBusyApp) {
        guard !PresetManager.isUIPreview else { return }
        guard let found = running(app), found.activationPolicy == .regular else { return open(.cpu) }
        close()
        DispatchQueue.main.async { found.activate() }
    }

    private func actions(_ app: AOMBusyApp) -> [AOMBarAction] {
        var lines = [AOMBarAction.settings("System Stats", at: .page(.tools), close: close)]
        // It is asked, as by its own menu: unsaved work is asked about there.
        if app.isApp, app.id != Bundle.main.bundlePath, let found = running(app), found.activationPolicy == .regular,
           found.bundleIdentifier != "com.apple.finder" {
            lines.append(AOMBarAction(id: "busy.quit", title: "Quit \(app.name)", identity: .neutral("xmark.circle"),
                                      run: { _ = found.terminate() }, startsGroup: true))
        }
        return lines
    }

    // MARK: Connected

    private func devicesTile(_ devices: [AOMGlance.Device]) -> some View {
        Button {
            close()
            if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") { NSWorkspace.shared.open(url) }
        } label: {
            VStack(spacing: AOMSpace.x2) {
                ForEach(devices, id: \.name) { device in
                    HStack(spacing: AOMSpace.x2 + AOMSpace.x0_5) {
                        Image(systemName: device.symbol).aomText(AOMFont.section, AOMColor.textGuide).frame(width: AOMIcon.tileBadge)
                        Text(device.name).aomText(AOMFont.body.weight(.medium), AOMColor.text).truncationMode(.middle)
                        Spacer(minLength: AOMSpace.x2)
                        if device.percent <= 20 { Image(systemName: "exclamationmark.triangle.fill").aomText(AOMFont.callout, AOMColor.warningText) }
                        Text("\(device.percent)%").aomText(AOMFont.body.weight(.semibold).monospacedDigit(), device.percent <= 20 ? AOMColor.warningText : AOMColor.text)
                    }
                    .lineLimit(1)
                }
            }
            .padding(AOMSpace.x3)
            .frame(maxWidth: .infinity)
            .aomPanelTile()
            .contentShape(Rectangle())
        }
        .buttonStyle(AOMPanelPressStyle(scale: AOMMenuBarPanelStyle.tilePressScale))
        .focusable(false)
        .help("Open Bluetooth Settings")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(devices.map { "\($0.name), battery, \($0.percent) percent" }.joined(separator: ". "))
        .accessibilityHint("Opens Bluetooth Settings")
        .accessibilityAddTraits(.isButton)
    }
}

/// The connection by the second. It listens to it alone, so nothing else on
/// the page is drawn with it.
private struct AOMPanelNetworkTile: View {
    @ObservedObject var network: NetworkThroughput
    @ObservedObject private var monitor = SystemStatusMonitor.shared
    let open: () -> Void

    var body: some View {
        let isSample = PresetManager.isUIPreview
        let cell = isSample ? AOMMacInstrument.sample.first { $0.id == AOMMacInstrument.networkID }!
            : AOMMacInstrument.network(network.samples, name: AOMMacInstrument.networkName(monitor))
        let name = isSample ? "Wi-Fi" : AOMMacInstrument.networkName(monitor) ?? "Offline"
        Button(action: open) {
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                HStack(spacing: AOMSpace.x3) {
                    Image(systemName: cell.symbol).aomText(AOMFont.section, cell.isHigh ? AOMColor.warningText : AOMColor.textGuide)
                        .frame(width: AOMSpace.x10, height: AOMSpace.x10)
                        .background(AOMMenuBarPanelStyle.controlFill, in: Circle())
                    VStack(alignment: .leading, spacing: 0) {
                        Text(name).aomText(AOMFont.headline, AOMColor.text).truncationMode(.middle)
                        if let address = isSample ? "192.168.0.12" : monitor.address?.address {
                            Text(address).aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide).truncationMode(.middle)
                        }
                    }
                    Spacer(minLength: AOMSpace.x2)
                    if !cell.isHigh {
                        VStack(alignment: .trailing, spacing: 0) {
                            Text("↓ \(cell.figure)").aomText(AOMFont.headline.monospacedDigit(), AOMColor.text)
                            Text(cell.note).aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide)
                        }
                        .fixedSize()
                    }
                }
                .lineLimit(1)
                if !cell.isHigh { AOMTickRow(ticks: cell.ticks).frame(height: AOMSpace.x6).accessibilityHidden(true) }
            }
            .padding(AOMSpace.x3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .aomPanelTile()
            .contentShape(Rectangle())
        }
        .buttonStyle(AOMPanelPressStyle(scale: AOMMenuBarPanelStyle.tilePressScale))
        .focusable(false)
        .help("\(cell.help). Open System Tools")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(cell.spoken)
        .accessibilityHint("Opens System Tools")
        .accessibilityAddTraits(.isButton)
    }
}

/// How long the battery lasts, what the Mac draws, how warm it is.
private struct AOMPanelFacts: View {
    @ObservedObject private var monitor = SystemStatusMonitor.shared
    @ObservedObject private var care = HardwareCareModel.shared
    let open: () -> Void

    var body: some View {
        let facts = AOMMacFact.shown(PresetManager.isUIPreview ? AOMMacFact.sample
            : AOMMacFact.all(battery: monitor.battery, power: care.power,
                             degrees: care.sample.sensors.first { $0.id == SensorMenuMetric.temperature.channel }?.value, uptime: monitor.uptime))
        if !facts.isEmpty {
            Button(action: open) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AOMSpace.x2, alignment: .leading), count: 3),
                          alignment: .leading, spacing: AOMSpace.x3) {
                    ForEach(facts) { fact in
                        VStack(alignment: .leading, spacing: 0) {
                            Text(fact.figure).aomText(AOMFont.headline.monospacedDigit(), fact.isHigh ? AOMColor.warningText : AOMColor.text)
                            Text(fact.title).aomText(AOMFont.caption, AOMColor.textGuide)
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    }
                }
                .padding(AOMSpace.x3)
                .aomPanelTile()
                .contentShape(Rectangle())
            }
            .buttonStyle(AOMPanelPressStyle(scale: AOMMenuBarPanelStyle.tilePressScale))
            .focusable(false)
            .help("Open System Tools")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(facts.map { "\($0.title), \($0.figure)" }.joined(separator: ". "))
            .accessibilityHint("Opens System Tools")
            .accessibilityAddTraits(.isButton)
        }
    }
}
