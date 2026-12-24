import AOMCore
import SwiftUI

/// 9.4 (D2), beside the battery: each port in a line, and in full on a click.
/// Read while it is on screen, and at no other time.
struct CableCard: View {
    @State private var ports: [PortReport]?
    @State private var open: Set<String> = []

    var body: some View {
        AOMSection("Cable & Charging",
                   help: "What macOS knows of the ports: how fast the connection is, what the charger and the cable give, and what holds them back. Apple doesn’t document these values, so some Macs say less.") {
            if let ports {
                if ports.isEmpty {
                    Text("This Mac doesn’t say anything about its ports.").aomText(AOMFont.callout, AOMColor.textGuide).aomRowInset()
                }
                ForEach(ports) { port in row(port) }
            } else {
                AOMSettingRow("Reading the ports") { ProgressView().controlSize(.small) }
            }
        }
        .task { await read() }
        .aomEvery(3) { Task { await read() } }
    }

    private func read() async {
#if DEBUG || AOM_INTERNAL_PREVIEWS
        if PresetManager.isUIPreview {
            ports = PortReport.reports(PortNode.sample, battery: .sample)
            open = Set(ports?.filter(\.isConnected).map(\.id) ?? [])
            return
        }
#endif
        let now = await Task.detached(priority: .utility) { PortReport.reports(PortReader.ports(), battery: PortReader.battery()) }.value
        if now != ports { ports = now }
    }

    @ViewBuilder private func row(_ port: PortReport) -> some View {
        let isOpen = open.contains(port.id)
        AOMSettingRow(port.title, detail: port.summary, symbol: port.isConnected ? "cable.connector" : "cable.connector.slash",
                      onLabelTap: port.lines.isEmpty ? nil : { toggle(port) }) {
            HStack(spacing: AOMSpace.x2) {
                if port.advice.contains(where: \.isWarning) { AOMStatusPill("Could be better", tone: .warning, symbol: "exclamationmark.triangle") }
                if !port.lines.isEmpty {
                    AOMIconButton(isOpen ? "chevron.up" : "chevron.down", label: isOpen ? "Less About \(port.title)" : "More About \(port.title)") { toggle(port) }
                }
            }
        }
        if isOpen {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                ForEach(port.lines, id: \.name) { line in
                    HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x3) {
                        Text(line.name).aomText(AOMFont.callout, AOMColor.textGuide).frame(width: AOMSpace.x12 + AOMSpace.x6, alignment: .leading)
                        Text(line.value).aomText(AOMFont.callout, AOMColor.text).textSelection(.enabled)
                    }
                    .accessibilityElement(children: .combine)
                }
                ForEach(port.advice, id: \.text) { advice in
                    HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x2) {
                        Label(advice.text, systemImage: advice.isWarning ? "exclamationmark.triangle" : "info.circle")
                            .aomText(AOMFont.callout, advice.isWarning ? AOMColor.warningText : AOMColor.textGuide)
                            .fixedSize(horizontal: false, vertical: true)
                        if advice.opensPrivacy {
                            Spacer(minLength: 0)
                            Button("Open Settings") { AOMSystemSettings.open(.privacy) }.controlSize(.small)
                        }
                    }
                }
            }
            .padding(.leading, AOMSpace.rowSymbolInset)
            .padding(.trailing, AOMSpace.rowInset)
            .padding(.bottom, AOMSpace.x3)
        }
    }

    private func toggle(_ port: PortReport) {
        withAnimation(AOMMotion.standard) {
            if open.contains(port.id) { open.remove(port.id) } else { open.insert(port.id) }
        }
    }
}

#if DEBUG || AOM_INTERNAL_PREVIEWS
extension BatteryTelemetry {
    static var sample: BatteryTelemetry {
        var battery = BatteryTelemetry()
        (battery.percent, battery.externalConnected, battery.adapterRating, battery.adapterWatts) = (80, true, 45, 11.2)
        return battery
    }
}
#endif
