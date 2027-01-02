import AOMCore
import AppKit
import SwiftUI

/// 9.4 (Local Servers): which program answers on which port, whose project it
/// is and since when; Open, Copy URL and Stop. Read every 2 s while the
/// window can be seen, and not at all otherwise.
struct LocalServersView: View {
    static let window = "local-servers"

    @ObservedObject var model: LocalServersModel
    @State private var query = ""
    @State private var focusSearch = false
    @State private var showsSystem = PresetManager.isUIPreview

    private var projects: [LocalServer] { model.projects.filter { $0.matches(query) } }
    private var system: [LocalServer] { model.system.filter { $0.matches(query) } }

    /// The window says its own name; this says what it found.
    private var focus: String? {
        guard model.hasRead else { return nil }
        return model.projects.isEmpty ? "No servers for your projects" : model.projects.count == 1 ? "1 server for your projects" : "\(model.projects.count) servers for your projects"
    }

    var body: some View {
        AOMToolScaffold(focus: focus,
                        help: "Every program of yours that waits for connections on this Mac. Stop asks it to end, as ⌃C does in its terminal. AOM looks only while this window is open.",
                        helpTopic: "Local Servers", showsStatus: false) {
            AOMToolbarSearchField(text: $query, prompt: "Port, name or folder", focusRequest: $focusSearch)
        } content: {
            if !model.hasRead {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !query.aomIsBlank, projects.isEmpty, system.isEmpty {
                AOMEmptyState.noResults(for: query) { query = "" }
            } else {
                list
            }
        }
        .frame(minWidth: 520, minHeight: 320)
        .focusedSceneValue(\.pageFind, AOMPageFind { focusSearch = true })
        .task {
            while !Task.isCancelled {
                if !model.hasRead || AOMToolWindows.shared.isSeen(Self.window) { await model.refresh() }
                try? await Task.sleep(for: .seconds(2))
            }
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("servers.list", ["projects": projects.count, "system": system.count])
#endif
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AOMSpace.x4) {
                AOMSection("Projects") {
                    if projects.isEmpty {
                        AOMInlineEmpty(symbol: "network", message: query.aomIsBlank ? "No project has a server running." : "No project fits.")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(AOMSpace.rowInset)
                    } else {
                        rows(projects)
                    }
                }
                if !system.isEmpty {
                    AOMSection("Apps and macOS", detail: "\(system.count)", accessory: {
                        // A search shows what it found, whatever this says.
                        if query.aomIsBlank {
                            Button(showsSystem ? "Hide" : "Show") { showsSystem.toggle() }
                                .controlSize(.small)
                                .accessibilityLabel(showsSystem ? "Hide Apps and macOS" : "Show Apps and macOS")
                        }
                    }) {
                        if showsSystem || !query.aomIsBlank { rows(system) } else {
                            Text("AirPlay, sharing and other apps that answer on a port.")
                                .aomText(AOMFont.callout, AOMColor.textGuide)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(AOMSpace.rowInset)
                        }
                    }
                }
            }
        }
        .scrollIndicators(.aomQuiet)
    }

    private func rows(_ servers: [LocalServer]) -> some View {
        VStack(spacing: 0) {
            ForEach(servers) { server in
                if server.id != servers.first?.id { AOMRowDivider() }
                LocalServerRow(server: server, ending: model.ending[server.id], model: model)
            }
        }
    }
}

struct LocalServerRow: View {
    let server: LocalServer
    let ending: LocalServersModel.Ending?
    let model: LocalServersModel
    @State private var isOpen = false

    private var ports: String { server.ports.map { String($0.port) }.joined(separator: ", ") }
    private var isOpenToNetwork: Bool { server.ports.contains(where: \.isOpenToNetwork) }

    private var place: String {
        guard let folder = server.folder else { return isOpenToNetwork ? "Non-loopback bind" : "Loopback or unknown bind" }
        return (folder as NSString).abbreviatingWithTildeInPath
    }

    var body: some View {
        HStack(spacing: AOMSpace.x3) {
            Text(ports)
                .font(AOMFont.boardValue).foregroundStyle(AOMColor.text)
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(width: 84, alignment: .leading)
                .help(server.ports.count == 1 ? "Port \(ports)" : "Ports \(ports)")
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                HStack(spacing: AOMSpace.x1) {
                    Text(server.name).aomText(AOMFont.headline, AOMColor.text).lineLimit(1).truncationMode(.middle)
                    if isOpenToNetwork {
                        Image(systemName: "wifi").aomText(AOMFont.caption, AOMColor.textSecondary)
                            .help("Non-loopback bind observed. Reachability has not been tested.")
                            .accessibilityLabel("Non-loopback bind observed; reachability unverified")
                    }
                }
                Text(place).aomText(AOMFont.callout, AOMColor.textGuide).lineLimit(1).truncationMode(.middle).help(server.folder ?? place)
            }
            Spacer(minLength: AOMSpace.x2)
            state
            if server.isDatabase {
                Button("Copy") { model.copyAddress(server.ports[0], of: server) }
                    .help("Copies \(server.address(server.ports[0].port))")
            } else {
                Button("Open") { model.open(server.ports[0]) }
                    .help("Opens \(server.address(server.ports[0].port)) in your browser")
            }
            if ending == .stayed {
                Button("Force Stop", role: .destructive) { model.forceStop(server) }
            } else {
                Button("Stop") { model.stop(server) }
                    .disabled(server.isProtected || ending == .asked)
                    .help(server.isProtected ? "Part of AOM or of macOS itself" : "Asks it to end and frees the port")
            }
            AOMActionsButton("Actions for \(server.name)", isOpen: $isOpen) { actions }
        }
        .controlSize(.small)
        .padding(.horizontal, AOMSpace.rowInset)
        .frame(minHeight: AOMSize.rowDetail + AOMSpace.x2)
        .contentShape(Rectangle())
        .aomActionMenu { actions }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(server.name), port \(ports), \(place)")
        .accessibilityActions { AOMSpokenActions { actions } }
    }

    @ViewBuilder private var state: some View {
        switch ending {
        case .asked: HStack(spacing: AOMSpace.x1) { ProgressView().controlSize(.mini); Text("Stopping…") }.aomText(AOMFont.callout, AOMColor.textGuide)
        case .stayed: Text("Still running").aomText(AOMFont.callout, AOMColor.warningText)
        case nil:
            // Told anew by the clock of the page, once a minute.
            TimelineView(.everyMinute) { context in
                Text(LocalServer.running(context.date.timeIntervalSince(server.startDate)))
                    .aomText(AOMFont.callout, AOMColor.textGuide).monospacedDigit().lineLimit(1).fixedSize()
                    .help("Running since \(server.startDate.aomStamp)")
            }
        }
    }

    private var actions: [AOMBarAction] {
        var list = server.ports.map { port in
            let what = server.isDatabase ? "Copy Address" : "Copy URL"
            return AOMBarAction.choice(server.ports.count == 1 ? what : "\(what) of \(port.port)", id: "url.\(port.port)", symbol: "link") { model.copyAddress(port, of: server) }
        }
        if server.ports.count > 1, !server.isDatabase {
            list += server.ports.dropFirst().map { port in .choice("Open \(port.port)", id: "open.\(port.port)", symbol: "safari") { model.open(port) } }
        }
        if let folder = server.folder {
            var opens = AOMDeveloperApps.actions(for: folder)
            if !opens.isEmpty { opens[0].startsGroup = true }
            list += opens
        }
        return list
    }
}

extension AOMFileToolsLauncher {
    static func localServers() {
        AOMToolWindows.shared.show(LocalServersView.window, title: "Local Servers", size: NSSize(width: 640, height: 480),
                                   minSize: NSSize(width: 520, height: 320), autosave: "AOMLocalServersWindow") {
            LocalServersView(model: .shared)
        }
    }
}
