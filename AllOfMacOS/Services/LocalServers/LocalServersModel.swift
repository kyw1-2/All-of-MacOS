import AOMCore
import AppKit

/// 9.4 (Local Servers): the programs that answer on this Mac. Read while its
/// window is open and seen; nothing runs otherwise.
@MainActor
final class LocalServersModel: ObservableObject {
    static let shared = LocalServersModel()

    enum Ending: Equatable {
        case asked
        /// Still there after it was asked to end.
        case stayed
    }

    @Published private(set) var servers: [LocalServer]
    @Published private(set) var ending: [String: Ending] = [:]
    @Published private(set) var hasRead = false
    @Published private(set) var lastRead: Date?

    private struct Scan {
        let number: Int
        let revision: Int
        let work: Task<[LocalServer], Never>
    }
    private var reading: Scan?
    private var number = 0, revision = 0
    private var delivered: (number: Int, revision: Int)?

    init(_ servers: [LocalServer] = []) { self.servers = servers; hasRead = !servers.isEmpty }

    var projects: [LocalServer] { servers.filter { !$0.isSystem } }
    var system: [LocalServer] { servers.filter(\.isSystem) }

    func refresh(afterChange: Bool = false) async {
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests else { return }
        await refresh(afterChange: afterChange, scan: {
            let apps = PaletteProcesses.runningApps()
            return await Task.detached(priority: .userInitiated) { Self.read(apps: apps) }.value
        })
    }

    /// A visible window shares a scan with other readers. After a process changes,
    /// a scan which already started isn't an answer: wait for one fresh pass,
    /// coalescing any number of changes made before it starts.
    func refresh(afterChange: Bool, scan: @escaping @MainActor () async -> [LocalServer]) async {
        guard !Task.isCancelled else { return }
        if afterChange { revision += 1 }
        let wanted = reading?.number ?? (number + 1)
        while !Task.isCancelled {
            if let delivered, delivered.number >= wanted, delivered.revision == revision { return }
            let pass: Scan
            if let reading { pass = reading } else {
                number += 1
                pass = Scan(number: number, revision: revision, work: Task { await scan() })
                reading = pass
            }
            let rows = await pass.work.value
            if reading?.number == pass.number { reading = nil }
            guard !Task.isCancelled else { return }
            guard pass.revision == revision, pass.number == number else { continue }
            if delivered?.number != pass.number {
                delivered = (pass.number, revision)
                take(rows)
            }
            return
        }
    }

    func take(_ found: [LocalServer]) {
        if found != servers { servers = found }
        let ids = Set(found.map(\.id))
        if ending.keys.contains(where: { !ids.contains($0) }) { ending = ending.filter { ids.contains($0.key) } }
        if !hasRead { hasRead = true }
        lastRead = Date()
    }

    /// The person's own processes that listen, projects first, by port.
    nonisolated static func read(apps: [pid_t: PaletteProcesses.AppInfo]) -> [LocalServer] {
        let user = getuid()
        return PaletteProcesses.allPIDs().compactMap { pid -> LocalServer? in
            guard pid > 1, let process = PaletteProcesses.bsd(pid), process.uid == user, !process.zombie else { return nil }
            let endpoints = ListeningSockets.endpoints(of: pid)
            let ports = ListeningSockets.ports(from: endpoints)
            guard !ports.isEmpty, PaletteProcesses.bsd(pid)?.started == process.started else { return nil }
            let path = PaletteProcesses.path(pid)
            let app = apps[pid]
            let program = path.map { ($0 as NSString).lastPathComponent } ?? process.name
            let isSystem = LocalServer.isSystem(path: path)
            let name = app?.name ?? (isSystem ? PaletteProcesses.outerApp(of: path) : nil)
                ?? LocalServer.name(program: program, arguments: LocalServer.arguments(of: pid))
            let folder = isSystem ? nil : AgentProcessPeek.workingFolder(pid).map { LocalServer.project(of: $0) }
            guard PaletteProcesses.bsd(pid)?.started == process.started else { return nil }
            return LocalServer(pid: pid, started: process.started, name: name, ports: ports,
                               folder: folder, isSystem: isSystem,
                               isProtected: PaletteProcesses.isProtected(pid: pid, name: process.name, path: path, bundleID: app?.bundleID), endpoints: endpoints)
        }.sorted { ($0.isSystem ? 1 : 0, $0.ports[0].port, $0.pid) < ($1.isSystem ? 1 : 0, $1.ports[0].port, $1.pid) }
    }

    // MARK: Actions

    func open(_ port: ListeningPort) { NSWorkspace.shared.open(LocalServer.url(port.port)) }

    func copyAddress(_ port: ListeningPort, of server: LocalServer) {
        let address = server.address(port.port)
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setString(address, forType: .string) else { return }
        GestureHUD.shared.show(title: server.isDatabase ? "Address Copied" : "URL Copied", detail: address)
    }

    /// 9.5.9: as exact as Stop; two "node"s asked the same question.
    static func forceQuestion(_ server: LocalServer) -> (title: String, message: String) {
        ("Force \(server.name)\(server.project.map { " of \($0)" } ?? "") to Stop?",
         "\(place(server)) (process \(server.pid)). It didn't end when it was asked to. Forced, it can't save or tidy up first.")
    }

    /// "It answers on port 3000 in ~/work/site".
    private static func place(_ server: LocalServer) -> String {
        let port = server.ports.count == 1 ? "port \(server.ports[0].port)" : "ports " + server.ports.map { String($0.port) }.joined(separator: ", ")
        let place = server.folder.map { " in \(($0 as NSString).abbreviatingWithTildeInPath)" } ?? ""
        return "It answers on \(port)\(place)"
    }

    static func question(_ server: LocalServer) -> (title: String, message: String) {
        ("Stop \(server.name)\(server.project.map { " of \($0)" } ?? "")?",
                "\(place(server)). It is asked to end, as with ⌃C in its terminal; the port is free after that.")
    }

    func stop(_ server: LocalServer) {
        let question = Self.question(server)
        guard AOMDelete.ask(.several, question.title, question.message, button: "Stop") else { return }
        end(server, with: SIGTERM)
    }

    /// For one that stayed: ended at once, without a chance to tidy up.
    func forceStop(_ server: LocalServer) {
        let question = Self.forceQuestion(server)
        guard AOMDelete.ask(.forGood, question.title, question.message, button: "Force Stop") else { return }
        end(server, with: SIGKILL)
    }

    /// Only the program that was listed: its start time is checked right
    /// before the signal, so a new one with its number is left alone.
    @discardableResult
    func end(_ server: LocalServer, with signal: Int32) -> Bool {
        guard !server.isProtected, PaletteProcesses.bsd(server.pid)?.started == server.started else {
            Task { await refresh(afterChange: true) }
            return false
        }
        guard kill(server.pid, signal) == 0 else {
            GestureHUD.shared.show(title: "Not Stopped", detail: "macOS didn't let AOM end \(server.name).", icon: "xmark.octagon")
            return false
        }
        ending[server.id] = .asked
        Task { [weak self] in
            for _ in 0..<15 {
                try? await Task.sleep(for: .milliseconds(200))
                if PaletteProcesses.bsd(server.pid).map({ $0.started != server.started || $0.zombie }) ?? true { break }
            }
            await self?.refresh(afterChange: true)
            if let self, self.servers.contains(where: { $0.id == server.id }) { self.ending[server.id] = .stayed }
        }
        return true
    }
}
