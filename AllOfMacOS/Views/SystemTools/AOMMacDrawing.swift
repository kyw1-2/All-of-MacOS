import AOMCore
import AppKit
import SwiftUI

/// What the Mac on the desk looks like.
enum AOMMacKind: CaseIterable {
    case laptop, allInOne, desktop

    static func of(hasBattery: Bool, hasBuiltInDisplay: Bool) -> Self {
        hasBattery ? .laptop : hasBuiltInDisplay ? .allInOne : .desktop
    }

    /// This Mac's. Neither changes while it runs.
    @MainActor static let current: Self = {
        if PresetManager.isUIPreview { return .laptop }
        return of(hasBattery: SystemStatus.battery() != nil,
                  hasBuiltInDisplay: NSScreen.screens.contains { screen in
                      (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDisplayIsBuiltin($0.uint32Value) != 0 } ?? false
                  })
    }()
}

/// A part of the Mac that has a figure now and tools of its own.
enum AOMMacPart: String, CaseIterable, Identifiable {
    case display, cpu, memory, disk, heat, network, battery
    var id: Self { self }

    var title: String {
        switch self {
        case .display: "Display"
        case .cpu: "CPU"
        case .memory: "Memory"
        case .disk: "Disk"
        case .heat: "Fans and Heat"
        case .network: "Network"
        case .battery: "Battery"
        }
    }

    /// The category whose tools are this part's.
    private var group: SystemToolGroup? {
        switch self {
        case .display: .display
        case .disk: .storage
        case .network: .network
        case .battery: .power
        case .cpu, .memory, .heat: nil
        }
    }

    /// What else belongs to it.
    private var others: [SystemToolID] {
        switch self {
        case .display: [.darkMode]
        case .cpu: [.activity, .killApps, .relaunchApp, .loginItems, .lowPower]
        case .memory: [.activity, .killApps, .relaunchApp, .loginItems]
        case .disk: [.spotlight]
        case .heat: [.activity, .killApps, .lowPower]
        case .network: [.wifi, .bluetooth]
        case .battery: [.keepAwake, .lowPower]
        }
    }

    /// Its switches first, then the rest, each once.
    func tools(in available: [SystemToolInfo]) -> [SystemToolInfo] {
        let more = others.compactMap { id in available.first { $0.id == id } }
        let own = available.filter { info in info.group == group && info.groupedInto == nil && !more.contains { $0.id == info.id } }
        return more.filter { $0.group == .toggles } + own + more.filter { $0.group != .toggles }
    }

    /// Where a finding of the health score sits.
    init?(_ area: AOMMacHealth.Area) {
        switch area {
        case .storage: self = .disk
        case .memory: self = .memory
        case .heat: self = .heat
        case .battery: self = .battery
        case .uptime: return nil
        }
    }
}

/// Where the parts sit in each kind of Mac, and what they say. Pure.
struct AOMMacPlan: Equatable {
    typealias Meter = AOMPanelStatus.Meter

    static let size = CGSize(width: AOMFeatureSize.macWidth, height: AOMFeatureSize.macHeight)

    let kind: AOMMacKind
    let meters: [AOMMacPart: Meter]
    /// The ones that need the person.
    let care: Set<AOMMacPart>

    init(kind: AOMMacKind, meters: [AOMMacPart: Meter], health: AOMMacHealth) {
        self.kind = kind
        self.meters = kind == .laptop ? meters : meters.filter { $0.key != .battery }
        care = Set(health.findings.compactMap { AOMMacPart($0.area) }).union(self.meters.filter { $0.value.level != .normal }.keys)
    }

    // MARK: Where

    /// The screen, what stands between, and the body, from the top.
    struct Bodies: Equatable {
        var screen: CGRect
        var stand: [CGRect]
        var body: CGRect
    }

    static func bodies(_ kind: AOMMacKind) -> Bodies {
        let width = size.width, height = size.height
        switch kind {
        case .laptop:
            return .init(screen: CGRect(x: width * 0.1, y: 0, width: width * 0.8, height: height * 0.34),
                         stand: [CGRect(x: width * 0.14, y: height * 0.34, width: width * 0.72, height: height * 0.02)],
                         body: CGRect(x: 0, y: height * 0.36, width: width, height: height * 0.64))
        case .allInOne:
            // The parts sit behind the picture.
            let whole = CGRect(x: 0, y: 0, width: width, height: height * 0.88)
            return .init(screen: whole,
                         stand: [CGRect(x: width * 0.43, y: height * 0.88, width: width * 0.14, height: height * 0.09),
                                 CGRect(x: width * 0.34, y: height * 0.97, width: width * 0.32, height: height * 0.03)],
                         body: whole)
        case .desktop:
            return .init(screen: CGRect(x: width * 0.2, y: 0, width: width * 0.6, height: height * 0.36),
                         stand: [CGRect(x: width * 0.46, y: height * 0.36, width: width * 0.08, height: height * 0.05),
                                 CGRect(x: width * 0.38, y: height * 0.41, width: width * 0.24, height: height * 0.02)],
                         body: CGRect(x: 0, y: height * 0.47, width: width, height: height * 0.53))
        }
    }

    /// The parts' places: rows across the body, the battery as wide as it is.
    static func places(_ kind: AOMMacKind) -> [AOMMacPart: CGRect] {
        let bodies = bodies(kind), gap = AOMSpace.x2, edge = AOMSpace.x3
        var places: [AOMMacPart: CGRect] = [:]
        var room = bodies.body.insetBy(dx: edge, dy: edge)
        if kind == .allInOne {
            let screen = CGRect(x: room.minX, y: room.minY, width: room.width, height: room.height * 0.36)
            places[.display] = screen
            room = CGRect(x: room.minX, y: screen.maxY + gap, width: room.width, height: room.maxY - screen.maxY - gap)
        } else {
            places[.display] = bodies.screen.insetBy(dx: AOMSpace.x2, dy: AOMSpace.x2)
        }
        let rows: [[AOMMacPart]] = [[.cpu, .memory, .disk], [.heat, .network]] + (kind == .laptop ? [[.battery]] : [])
        let height = (room.height - gap * CGFloat(rows.count - 1)) / CGFloat(rows.count)
        for (line, row) in rows.enumerated() {
            let width = (room.width - gap * CGFloat(row.count - 1)) / CGFloat(row.count)
            for (column, part) in row.enumerated() {
                places[part] = CGRect(x: room.minX + CGFloat(column) * (width + gap), y: room.minY + CGFloat(line) * (height + gap), width: width, height: height)
            }
        }
        return places
    }

    // MARK: What

    static func display(_ size: CGSize?, count: Int, builtIn: Bool) -> Meter {
        guard let size, count > 0 else {
            return Meter(id: "display", title: "Display", symbol: "display", value: "None", spoken: "No display", fraction: nil, level: .normal, note: "Not connected")
        }
        let value = "\(Int(size.width)) × \(Int(size.height))"
        let note = count > 1 ? "\(count) displays" : builtIn ? "Built-in" : "1 display"
        return Meter(id: "display", title: "Display", symbol: "display", value: value,
                     spoken: "Display, \(Int(size.width)) by \(Int(size.height)), \(note.lowercased())", fraction: nil, level: .normal, note: note)
    }

    /// The fans where there are any, and how warm it is. `thermal` is what
    /// macOS says of it, which is what counts.
    static func heat(_ heat: AOMMacHeat, thermal: ProcessInfo.ThermalState) -> Meter {
        let word = switch thermal {
        case .nominal: "Normal"
        case .fair: "Warm"
        case .serious: "Hot"
        case .critical: "Very hot"
        @unknown default: "Normal"
        }
        let level: AOMPanelStatus.Level = thermal == .critical ? .critical : thermal == .serious ? .high : .normal
        let degrees = heat.celsius.map { "\(Int($0.rounded())) °C" }
        let title = heat.rpm == nil ? "Heat" : "Fans"
        let value = heat.rpm.map { $0 < 1 ? "Off" : "\(Int($0.rounded()).formatted()) RPM" } ?? degrees ?? word
        let note = heat.rpm == nil ? (degrees == nil ? "No reading" : word) : [degrees, word].compactMap { $0 }.joined(separator: " · ")
        return Meter(id: "heat", title: title, symbol: heat.rpm == nil ? "thermometer.medium" : "fanblades", value: value,
                     spoken: "\(title), \(value), \(note.lowercased())", fraction: nil, level: level, note: note)
    }

    /// Everything on the drawing from one look at the Mac.
    @MainActor static func now(_ monitor: SystemStatusMonitor, _ care: HardwareCareModel, kind: AOMMacKind = .current) -> AOMMacPlan {
        var meters: [AOMMacPart: Meter] = [:]
        let sample = PresetManager.isUIPreview
        for meter in AOMPanelStatus.meters(monitor, care) { AOMMacPart(rawValue: meter.id).map { meters[$0] = meter } }
        if sample {
            meters[.network] = AOMPanelStatus.network("Wi-Fi", address: "192.168.0.24")
            meters[.display] = display(CGSize(width: 1_512, height: 982), count: 2, builtIn: true)
        } else {
            let vpn = VPNModel.shared.lastServices?.contains { $0.state == .connected } == true
            let name = monitor.address.map { SystemStatus.networkLabel(ssid: monitor.wifiSSID, kind: monitor.networkKind, interface: $0.interface) } ?? "Offline"
            meters[.network] = AOMPanelStatus.network(vpn && name != "Offline" ? "\(name), VPN" : name, address: monitor.address?.address)
            let screens = NSScreen.screens
            meters[.display] = display(screens.first?.frame.size, count: screens.count, builtIn: kind != .desktop)
        }
        meters[.heat] = heat(.now(care), thermal: sample ? .nominal : monitor.snapshot.thermal)
        return AOMMacPlan(kind: kind, meters: meters, health: AOMPanelStatus.health(monitor))
    }
}

/// What the sensors say about warmth: the reading the fans go by.
struct AOMMacHeat: Equatable {
    var celsius: Double?
    var rpm: Double?
    var slowest: Double?
    var fastest: Double?

    init(celsius: Double? = nil, rpm: Double? = nil, slowest: Double? = nil, fastest: Double? = nil) {
        (self.celsius, self.rpm, self.slowest, self.fastest) = (celsius, rpm, slowest, fastest)
    }

    init(_ sample: HardwareSample) {
        celsius = sample.sensors.filter { $0.unit == "°C" && $0.value.isFinite }.map(\.value).max()
        rpm = sample.fans.map(\.rpm).filter(\.isFinite).max()
        slowest = sample.fans.compactMap(\.minimum).max()
        fastest = sample.fans.compactMap(\.maximum).max()
    }

    @MainActor static func now(_ model: HardwareCareModel) -> Self {
        PresetManager.isUIPreview ? Self(celsius: 47, rpm: 2_160, slowest: 1_200, fastest: 6_000) : Self(model.sample)
    }
}

/// The Mac, opened up: each part where it sits, with its figure now. A click
/// shows the part's tools; only what needs the person is orange.
struct AOMMacDrawing: View {
    let plan: AOMMacPlan
    let chosen: AOMMacPart?
    let choose: (AOMMacPart) -> Void

    var body: some View {
        let bodies = AOMMacPlan.bodies(plan.kind), places = AOMMacPlan.places(plan.kind)
        ZStack(alignment: .topLeading) {
            ForEach(Array(bodies.stand.enumerated()), id: \.offset) { _, rect in
                RoundedRectangle(cornerRadius: AOMSpace.x0_5, style: .continuous).fill(AOMColor.openTick)
                    .frame(width: rect.width, height: rect.height).offset(x: rect.minX, y: rect.minY)
            }
            if bodies.screen != bodies.body { shell(bodies.screen, radius: AOMRadius.well) }
            shell(bodies.body, radius: AOMRadius.card)
            ForEach(AOMMacPart.allCases) { part in
                if let meter = plan.meters[part], let place = places[part] {
                    AOMMacPartPlate(meter: meter, needsCare: plan.care.contains(part), isChosen: chosen == part, isScreen: part == .display) { choose(part) }
                        .frame(width: place.width, height: place.height)
                        .offset(x: place.minX, y: place.minY)
                }
            }
        }
        .frame(width: AOMMacPlan.size.width, height: AOMMacPlan.size.height, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("This Mac")
    }

    private func shell(_ rect: CGRect, radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return shape.fill(AOMColor.object)
            .overlay(shape.strokeBorder(AOMColor.hairline))
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.minX, y: rect.minY)
            .accessibilityHidden(true)
    }
}

private struct AOMMacPartPlate: View {
    let meter: AOMPanelStatus.Meter
    let needsCare: Bool
    let isChosen: Bool
    let isScreen: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if isScreen {
                    VStack(spacing: AOMSpace.x0_5) {
                        Text(meter.value).aomText(AOMFont.section.monospacedDigit(), AOMColor.text)
                        Text(meter.note).aomText(AOMFont.caption, AOMColor.textGuide)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x1) {
                            if needsCare {
                                Image(systemName: "exclamationmark.triangle.fill").font(AOMFont.caption).foregroundStyle(AOMColor.warningText)
                            }
                            Text(meter.title).aomText(AOMFont.callout, AOMColor.textGuide).layoutPriority(1)
                            Spacer(minLength: 0)
                            Text(meter.value).aomText(AOMFont.headline.monospacedDigit(), needsCare ? AOMColor.warningText : AOMColor.text)
                                .truncationMode(.middle)
                        }
                        Text(meter.note).aomText(AOMFont.caption, AOMColor.textGuide)
                    }
                    .padding(.horizontal, AOMSpace.x2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }
            }
            .lineLimit(1)
            .background { plate }
            .contentShape(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
        }
        .buttonStyle(AOMRowButtonStyle(radius: AOMRadius.control, dips: true))
        .help("\(meter.title): \(meter.value), \(AOMPanelStatus.clause(meter.note))")
        .accessibilityLabel(needsCare ? "\(meter.spoken), needs attention" : meter.spoken)
        .accessibilityHint(isChosen ? "Shows all tools again" : "Shows its tools")
        .accessibilityAddTraits(.aomSelected(isChosen, base: .isButton))
    }

    /// How full it is, as a level in the plate itself.
    private var plate: some View {
        let shape = RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
        return ZStack(alignment: .leading) {
            shape.fill(needsCare ? AOMColor.careWash : AOMColor.wordWash)
            if let fraction = meter.fraction {
                GeometryReader { proxy in
                    Rectangle().fill(needsCare ? AOMColor.careWash : AOMColor.wordWash)
                        .frame(width: proxy.size.width * CGFloat(min(1, max(0, fraction))))
                }
            }
            if isChosen { AOMRowPlate(selected: true, radius: AOMRadius.control) }
        }
        .clipShape(shape)
    }
}
