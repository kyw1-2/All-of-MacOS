import AOMCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 7.29 (DeepSeek R4): open 7z, RAR, tar and password-protected ZIP
/// archives, or make ZIP (with a password), 7z or tar.xz.
@MainActor
final class ArchiveToolModel: ObservableObject {
    @Published var archive: URL?
    @Published private(set) var entries: [AOMArchive.Entry] = []
    @Published private(set) var totals: Totals?
    @Published var selection = Set<String>()
    /// Not published: each letter would draw the list.
    var password = ""
    @Published var needsPassword = false
    /// The archive asked for a password, or one was typed.
    @Published private(set) var showsPassword = false
    @Published var busy = false
    @Published var message: String?
    // Create
    @Published var sources: [URL] = []
    @Published var format: AOMArchive.Format = .zip
    @Published var newPassword = ""
    /// What the list holds. 9.2 (re-review 10-20): counted once, when it was
    /// read; an archive of 100,000 entries was gone through several times at
    /// each letter of the password and each row chosen.
    struct Totals: Equatable, Sendable {
        var files = 0
        var size: Int64 = 0
        var isProtected = false

        init(_ entries: [AOMArchive.Entry]) {
            for entry in entries {
                if entry.encrypted { isProtected = true }
                guard !entry.isDirectory else { continue }
                files += 1
                size += max(0, entry.size)
            }
        }
    }

    /// A fresh flag per operation (a set flag stays set).
    private var cancel = AOMCancelFlag()
    /// 7.37: listings are numbered; only the newest one fills the list. An
    /// archive opened while another was still being read used to show the
    /// first archive's files under the second's name when that read finished
    /// last (and Extract Selected then picked from the wrong list).
    private var listingRequest = 0
    /// True while the busy work is a listing, which a newer archive may replace.
    @Published private(set) var listing = false

    /// Another archive can be opened while idle or while one is only being read.
    var canOpen: Bool { !busy || listing }
    /// Reads an archive's entries (off the main thread) until the flag is
    /// set; tests pass a slow one.
    typealias Lister = @Sendable (URL, String, AOMCancelFlag) throws -> AOMArchive.Listing
    private let lister: Lister

    init(lister: @escaping Lister = { url, password, cancel in
        try AOMArchive.listing(url, passphrase: password, isCancelled: { cancel.isSet })
    }) {
        self.lister = lister
    }

    func open(_ url: URL) {
        guard canOpen else { return }
        archive = url
        entries = []
        totals = nil
        selection = []
        needsPassword = false
        showsPassword = !password.isEmpty
        message = nil
        load()
    }

    func load() {
        guard let archive, canOpen else { return }
        listingRequest &+= 1
        let request = listingRequest
        busy = true
        listing = true
        let password = self.password
        let lister = lister
        // 9.2: the listing this one replaces ends, and Stop ends this one. To
        // read the names in a solid archive all of it is unpacked, and that
        // went on to the end whatever was pressed or closed.
        cancel.set()
        let cancel = AOMCancelFlag()
        self.cancel = cancel
        Task.detached(priority: .userInitiated) {
            let result = Result { try lister(archive, password, cancel) }.map { ($0, Totals($0.entries)) }
            await MainActor.run {
                guard request == self.listingRequest, self.archive == archive else { return }
                self.busy = false
                self.listing = false
                switch result {
                case .success(let (listing, totals)):
                    self.entries = listing.entries
                    self.totals = totals
                    self.needsPassword = totals.isProtected && password.isEmpty
                    self.message = listing.truncated
                        ? "Showing the first \(listing.entries.count.formatted()) entries (\(totals.files.formatted()) files); Extract All still unpacks every one."
                        : "\(totals.files) files"
                case .failure(let error):
                    self.needsPassword = (error as? AOMArchive.Failure) == .needsPassword
                    self.message = error.localizedDescription
                }
                self.showsPassword = self.needsPassword || !self.password.isEmpty
            }
        }
    }

    func extract(selectedOnly: Bool) {
        guard let archive else { return }
        let panel = AOMFilePicker.open(files: false, folders: true, directory: archive.deletingLastPathComponent(), createsFolders: true,
                                       prompt: "Extract Here")
        guard AOMOverlayActivation.runModal(panel) == .OK, let folder = panel.url else { return }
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
                    self.message = "Extracted \(done.written.count) files" + Self.leftOut(done.skipped)
                    if let first = done.written.first { NSWorkspace.shared.activateFileViewerSelecting([first]) }
                case .failure(let error):
                    self.needsPassword = (error as? AOMArchive.Failure) == .needsPassword
                    if self.needsPassword { self.showsPassword = true }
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
        guard AOMOverlayActivation.runModal(panel) == .OK, let destination = panel.url else { return }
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
                case .success(let skipped):
                    self.message = "Made \(destination.lastPathComponent)" + Self.leftOut(skipped)
                    NSWorkspace.shared.activateFileViewerSelecting([destination])
                case .failure(let error): self.message = error.localizedDescription
                }
            }
        }
    }

    /// Pure: the end of the line that says what was done.
    nonisolated static func leftOut(_ skipped: [String]) -> String {
        skipped.isEmpty ? "." : "; left out \(skipped.count): \(skipped.prefix(3).joined(separator: ", "))"
    }

    func stop() { cancel.set() }

    /// The window closed: nobody waits for a list any more. An archive being
    /// unpacked or made is finished.
    func closed() { if listing { stop() } }
}

struct ArchiveToolView: View {
    @ObservedObject var model: ArchiveToolModel
    @State private var tab = 0

    var body: some View {
        AOMToolScaffold(focus: focus, detail: focusDetail,
                        help: tab == 0
                            ? "Files keep the archive's download mark, so Gatekeeper still checks them. Entries that would land outside the folder, and links that lead out of it, are left out and named."
                            : "ZIP can carry an AES-256 password; 7z and tar.xz have none here. The archive is readable by you alone when it has a password.",
                        helpTopic: "Archives", showsStatus: model.busy || model.message != nil) {
            AOMSegmented("Mode", selection: $tab) {
                Text("Open").tag(0)
                Text("Create").tag(1)
            }
            .labelsHidden()
            .fixedSize()
            if tab == 0 { openBar } else { createBar }
        } content: {
            if tab == 0 { openContent } else { createContent }
        } status: {
            if model.busy {
                ProgressView().controlSize(.small)
                Button("Stop") { model.stop() }.controlSize(.small)
            }
            if let message = model.message { Text(message).truncationMode(.middle).help(message) }
            Spacer(minLength: 0)
        }
        .frame(minWidth: 560, minHeight: 440)
        .onDisappear { model.closed() }
    }

    // MARK: Focus

    private var focus: String? {
        if tab == 0 { return model.archive?.lastPathComponent }
        return model.sources.isEmpty ? nil : "\(model.sources.count) item\(model.sources.count == 1 ? "" : "s")"
    }

    private var focusDetail: String? {
        if tab == 0 {
            guard model.archive != nil, !model.entries.isEmpty, let totals = model.totals else { return nil }
            let size = ByteCountFormatter.string(fromByteCount: totals.size, countStyle: .file)
            return "\(totals.files.formatted()) files · \(size)\(totals.isProtected ? " · protected" : "")"
        }
        guard !model.sources.isEmpty else { return nil }
        return "into \(model.format.title)" + (model.newPassword.isEmpty ? "" : " · AES-256")
    }

    // MARK: Open

    private var openBar: some View {
        Group {
            Button("Choose…") { chooseArchive() }
                .disabled(!model.canOpen)
            Spacer(minLength: AOMSpace.x2)
            Button("Extract Selected…") { model.extract(selectedOnly: true) }
                .disabled(model.selection.isEmpty || model.busy)
            Button("Extract All…") { model.extract(selectedOnly: false) }
                .aomPrimaryButton()
                .disabled(model.archive == nil || model.busy)
        }
    }

    private var openContent: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            if model.showsPassword {
                AOMNotice(.info, "This archive is protected") {
                    ArchivePasswordField(model: model)
                    Button("Unlock") { model.load() }
                }
            }
            AOMToolListCard("Contents", detail: model.entries.isEmpty ? nil : model.entries.count.formatted(), isEmpty: model.entries.isEmpty) {
                List(model.entries, selection: $model.selection) { entry in
                    HStack(spacing: AOMSpace.x2) {
                        Image(systemName: entry.isDirectory ? "folder" : entry.isLink ? "link" : entry.encrypted ? "lock.doc" : "doc")
                            .foregroundStyle(AOMColor.textSecondary)
                            .frame(width: AOMIcon.row)
                        Text(entry.path).font(AOMFont.body).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: AOMSpace.x2)
                        if !entry.isDirectory {
                            Text(entry.isLink ? "Link" : ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file))
                                .font(AOMFont.metric).foregroundStyle(AOMColor.textGuide)
                        }
                    }
                    .frame(minHeight: AOMSize.rowStandard)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            } empty: {
                AOMEmptyState("No archive open", systemImage: "archivebox",
                              message: "7z, RAR, tar and protected ZIP open here.") {
                    Button("Choose Archive…") { chooseArchive() }
                        .disabled(!model.canOpen)
                }
            }
        }
    }

    // MARK: Create

    private var createBar: some View {
        Group {
            Button("Add…") { addSources() }
            Button("Clear") { model.sources = [] }.disabled(model.sources.isEmpty)
            Spacer(minLength: AOMSpace.x2)
            AOMPopUp("Format", selection: $model.format, AOMArchive.Format.allCases) { Text($0.title).tag($0) }
            .labelsHidden()
            .fixedSize()
            Button("Create…") { model.create() }
                .aomPrimaryButton()
                .disabled(model.sources.isEmpty || model.busy)
        }
    }

    private var createContent: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            AOMToolListCard("Items", isEmpty: model.sources.isEmpty) {
                List(model.sources, id: \.self) { url in
                    HStack(spacing: AOMSpace.x2) {
                        Image(systemName: url.hasDirectoryPath ? "folder" : "doc")
                            .foregroundStyle(AOMColor.textSecondary).frame(width: AOMIcon.row)
                        Text(url.lastPathComponent).font(AOMFont.body).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: AOMSpace.x2)
                        Text(url.deletingLastPathComponent().lastPathComponent)
                            .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide).lineLimit(1)
                    }
                    .frame(minHeight: AOMSize.rowStandard)
                    .contextMenu { Button("Remove", role: .destructive) { model.sources.removeAll { $0 == url } } }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            } empty: {
                AOMEmptyState("Nothing to pack yet", systemImage: "tray.and.arrow.down",
                              message: "Drop files and folders here.") {
                    Button("Add Files or Folders…") { addSources() }
                }
            }
            .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
                for provider in providers {
                    _ = provider.loadObject(ofClass: URL.self) { url, _ in
                        if let url { DispatchQueue.main.async { if !model.sources.contains(url) { model.sources.append(url) } } }
                    }
                }
                return true
            }
            HStack(spacing: AOMSpace.x2) {
                Text("Password").font(AOMFont.body).foregroundStyle(AOMColor.textGuide)
                SecureField(model.format.supportsPassword ? "Optional" : "Not for \(model.format.title)", text: $model.newPassword)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 260)
                    .disabled(!model.format.supportsPassword)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, AOMSpace.rowInset)
        }
    }

    private func chooseArchive() {
        if let url = AOMFileToolsLauncher.pick("Choose an archive to open.", contentTypes: [])?.first { model.open(url) }
    }

    private func addSources() {
        guard let urls = AOMFileToolsLauncher.pick("Choose files and folders to pack.", contentTypes: [], multiple: true,
                                                   files: true, folders: true) else { return }
        model.sources += urls.filter { !model.sources.contains($0) }
    }
}

/// The password of the open archive; typing in it draws only this field.
private struct ArchivePasswordField: View {
    let model: ArchiveToolModel
    @State private var text: String

    init(model: ArchiveToolModel) {
        self.model = model
        _text = State(initialValue: model.password)
    }

    var body: some View {
        SecureField("Password", text: $text)
            .textFieldStyle(.roundedBorder)
            .frame(width: 200)
            .onChange(of: text) { _, text in model.password = text }
            .onSubmit { model.load() }
    }
}

extension AOMFileToolsLauncher {
    /// 7.29: the Archives window, optionally opening one archive.
    static func archives(_ url: URL? = nil) {
        let model = ArchiveToolModel()
        AOMToolWindows.shared.show("archives:" + UUID().uuidString, title: "Archives", size: NSSize(width: 680, height: 560),
                                   minSize: NSSize(width: 560, height: 440), autosave: "AOMArchivesWindow") {
            ArchiveToolView(model: model)
        }
        if let url { model.open(url) }
    }
}
