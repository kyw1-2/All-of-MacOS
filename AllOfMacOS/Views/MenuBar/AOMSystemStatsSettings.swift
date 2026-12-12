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
        weather ? .weather : (Pin(rawValue: rawPin) ?? .none)
    }

    private var previous: Pin {
        guard let pin = Pin(rawValue: rawPrevious), !pin.isStat else { return .none }
        return pin
    }

    private var selection: Binding<Pin> {
        Binding(get: { current.isStat ? current : .none }, set: { choice in
            guard choice.isStat || current.isStat else { return }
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
        }
        if !iconVisible {
            AOMSettingRow("AOM icon is hidden", detail: current.isStat ? "Show the icon to start monitoring." : "Show the icon to display a reading.", symbol: "menubar.rectangle") {
                if !embedded { Button("Show Icon") { iconVisible = true } }
            }
        } else if current.isStat {
            AOMSettingRow("Live reading", detail: "Updates every two seconds", symbol: "waveform.path.ecg") {
                if let value = stats.value {
                    Text(value.text).monospacedDigit().accessibilityLabel(value.spoken)
                } else if stats.waiting {
                    ProgressView().controlSize(.small).accessibilityLabel("Measuring usage")
                } else {
                    Text("Unavailable")
                }
            }
        }
        if current.isStat && previous != .none {
            AOMSettingRow("Previous reading", detail: previous.title, symbol: "arrow.uturn.backward") {
                Button("Restore") { selection.wrappedValue = .none }
                    .accessibilityLabel("Restore \(previous.title)")
            }
        }
    }
}
