import AOMCore
import SwiftUI

/// 9.4 (new feature 7), on Files: the servers it has, one row each.
struct FilesServersSection: View {
    @ObservedObject private var watch = ServerWatch.shared
    @ObservedObject private var remote = RemoteFilesModel.shared
    @AppStorage private var isOn: Bool
    @State private var editing: RemoteConnection.ID?

    init() { _isOn = AppStorage(wrappedValue: false, AOMExtra.serverWatch.key) }

    private var servers: [RemoteConnection] {
        FilesPageSamples.enabled ? Self.samples.map(\.0) : remote.connections.filter { $0.kind == .sftp }
    }

    var body: some View {
        AOMSection("Servers",
                   help: "AOM asks the SFTP servers you added to Files over the same SSH connection: every 10 seconds while this page is open, and every 15 minutes with the alerts on. It only reads, and installs nothing there. Linux servers only.") {
            AOMExtraSwitchRow(.serverWatch)
            if isOn || FilesPageSamples.enabled {
                if servers.isEmpty {
                    AOMSettingRow("No servers yet", detail: "Add one over SFTP, which uses your SSH keys", indent: true) {
                        Button("Add a Server…") { AOMFileToolsLauncher.remoteFiles() }
                    }
                }
                ForEach(servers) { server in row(server) }
            }
            AOMExtraOptions(.serverWatch) {
                AOMSettingRow("Say when something is wrong", detail: "A service stopped, a disk 90% full, or no answer twice", indent: true) {
                    AOMStoredSwitch(title: "Say when something is wrong", key: ServerWatch.alertsKey, usual: false)
                }
            }
        }
        .aomOnPageVisibilityChange { visible in
            guard !FilesPageSamples.enabled else { return }
            watch.shown(visible)
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("files.servers", ["servers": servers.count])
#endif
    }

    private func state(_ server: RemoteConnection) -> ServerWatch.State? {
        FilesPageSamples.enabled ? Self.samples.first { $0.0.id == server.id }?.1 : watch.states[server.id]
    }

    private func row(_ server: RemoteConnection) -> some View {
        let state = state(server), health = state?.health
        return HStack(alignment: .center, spacing: AOMSpace.x4) {
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text(server.name).aomText(AOMFont.body.weight(.medium), AOMColor.text).lineLimit(1)
                if let trouble = state?.problem ?? health?.trouble {
                    Label(trouble, systemImage: "exclamationmark.triangle.fill")
                        .aomText(AOMFont.callout, state?.problem == nil ? AOMColor.dangerText : AOMColor.warningText)
                        .lineLimit(2).help(trouble)
                }
                if let health { Text(health.line).aomText(AOMFont.callout, AOMColor.textGuide).lineLimit(1).truncationMode(.tail).help(health.line) }
                if state == nil { Text("Asking…").aomText(AOMFont.callout, AOMColor.textGuide) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let health {
                HStack(spacing: AOMSpace.x4) {
                    gauge("CPU", health.processor)
                    gauge("Memory", health.memory)
                    gauge("Disk", health.disks.first?.used, place: health.disks.first?.place)
                }
                // Old numbers are told from new ones.
                .opacity(state?.problem == nil ? 1 : AOMRowControlMetrics.dependentOpacity)
            }
            Button("Services…") { editing = server.id }
                .buttonStyle(AOMSoftButtonStyle())
                .help("Which services to look at on \(server.name)")
                .popover(isPresented: Binding(get: { editing == server.id }, set: { if !$0 { editing = nil } })) {
                    ServerServicesEditor(server: server, names: watch.services[server.id.uuidString] ?? []) { names in
                        watch.setServices(names, of: server)
                        editing = nil
                    }
                }
        }
        // In line with the rows under the switch.
        .padding(.leading, AOMSpace.rowInset + AOMSpace.x5)
        .padding(.trailing, AOMSpace.x4)
        .padding(.vertical, AOMSpace.x3)
        .overlay(alignment: .top) { AOMColor.hairline.frame(height: 1).padding(.leading, AOMSpace.rowInset + AOMSpace.x5) }
        .accessibilityElement(children: .contain)
    }

    private func gauge(_ title: String, _ share: Double?, place: String? = nil) -> some View {
        let isFull = title == "Disk" && (share ?? 0) >= ServerNews.fullFrom
        return VStack(alignment: .leading, spacing: AOMSpace.x1) {
            HStack(spacing: AOMSpace.x1) {
                Text(title).foregroundStyle(AOMColor.textGuide)
                Spacer(minLength: 0)
                Text(share.map { "\(Int(($0 * 100).rounded()))%" } ?? "–").foregroundStyle(isFull ? AOMColor.dangerText : AOMColor.text).monospacedDigit()
            }
            .font(AOMFont.caption)
            ProgressView(value: share ?? 0).controlSize(.small).tint(isFull ? AOMColor.danger : AOMColor.accent).labelsHidden()
        }
        .frame(width: AOMFeatureSize.serverGauge)
        .help(place.map { "The fullest disk, at \($0)" } ?? "")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(share.map { "\(Int(($0 * 100).rounded())) percent" } ?? "Not known")
    }

    private static let samples: [(RemoteConnection, ServerWatch.State)] = {
        var home = ServerHealth(), web = ServerHealth()
        (home.load, home.cores, home.processor, home.memory, home.uptime) = (0.42, 4, 0.12, 0.38, 86_400 * 41)
        home.disks = [.init(place: "/", used: 0.71)]
        home.services = [.init(name: "nginx", state: "active"), .init(name: "postgresql", state: "active"), .init(name: "cron", state: "active")]
        home.containers = (5, 6)
        (web.load, web.cores, web.processor, web.memory, web.uptime) = (1.86, 2, 0.64, 0.82, 86_400 * 3)
        web.disks = [.init(place: "/srv", used: 0.93)]
        web.services = [.init(name: "caddy", state: "failed"), .init(name: "sshd", state: "active")]
        return [(RemoteConnection(name: "Home Server", kind: .sftp, address: "home"), .init(health: home, at: Date())),
                (RemoteConnection(name: "Photo Archive", kind: .sftp, address: "photos"), .init(health: web, at: Date()))]
    }()
}

/// The names of the services to look at on one server.
private struct ServerServicesEditor: View {
    let server: RemoteConnection
    let names: [String]
    let save: ([String]) -> Void
    @State private var text = ""
    @FocusState private var isTyping: Bool

    var body: some View {
        let typed = ServerHealth.services(typed: text)
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            Text("Services on \(server.name)").aomText(AOMFont.headline.weight(.semibold), AOMColor.text).lineLimit(1)
            TextField("nginx, postgresql", text: $text)
                .textFieldStyle(.roundedBorder).focused($isTyping)
                .onSubmit { if typed.refused.isEmpty { save(typed.names) } }
            Text(typed.refused.isEmpty ? "As systemctl names them, up to \(ServerHealth.mostServices)" : "Can't ask for \(typed.refused.joined(separator: ", "))")
                .aomText(AOMFont.callout, typed.refused.isEmpty ? AOMColor.textGuide : AOMColor.warningText)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Save") { save(typed.names) }.keyboardShortcut(.defaultAction).disabled(!typed.refused.isEmpty)
            }
        }
        .padding(AOMSpace.x4)
        .frame(width: AOMFeatureSize.serverServices)
        .onAppear {
            text = names.joined(separator: ", ")
            isTyping = true
        }
    }
}
