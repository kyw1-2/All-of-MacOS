import AppKit
import SwiftUI

/// The Network Info sheet: local address, public address (fetched only when
/// the sheet opens or the user refreshes), Wi-Fi details and DNS servers,
/// each one line that copies itself.
struct NetworkInfoSheet: View {
    let model: SystemToolsModel
    @Environment(\.dismiss) private var dismiss
    @State private var publicIP: String?
    @State private var publicIPError: String?
    @State private var fetchingPublicIP = false
    @State private var facts: Facts?

    /// What the sheet shows of this Mac, read together in the background. 9.2
    /// (re-review 12-2): opening it waited for scutil, and each drawing asked
    /// for the Wi-Fi details once more for every line of them.
    struct Facts: Equatable {
        let address: SystemStatus.InterfaceAddress?
        let wifi: [String]
        let dns: [String]

        static func read() -> Facts {
            Facts(address: SystemStatus.preferredAddress(SystemStatus.ipv4Addresses()),
                  wifi: NetworkTools.wifiDetails()?.lines ?? ["This Mac has no Wi-Fi interface."],
                  dns: NetworkTools.dnsServers())
        }
    }

    private static let reading = "Reading…"

    private var localAddress: String {
        guard let facts else { return Self.reading }
        return facts.address.map { "\($0.address) · \($0.interface)" } ?? "No IPv4 address"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
            HStack(spacing: AOMSpace.x3) {
                AOMTitleMark("network")
                Text("Network Info").font(AOMFont.pageStatus)
                Spacer()
                Button("Refresh") { refresh() }
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).aomPrimaryButton()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                    AOMSection("Traffic", help: "Bytes this Mac receives and sends each second on every active network interface, read from the system's counters once a second while this sheet is open.") {
                        NetworkThroughputGauge().padding(AOMSpace.x3)
                    }
                    // 7.23 (the 7.22 open item): which apps the traffic is.
                    AOMSection("By App", help: "Each app's bytes in the last second, from macOS's nettop, read every 3 seconds while this sheet is open.") {
                        AppTrafficList()
                    }
                    AOMSection("This Mac") {
                        AOMSettingRow("Local address", detail: localAddress) {
                            Button("Copy") { copy(facts?.address?.address) }
                                .disabled(facts?.address == nil)
                        }
                        AOMSettingRow("Public address", detail: fetchingPublicIP ? "Asking api64.ipify.org…"
                                      : (publicIP ?? publicIPError ?? "Not checked")) {
                            Button("Copy") { copy(publicIP) }.disabled(publicIP == nil)
                        }
                    }
                    AOMSection("Wi-Fi", footer: "macOS shows the network name only with Location permission.") {
                        let lines = facts?.wifi ?? [Self.reading]
                        ForEach(lines, id: \.self) { line in
                            AOMSettingRow(line, showsDivider: line != lines.first) { EmptyView() }
                        }
                    }
                    let servers = facts?.dns ?? []
                    AOMSection("DNS Servers", detail: servers.isEmpty ? nil : "\(servers.count)") {
                        if facts == nil {
                            AOMSettingRow(Self.reading) { EmptyView() }
                        } else if servers.isEmpty {
                            AOMSettingRow("No DNS servers reported", detail: "The Mac may be offline") { EmptyView() }
                        } else {
                            ForEach(Array(servers.enumerated()), id: \.element) { index, server in
                                AOMSettingRow(server, showsDivider: index > 0) { EmptyView() }
                            }
                            AOMSettingRow("Copy All", showsDivider: true) {
                                Button("Copy") { copy(servers.joined(separator: "\n")) }
                            }
                        }
                    }
                }
            }
        }
        .padding(AOMSpace.x4)
        .frame(minWidth: 520, idealWidth: 560, minHeight: 400, idealHeight: 480)
        .background(AOMColor.canvas)
        .aomToast(model.toasts)
        .onAppear(perform: refresh)
        .onExitCommand { dismiss() }
    }

    private func refresh() {
        Task {
            let found = await Task.detached(priority: .userInitiated) { Facts.read() }.value
            if facts != found { facts = found }
        }
        guard !fetchingPublicIP else { return }
        fetchingPublicIP = true
        publicIPError = nil
        Task {
            defer { fetchingPublicIP = false }
            do { publicIP = try await NetworkTools.publicIP() }
            catch {
                // 9.3.1: an address from before (another network, no VPN yet)
                // went on being shown and copied as this one's.
                publicIP = nil
                publicIPError = error.localizedDescription
            }
        }
    }

    private func copy(_ text: String?) {
        guard let text else { return }
        AOMPlainText.write(text)
        model.toasts.show("Copied \(text)", tone: .success)
    }
}
