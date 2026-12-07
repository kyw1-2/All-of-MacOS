import AOMCore
import AppKit
import SwiftUI

/// 7.25: Files › Tools › Remote & Sync — saved connections, a browser for
/// the remote side, uploads/downloads, and a previewed sync with a local
/// folder (ForkLift). Failed transfers are tried 3 times (1 s, 2 s, 4 s).
@MainActor
final class RemoteFilesModel: ObservableObject {
    static let shared = RemoteFilesModel()
    static let connectionsKey = "AOMRemoteConnections"
    static let baselineKey = "AOMRemoteSyncBaselines"

    @Published var connections: [RemoteConnection] = [] { didSet { saveConnections(); dropStalePlan() } }
    @Published var selected: RemoteConnection.ID? { didSet { dropStalePlan() } }
    @Published var path = "/" { didSet { dropStalePlan() } }
    @Published private(set) var items: [RemoteItem] = []
    @Published private(set) var busy: String?
    @Published var error: String?
    // Sync
    @Published var localFolder: URL? { didSet { dropStalePlan() } }
    @Published var direction: FileSyncPlanner.Direction = .twoWay { didSet { dropStalePlan() } }
    @Published var policy: FileSyncPlanner.ConflictPolicy = .newer { didSet { dropStalePlan() } }
    @Published private(set) var plan: FileSyncPlanner.Plan?
    /// 7.35 (P0-02): what the shown plan was made for; it runs only there.
    @Published private(set) var planContext: SyncContext?

    /// The connection (its settings, not just its id), both folders, the
    /// direction and the conflict policy a preview was made with.
    struct SyncContext: Equatable {
        var connection: RemoteConnection
        var remoteFolder: String
        var localFolder: URL
        var direction: FileSyncPlanner.Direction
        var policy: FileSyncPlanner.ConflictPolicy
        /// The two-way baseline's key, as before 7.35.
        var baselineKey: String { "\(connection.id.uuidString)|\(localFolder.path)|\(remoteFolder)" }
    }

    var currentContext: SyncContext? {
        guard let connection, let localFolder else { return nil }
        return SyncContext(connection: connection, remoteFolder: path, localFolder: localFolder, direction: direction, policy: policy)
    }

    /// A plan whose folders or options changed is gone, not re-aimed.
    private func dropStalePlan() {
        guard plan != nil, planContext != currentContext else { return }
        plan = nil
        planContext = nil
    }
    @Published private(set) var failures: [String] = []
    @Published private(set) var progress: (done: Int, total: Int) = (0, 0)

    private var localSnapshot: [String: FileSyncPlanner.Entry] = [:]
    private var remoteSnapshot: [String: FileSyncPlanner.Entry] = [:]

    private init() {
        connections = UserDefaults.standard.decoded([RemoteConnection].self, forKey: Self.connectionsKey) ?? []
    }

    var connection: RemoteConnection? { connections.first { $0.id == selected } }

    private func saveConnections() {
        UserDefaults.standard.setEncoded(connections, forKey: Self.connectionsKey)
    }

    func open(_ id: RemoteConnection.ID?) {
        selected = id
        plan = nil
        planContext = nil
        path = connection?.rootPath.isEmpty == false ? connection!.rootPath : "/"
        refresh()
    }

    private func client() throws -> RemoteClient {
        guard let connection else { throw RemoteError.badAddress }
        return try RemoteClients.make(connection)
    }

    private func work(_ label: String, _ body: @escaping () async throws -> Void) {
        busy = label
        error = nil
        Task {
            do { try await body() } catch { self.error = error.localizedDescription }
            self.busy = nil
        }
    }

    func compressAndShare(_ files: [URL]) {
        guard let connection, busy == nil, !files.isEmpty else { return }
        let folder = path
        work("Compressing and uploading…") {
            _ = await ShareUpload.compressFiles(files, to: connection, folder: folder)
            guard self.selected == connection.id, self.path == folder else { return }
            let items = try await RemoteClients.make(connection).list(folder)
            if self.selected == connection.id, self.path == folder { self.items = items }
        }
    }

    func refresh() {
        guard let connection else { items = []; return }
        let path = self.path
        work("Listing…") {
            let listed = try await RemoteClients.make(connection).list(path)
            // 7.35 (P0-02): a listing that comes back after the folder or the
            // connection changed belongs to neither; it is dropped.
            guard self.selected == connection.id, self.path == path else { return }
            self.items = listed.sorted { ($0.isFolder ? 0 : 1, $0.name.lowercased()) < ($1.isFolder ? 0 : 1, $1.name.lowercased()) }
        }
    }

    func enter(_ item: RemoteItem) {
        guard item.isFolder else { return }
        path = item.path
        refresh()
    }

    func up() {
        path = RemotePath.parent(path)
        refresh()
    }

    func upload() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls.filter { !$0.hasDirectoryPath }, folder = path
        work("Uploading \(urls.count)…") {
            let client = try self.client()
            for url in urls { try await Self.retrying { try await client.upload(url, to: RemotePath.join(folder, url.lastPathComponent)) } }
            self.refresh()
        }
    }

    func download(_ item: RemoteItem) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = item.name
        guard panel.runModal() == .OK, let url = panel.url else { return }
        work("Downloading…") {
            let client = try self.client()
            try await Self.retrying { try await client.download(item.path, to: url) }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    func delete(_ item: RemoteItem) {
        work("Deleting…") {
            try await self.client().delete(item.path)
            self.refresh()
        }
    }

    func newFolder(_ name: String) {
        let target = RemotePath.join(path, name)
        work("Creating…") {
            try await self.client().makeFolder(target)
            self.refresh()
        }
    }

    // MARK: Sync

    private func baselines(_ key: String) -> [String: FileSyncPlanner.Baseline] {
        guard let all = UserDefaults.standard.dictionary(forKey: Self.baselineKey) as? [String: Data],
              let data = all[key] else { return [:] }
        return (try? JSONDecoder().decode([String: FileSyncPlanner.Baseline].self, from: data)) ?? [:]
    }

    private func saveBaselines(_ baseline: [String: FileSyncPlanner.Baseline], key: String) {
        var all = UserDefaults.standard.dictionary(forKey: Self.baselineKey) as? [String: Data] ?? [:]
        all[key] = try? JSONEncoder().encode(baseline)
        UserDefaults.standard.set(all, forKey: Self.baselineKey)
    }

    func preview() {
        guard let context = currentContext else { return }
        work("Comparing…") {
            let local = await Task.detached { Self.scanLocal(context.localFolder) }.value
            let listing = try await RemoteClients.make(context.connection).listRecursively(context.remoteFolder)
            // 7.35 (P0-02): an answer for folders or options left since is dropped.
            guard self.currentContext == context else { return }
            let remote = listing.items.mapValues { FileSyncPlanner.Entry(size: $0.size, modified: $0.modified) }
            self.localSnapshot = local.entries
            self.remoteSnapshot = remote
            self.failures = []
            self.plan = FileSyncPlanner.plan(local: local.entries, remote: remote, baseline: self.baselines(context.baselineKey),
                                             direction: context.direction, policy: context.policy,
                                             localComplete: local.complete, remoteComplete: listing.complete)
            self.planContext = context
        }
    }

    func runSync() {
        guard let plan, let context = planContext else { return }
        // 7.35 (P0-02): a plan runs only on the connection, folders and
        // options it was previewed with.
        guard context == currentContext else {
            self.plan = nil
            planContext = nil
            error = "The folders or options changed after the preview. Compare again before syncing."
            return
        }
        progress = (0, plan.operations.count)
        work("Syncing…") {
            let client = try RemoteClients.make(context.connection)
            var failures: [String] = []
            var failed = Set<String>()
            for (index, operation) in plan.operations.enumerated() {
                let local = context.localFolder.appendingPathComponent(operation.path)
                let remote = RemotePath.join(context.remoteFolder, operation.path)
                do {
                    try await Self.retrying {
                        switch operation {
                        case .upload: try await client.upload(local, to: remote)
                        case .download: try await client.download(remote, to: local)
                        case .deleteRemote: try await client.delete(remote)
                        case .deleteLocal: try FileManager.default.trashItem(at: local, resultingItemURL: nil)
                        }
                    }
                } catch {
                    failures.append("\(operation.path): \(error.localizedDescription)")
                    failed.insert(operation.path)
                }
                self.progress = (index + 1, plan.operations.count)
            }
            self.failures = failures
            // The new baseline: what both sides hold now, for the paths that
            // synced (a failed one keeps its old entry, so the next preview
            // offers it again), and nothing new when a side was read in part.
            let local = await Task.detached { Self.scanLocal(context.localFolder) }.value
            let listing = try await client.listRecursively(context.remoteFolder)
            let remote = listing.items.mapValues { FileSyncPlanner.Entry(size: $0.size, modified: $0.modified) }
            let baseline = FileSyncPlanner.nextBaseline(old: self.baselines(context.baselineKey), local: local.entries, remote: remote,
                                                        failed: failed, complete: local.complete && listing.complete)
            self.saveBaselines(baseline, key: context.baselineKey)
            guard self.currentContext == context else { self.plan = nil; self.planContext = nil; return }
            self.plan = FileSyncPlanner.plan(local: local.entries, remote: remote, baseline: baseline,
                                             direction: context.direction, policy: context.policy,
                                             localComplete: local.complete, remoteComplete: listing.complete)
            self.planContext = context
            self.refresh()
        }
    }

    /// The local side of a sync (hidden files left out) and whether all of it
    /// was read (7.35, P0-01).
    nonisolated static func scanLocal(_ root: URL) -> (entries: [String: FileSyncPlanner.Entry], complete: Bool) {
        let scan = BackupEngine.scanReport(root)
        let entries = scan.entries.filter { !$0.key.hasPrefix(".") && !$0.key.contains("/.") && !$0.key.hasSuffix(".DS_Store") }
            .mapValues { FileSyncPlanner.Entry(size: $0.size, modified: $0.modified) }
        return (entries, scan.complete)
    }

    /// Three tries with 1 s and 2 s between them.
    static func retrying(_ body: () async throws -> Void) async throws {
        var attempt = 1
        while true {
            do { try await body(); return } catch {
                guard attempt < FileSyncPlanner.attempts else { throw error }
                try await Task.sleep(nanoseconds: UInt64(FileSyncPlanner.backoff(attempt: attempt) * 1_000_000_000))
                attempt += 1
            }
        }
    }
}

struct RemoteFilesView: View {
    @ObservedObject var model: RemoteFilesModel
    @State private var editing: RemoteConnection?
    @State private var editingSecret = ""
    @State private var newFolderName = ""
    @State private var askingFolder = false
    /// 7.40: a server has no Trash, so a delete asks first.
    @State private var pendingDelete: RemoteItem?

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 0) {
                List(selection: Binding(get: { model.selected }, set: { model.open($0) })) {
                    Section("Connections") {
                        ForEach(model.connections) { connection in
                            Label(connection.name, systemImage: connection.kind == .s3 ? "cloud" : "server.rack")
                                .tag(connection.id)
                                .contextMenu {
                                    Button("Edit…") { editingSecret = ""; editing = connection }
                                    Button("Remove", role: .destructive) {
                                        RemoteKeychain.setSecret(nil, for: connection.id, label: connection.name)
                                        model.connections.removeAll { $0.id == connection.id }
                                    }
                                }
                        }
                    }
                }
                Divider()
                Button { editingSecret = ""; editing = RemoteConnection(name: "New Connection", kind: .webdav, address: "https://") } label: {
                    Label("Add Connection", systemImage: "plus")
                }
                .buttonStyle(.borderless).padding(AOMSpace.x2)
            }
            .frame(minWidth: 180, idealWidth: 200, maxWidth: 260)

            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                if model.connection == nil {
                    AOMEmptyState("Choose a connection", systemImage: "externaldrive.connected.to.line.below",
                                  message: "WebDAV, S3 (and S3-compatible storage) and SFTP. SFTP uses your SSH keys.")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    browser
                    Divider()
                    syncPanel
                }
            }
            .padding(AOMSpace.x3)
            .frame(minWidth: 520)
        }
        .sheet(item: $editing) { connection in
            RemoteConnectionEditor(connection: connection, secret: $editingSecret) { saved in
                if let index = model.connections.firstIndex(where: { $0.id == saved.id }) { model.connections[index] = saved }
                else { model.connections.append(saved) }
                if !editingSecret.isEmpty { RemoteKeychain.setSecret(editingSecret, for: saved.id, label: "\(saved.name) (\(saved.kind.title))") }
                editing = nil
                model.open(saved.id)
            } cancel: { editing = nil }
        }
        .alert("New Folder", isPresented: $askingFolder) {
            TextField("Name", text: $newFolderName)
            Button("Create") { model.newFolder(newFolderName); newFolderName = "" }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog(pendingDelete.map { "Delete “\($0.name)” from the server?" } ?? "",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible, presenting: pendingDelete) { item in
            Button("Delete", role: .destructive) { model.delete(item) }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: { _ in
            Text("It's removed from the server, which has no Trash to restore it from.")
        }
    }

    private var browser: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack {
                Button { model.up() } label: { Image(systemName: "chevron.up") }.disabled(model.path == "/")
                    .accessibilityLabel("Enclosing folder")
                Text(model.path).font(AOMFont.callout.monospaced()).lineLimit(1).truncationMode(.head)
                Spacer()
                if let busy = model.busy { ProgressView().controlSize(.small); Text(busy).font(AOMFont.caption) }
                Button("Upload…") { model.upload() }
                Menu("Share") {
                    Button("Compress and Copy Link…") {
                        let panel = NSOpenPanel()
                        panel.allowedContentTypes = CompressionEngine.packageTypes
                        panel.allowsMultipleSelection = true
                        guard panel.runModal() == .OK else { return }
                        model.compressAndShare(panel.urls)
                    }
                }
                .disabled(model.busy != nil)
                Button { askingFolder = true } label: { Image(systemName: "folder.badge.plus") }.accessibilityLabel("New folder")
                Button { model.refresh() } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("Refresh")
            }
            Text("Drop images, PDFs or short videos to compress and copy links")
                .font(AOMFont.caption).foregroundStyle(AOMColor.textSecondary)
                .padding(8)
                .frame(maxWidth: .infinity)
                .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .dropDestination(for: URL.self) { files, _ in
                    let local = files.filter(\.isFileURL)
                    guard model.busy == nil, !local.isEmpty else { return false }
                    model.compressAndShare(local)
                    return true
                }
            if let error = model.error {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(AOMFont.callout).foregroundStyle(AOMColor.dangerText)
            }
            List(model.items) { item in
                HStack {
                    Image(systemName: item.isFolder ? "folder.fill" : "doc").foregroundStyle(item.isFolder ? AOMColor.accent : AOMColor.textSecondary)
                    Text(item.name).lineLimit(1)
                    Spacer()
                    if !item.isFolder {
                        Text(ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file)).font(AOMFont.caption).monospacedDigit()
                    }
                    if let modified = item.modified {
                        Text(modified.formatted(date: .abbreviated, time: .shortened)).font(AOMFont.caption).foregroundStyle(AOMColor.textSecondary)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { item.isFolder ? model.enter(item) : model.download(item) }
                .accessibilityAction(named: item.isFolder ? "Open" : "Download") { item.isFolder ? model.enter(item) : model.download(item) }
                .contextMenu {
                    if item.isFolder { Button("Open") { model.enter(item) } } else { Button("Download…") { model.download(item) } }
                    Button("Delete…", role: .destructive) { pendingDelete = item }
                }
            }
            .frame(minHeight: 200)
        }
    }

    private var syncPanel: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack {
                Text("Sync this folder with").font(AOMFont.headline)
                Text(model.localFolder.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? "a local folder")
                    .foregroundStyle(AOMColor.textSecondary).lineLimit(1).truncationMode(.middle)
                Button("Choose…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true; panel.canChooseFiles = false
                    if panel.runModal() == .OK { model.localFolder = panel.url }
                }
            }
            HStack {
                Picker("Direction", selection: $model.direction) { ForEach(FileSyncPlanner.Direction.allCases) { Text($0.title).tag($0) } }
                Picker("Conflicts", selection: $model.policy) { ForEach(FileSyncPlanner.ConflictPolicy.allCases) { Text($0.title).tag($0) } }
                    .disabled(model.direction != .twoWay)
            }
            HStack {
                Button("Preview") { model.preview() }.disabled(model.localFolder == nil || model.busy != nil)
                if let plan = model.plan {
                    Text(plan.summary).font(AOMFont.callout).monospacedDigit()
                    Spacer()
                    Button("Sync \(plan.operations.count)") { model.runSync() }
                        .aomPrimaryButton().disabled(plan.operations.isEmpty || model.busy != nil)
                }
            }
            if model.busy == "Syncing…" {
                ProgressView(value: Double(model.progress.done), total: Double(max(model.progress.total, 1)))
            }
            if let plan = model.plan, !plan.conflicts.isEmpty {
                Text("Conflicts left alone: " + plan.conflicts.prefix(5).joined(separator: ", ") + (plan.conflicts.count > 5 ? " …" : ""))
                    .font(AOMFont.caption).foregroundStyle(AOMColor.warningText)
            }
            if !model.failures.isEmpty {
                Text("Failed after 3 tries: " + model.failures.prefix(4).joined(separator: "; "))
                    .font(AOMFont.caption).foregroundStyle(AOMColor.dangerText).lineLimit(4)
            }
            AOMFootnote("Two-way repeats deletions; local ones go to the Trash", detail: "Two-way remembers the last sync, so a file deleted on one side is deleted on the other; local deletions go to the Trash.")
                .font(AOMFont.caption).foregroundStyle(AOMColor.textSecondary)
        }
    }
}

private struct RemoteConnectionEditor: View {
    @State var connection: RemoteConnection
    @Binding var secret: String
    let save: (RemoteConnection) -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            Text("Connection").font(AOMFont.headline)
            Form {
                TextField("Name", text: $connection.name)
                Picker("Kind", selection: $connection.kind) { ForEach(RemoteConnection.Kind.allCases) { Text($0.title).tag($0) } }
                switch connection.kind {
                case .webdav:
                    TextField("URL", text: $connection.address, prompt: Text("https://dav.example.com/remote.php/dav/files/me"))
                    TextField("User", text: $connection.user)
                    SecureField("Password (saved in the Keychain)", text: $secret)
                case .s3:
                    TextField("Endpoint", text: $connection.address, prompt: Text("empty = AWS, or https://… for S3-compatible"))
                    TextField("Region", text: $connection.region, prompt: Text("us-east-1"))
                    TextField("Bucket", text: $connection.bucket)
                    TextField("Access key ID", text: $connection.user)
                    SecureField("Secret access key (saved in the Keychain)", text: $secret)
                case .sftp:
                    TextField("Host", text: $connection.address, prompt: Text("user@host or a ~/.ssh/config name"))
                    TextField("Port", value: $connection.port, format: .number, prompt: Text("22"))
                    AOMFootnote("SFTP uses your SSH keys or ssh-agent", detail: "SFTP signs in with your SSH keys or ssh-agent; it can't use a password.")
                        .font(AOMFont.caption).foregroundStyle(AOMColor.textSecondary)
                }
                TextField("Start in", text: $connection.rootPath)
                TextField("Public HTTPS base for this folder", text: Binding(
                    get: { connection.publicBaseURL ?? "" }, set: { connection.publicBaseURL = $0.isEmpty ? nil : $0 }))
                if connection.kind == .s3 {
                    Picker("Signed link lifetime", selection: Binding(
                        get: { connection.signedLinkDays ?? 0 }, set: { connection.signedLinkDays = $0 == 0 ? nil : $0 })) {
                        Text("Public link").tag(0)
                        ForEach([1, 3, 7], id: \.self) { Text("\($0) day\($0 == 1 ? "" : "s")").tag($0) }
                    }
                }
            }
            HStack {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Save") { save(connection) }.keyboardShortcut(.defaultAction).disabled(connection.name.isEmpty)
            }
        }
        .padding(AOMSpace.x5)
        .frame(width: 480)
    }
}
