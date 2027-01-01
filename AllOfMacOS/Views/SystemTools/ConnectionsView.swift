import AOMCore
import AppKit
import SwiftUI

/// 7.28 (Little Snitch, list-and-alert form): every process with an open
/// connection, where it goes, and Quit. Blocking isn't possible for a
/// self-signed app; the footer says so.
struct ConnectionsView: View {
    @ObservedObject var map: ConnectionMap
    @State private var filter = ""
    @State private var expanded: Set<Int> = []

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
        guard !needle.isEmpty else { return Self.sorted(map.processes, by: sort) }
        // 9.16: word by word, the app in one and its address or port in another ("chrome 443").
        let found = HangulLayoutConverter.found(needle) { text in
            map.processes.filter { process in
                if PaletteApplications.isCalled(process.name, text) { return true }
                let rest = text.split(whereSeparator: \.isWhitespace).map(String.init).filter { !PaletteApplications.isCalled(process.name, $0) }
                return process.connections.contains { one in rest.allSatisfy { one.remoteHost.contains($0) || one.remotePort == $0 } }
            }
        }
        return Self.sorted(found, by: sort)
    }

    var body: some View {
        let shown = self.shown
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("Filter by app, address or port", text: $filter).textFieldStyle(.roundedBorder)
                Toggle("Alert on new connections", isOn: Binding(get: { map.watches }, set: { map.setWatching($0) }))
                    .toggleStyle(.switch).controlSize(.small)
            }
            if let problem = map.problem { Text(problem).font(AOMFont.caption).foregroundStyle(AOMColor.warningText) }
            List {
                if !map.events.isEmpty {
                    Section {
                        ForEach(map.events.prefix(20)) { event in
                            HStack {
                                Text(event.date.aomTime).font(AOMFont.timestamp).foregroundStyle(AOMColor.textGuide)
                                Text(event.process).font(AOMFont.callout.weight(.medium))
                                Image(systemName: "arrow.right").font(AOMFont.badge).foregroundStyle(AOMColor.textSecondary).accessibilityLabel("to")
                                Text(event.remote).font(AOMFont.mono)
                                Spacer()
                                Button("Quit") { map.quit(pid: event.pid, started: event.started, name: event.process) }.controlSize(.small)
                                    .disabled(!ConnectionMap.canQuit(pid: event.pid))
                                    .help(ConnectionMap.canQuit(pid: event.pid) ? "Asks \(event.process) to quit" : "AOM doesn't quit itself or the system from here")
                                    .accessibilityLabel("Quit \(event.process)")
                            }
                        }
                    } header: {
                        HStack { Text("New Since Watching"); Spacer(); Button("Clear") { map.clearEvents() }.buttonStyle(AOMSoftButtonStyle()) }
                    }
                }
                Section {
                    if shown.isEmpty, let line = ConnectionMap.emptyLine(filter: needle, hasRows: !map.processes.isEmpty, foundNone: map.foundNone) {
                        Text(line).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                    }
                    ForEach(shown) { process in
                        DisclosureGroup(isExpanded: Binding(get: { expanded.contains(process.pid) },
                                                            set: { if $0 { expanded.insert(process.pid) } else { expanded.remove(process.pid) } })) {
                            ForEach(process.connections) { connection in
                                HStack {
                                    Text(connection.proto).font(AOMFont.caption.monospaced()).foregroundStyle(AOMColor.textGuide).frame(width: 46, alignment: .leading)
                                    Text("\(connection.remoteHost):\(connection.remotePort)").font(AOMFont.mono).textSelection(.enabled)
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
                                Button("Quit") { map.quit(pid: process.pid, started: process.started, name: process.name) }.controlSize(.small)
                                    .disabled(!ConnectionMap.canQuit(pid: process.pid))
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
            AOMFootnote("Updated every 3 s; AOM can show and quit, not block", detail: "Read from nettop every 3 s while open. Blocking a connection needs a Network Extension that only a Developer ID app can load, so AOM shows and quits instead.")
                .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
        }
        .padding(14)
        .frame(minWidth: 520, minHeight: 420)
        // 9.3.1: it ran nettop every 3 s in a minimized window too, and behind others.
        .aomOnWindowVisibilityChange { if $0 { map.startViewing() } else { map.stopViewing() } }
        .onDisappear { map.endViewing() }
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
        AOMToolWindows.shared.show("connections", title: "Network Connections", size: NSSize(width: 640, height: 560),
                                   minSize: NSSize(width: 520, height: 420), autosave: "AOMConnectionsWindow") {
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
