import AOMCore
import SwiftUI

struct HardwareCareCard: View {
    @ObservedObject private var model = HardwareCareModel.shared
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.aomPageActivity) private var pageActivity
    @State private var showsSensors = false

    var body: some View {
        // 8.3 (UI pass): Battery & Power already heads this card; a second
        // "Battery & Hardware" title stood right under it.
        AOMSection(padding: AOMSpace.cardPadding) {
            VStack(alignment: .leading, spacing: AOMSpace.x3) {
                let fansUnread = model.sample.fanCount != 0 && model.sample.fans.isEmpty
                // Put the battery's actual state and everyday charge controls
                // before diagnostics; never start the card with SMC channels.
                if model.power?.percent != nil || model.sample.batteryPercent != nil {
                    BatteryCareSection(model: model)
                    Divider()
                } else if AOMMacKind.current == .laptop {
                    Text("Battery readings are not available yet.")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                }
                HStack {
                    if model.sample.fanCount == nil {
                        Text("Fan information has not been read.").foregroundStyle(AOMColor.textGuide)
                    } else if model.sample.fanCount == 0 {
                        Text("This Mac has no fans.").foregroundStyle(AOMColor.textGuide)
                    } else if fansUnread {
                        Text("Fan speed couldn’t be read.").foregroundStyle(AOMColor.textGuide)
                    } else {
                        ForEach(model.sample.fans) { fan in
                            Text("Fan \(fan.id + 1): \(fan.rpm, specifier: "%.0f") RPM").monospacedDigit()
                        }
                        Spacer()
                        AOMPopUp("Fans", selection: Binding(get: { model.fan }, set: model.setFan), fills: true) {
                            Text("Auto").tag(FanPreset.auto)
                            Text("Quiet").tag(FanPreset.quiet)
                            Text("Max").tag(FanPreset.max)
                            Text("Curve").tag(FanPreset.curve)
                        }.frame(maxWidth: 240).disabled(model.busy || !model.helperBundled)
                    }
                }
                if model.sample.fanCount != 0 && !model.sample.fans.isEmpty && model.helperBundled {
                    AOMFootnote("Quiet returns to Auto at 75 °C or under thermal pressure", detail: "Quiet uses the verified minimum RPM and returns to Auto at 75 °C, high thermal pressure, or missing CPU/GPU readings. Max uses each fan’s verified maximum.")
                        .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                }
                HStack {
                    Text(model.helperStatus.isEmpty ? "Checking hardware helper…" : model.helperStatus)
                        .aomText(AOMFont.callout, AOMColor.textGuide).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    // 8.3 (UI pass; AlDente shows its helper's state and
                    // offers install only where it can work): a build
                    // without the helper offers nothing it can't do.
                    if model.helperBundled && !model.helperReady {
                        Button("Turn On Hardware Helper…") { model.installHelper() }.disabled(model.busy)
                        Button("Check Again") { model.refreshHelper() }
                            .help("Read again whether the helper is allowed")
                    }
                }
                if !model.message.isEmpty { Text(model.message).font(AOMFont.caption).textSelection(.enabled) }
                if model.busy { ProgressView().controlSize(.small) }
                // A named, count-bearing disclosure for sensor-channel
                // details. Unavailable states and fan/helper warnings above
                // stay visible even when it is closed.
                if model.sample.sensors.isEmpty {
                    Text("Temperature and power readings are not available.")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                } else {
                    Divider()
                    HStack {
                        AOMFoldButton("Raw Sensor Readings", isExpanded: $showsSensors)
                        Text("\(model.sample.sensors.count) channels")
                            .aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
                    }
                    if showsSensors {
                        AOMFlowLayout(spacing: AOMSpace.x5, lineSpacing: AOMSpace.x2) {
                            ForEach(model.sample.sensors) { sensor in
                                VStack(alignment: .leading, spacing: AOMSpace.x1) {
                                    Text(sensor.name).aomText(AOMFont.callout, AOMColor.textGuide)
                                    Text("\(sensor.value, specifier: "%.1f") \(sensor.unit)")
                                        .aomText(AOMFont.body.monospacedDigit(), AOMColor.text)
                                }
                                .help("SMC channel: \(sensor.id). Availability and meaning vary by model.")
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                }
            }
        }
        // Sampled while System Tools is the selected page and on screen.
        .aomOnPageVisibilityChange { visible in
            if visible { model.appear() } else { model.disappear() }
        }
        .onChange(of: scenePhase) { _, phase in if phase == .active && pageActivity.isActive { model.refreshHelper() } }
    }
}


/// 6.10: AlDente's controls on what macOS 27 firmware still allows — the
/// native charge limit (80–100 %), Hold Here (the limit at this level: the
/// Mac runs on the adapter), Top Up, and Discharge (the adapter cut through
/// the helper) — with the power flow and the battery's health.
struct BatteryCareSection: View {
    @ObservedObject var model: HardwareCareModel
    static let limits = HardwareCareModel.limits

    private var percent: Int? { model.power?.percent ?? model.sample.batteryPercent }

    /// Pure enough to read: what the battery is doing and why.
    static func stateLine(power: BatteryTelemetry?, limit: Int?, discharging: Int?, topUp: Bool) -> String {
        guard let power else { return "Reading the battery…" }
        if let target = discharging { return "Discharging to \(target)% — the adapter is cut" }
        if !power.externalConnected { return "On battery" }
        if power.isCharging { return topUp ? "Charging to 100% (top up)" : "Charging" + (limit.map { " to \($0)%" } ?? "") }
        // The limit is asked for at once, but a fuller battery only drains to it.
        if let limit, let percent = power.percent, percent > limit + 1 { return "Not charging: above the \(limit)% limit until it is used down" }
        if let limit, let percent = power.percent, percent >= limit - 1 { return "Not charging — held at \(limit)%, running on the adapter" }
        if power.fullyCharged || power.percent == 100 { return "Fully charged" }
        return "Not charging" + (power.notChargingReason != nil ? " (macOS is managing the charge)" : "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            HStack(alignment: .center, spacing: AOMSpace.x3) {
                Image(systemName: model.power?.isCharging == true ? "battery.100percent.bolt"
                      : model.dischargeTarget != nil ? "battery.50percent" : "battery.75percent")
                    .aomText(AOMFont.pageDisplay.weight(.regular), model.dischargeTarget != nil ? AOMColor.warning : AOMColor.success)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(percent.map { "\($0)%" } ?? "—").font(.system(.largeTitle, design: .rounded).weight(.semibold)).monospacedDigit()
                    Text(Self.stateLine(power: model.power, limit: model.nativeLimit, discharging: model.dischargeTarget,
                                        topUp: model.topUpRestore != nil))
                        .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                }
                Spacer()
                if let power = model.power {
                    powerFlow(power)
                }
            }
            HStack(spacing: AOMSpace.x2) {
                Text("Charge limit").font(AOMFont.callout.weight(.medium))
                if model.nativeAvailable {
                    AOMSegmented("Charge limit", selection: Binding(get: { model.nativeLimit ?? 0 },
                                                                     after: { model.setLimit($0 == 0 ? nil : $0) }), fills: true) {
                        Text("Off").tag(0)
                        ForEach(Self.limits, id: \.self) { Text("\($0)%").tag($0) }
                    }
                    .labelsHidden().frame(maxWidth: 360)
                    .disabled(model.busy)
                } else {
                    AOMStatusPill("Not confirmed", tone: .neutral)
                        .accessibilityLabel("Charge limit status not confirmed")
                }
                Spacer()
            }
            if let asked = model.pendingNativeLimit ?? model.refusedNativeLimit {
                // 9.0-t (AlDente): what was asked for beside what is in force.
                HStack(spacing: AOMSpace.x5) {
                    limitReading("Asked for", asked)
                    limitReading("In force", model.nativeAvailable ? (model.nativeLimit.map { "\($0)%" } ?? "Off") : "Not confirmed")
                    Text(model.pendingNativeLimit != nil ? "Waiting for macOS to confirm" : "macOS kept the limit it had")
                        .aomText(AOMFont.callout, model.pendingNativeLimit != nil ? AOMColor.textGuide : AOMColor.warningText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if !model.nativeAvailable {
                Text(model.nativeStatus).aomText(AOMFont.callout, AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
            }
            AOMFlowLayout(spacing: AOMSpace.x2, lineSpacing: AOMSpace.x2) {
                Button { model.holdHere() } label: { Label("Hold Here", systemImage: "pause.circle") }
                    .help("Stop charging at this level (5% steps, 80% at least) and run on the adapter")
                    .disabled(model.busy || !model.nativeAvailable)
                if model.topUpRestore != nil {
                    Button { model.setLimit(model.topUpRestore) } label: { Label("End Top Up", systemImage: "xmark.circle") }
                        .help("Put the \(model.topUpRestore ?? 80)% limit back now")
                        .disabled(model.busy)
                } else {
                    Button { model.topUp() } label: { Label("Top Up to 100%", systemImage: "arrow.up.circle") }
                        .help("Charge to 100% once; your limit comes back when full or unplugged")
                        .disabled(model.busy || !model.canTopUp)
                }
                if let target = model.dischargeTarget {
                    Button { model.stopDischarge() } label: { Label("Stop Discharge (\(target)%)", systemImage: "stop.circle") }
                } else {
                    Menu {
                        ForEach([80, 70, 60, 50, 40], id: \.self) { target in
                            Button("Discharge to \(target)%") { model.discharge(to: target) }
                                .disabled((percent ?? 0) <= target)
                        }
                    } label: { Label("Discharge…", systemImage: "arrow.down.circle") }
                    .fixedSize()
                    .help("Run on battery down to a level (needs the hardware helper)")
                    .disabled(model.busy || !model.helperReady)
                }
                if model.busy { ProgressView().controlSize(.small) }
            }
            if let power = model.power {
                AOMFlowLayout(spacing: AOMSpace.x3, lineSpacing: AOMSpace.x1) {
                    if let health = power.health { Label("Health \(health)%", systemImage: "heart") }
                    if let cycles = power.cycleCount { Label("\(cycles) cycles", systemImage: "arrow.triangle.2.circlepath") }
                    if let temperature = model.sample.batteryTemperature { Label("\(temperature, specifier: "%.1f") °C", systemImage: "thermometer.medium") }
                    if let rating = power.adapterRating, power.externalConnected { Label("\(rating) W adapter", systemImage: "powerplug") }
                }
                .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            }
            if model.helperOutdated {
                HStack {
                    Label("The battery helper running now is from an older AOM; restart it once to use Discharge.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(AOMColor.warningText)
                    Button("Restart Helper") { model.restartHelper() }
                }.font(AOMFont.caption)
            }
            AOMFootnote("macOS 27 limits charge control below 80%", detail: "macOS 27 firmware no longer lets apps pause charging below 80% (Apple locked those controls), so limits and Hold use macOS's own charge limit, which stays after AOM quits. Discharge cuts the adapter through the helper; it ends at the target, on sleep or if AOM quits.")
                .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func limitReading(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).aomText(AOMFont.caption, AOMColor.textGuide)
            Text(value).aomText(AOMFont.metric, AOMColor.text)
        }
        .accessibilityElement(children: .combine)
    }

    private func powerFlow(_ power: BatteryTelemetry) -> some View {
        HStack(spacing: AOMSpace.x2) {
            flowItem("powerplug", power.externalConnected ? power.adapterWatts : nil, "Adapter")
            Image(systemName: "arrow.right").foregroundStyle(AOMColor.textTertiary)
            flowItem("laptopcomputer", power.systemWatts, "Mac")
            flowItem(power.batteryWatts ?? 0 >= 0 ? "battery.100percent.bolt" : "battery.25percent", power.batteryWatts, "Battery", signed: true)
        }
        .font(AOMFont.caption)
        .accessibilityElement(children: .combine)
    }

    private func flowItem(_ symbol: String, _ watts: Double?, _ name: String, signed: Bool = false) -> some View {
        VStack(spacing: 1) {
            Image(systemName: symbol).foregroundStyle(AOMColor.textSecondary)
            Text(watts.map { String(format: signed ? "%+.1f W" : "%.1f W", $0) } ?? "—").monospacedDigit()
            Text(name).foregroundStyle(AOMColor.textGuide)
        }
        .frame(minWidth: 54)
    }
}
