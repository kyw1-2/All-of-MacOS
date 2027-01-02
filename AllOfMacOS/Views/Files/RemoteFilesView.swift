import AOMCore
import AppKit
import SwiftUI

/// An editor can outlive its row. Keep the original immutable and distinguish
/// a new connection from an edit even if that row has since disappeared.
private struct RemoteConnectionEdit: Identifiable {
    let original: RemoteConnection?
    let id = UUID()
}

struct RemoteFilesView: View {
    @ObservedObject var model: RemoteFilesModel
    @State private var editing: RemoteConnectionEdit?
    @State private var removing: RemoteConnection?
    @State private var connectionNotice: String?
    @AppStorage(ShareUpload.captureDestinationKey) private var uploadChoice = ""

    private func save(original: RemoteConnection?, draft: RemoteConnection?, secret: String = "") throws {
        let disabled = try model.commit(original: original, draft: draft, secret: secret)
        connectionNotice = disabled ? "Screenshot uploads are off. Choose a destination again in Capture settings." : nil
    }

    @State private var newFolderName = ""
    @State private var newFolderLocation: RemoteFilesModel.Location?
    /// 7.40: a server has no Trash, so a delete asks first. 7.40.1: the
    /// question holds the server and folder it was asked on.
    @State private var pendingDelete: RemoteFilesModel.PinnedItem?
    /// The row the arrow keys are on.
    @State private var chosen: RemoteItem.ID?

    private func open(_ item: RemoteItem) { item.isFolder ? model.enter(item) : model.download(item) }

    var body: some View {
        VStack(spacing: 0) {
            panes
            // 9.3 (U1): each transfer, comparison and sync, on whichever server.
            AOMJobRows(tasks: model.tasks) { model.close($0) }
        }
        .onAppear {
            model.tidy()
            // 9.3.1: the list was the one from when the window was closed.
            if model.listedLocation != nil { model.refresh(quietly: true) }
        }
        .onDisappear { model.windowClosed() }
        .aomSheet(item: $editing) { edit in
            RemoteConnectionEditor(connection: edit.original ?? RemoteConnection(name: "New Connection", kind: .webdav, address: "https://"),
                                   original: edit.original) { draft, secret in
                try save(original: edit.original, draft: draft, secret: secret)
                editing = nil
            } cancel: { editing = nil }
        }
        .alert(item: $removing) { original in
            Alert(title: Text("Remove “\(original.name)”?"),
                  message: Text("This removes the saved connection and its Keychain entry. Server files stay in place."),
                  primaryButton: .destructive(Text("Remove")) {
                      do { try save(original: original, draft: nil) }
                      catch { connectionNotice = error.localizedDescription }
                  }, secondaryButton: .cancel())
        }
        .alert("New Folder", isPresented: Binding(get: { newFolderLocation != nil },
                                                  set: { if !$0 { newFolderLocation = nil } }),
               presenting: newFolderLocation) { location in
            TextField("Name", text: $newFolderName)
            Button("Create") { model.newFolder(newFolderName, at: location) }
            Button("Cancel", role: .cancel) {}
        } message: { location in
            Text("\(location.connection.name) · \(location.folder)")
        }
        .confirmationDialog(pendingDelete.map { "Delete “\($0.item.name)” from \($0.location.connection.name)?" } ?? "",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible, presenting: pendingDelete) { pinned in
            Button("Delete", role: .destructive) { model.delete(pinned); pendingDelete = nil }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: { pinned in
            // WebDAV takes what is in a folder along; the others only an empty one.
            Text(pinned.item.isFolder && pinned.location.connection.kind == .webdav
                 ? "\(pinned.item.path) and everything in it are removed from the server, which has no Trash to restore them from."
                 : "\(pinned.item.path) is removed from the server, which has no Trash to restore it from.")
        }
        // 7.40.1: a question about a row that is no longer listed here (another
        // server or folder, a refresh without it) is withdrawn, not answered.
        .onChange(of: model.location) { _, _ in pendingDelete = nil }
        .onChange(of: uploadChoice) { _, choice in
            if !choice.isEmpty { connectionNotice = nil }
        }
        .onChange(of: model.items) { _, items in
            if let pending = pendingDelete, !items.contains(pending.item) { pendingDelete = nil }
        }
    }

    private var panes: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 0) {
                List(selection: Binding(get: { model.selected }, after: { model.open($0) })) {
                    Section("Connections") {
                        ForEach(model.connections) { connection in
                            Label(connection.name, systemImage: connection.kind == .s3 ? "cloud" : "server.rack")
                                .tag(connection.id)
                                .contextMenu {
                                    Button("Edit…") { editing = RemoteConnectionEdit(original: connection) }
                                    Button("Remove…", role: .destructive) { removing = connection }
                                }
                        }
                    }
                }
                Divider()
                if let connectionNotice {
                    Text(connectionNotice).font(AOMFont.callout).foregroundStyle(AOMColor.warningText)
                        .fixedSize(horizontal: false, vertical: true).padding(AOMSpace.x2)
                }
                Button { editing = RemoteConnectionEdit(original: nil) } label: {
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
    }

    private var browser: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack {
                Button { model.up() } label: { Image(systemName: "chevron.up") }.disabled(model.path == "/")
                    .help("Enclosing folder")
                    .accessibilityLabel("Enclosing folder")
                Text(model.path).font(AOMFont.callout.monospaced()).lineLimit(1).truncationMode(.head).help(model.path)
                Spacer()
                if let busy = model.busy { ProgressView().controlSize(.small); Text(busy).font(AOMFont.caption) }
                Button("Upload…") { model.upload() }
                Menu("Share") {
                    Button("Compress and Copy Link…") {
                        let panel = AOMFilePicker.open(multiple: true, types: CompressionEngine.packageTypes)
                        guard AOMOverlayActivation.runModal(panel) == .OK else { return }
                        model.compressAndShare(panel.urls)
                    }
                }
                Button {
                    newFolderName = ""
                    newFolderLocation = model.location
                } label: { Image(systemName: "folder.badge.plus") }
                .help("New folder")
                .accessibilityLabel("New folder")
                Button { model.refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .help("Refresh")
                    .accessibilityLabel("Refresh")
            }
            Text("Drop images, PDFs or short videos to compress and copy links")
                .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                .padding(8)
                .frame(maxWidth: .infinity)
                .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
                .dropDestination(for: URL.self) { files, _ in
                    let local = files.filter(\.isFileURL)
                    guard !local.isEmpty else { return false }
                    model.compressAndShare(local)
                    return true
                }
            if let error = model.error {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(AOMFont.callout).foregroundStyle(AOMColor.dangerText)
            }
            if model.listingIncomplete {
                Label("Some server entries could not be verified. Refresh before relying on this list.", systemImage: "exclamationmark.triangle.fill")
                    .font(AOMFont.callout).foregroundStyle(AOMColor.warningText)
            }
            VStack(spacing: 0) {
                AOMSortHeader($model.sort, [.init(column: .name, title: AOMFileColumn.name.title, fills: true),
                                            .init(column: .size, title: AOMFileColumn.size.title, width: Self.sizeWidth),
                                            .init(column: .modified, title: AOMFileColumn.modified.title, width: Self.dateWidth)])
                    .padding(.horizontal, AOMSpace.x4)
                List(model.shownItems, selection: $chosen) { item in
                    HStack(spacing: AOMSpace.x3) {
                        Image(systemName: item.isFolder ? "folder.fill" : "doc").foregroundStyle(item.isFolder ? AOMColor.accent : AOMColor.textSecondary)
                        Text(item.name).lineLimit(1).truncationMode(.middle).help(item.name)
                        Spacer(minLength: 0)
                        Text(item.isFolder ? "" : ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))
                            .font(AOMFont.caption).monospacedDigit().lineLimit(1)
                            .frame(width: Self.sizeWidth, alignment: .trailing)
                        Text(item.modified?.aomStamp ?? "")
                            .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide).lineLimit(1)
                            .frame(width: Self.dateWidth, alignment: .trailing)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { open(item) }
                    .accessibilityAction(named: item.isFolder ? "Open" : "Download") { open(item) }
                    .contextMenu {
                        if item.isFolder { Button("Open") { model.enter(item) } } else { Button("Download…") { model.download(item) } }
                        Button("Delete…", role: .destructive) { pendingDelete = model.pin(item) }
                            .disabled(model.pin(item) == nil)
                    }
                }
                .frame(minHeight: 200)
                // 9.3.1: as a double-click; there was no way in without a pointer.
                .onKeyPress(.return, phases: .down) { press in
                    guard press.modifiers.isDisjoint(with: [.command, .control, .option, .shift]),
                          let item = model.shownItems.first(where: { $0.id == chosen }) else { return .ignored }
                    open(item)
                    return .handled
                }
                .overlay {
                    if model.listedLocation != nil, model.shownItems.isEmpty {
                        Text(model.listingIncomplete ? "No entries could be verified" : "This folder is empty").aomText(AOMFont.callout, AOMColor.textGuide)
                    }
                }
            }
        }
    }

    private static let sizeWidth: CGFloat = 72
    private static let dateWidth: CGFloat = 152

    private var syncPanel: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack {
                Text("Sync this folder with").font(AOMFont.headline)
                Text(model.localFolder.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? "a local folder")
                    .foregroundStyle(AOMColor.textGuide).lineLimit(1).truncationMode(.middle)
                Button("Choose…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true; panel.canChooseFiles = false
                    if AOMOverlayActivation.runModal(panel) == .OK { model.localFolder = panel.url }
                }
            }
            HStack {
                AOMPopUp("Direction", selection: $model.direction) { ForEach(FileSyncPlanner.Direction.allCases) { Text($0.title).tag($0) } }
                AOMPopUp("Conflicts", selection: $model.policy) { ForEach(FileSyncPlanner.ConflictPolicy.allCases) { Text($0.title).tag($0) } }
                    .disabled(model.direction != .twoWay)
            }
            HStack {
                Button("Preview") { model.preview() }.disabled(!model.canPreview)
                    .help(model.localFolder == nil ? "Choose a local folder first"
                          : model.canPreview ? "Compares the two folders; nothing is moved yet" : "The two folders are being read or synced")
                if let plan = model.review?.plan {
                    Text(plan.summary).font(AOMFont.callout).monospacedDigit()
                    Spacer()
                    Button("Sync \(plan.operations.count)") { model.runSync() }
                        .aomPrimaryButton().disabled(plan.operations.isEmpty || model.syncing != nil)
                        .help(model.syncing.map { "\($0.names) is synced first." } ?? (plan.operations.isEmpty ? "There is nothing to sync" : "Does what the preview says"))
                }
            }
            if let skipped = model.review?.skipped, !skipped.isEmpty {
                Text("Skipped: " + skipped.joined(separator: "; "))
                    .font(AOMFont.caption).foregroundStyle(AOMColor.warningText)
            }
            if let plan = model.review?.plan, !plan.conflicts.isEmpty {
                Text("Conflicts left alone: " + plan.conflicts.prefix(5).joined(separator: ", ") + (plan.conflicts.count > 5 ? " …" : ""))
                    .font(AOMFont.caption).foregroundStyle(AOMColor.warningText)
            }
            if let first = model.recoveryFolders.first {
                if model.recoveryFolders.count == 1 {
                    Button("Open Recovery Folder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: first.path) }
                } else {
                    Menu("Open Recovery Folders") {
                        ForEach(model.recoveryFolders.indices, id: \.self) { index in
                            Button("Recovery Folder \(index + 1)") {
                                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: model.recoveryFolders[index].path)
                            }
                        }
                    }
                }
            }
            AOMFootnote("Two-way repeats deletions; local ones go to the Trash", detail: "Two-way remembers the last sync, so a file deleted on one side is deleted on the other. To undo a local sync deletion, drag the file from the Trash to its original sync folder.")
                .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
        }
    }
}

private struct RemoteConnectionEditor: View {
    @State var connection: RemoteConnection
    let original: RemoteConnection?
    let save: (RemoteConnection, String) throws -> Void
    let cancel: () -> Void
    @State private var secret = ""
    @State private var enteredFor: RemoteCredentialScope?
    @State private var problem: String?

    private var scope: RemoteCredentialScope { RemoteCredentialScope(connection) }
    @AppStorage(ShareUpload.captureDestinationKey) private var uploadChoice = ""
    private var resetsUpload: Bool {
        guard let original, uploadChoice == original.id.uuidString else { return false }
        return RemoteUploadScope(original) != RemoteUploadScope(connection)
    }
    private var changed: Bool { original.map { RemoteCredentialScope($0) != scope } ?? false }
    private var input: Binding<String> {
        let target = scope
        return Binding(get: { enteredFor == target ? secret : "" }, set: { value in
            enteredFor = target
            secret = value
            problem = nil
        })
    }

    private enum Field { case name, secret }
    @FocusState private var field: Field?
    private var missing: [AOMSaveButton.Missing] {
        (connection.name.aomIsBlank ? [.init(message: "Give the connection a name.") { field = .name }] : [])
            + (changed && scope.needsSecret && input.wrappedValue.isEmpty
               ? [.init(message: "Enter the \(connection.kind == .s3 ? "secret access key" : "password").") { field = .secret }] : [])
    }

    private func clearInput() {
        secret = ""
        enteredFor = nil
    }

    private func submit() {
        do {
            try save(connection, input.wrappedValue)
            clearInput()
        } catch {
            clearInput()
            problem = error.localizedDescription
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            Text("Connection").font(AOMFont.headline)
            Form {
                TextField("Name", text: $connection.name).focused($field, equals: .name)
                Picker("Kind", selection: $connection.kind) { ForEach(RemoteConnection.Kind.allCases) { Text($0.title).tag($0) } }
                switch connection.kind {
                case .webdav:
                    TextField("URL", text: $connection.address, prompt: Text("https://dav.example.com/remote.php/dav/files/me"))
                    TextField("User", text: $connection.user)
                    SecureField("Password (saved in the Keychain)", text: input).focused($field, equals: .secret)
                        .disabled(connection.user.isEmpty)
                case .s3:
                    TextField("Endpoint", text: $connection.address, prompt: Text("empty = AWS, or https://… for S3-compatible"))
                    TextField("Region", text: $connection.region, prompt: Text("us-east-1"))
                    TextField("Bucket", text: $connection.bucket)
                    TextField("Access key ID", text: $connection.user)
                    SecureField("Secret access key (saved in the Keychain)", text: input).focused($field, equals: .secret)
                case .sftp:
                    TextField("Host", text: $connection.address, prompt: Text("user@host or a ~/.ssh/config name"))
                    TextField("Port", value: $connection.port, format: .number, prompt: Text("22"))
                    AOMFootnote("SFTP uses your SSH keys or ssh-agent", detail: "SFTP signs in with your SSH keys or ssh-agent; it can't use a password.")
                        .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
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
            if let problem {
                AOMNotice(.error, "Connection not saved", detail: problem) { Button("Try Again", action: submit) }
            } else if changed || resetsUpload {
                AOMNotice(info: "New connection target",
                          detail: (changed && scope.needsSecret ? "Enter the new credential. " : "")
                          + (resetsUpload ? "Screenshot uploads will turn off until you choose a destination again."
                             : "The previous credential won’t be used."))
            } else if original != nil, scope.needsSecret {
                Text("Leave the secure field empty to keep the saved credential.")
                    .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            }
            HStack {
                Spacer()
                Button("Cancel") { clearInput(); cancel() }.keyboardShortcut(.cancelAction)
                AOMSaveButton(missing: missing, save: submit)
            }
        }
        .padding(AOMSpace.x5)
        .frame(width: 480)
        .onChange(of: scope) { _, _ in clearInput(); problem = nil }
        .onDisappear { clearInput() }
    }
}
