import AOMCore
import AppKit
import SwiftUI

/// Only the line with the time is drawn again when the list stayed the same.
private struct ConnectionReadTime<Line: View>: View {
    @ObservedObject var clock: ConnectionMap.ReadClock
    @ViewBuilder let line: (Date?) -> Line
    var body: some View { line(clock.at) }
}

/// 7.28 (Little Snitch, list-and-alert form): every process with an open
/// connection, where it goes, and Quit. Blocking isn't possible for a
/// self-signed app; the footer says so.
struct ConnectionsView: View {
    @ObservedObject var map: ConnectionMap
    @State private var filter = ""
    @State private var expanded: Set<String> = []
    @ObservedObject private var servers = LocalServersModel.shared
    @ObservedObject private var traffic = AppTraffic.shared
    @State private var trafficOwner = UUID()
    @State private var mode: Mode = .connected
    @State private var listenerRefresh = 0
    @State private var visible = false
    @State private var screenActive = true
    @State private var identity: ProcessIdentity?

    enum Mode: String, CaseIterable {
        case connected = "Connected", listening = "Listening", traffic = "Recent Rate"
    }

    struct ProcessIdentity: Equatable {
        let pid: Int
        let started: UInt64
        func matches(pid: Int, started: UInt64?) -> Bool { self.pid == pid && self.started == started }
    }

    private var listeningDemand: Bool { visible && screenActive && mode == .listening }
    private func admits(_ pid: Int, _ started: UInt64?) -> Bool { identity?.matches(pid: pid, started: started) ?? true }
    private func follow(pid: Int, started: UInt64?, to mode: Mode) {
        guard let started else { return }
        identity = ProcessIdentity(pid: pid, started: started)
        filter = ""
        self.mode = mode
    }

    @State private var sort = AOMColumnSort<Column>()

    enum Column { case app, id, connections }

    /// Kept in the order that was asked for while the list is read anew.
    static func sorted(_ rows: [ConnectionMap.ProcessRow], by sort: AOMColumnSort<Column>) -> [ConnectionMap.ProcessRow] {
        sort.applied(to: rows) { column, a, b in
            switch column {
            case .app: a.name.localizedStandardCompare(b.name)
            case .id: a.pid.compared(to: b.pid)
            case .connections: a.connections.count.compared(to: b.connections.count)
            }
        }
    }

    private var needle: String { filter.trimmingCharacters(in: .whitespaces) }

    private var shown: [ConnectionMap.ProcessRow] {
        let needle = self.needle.lowercased()
        let candidates = map.processes.filter { admits($0.pid, $0.started) }
        guard !needle.isEmpty else { return Self.sorted(candidates, by: sort) }
        // 9.16: word by word, the app in one and its address or port in another ("chrome 443").
        let found = HangulLayoutConverter.found(needle) { text in
            candidates.filter { process in
                if PaletteApplications.isCalled(process.name, text) || String(process.pid) == text { return true }
                let rest = text.split(whereSeparator: \.isWhitespace).map(String.init).filter { !PaletteApplications.isCalled(process.name, $0) }
                return process.connections.contains { one in rest.allSatisfy { one.remoteHost.contains($0) || one.remotePort == $0 || one.local.contains($0) } }
            }
        }
        return Self.sorted(found, by: sort)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Network View", selection: $mode) {
                ForEach(Mode.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
            }.pickerStyle(.segmented).labelsHidden()
            HStack {
                TextField(mode == .traffic ? "Filter by app or PID" : "Filter by app, address or port", text: $filter).aomSearchBox($filter)
                Toggle("Alert on new connections", isOn: Binding(get: { map.watches }, set: { map.setWatching($0) }))
                    .toggleStyle(.switch).controlSize(.small)
            }
            if let identity {
                HStack {
                    Text("Exact observed process · PID \(identity.pid)").font(AOMFont.caption)
                    Spacer()
                    Button("Clear Process Filter") { self.identity = nil }
                }
            }
            switch mode {
            case .connected:
                ConnectionReadTime(clock: map.clock) { snapshotStatus(at: $0, problem: map.problem) }
                connectionsList
                AOMFootnote("Connections are observed by nettop; direction and public exposure are unverified.",
                            detail: "Peer and local endpoint are shown, including loopback. AOM cannot infer who initiated a connection or whether a port is reachable from the internet. The existing opt-in alert excludes loopback.")
            case .listening:
                snapshotStatus(at: servers.lastRead, problem: nil, attemptedOnly: true)
                listeningList
                AOMFootnote("TCP listeners visible to this user. A bind is not a reachability test.",
                            detail: "The kernel may not report processes of other users, protected processes or every open descriptor. No listener observed does not prove the port is closed. Loopback, wildcard and specific addresses describe the observed bind only; firewall and routing are unverified.")
            case .traffic:
                snapshotStatus(at: traffic.lastReadAt, problem: traffic.problem)
                trafficList
                AOMFootnote("Top measured processes, not traffic by port.",
                            detail: "The rates are process-wide deltas from matching process identities. Processes whose identity or prior sample could not be established are not counted as measured traffic. AOM does not attribute a process rate to a specific connection. No packet capture or DNS lookup.")
            }
        }
        .padding(14)
        .frame(minWidth: 580, minHeight: 450)
        .aomOnWindowVisibilityChange { visible = $0; updateDemand() }
        .onChange(of: mode) { _, _ in updateDemand() }
        .onReceive(AOMScreenUse.shared.$isInUse) { active in
            screenActive = active
            updateDemand()
        }
        .task(id: "\(listeningDemand)-\(listenerRefresh)") {
            guard listeningDemand else { return }
            while !Task.isCancelled {
                await servers.refresh()
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
            }
        }
        .onDisappear {
            visible = false
            map.endViewing()
            traffic.stop(view: trafficOwner)
        }
    }

    private func updateDemand() {
        if visible && screenActive && mode == .connected { map.startViewing() } else { map.stopViewing() }
        if visible && screenActive && mode == .traffic { traffic.start(view: trafficOwner) } else { traffic.stop(view: trafficOwner) }
    }

    private func snapshotStatus(at: Date?, problem: String?, attemptedOnly: Bool = false) -> some View {
        HStack {
            Text(at.map { (attemptedOnly ? "Last scan attempt: " : "Last observation: ") + $0.formatted(date: .omitted, time: .standard) } ?? "Waiting for an observation…")
                .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            if let problem { Text(problem + (at == nil ? "" : " · previous snapshot shown")).font(AOMFont.caption).foregroundStyle(AOMColor.warningText) }
            Spacer()
            Button("Refresh") {
                switch mode {
                case .connected: map.refresh()
                case .listening:
                    guard listeningDemand else { return }
                    listenerRefresh += 1
                case .traffic: traffic.refresh()
                }
            }.controlSize(.small).disabled(!visible || !screenActive)
        }
    }

    private func processKey(_ process: ConnectionMap.ProcessRow) -> String { "\(process.pid).\(process.started ?? 0)" }
    private func endpointLabel(_ connection: ConnectionMap.Connection) -> String {
        let host = connection.remoteHost.contains(":") ? "[\(connection.remoteHost)]" : connection.remoteHost
        return "\(host):\(connection.remotePort)"
    }
    private func confirmQuit(pid: Int, started: UInt64?, name: String) {
        guard AOMDelete.ask(.several, "Quit \(name)?", "The current process identity is checked before AOM asks it to quit.", button: "Quit") else { return }
        map.quit(pid: pid, started: started, name: name)
    }

    private var connectionsList: some View {
        let shown = self.shown
        return List {
                if !map.events.isEmpty {
                    Section {
                        ForEach(map.events.prefix(20)) { event in
                            HStack {
                                Text(event.date.aomTime).font(AOMFont.timestamp).foregroundStyle(AOMColor.textGuide)
                                Text(event.process).font(AOMFont.callout.weight(.medium))
                                Image(systemName: "arrow.left.and.right").font(AOMFont.badge).foregroundStyle(AOMColor.textSecondary).accessibilityLabel("Observed peer")
                                Text(event.remote).font(AOMFont.mono)
                                Spacer()
                                Button("Quit") { confirmQuit(pid: event.pid, started: event.started, name: event.process) }.controlSize(.small)
                                    .disabled(event.started == nil || !ConnectionMap.canQuit(pid: event.pid))
                                    .help(ConnectionMap.canQuit(pid: event.pid) ? "Asks \(event.process) to quit" : "AOM doesn't quit itself or the system from here")
                                    .accessibilityLabel("Quit \(event.process)")
                            }
                        }
                    } header: {
                        HStack { Text("New Since Watching"); Spacer(); Button("Clear") { map.clearEvents() }.buttonStyle(AOMSoftButtonStyle()) }
                    }
                }
                Section {
                    if shown.isEmpty, let line = identity != nil && map.lastRead != nil ? "No observed connections for this exact process" : ConnectionMap.emptyLine(filter: needle, hasRows: !map.processes.isEmpty, foundNone: map.foundNone) {
                        Text(line).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                    }
                    ForEach(shown) { process in
                        DisclosureGroup(isExpanded: Binding(get: { expanded.contains(processKey(process)) },
                                                            set: { if $0 { expanded.insert(processKey(process)) } else { expanded.remove(processKey(process)) } })) {
                            ForEach(process.connections) { connection in
                                HStack {
                                    Text(connection.proto).font(AOMFont.caption.monospaced()).foregroundStyle(AOMColor.textGuide).frame(width: 46, alignment: .leading)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(endpointLabel(connection)).font(AOMFont.mono).textSelection(.enabled)
                                        Text("Local: \(connection.local) · \(ConnectionMap.isLoopback(connection.remoteHost) ? "Loopback" : "Peer address observed")")
                                            .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide).textSelection(.enabled)
                                    }
                                    Spacer()
                                    if !connection.state.isEmpty { Text(connection.state).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide) }
                                }
                            }
                        } label: {
                            HStack {
                                Text(process.name).font(AOMFont.callout.weight(.medium))
                                Text("\(process.pid)").font(AOMFont.timestamp).foregroundStyle(AOMColor.textGuide)
                                Spacer()
                                Text("\(process.connections.count)").font(AOMFont.timestamp).foregroundStyle(AOMColor.textGuide)
                                    .accessibilityLabel("\(process.connections.count) connections")
                                Button("Listening") { follow(pid: process.pid, started: process.started, to: .listening) }
                                    .controlSize(.small).disabled(process.started == nil)
                                    .help("Find observed listening sockets of this exact process")
                                Button("Quit") { confirmQuit(pid: process.pid, started: process.started, name: process.name) }.controlSize(.small)
                                    .disabled(process.started == nil || !ConnectionMap.canQuit(pid: process.pid))
                                    .help(ConnectionMap.canQuit(pid: process.pid) ? "Asks \(process.name) to quit" : "AOM doesn't quit itself or the system from here")
                                    .accessibilityLabel("Quit \(process.name)")
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("Open Connections")
                        Spacer()
                        AOMSortHeader($sort, [.init(column: .app, title: "App"), .init(column: .id, title: "ID"),
                                              .init(column: .connections, title: "Connections")])
                            .fixedSize()
                    }
                }
            }
            .listStyle(.inset)
    }

    private var listeningList: some View {
        let found = servers.servers.filter { server in
            admits(Int(server.pid), server.started) && (needle.isEmpty || server.matches(needle) || String(server.pid) == needle ||
            server.endpoints.contains { $0.address?.localizedCaseInsensitiveContains(needle) == true })
        }
        return List {
            if found.isEmpty {
                Text(servers.hasRead ? "No matching listeners observed (coverage is limited)." : "Reading listeners…").foregroundStyle(AOMColor.textGuide)
            }
            ForEach(found) { server in
                Section {
                    ForEach(server.endpoints, id: \.self) { endpoint in
                        HStack {
                            Text(endpoint.address.map { $0.contains(":") ? "[\($0)]:\(endpoint.port)" : "\($0):\(endpoint.port)" } ?? "Unknown address :\(endpoint.port)")
                                .font(AOMFont.mono).textSelection(.enabled)
                            Spacer()
                            Text(endpoint.scope.rawValue).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                        }
                    }
                    if server.endpoints.isEmpty {
                        ForEach(server.ports, id: \.self) { port in Text("Port \(port.port) · bind address unknown").font(AOMFont.caption) }
                    }
                } header: {
                    HStack {
                        Text("\(server.name) · PID \(server.pid)")
                        Spacer()
                        Button("Connections") { follow(pid: Int(server.pid), started: server.started, to: .connected) }.controlSize(.small)
                        Button("Rate") { follow(pid: Int(server.pid), started: server.started, to: .traffic) }.controlSize(.small)
                    }
                }
            }
        }.listStyle(.inset)
    }

    private var trafficList: some View {
        let found = traffic.rows.filter { row in admits(row.pid, row.started) &&
            (needle.isEmpty || row.name.localizedCaseInsensitiveContains(needle) || String(row.pid) == needle) }
        return List {
            if let seconds = traffic.sampleSeconds {
                Text("Rate over \(seconds.formatted(.number.precision(.fractionLength(1)))) seconds · process totals").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            }
            if found.isEmpty {
                Text(traffic.hasRead ? "No matching measured process above 1 B/s in the top 12." : "Collecting two counter samples…").foregroundStyle(AOMColor.textGuide)
            }
            ForEach(found) { row in
                HStack {
                    VStack(alignment: .leading) {
                        Text(row.name).font(AOMFont.callout.weight(.medium))
                        Text("PID \(row.pid)").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    }
                    Spacer()
                    Label(NetworkThroughput.format(row.received), systemImage: "arrow.down")
                    Label(NetworkThroughput.format(row.sent), systemImage: "arrow.up")
                    Button("Connections") { follow(pid: row.pid, started: row.started, to: .connected) }
                        .controlSize(.small).disabled(row.started == nil)
                }
            }
        }.listStyle(.inset)
    }

}

/// 7.28 (AirBuddy): battery levels, the connect HUD, the low-battery alert
/// and the microphone that stays put.
struct BluetoothBatteriesView: View {
    @ObservedObject var batteries: BluetoothBatteries
    @AppStorage(BluetoothBatteries.hudKey) private var hud = false
    @AppStorage(BluetoothBatteries.lowKey) private var low = false
    @AppStorage(MicrophonePin.uidKey) private var pinned = ""
    @State private var inputs: [AudioOutputDevice]?

    private var found: String {
        let count = batteries.devices.count
        if count == 0 { return batteries.lastRead == nil ? "Reading…" : "No Devices" }
        return count == 1 ? "1 Device" : "\(count) Devices"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                // The window says its own name; this says what it found.
                Text(found).font(AOMFont.section).accessibilityAddTraits(.isHeader)
                Spacer()
                if batteries.reading { ProgressView().controlSize(.small) }
                Button("Refresh") { batteries.refresh() }.disabled(batteries.reading)
            }
            if batteries.devices.isEmpty, batteries.lastRead != nil {
                Text("No Bluetooth devices report a battery level.")
                    .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
            }
            ForEach(batteries.devices) { device in
                HStack(spacing: 10) {
                    Image(systemName: BluetoothBatteries.symbol(device.kind)).frame(width: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(device.name).font(AOMFont.callout.weight(.medium))
                        Text(device.connected ? "Connected" : "Last seen").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    }
                    Spacer()
                    ForEach(device.levels, id: \.part) { level in
                        VStack(spacing: 2) {
                            Gauge(value: Double(level.percent), in: 0...100) { EmptyView() }
                                .gaugeStyle(.accessoryCircularCapacity)
                                .tint(level.percent <= BluetoothBatteries.lowThreshold ? .red : .green)
                                .scaleEffect(0.6)
                                .frame(width: 34, height: 34)
                            Text(level.part.isEmpty ? "\(level.percent)%" : "\(level.part.prefix(1)) \(level.percent)%")
                                .font(AOMFont.caption.monospacedDigit())
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(level.part.isEmpty ? "Battery" : level.part) \(level.percent) percent")
                    }
                }
                .opacity(device.connected ? 1 : 0.6)
            }
            Divider()
            Toggle("Show the battery when a device connects", isOn: $hud)
            Toggle("Warn when a connected device drops to 20 %", isOn: $low)
            AOMPopUp("Keep the microphone on", selection: $pinned) {
                Text("Off (macOS decides)").tag("")
                ForEach(inputs ?? [], id: \.uid) { device in Text(device.name).tag(device.uid) }
                if let inputs, !pinned.isEmpty, !inputs.contains(where: { $0.uid == pinned }) { Text("Not connected").tag(pinned) }
            }
            AOMFootnote("Keeps the Mac’s microphone when a headset takes over", detail: "When a Bluetooth headset takes over the input, AOM switches it back, so music keeps its quality during calls.")
                .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
        }
        .padding(16)
        .frame(minWidth: 420, minHeight: 320, alignment: .topLeading)
        // 7.29 (DeepSeek D8): read again when the last read is over a minute
        // old — with the HUD and alerts off nothing else refreshes it.
        .onAppear { if BluetoothBatteries.isStale(batteries.lastRead) { batteries.refresh() } }
        .onChange(of: hud) { _, _ in batteries.start() }
        .onChange(of: low) { _, _ in batteries.start() }
        .onChange(of: pinned) { _, _ in MicrophonePin.shared.refresh() }
        // 9.2 (re-review 11-30): asked of Core Audio when a device comes or
        // goes, not whenever the window is drawn.
        .task {
            for await _ in AudioLevelListener.changes(of: .input) {
                let found = AudioOutputService.inputDevices()
                if found != inputs { inputs = found }
            }
        }
    }
}

extension AOMFileToolsLauncher {
    static func connections() {
        AOMToolWindows.shared.show("connections", title: "Network Connections", size: NSSize(width: 730, height: 590),
                                   minSize: NSSize(width: 580, height: 450), autosave: "AOMConnectionsWindow") {
            ConnectionsView(map: ConnectionMap.shared)
        }
    }

    static func bluetoothBatteries() {
        AOMToolWindows.shared.show("bluetooth-batteries", title: "Bluetooth Batteries", size: NSSize(width: 460, height: 420),
                                   minSize: NSSize(width: 420, height: 320), autosave: "AOMBluetoothBatteriesWindow") {
            BluetoothBatteriesView(batteries: BluetoothBatteries.shared)
        }
    }
}
