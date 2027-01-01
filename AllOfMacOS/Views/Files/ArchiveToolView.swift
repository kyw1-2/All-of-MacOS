import AOMCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 7.29 (DeepSeek R4): open 7z, RAR, tar and password-protected ZIP
/// archives, or make ZIP (with a password), 7z or tar.xz.
@MainActor
final class ArchiveToolModel: ObservableObject {
    enum Mode { case open, create }

    /// Its window's.
    let key = "archives:" + UUID().uuidString
    @Published var mode = Mode.open
    @Published var archive: URL?
    @Published private(set) var entries: [AOMArchive.Entry] = []
    @Published private(set) var totals: Totals?
    @Published var selection = Set<String>()
    /// Not published: each letter would draw the list.
    var password = ""
    @Published var needsPassword = false
    /// The archive asked for a password, or one was typed.
    @Published private(set) var showsPassword = false
    @Published private(set) var busy = false
    /// What there is to say about the list.
    @Published private(set) var message: String?
    /// 9.3 (U1): unpacking an archive and making one are tasks, with their row at
    /// the foot of the window. They go on when it closes.
    @Published private(set) var job: AOMJob?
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

    /// A fresh flag per listing (a set flag stays set).
    private var cancel = AOMCancelFlag()
    /// 7.37: listings are numbered; only the newest one fills the list. An
    /// archive opened while another was still being read used to show the
    /// first archive's files under the second's name when that read finished
    /// last (and Extract Selected then picked from the wrong list).
    private var listingRequest = 0
    /// The list has every entry, so what it counts is all there is.
    private var isWhole = true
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
        job?.dismiss()
        job = nil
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
            let result = Result { try lister(archive, password, cancel) }.map { read in
                var read = read
                read.entries = Self.ordered(read.entries)
                return (read, Totals(read.entries))
            }
            await MainActor.run {
                guard request == self.listingRequest, self.archive == archive else { return }
                self.busy = false
                self.listing = false
                switch result {
                case .success(let (listing, totals)):
                    self.entries = listing.entries
                    self.totals = totals
                    self.isWhole = !listing.truncated
                    self.needsPassword = totals.isProtected && password.isEmpty
                    // How many files there are is over the list.
                    self.message = listing.truncated
                        ? "Showing the first \(listing.entries.count.formatted()) entries (\(totals.files.formatted()) files); Extract All still unpacks every one."
                        : nil
                case .failure(let error):
                    self.needsPassword = (error as? AOMArchive.Failure) == .needsPassword
                    self.message = error.localizedDescription
                }
                self.showsPassword = self.needsPassword || !self.password.isEmpty
            }
        }
    }

    func extract(selectedOnly: Bool) {
        guard let archive, !busy else { return }
        let panel = AOMFilePicker.open(files: false, folders: true, directory: archive.deletingLastPathComponent(), createsFolders: true,
                                       prompt: "Extract Here")
        guard AOMOverlayActivation.runModal(panel) == .OK, let folder = panel.url else { return }
        extract(archive, only: selectedOnly && !selection.isEmpty ? Self.picked(selection, in: entries) : nil, into: folder)
    }

    /// Pure (9.15): as Finder has them, each folder before what is in it and 9
    /// before 10. The order they were packed in told nobody anything. A list too
    /// long to be read through keeps its own.
    nonisolated static func ordered(_ entries: [AOMArchive.Entry]) -> [AOMArchive.Entry] {
        guard entries.count <= 20_000 else { return entries }
        return entries.map { (entry: $0, parts: $0.path.split(separator: "/").map(String.init)) }
            .sorted { left, right in
                for (one, other) in zip(left.parts, right.parts) where one != other {
                    let order = one.localizedStandardCompare(other)
                    return order == .orderedSame ? one < other : order == .orderedAscending
                }
                return left.parts.count < right.parts.count
            }
            .map(\.entry)
    }

    /// Pure (9.15): the folder an entry is in, with its slash, and its own name.
    nonisolated static func split(_ path: String) -> (folder: String, name: String) {
        let whole = path.hasSuffix("/") ? path.dropLast() : path[...]
        guard let slash = whole.lastIndex(of: "/") else { return ("", String(whole)) }
        return (String(whole[...slash]), String(whole[whole.index(after: slash)...]))
    }

    /// Pure (9.3.1): what Extract Selected takes. A folder in the list comes with
    /// all that is in it; chosen alone it came out empty.
    nonisolated static func picked(_ selection: Set<String>, in entries: [AOMArchive.Entry]) -> Set<String> {
        let folders = Set(entries.lazy.filter { $0.isDirectory && selection.contains($0.path) }
            .map { $0.path.hasSuffix("/") ? String($0.path.dropLast()) : $0.path })
        guard !folders.isEmpty else { return selection }
        return selection.union(entries.lazy.map(\.path).filter { (path: String) -> Bool in
            var rest = path[...]
            while let slash = rest.lastIndex(of: "/") {
                rest = rest[..<slash]
                if folders.contains(String(rest)) { return true }
            }
            return false
        })
    }

    func extract(_ archive: URL, only: Set<String>?, into folder: URL) {
        guard !busy else { return }
        let files = only.map { picked in entries.lazy.filter { picked.contains($0.path) && !$0.isDirectory }.count } ?? (isWhole ? totals?.files : nil)
        let what = only.map { "\(AOMJobUnit.items.titled($0.count)) from " } ?? ""
        let job = start("Extract \(what)\(archive.lastPathComponent)", AOMJobProgress("Extracting", total: files.map(Int64.init)))
        // As it is now: Try Again takes the one typed since.
        let password = password.isEmpty ? nil : password
        let line = job.line
        Task.detached(priority: .userInitiated) {
            let result = AOMArchive.unpack(archive, to: folder, passphrase: password, only: only, expecting: files,
                                           isCancelled: { line.isStopped }, report: { line.report($0) })
            await MainActor.run {
                guard self.job === job, self.busy else { return }
                self.busy = false
                job.showInFinder(result.written, in: folder)
                switch result.problem {
                case nil, .cancelled:
                    job.end(.counted(result.written.count, of: result.written.count + result.skipped.count, "extracted",
                                     isStopped: result.problem != nil, failures: result.skipped))
                case let problem?:
                    if problem == .needsPassword { (self.needsPassword, self.showsPassword) = (true, true) }
                    job.onRetry = { self.extract(archive, only: only, into: folder) }
                    job.end(AOMJobEnd(.failed, problem.localizedDescription))
                }
            }
        }
    }

    func create() { create(sources, as: format, password: newPassword.isEmpty ? nil : newPassword) }

    private func create(_ sources: [URL], as format: AOMArchive.Format, password: String?) {
        guard !sources.isEmpty, !busy else { return }
        let panel = NSSavePanel()
        let base = sources.count == 1 ? sources[0].deletingPathExtension().lastPathComponent : "Archive"
        panel.nameFieldStringValue = base + "." + format.pathExtension
        panel.directoryURL = sources[0].deletingLastPathComponent()
        guard AOMOverlayActivation.runModal(panel) == .OK, let destination = panel.url else { return }
        create(sources, as: format, password: password, at: AOMFileSlot(destination))
    }

    func create(_ sources: [URL], as format: AOMArchive.Format, password: String?, at slot: AOMFileSlot) {
        guard !busy else { return }
        let destination = slot.url
        let job = start("Make \(destination.lastPathComponent)", AOMJobProgress("Reading", unit: .items))
        let line = job.line
        Task.detached(priority: .userInitiated) {
            let result = Result {
                try AOMArchive.create(sources, format: format, passphrase: password, to: destination, over: slot,
                                      isCancelled: { line.isStopped }, report: { line.report($0) })
            }
            let size = (try? destination.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map { AOMJobUnit.bytes.count(Int64($0)) }
            await MainActor.run {
                guard self.job === job, self.busy else { return }
                self.busy = false
                switch result {
                case .success(let skipped):
                    job.showInFinder([destination], in: destination.deletingLastPathComponent())
                    job.end(AOMJobEnd(.done, ["Made \(destination.lastPathComponent)", size].compactMap { $0 }.joined(separator: ", "), failures: skipped))
                case .failure(let error) where error as? AOMArchive.Failure == .cancelled:
                    job.end(AOMJobEnd(.stopped, "Stopped; no archive was made"))
                case .failure(let error):
                    // A name something else has by now is chosen again.
                    job.onRetry = error is AOMFileSlot.Failure ? { self.create(sources, as: format, password: password) }
                        : { self.create(sources, as: format, password: password, at: slot) }
                    job.end(AOMJobEnd(.failed, error.localizedDescription))
                }
            }
        }
    }

    private func start(_ title: String, _ progress: AOMJobProgress) -> AOMJob {
        self.job?.dismiss()
        let job = AOMJobs.shared.start(.archive, title, progress)
        job.onLetGo = { [weak self, weak job] in
            guard let self, self.job === job else { return }
            self.busy = false
        }
        // The list brings the window back as it was.
        job.onOpen = { AOMFileToolsLauncher.show(self) }
        busy = true
        self.job = job
        return job
    }

    /// Ends the listing; a task has its own Stop.
    func stop() { cancel.set() }

    /// The window closed: nobody waits for a list any more.
    func closed() { if listing { stop() } }
}

struct ArchiveToolView: View {
    @ObservedObject var model: ArchiveToolModel
    private var isOpening: Bool { model.mode == .open }

    var body: some View {
        AOMToolScaffold(focus: focus, detail: focusDetail,
                        help: isOpening
                            ? "Files keep the archive's download mark, so Gatekeeper still checks them. Entries that would land outside the folder, and links that lead out of it, are left out and named."
                            : "ZIP can carry an AES-256 password; 7z and tar.xz have none here. The archive is readable by you alone when it has a password.",
                        helpTopic: "Archives", showsStatus: isOpening && (model.listing || model.message != nil), job: model.job) {
            AOMSegmented("Mode", selection: .after(model, \.mode)) {
                Text("Open").tag(ArchiveToolModel.Mode.open)
                Text("Create").tag(ArchiveToolModel.Mode.create)
            }
            .labelsHidden()
            .fixedSize()
            if isOpening { openBar } else { createBar }
        } content: {
            if isOpening { openContent } else { createContent }
        } status: {
            if model.listing {
                ProgressView().controlSize(.small)
                Text("Reading the archive…")
                Spacer(minLength: AOMSpace.x2)
                Button("Stop") { model.stop() }.controlSize(.small)
            } else if let message = model.message {
                Text(message).truncationMode(.middle).help(message)
            }
        }
        .frame(minWidth: 560, minHeight: 440)
        .onDisappear { model.closed() }
    }

    // MARK: Focus

    private var focus: String? {
        if isOpening { return model.archive?.lastPathComponent }
        return model.sources.isEmpty ? nil : "\(model.sources.count) item\(model.sources.count == 1 ? "" : "s")"
    }

    private var focusDetail: String? {
        if isOpening {
            guard model.archive != nil, !model.entries.isEmpty, let totals = model.totals else { return nil }
            let size = ByteCountFormatter.string(fromByteCount: totals.size, countStyle: .file)
            return "\(totals.files.formatted()) files · \(size)\(totals.isProtected ? " · protected" : "")"
        }
        guard !model.sources.isEmpty else { return nil }
        // 9.3.1: with a password typed for a ZIP, "AES-256" stood beside 7z too.
        let protection = model.newPassword.isEmpty ? "" : model.format.supportsPassword ? " · AES-256" : " · no password possible"
        return "into \(model.format.title)\(protection)"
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
                        .disabled(!model.canOpen)
                }
            }
            AOMToolListCard("Contents", detail: model.entries.isEmpty ? nil : model.entries.count.formatted(), isEmpty: model.entries.isEmpty) {
                List(model.entries, selection: $model.selection) { entry in
                    HStack(spacing: AOMSpace.x2) {
                        Image(systemName: entry.isDirectory ? "folder" : entry.isLink ? "link" : entry.encrypted ? "lock.doc" : "doc")
                            .foregroundStyle(AOMColor.textSecondary)
                            .frame(width: AOMIcon.row)
                        let words = ArchiveToolModel.split(entry.path)
                        Text("\(Text(words.folder).foregroundStyle(AOMColor.textGuide))\(Text(words.name).foregroundStyle(AOMColor.text))")
                            .font(AOMFont.body).lineLimit(1).truncationMode(.middle)
                            .help(entry.path)
                        Spacer(minLength: AOMSpace.x2)
                        if !entry.isDirectory {
                            Text(entry.isLink ? "Link" : ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file))
                                .aomText(AOMFont.body.monospacedDigit(), AOMColor.textGuide)
                        }
                    }
                    // The list's own inset and this one: under the title.
                    .padding(.horizontal, AOMSpace.x2)
                    .frame(minHeight: AOMSize.rowStandard)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            } empty: {
                AOMEmptyState(emptyTitle, systemImage: "archivebox", message: emptyMessage) {
                    Button("Choose Archive…") { chooseArchive() }
                        .disabled(!model.canOpen)
                }
            }
        }
    }

    /// 9.3.1: an archive that was being read, couldn't be or holds nothing was
    /// called "No archive open", with its name above.
    private var emptyTitle: String {
        guard model.archive != nil else { return "No archive open" }
        return model.listing ? "Reading the archive…" : model.message != nil ? "Nothing to show" : "This archive is empty"
    }

    private var emptyMessage: String {
        model.archive.map { model.message ?? $0.lastPathComponent } ?? "7z, RAR, tar and protected ZIP open here."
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
        show(model)
        if let url { model.open(url) }
    }

    /// A window for it, or the one it has.
    static func show(_ model: ArchiveToolModel) {
        AOMToolWindows.shared.show(model.key, title: "Archives", size: NSSize(width: 680, height: 560),
                                   minSize: NSSize(width: 560, height: 440), autosave: "AOMArchivesWindow") {
            ArchiveToolView(model: model)
        }
    }
}
