import AOMCore
import SwiftUI

/// Both locations edit the same slot as “Always show” in the icon pane.
@MainActor
struct AOMSystemStatsSettings: View {
    private let embedded: Bool

    init(embedded: Bool = false) {
        self.embedded = embedded
    }

    private typealias Pin = AOMMenuBarStatus.Pinned
    @AppStorage("showMenuBarIcon") private var iconVisible = true
    @AppStorage(AOMMenuBarStatus.pinnedKey) private var rawPin = Pin.none.rawValue
    @AppStorage(AOMMenuBarStatus.previousKey) private var rawPrevious = Pin.none.rawValue
    @AppStorage(MenuBarWeather.combinedKey) private var weather = false
    @ObservedObject private var stats = StatsReadout.shared

    private var current: Pin {
        if previewValue != nil { return .cpuAndMemory }
        return weather ? .weather : (Pin(rawValue: rawPin) ?? .none)
    }

    private var previewValue: StatsReadout.Value? {
        guard MenuBarPreviewFlags.tab == MenuBarSettingsTab.stats.rawValue else { return nil }
        return .init(text: "CPU 27% RAM 63%", spoken: "CPU 27%, RAM 63%",
                     readings: [.init(id: .cpu, value: "27%"), .init(id: .memory, value: "63%")])
    }

    private var previous: Pin {
        guard let pin = Pin(rawValue: rawPrevious), !pin.isStat else { return .none }
        return pin
    }

    private var selection: Binding<Pin> {
        Binding(get: { current.isStat ? current : .none }, set: { choice in
            guard previewValue == nil, choice.isStat || current.isStat else { return }
            AOMMenuBarStatus.setPinned(choice.isStat ? choice : previous)
        })
    }

    private var explanation: String {
        switch current {
        case .cpu: return "Busy time across all CPU cores"
        case .memory: return "Share of physical memory in use"
        case .cpuAndMemory: return "CPU and RAM usage as percentages"
        case .network: return "Download ↓ and upload ↑, including local traffic"
        case .none: return "Choose CPU, memory or network speed beside the AOM icon"
        default: return "Replaces \(current.title). Turn off to restore it."
        }
    }

    var body: some View {
        if embedded {
            rows
        } else {
            AOMSection("System Stats") { rows }
        }
    }

    @ViewBuilder private var rows: some View {
        AOMSettingRow("Menu bar reading", detail: explanation, symbol: "gauge.with.dots.needle.50percent",
                      help: "Updates every two seconds while the icon is visible. Running sessions stay beside the reading.") {
            Picker("Menu bar reading", selection: selection) {
                Text("Off").tag(Pin.none)
                ForEach(Pin.allCases.filter(\.isStat)) { pin in
                    Text(pin.title).tag(pin)
                }
            }
            .labelsHidden().fixedSize()
            .disabled(previewValue != nil)
        }
        if !iconVisible && previewValue == nil {
            AOMSettingRow("AOM icon is hidden", detail: current.isStat ? "Show the icon to start monitoring." : "Show the icon to display a reading.", symbol: "menubar.rectangle") {
                if !embedded { Button("Show Icon") { iconVisible = true } }
            }
        } else if current.isStat {
            if let value = previewValue ?? stats.value {
                ForEach(value.readings) { row in
                    AOMSettingRow(row.id.title, symbol: row.id.symbol) {
                        Text(row.value).monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
            } else {
                AOMSettingRow("Live reading", symbol: "waveform.path.ecg") {
                    if stats.waiting {
                        ProgressView().controlSize(.small).accessibilityLabel("Measuring usage")
                    } else {
                        Text("Unavailable")
                    }
                }
            }
        }
        if current.isStat && previous != .none && previewValue == nil {
            AOMSettingRow("Previous reading", detail: previous.title, symbol: "arrow.uturn.backward") {
                Button("Restore") { selection.wrappedValue = .none }
                    .accessibilityLabel("Restore \(previous.title)")
            }
        }
    }
}

/// The open panel shows more readable rows for the very same status-item
/// sample. This view never schedules a timer or starts monitoring.
@MainActor
struct AOMPanelStatsReadout: View {
    @ObservedObject private var stats = StatsReadout.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("System Stats")
                .aomText(AOMFont.caption.weight(.semibold), AOMColor.textGuide)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, AOMSpace.x2)
                .padding(.vertical, AOMSpace.x1)
            if let value = stats.value {
                ForEach(value.readings) { reading in
                    HStack(spacing: AOMSpace.x2) {
                        Label(reading.id.title, systemImage: reading.id.symbol)
                            .font(AOMFont.callout)
                        Spacer(minLength: AOMSpace.x2)
                        Text(reading.value)
                            .font(AOMFont.callout.weight(.medium).monospacedDigit())
                            .fixedSize()
                    }
                    .padding(.horizontal, AOMSpace.x2)
                    .padding(.bottom, AOMSpace.x1)
                    .accessibilityElement(children: .combine)
                }
            } else {
                Text(stats.waiting ? "Measuring…" : "Unavailable")
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                    .padding(.horizontal, AOMSpace.x2)
                    .padding(.bottom, AOMSpace.x1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AOMMenuBarPanelStyle.groupFill, in: AOMMenuBarPanelStyle.group)
    }
}
