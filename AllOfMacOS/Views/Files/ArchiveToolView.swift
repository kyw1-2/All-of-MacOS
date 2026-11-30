import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 7.29 (DeepSeek R4): open 7z, RAR, tar and password-protected ZIP
/// archives, or make ZIP (with a password), 7z or tar.xz.
@MainActor
final class ArchiveToolModel: ObservableObject {
    @Published var archive: URL?
    @Published var entries: [AOMArchive.Entry] = []
    @Published var selection = Set<String>()
    @Published var password = ""
    @Published var needsPassword = false
    @Published var busy = false
    @Published var message: String?
    // Create
    @Published var sources: [URL] = []
    @Published var format: AOMArchive.Format = .zip
    @Published var newPassword = ""
    /// A fresh flag per operation (a set flag stays set).
    private var cancel = AOMCancelFlag()

    func open(_ url: URL) {
        archive = url
        entries = []
        selection = []
        needsPassword = false
        message = nil
        load()
    }

    func load() {
        guard let archive else { return }
        busy = true
        let password = self.password
        Task.detached(priority: .userInitiated) {
            let result = Result { try AOMArchive.listing(archive, passphrase: password) }
            await MainActor.run {
                self.busy = false
                switch result {
                case .success(let listing):
                    let entries = listing.entries
                    self.entries = entries
                    self.needsPassword = entries.contains(where: \.encrypted) && password.isEmpty
                    let files = entries.filter { !$0.isDirectory }.count
                    self.message = listing.truncated
                        ? "Showing the first \(entries.count.formatted()) entries (\(files.formatted()) files); Extract All still unpacks every one."
                        : "\(files) files"
                case .failure(let error):
                    self.needsPassword = (error as? AOMArchive.Failure) == .needsPassword
                    self.message = error.localizedDescription
                }
            }
        }
    }

    func extract(selectedOnly: Bool) {
        guard let archive else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Extract Here"
        panel.directoryURL = archive.deletingLastPathComponent()
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        busy = true
        message = "Extracting…"
        cancel = AOMCancelFlag()
        let only = selectedOnly && !selection.isEmpty ? selection : nil
        let password = self.password.isEmpty ? nil : self.password
        let cancel = self.cancel
        Task.detached(priority: .userInitiated) {
            let result = Result { try AOMArchive.extract(archive, to: folder, passphrase: password, only: only, isCancelled: { cancel.isSet }) }
            await MainActor.run {
                self.busy = false
                switch result {
                case .success(let done):
                    self.message = "Extracted \(done.written.count) files" + (done.skipped.isEmpty ? "." : "; left out \(done.skipped.count): \(done.skipped.prefix(3).joined(separator: ", "))")
                    if let first = done.written.first { NSWorkspace.shared.activateFileViewerSelecting([first]) }
                case .failure(let error):
                    self.needsPassword = (error as? AOMArchive.Failure) == .needsPassword
                    self.message = error.localizedDescription
                }
            }
        }
    }

    func create() {
        guard !sources.isEmpty else { return }
        let panel = NSSavePanel()
        let base = sources.count == 1 ? sources[0].deletingPathExtension().lastPathComponent : "Archive"
        panel.nameFieldStringValue = base + "." + format.pathExtension
        panel.directoryURL = sources[0].deletingLastPathComponent()
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        busy = true
        message = "Making \(format.title)…"
        cancel = AOMCancelFlag()
        let sources = self.sources, format = self.format
        let password = newPassword.isEmpty ? nil : newPassword
        let cancel = self.cancel
        Task.detached(priority: .userInitiated) {
            let result = Result { try AOMArchive.create(sources, format: format, passphrase: password, to: destination, isCancelled: { cancel.isSet }) }
            await MainActor.run {
                self.busy = false
                switch result {
                case .success: self.message = "Made \(destination.lastPathComponent)."; NSWorkspace.shared.activateFileViewerSelecting([destination])
                case .failure(let error): self.message = error.localizedDescription
                }
            }
        }
    }

    func stop() { cancel.set() }
}

struct ArchiveToolView: View {
    @ObservedObject var model: ArchiveToolModel
    @State private var tab = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("", selection: $tab) {
                Text("Open").tag(0)
                Text("Create").tag(1)
            }
            .aomSegmented()
            .labelsHidden()
            if tab == 0 { openPane } else { createPane }
            HStack {
                if model.busy { ProgressView().controlSize(.small); Button("Stop") { model.stop() } }
                if let message = model.message { Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            }
        }
        .padding(16)
        .frame(minWidth: 520, minHeight: 420, alignment: .topLeading)
    }

    private var openPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button("Choose Archive…") {
                    let panel = NSOpenPanel()
                    panel.allowsMultipleSelection = false
                    if panel.runModal() == .OK, let url = panel.url { model.open(url) }
                }
                if let archive = model.archive { Text(archive.lastPathComponent).lineLimit(1).truncationMode(.middle) }
            }
            if model.needsPassword || !model.password.isEmpty {
                HStack {
                    SecureField("Password", text: $model.password).textFieldStyle(.roundedBorder).frame(maxWidth: 240)
                    Button("Use Password") { model.load() }
                }
            }
            List(model.entries, selection: $model.selection) { entry in
                HStack {
                    Image(systemName: entry.isDirectory ? "folder" : (entry.encrypted ? "lock.doc" : "doc"))
                        .foregroundStyle(.secondary)
                    Text(entry.path).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if !entry.isDirectory { Text(ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file)).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                }
            }
            .listStyle(.inset)
            HStack {
                Button("Extract All…") { model.extract(selectedOnly: false) }.disabled(model.archive == nil || model.busy)
                Button("Extract Selected…") { model.extract(selectedOnly: true) }.disabled(model.selection.isEmpty || model.busy)
                Spacer()
                Text("Links and paths that would leave the folder aren't extracted.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var createPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button("Add Files or Folders…") {
                    let panel = NSOpenPanel()
                    panel.allowsMultipleSelection = true
                    panel.canChooseDirectories = true
                    if panel.runModal() == .OK { model.sources += panel.urls.filter { !model.sources.contains($0) } }
                }
                Button("Clear") { model.sources = [] }.disabled(model.sources.isEmpty)
            }
            List(model.sources, id: \.self) { url in
                Label(url.lastPathComponent, systemImage: url.hasDirectoryPath ? "folder" : "doc")
            }
            .listStyle(.inset)
            .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
                for provider in providers {
                    _ = provider.loadObject(ofClass: URL.self) { url, _ in
                        if let url { DispatchQueue.main.async { if !model.sources.contains(url) { model.sources.append(url) } } }
                    }
                }
                return true
            }
            Picker("Format", selection: $model.format) {
                ForEach(AOMArchive.Format.allCases) { Text($0.title).tag($0) }
            }
            .frame(maxWidth: 240)
            SecureField(model.format.supportsPassword ? "Password (optional, AES-256)" : "No password for \(model.format.title)", text: $model.newPassword)
                .textFieldStyle(.roundedBorder).frame(maxWidth: 300)
                .disabled(!model.format.supportsPassword)
            Button("Create Archive…") { model.create() }.disabled(model.sources.isEmpty || model.busy)
        }
    }
}

extension AOMFileToolsLauncher {
    /// 7.29: the Archives window, optionally opening one archive.
    static func archives(_ url: URL? = nil) {
        let model = ArchiveToolModel()
        AOMToolWindows.shared.show("archives:" + UUID().uuidString, title: "Archives", size: NSSize(width: 620, height: 520),
                                   minSize: NSSize(width: 520, height: 420), autosave: "AOMArchivesWindow") {
            ArchiveToolView(model: model)
        }
        if let url { model.open(url) }
    }
}
