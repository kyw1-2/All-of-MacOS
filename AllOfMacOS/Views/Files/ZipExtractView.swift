import AOMCore
import AppKit
import SwiftUI

/// 7.5 (Codex F03): a ZIP's files to search and pick from, extracted into
/// a folder you choose without unpacking the rest.
@MainActor
final class ZipExtractModel: ObservableObject {
    /// What the window lists and says of it. 9.2 (re-review 11-20): each was
    /// worked out several times whenever anything was drawn, ten times a
    /// second while files were extracted.
    struct Listing {
        /// Files only (folders come with the files inside them).
        var files: [ZipArchive.Entry] = []
        /// The files' paths as a search reads them.
        fileprivate(set) var paths: [String] = []
        var summary = ""
        /// Those the search leaves.
        var shown: [ZipArchive.Entry] = []
        var picked: [ZipArchive.Entry] = []
        /// Nil when the sizes add up past Int64 (Codex Z01).
        var pickedSize: Int64? = 0
        /// Picked files the search hides.
        var hidden = 0
    }

    /// How much was written: the bar watches this alone.
    @MainActor final class Progress: ObservableObject { @Published fileprivate(set) var written: Int64 = 0 }

    let archive: URL
    let progress = Progress()
    @Published private(set) var list = Listing()
    @Published private(set) var problem: String?
    @Published private(set) var loading = false
    @Published var query = "" { didSet { if query != oldValue { search() } } }
    @Published var picked: Set<Int> = [] { didSet { if picked != oldValue { countPicks() } } }
    @Published var keepFolders = true
    @Published private(set) var extracting = false
    @Published private(set) var result: (message: String, files: [URL], failed: Bool)?
    private var stop: AOMCancelFlag?

    init(archive: URL) { self.archive = archive }

    /// Case and Unicode form left out.
    nonisolated private static func folded(_ text: String) -> String { text.precomposedStringWithCanonicalMapping.lowercased() }

    /// Pure: entries whose path holds every word of the query (case and
    /// Unicode form ignored). `paths`: theirs, folded already.
    nonisolated static func filter(_ entries: [ZipArchive.Entry], paths: [String]? = nil, query: String) -> [ZipArchive.Entry] {
        let words = folded(query).split(separator: " ").map(String.init)
        guard !words.isEmpty else { return entries }
        let paths = paths ?? entries.map { folded($0.path) }
        return zip(entries, paths).compactMap { entry, path in words.allSatisfy { path.contains($0) } ? entry : nil }
    }

    /// Pure: an archive's files and what is said of them all.
    nonisolated static func listing(_ entries: [ZipArchive.Entry]) -> Listing {
        var list = Listing()
        list.files = sorted(entries.filter { !$0.isDirectory })
        list.paths = list.files.map { folded($0.path) }
        list.shown = list.files
        let count = list.files.count, unsupported = list.files.filter { $0.unsupported != nil }.count
        let total = ZipArchive.totalSize(list.files).map(SystemStatus.size) ?? "too large to add up"
        list.summary = "\(count) file\(count == 1 ? "" : "s") · \(total) unpacked"
        if unsupported > 0 { list.summary += " · \(unsupported) can't be extracted" }
        return list
    }

    private func search() {
        list.shown = Self.filter(list.files, paths: list.paths, query: query)
        countPicks()
    }

    private func countPicks() {
        var list = list
        list.picked = picked.isEmpty ? [] : list.files.filter { picked.contains($0.id) && $0.unsupported == nil }
        list.pickedSize = ZipArchive.totalSize(list.picked)
        let isWhole = list.shown.count == list.files.count
        list.hidden = isWhole || list.picked.isEmpty ? 0 : list.picked.count - list.shown.filter { picked.contains($0.id) && $0.unsupported == nil }.count
        self.list = list
    }

    func load() {
        guard !loading else { return }
        loading = true
        let archive = archive
        Task.detached(priority: .userInitiated) {
            let read = Result { Self.listing(try ZipArchive.entries(of: archive)) }
            await MainActor.run {
                self.loading = false
                switch read {
                case .success(let list):
                    self.list = list
                    // Words typed while it was read.
                    if !self.query.isEmpty { self.search() }
                case .failure(let error): self.problem = error.localizedDescription
                }
            }
        }
    }

    /// Folder by folder, names in Finder's order (IMG_2 before IMG_10). 9.2:
    /// off the main thread, and each folder's name is worked out once per file,
    /// not twice per comparison: a ZIP of tens of thousands stopped the window.
    nonisolated static func sorted(_ entries: [ZipArchive.Entry]) -> [ZipArchive.Entry] {
        let folders = Dictionary(grouping: entries, by: \.folder)
        return folders.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.flatMap { folder in
            (folders[folder] ?? []).map { (entry: $0, name: $0.name) }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }.map(\.entry)
        }
    }

    func toggle(_ entry: ZipArchive.Entry) {
        guard entry.unsupported == nil else { return }
        if picked.contains(entry.id) { picked.remove(entry.id) } else { picked.insert(entry.id) }
    }

    func pickShown() { picked.formUnion(list.shown.filter { $0.unsupported == nil }.map(\.id)) }

    func chooseFolderAndExtract() {
        let panel = AOMFilePicker.open(files: false, folders: true, directory: archive.deletingLastPathComponent(), createsFolders: true,
                                       prompt: "Extract Here")
        panel.message = "Choose where the \(list.picked.count) file\(list.picked.count == 1 ? "" : "s") go. Files already there are kept; a taken name gets a number."
        guard AOMOverlayActivation.runModal(panel) == .OK, let folder = panel.url else { return }
        extract(into: folder)
    }

    func extract(into folder: URL) {
        let entries = list.picked
        guard !entries.isEmpty, !extracting else { return }
        extracting = true
        progress.written = 0
        result = nil
        let flag = AOMCancelFlag()
        stop = flag
        let archive = archive, keep = keepFolders
        Task.detached(priority: .userInitiated) {
            var last = Date.distantPast
            let outcome = ZipArchive.extract(entries, from: archive, into: folder, keepFolders: keep, isCancelled: { flag.isSet }) { bytes in
                let now = Date()
                guard now.timeIntervalSince(last) > 0.1 else { return }
                last = now
                Task { @MainActor in self.progress.written = bytes }
            }
            await MainActor.run {
                self.extracting = false
                self.stop = nil
                var message = "Extracted \(outcome.written.count) of \(entries.count) into \(folder.lastPathComponent)"
                if outcome.cancelled { message = "Stopped: " + message }
                if !outcome.failures.isEmpty { message += " · not extracted: " + outcome.failures.prefix(3).joined(separator: "; ") }
                self.result = (message, outcome.written, !outcome.failures.isEmpty || outcome.cancelled)
                FilesActivityLog.shared.record("Extracted \(outcome.written.count) from \(archive.lastPathComponent)", tool: "Extract from ZIP",
                                               files: outcome.written,
                                               failures: outcome.failures.map { FilesTransfer.Failure(url: archive, reason: $0) })
            }
        }
    }

    func cancel() { stop?.set() }

    // MARK: Quick Look before extracting (BetterZip)

    /// The entry shown in Quick Look, extracted alone into a temporary folder.
    @Published var previewURL: URL?
    @Published private(set) var previewURLs: [URL] = []
    private var previewFolder: URL?
    /// 7.6 (Codex Z04): the newest Quick Look request; older ones are dropped.
    private var previewGeneration = 0
    private var closed = false
    /// Stops the preview unpacking when another file is picked or the window closes.
    private var previewStop: AOMCancelFlag?

    func quickLook(_ entry: ZipArchive.Entry) {
        guard entry.unsupported == nil, !closed else { return }
        if previewURL != nil { previewURL = nil; return }
        previewGeneration += 1
        let generation = previewGeneration
        previewStop?.set()
        let stop = AOMCancelFlag()
        previewStop = stop
        let folder = previewFolder ?? FileManager.default.temporaryDirectory.appendingPathComponent("AOMZipPreview-\(UUID().uuidString)", isDirectory: true)
        previewFolder = folder
        // The preview folder is made here, on main; the work below never makes it
        // again, so a window closed meanwhile leaves nothing behind (Gemini 7.6).
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let archive = archive
        Task.detached(priority: .userInitiated) {
            let own = folder.appendingPathComponent("\(generation)", isDirectory: true)
            guard (try? FileManager.default.createDirectory(at: own, withIntermediateDirectories: false)) != nil else { return }
            let outcome = ZipArchive.extract([entry], from: archive, into: own, keepFolders: false, budget: ZipArchive.previewBudget,
                                             isCancelled: { stop.isSet })
            await MainActor.run {
                guard !self.closed, generation == self.previewGeneration else {
                    try? FileManager.default.removeItem(at: own)
                    return
                }
                guard let file = outcome.written.first else {
                    self.result = ("Couldn't preview \(entry.name): \(outcome.failures.first ?? "")", [], true)
                    return
                }
                self.previewURLs = [file]
                self.previewURL = file
            }
        }
    }

    /// The window closed: stop work and remove preview copies.
    func close() {
        closed = true
        cancel()
        previewStop?.set()
        previewGeneration += 1
        previewURL = nil
        if let previewFolder { try? FileManager.default.removeItem(at: previewFolder) }
        previewFolder = nil
    }

    /// Preview folders left by a crash, older than a day, go when a ZIP window opens.
    static func sweepOldPreviews(now: Date = Date()) {
        let temp = FileManager.default.temporaryDirectory
        for name in (try? FileManager.default.contentsOfDirectory(atPath: temp.path)) ?? [] where name.hasPrefix("AOMZipPreview-") {
            let url = temp.appendingPathComponent(name)
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? now
            if now.timeIntervalSince(date) > 86_400 { try? FileManager.default.removeItem(at: url) }
        }
    }
}

struct ZipExtractView: View {
    @ObservedObject var model: ZipExtractModel
    /// ⌘F and the window opening put the cursor in the search field.
    @State private var focusSearch = true

    var body: some View {
        // 7.65: the tool window layout (bar, focal line, the work in a card,
        // a status line) instead of a form of its own.
        AOMToolScaffold(focus: model.archive.lastPathComponent,
                        detail: model.loading || model.problem != nil ? nil : model.list.summary,
                        help: "Pick the files you need and extract only those. The eye, or Space on a row, looks inside a file first.",
                        showsStatus: model.extracting || model.result != nil) {
            // 7.65.1 (7.65 review): enabled while the archive is read, so
            // the cursor the window opens with isn't lost to a disabled field.
            AOMToolbarSearchField(text: $model.query, prompt: "Search names and folders", focusRequest: $focusSearch)
                .disabled(model.problem != nil)
            Button("Pick Shown") { model.pickShown() }.disabled(model.list.shown.isEmpty)
            // Every pick, the ones a search hides too: the count says how many.
            Button("Clear") { model.picked = [] }.disabled(model.picked.isEmpty)
            Spacer(minLength: AOMSpace.x2)
            Toggle("Keep Folders", isOn: $model.keepFolders)
                .help("Keep the archive's folders, or put every file in one folder")
            Button("Extract To…") { model.chooseFolderAndExtract() }
                .aomPrimaryButton()
                .keyboardShortcut(.defaultAction)
                .disabled(model.list.picked.isEmpty || model.extracting)
        } content: {
            if let problem = model.problem {
                AOMNotice(.error, "Can't Read This Archive", detail: problem)
            } else if model.loading {
                ProgressView("Reading the archive…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                AOMToolListCard("Files", detail: pickedLine, isEmpty: model.list.shown.isEmpty) {
                    table
                } empty: {
                    if model.list.files.isEmpty {
                        AOMEmptyState("No Files", systemImage: "doc.zipper", message: "This archive holds only folders.")
                    } else {
                        ContentUnavailableView.search(text: model.query)
                    }
                }
            }
        } status: {
            if model.extracting {
                ZipExtractBar(progress: model.progress, total: model.list.pickedSize ?? 1)
                Text("Extracting…")
                Spacer()
                Button("Stop") { model.cancel() }
            } else if let result = model.result {
                Image(systemName: result.failed ? "exclamationmark.triangle" : "checkmark.circle")
                    .foregroundStyle(result.failed ? AOMColor.warningText : AOMColor.successText)
                Text(result.message).textSelection(.enabled)
                Spacer()
                if !result.files.isEmpty {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(result.files) }
                }
            }
        }
        .focusedSceneValue(\.pageFind, AOMPageFind { focusSearch = true })
        .onDisappear { model.close() }
    }

    private var table: some View {
        Table(model.list.shown) {
            TableColumn("") { entry in
                Toggle("", isOn: Binding(get: { model.picked.contains(entry.id) }, set: { _ in model.toggle(entry) }))
                    .labelsHidden()
                    .disabled(entry.unsupported != nil)
                    .accessibilityLabel("Pick \(entry.name)")
            }
            .width(24)
            TableColumn("Name") { entry in
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.name).lineLimit(1)
                        .foregroundStyle(entry.unsupported == nil ? AOMColor.text : AOMColor.textGuide)
                    if let why = entry.unsupported {
                        Text(why).font(AOMFont.caption).foregroundStyle(AOMColor.warningText).lineLimit(1)
                    }
                }
                .aomTapTarget(isSelected: model.picked.contains(entry.id)) { model.toggle(entry) }
                .accessibilityElement(children: .combine)
                .accessibilityHint(entry.unsupported == nil ? "Picks or unpicks the file" : "")
            }
            TableColumn("Folder in the Archive") { entry in
                Text(entry.folder.isEmpty ? "—" : entry.folder).lineLimit(1).foregroundStyle(AOMColor.textGuide)
                    .help(entry.path)
            }
            TableColumn("Size") { entry in
                Text(SystemStatus.size(entry.size)).monospacedDigit().foregroundStyle(AOMColor.textGuide)
            }
            .width(80)
            TableColumn("") { entry in
                Button { model.quickLook(entry) } label: { Image(systemName: "eye") }
                    .buttonStyle(.borderless)
                    .disabled(entry.unsupported != nil)
                    .help("Quick Look this file before extracting it")
                    .accessibilityLabel("Quick Look \(entry.name)")
            }
            .width(28)
        }
        .quickLookPreview($model.previewURL, in: model.previewURLs)
        .frame(minHeight: 220)
    }

    private var pickedLine: String {
        guard !model.picked.isEmpty else { return "Pick files to extract" }
        let list = model.list
        return "\(list.picked.count) picked\(list.hidden > 0 ? ", \(list.hidden) hidden by the search" : "") · "
            + (list.pickedSize.map(SystemStatus.size) ?? "too large to add up")
    }
}

private struct ZipExtractBar: View {
    @ObservedObject var progress: ZipExtractModel.Progress
    let total: Int64

    var body: some View {
        ProgressView(value: Double(progress.written), total: Double(max(1, total))).frame(width: 140)
    }
}
