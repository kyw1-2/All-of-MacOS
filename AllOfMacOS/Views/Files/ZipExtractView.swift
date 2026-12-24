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

    let archive: URL
    @Published private(set) var list = Listing()
    @Published private(set) var problem: String?
    @Published private(set) var loading = false
    @Published var query = "" { didSet { if query != oldValue { search() } } }
    @Published var sortOrder: [KeyPathComparator<ZipArchive.Entry>] = [] { didSet { search() } }
    @Published var picked: Set<Int> = [] { didSet { if picked != oldValue { countPicks() } } }
    @Published var keepFolders = true
    @Published private(set) var extracting = false
    /// 9.3 (U1): the extraction is a task, with its row at the foot of the
    /// window. It goes on when the window closes.
    @Published private(set) var extraction: AOMJob?
    /// Entry id → why it couldn't be looked at, said in its row.
    @Published private(set) var previewProblems: [Int: String] = [:]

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
        let found = Self.filter(list.files, paths: list.paths, query: query)
        list.shown = sortOrder.isEmpty ? found : found.sorted(using: sortOrder)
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
        (loading, problem) = (true, nil)
        let archive = archive
        Task.detached(priority: .userInitiated) {
            let read = Result { Self.listing(try ZipArchive.entries(of: archive)) }
            await MainActor.run {
                self.loading = false
                switch read {
                case .success(let list):
                    self.list = list
                    // Words typed while it was read.
                    if !self.query.isEmpty || !self.sortOrder.isEmpty { self.search() }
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

    func extract(into folder: URL) { extract(list.picked, into: folder) }

    /// Those whose window closed while they extract: the archive opened again
    /// shows that window, not a second one that knows nothing of it.
    private(set) static var working: [URL: ZipExtractModel] = [:]

    private func extract(_ entries: [ZipArchive.Entry], into folder: URL) {
        guard !entries.isEmpty, !extracting else { return }
        extraction?.dismiss()
        let archive = archive, keep = keepFolders
        let job = AOMJobs.shared.start(.archive, "Extract \(AOMJobUnit.files.titled(entries.count)) from \(archive.lastPathComponent)",
                                       AOMJobProgress("Extracting", total: Int64(entries.count)))
        job.onLetGo = { [weak self, weak job] in
            guard let self, self.extraction === job else { return }
            self.rest()
        }
        job.onOpen = { AOMFileToolsLauncher.show(self) }
        extraction = job
        extracting = true
        Self.working[archive] = self
        let line = job.line
        Task.detached(priority: .userInitiated) {
            let outcome = ZipArchive.extract(entries, from: archive, into: folder, keepFolders: keep,
                                             isCancelled: { line.isStopped }, report: { line.report($0) })
            await MainActor.run {
                // What was written is on the disk, also when nobody waited for it.
                FilesActivityLog.shared.record("Extracted \(outcome.written.count) from \(archive.lastPathComponent)", tool: "Extract from ZIP",
                                               files: outcome.written,
                                               failures: outcome.failures.map { FilesTransfer.Failure(url: archive, reason: "\($0.item): \($0.reason)") })
                guard self.extraction === job, self.extracting else { return }
                self.rest()
                job.onRetry = {
                    let failed = Set(outcome.failures.map(\.id))
                    self.extract(outcome.refusal == nil ? entries.filter { failed.contains(String($0.id)) } : entries, into: folder)
                }
                job.showInFinder(outcome.written, in: folder)
                if let refusal = outcome.refusal {
                    job.end(AOMJobEnd(.failed, refusal))
                } else {
                    job.end(.counted(outcome.written.count, of: entries.count, "extracted", isStopped: outcome.cancelled, failures: outcome.failures))
                }
            }
        }
    }

    private func rest() {
        extracting = false
        Self.working[archive] = nil
    }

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
        previewProblems[entry.id] = nil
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
                    // Another file was looked at instead.
                    guard !outcome.cancelled else { return }
                    self.previewProblems[entry.id] = outcome.refusal ?? outcome.failures.first?.reason ?? "It can't be shown"
                    return
                }
                let earlier = self.previewURLs
                self.previewURLs = [file]
                self.previewURL = file
                // 9.3.1: each look left its copy, up to 512 MB, until the window closed.
                for url in earlier { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
            }
        }
    }

    /// The list brought its window back.
    func opened() { closed = false }

    /// The window closed: the preview copies go; an extraction goes on.
    func close() {
        closed = true
        previewStop?.set()
        previewGeneration += 1
        previewURL = nil
        previewURLs = []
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
    /// The row the arrow keys and Space are on.
    @State private var chosen: ZipArchive.Entry.ID?
    @FocusState private var tableFocused: Bool

    var body: some View {
        // 7.65: the tool window layout (bar, focal line, the work in a card,
        // a status line) instead of a form of its own.
        AOMToolScaffold(focus: model.archive.lastPathComponent,
                        detail: model.loading || model.problem != nil ? nil : model.list.summary,
                        help: "Pick the files you need and extract only those. The eye, or Space on a row, looks inside a file first.",
                        showsStatus: false, job: model.extraction) {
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
                AOMNotice(.error, "Can't Read This Archive", detail: problem) {
                    Button("Try Again") { model.load() }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.archive]) }
                }
            } else if model.loading {
                ProgressView("Reading the archive…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                AOMToolListCard("Files", detail: pickedLine, isEmpty: model.list.shown.isEmpty) {
                    table
                } empty: {
                    if model.list.files.isEmpty {
                        AOMEmptyState("No Files", systemImage: "doc.zipper", message: "This archive holds only folders.")
                    } else {
                        AOMEmptyState.noResults(for: model.query) { model.query = "" }
                    }
                }
            }
        }
        .focusedSceneValue(\.pageFind, AOMPageFind { focusSearch = true })
        .onAppear { model.opened() }
        .onDisappear { model.close() }
    }

    private var table: some View {
        Table(model.list.shown, selection: $chosen, sortOrder: $model.sortOrder.endingInOwnOrder()) {
            TableColumn("") { entry in
                Toggle("", isOn: Binding(get: { model.picked.contains(entry.id) }, set: { _ in model.toggle(entry) }))
                    .labelsHidden()
                    .disabled(entry.unsupported != nil)
                    .accessibilityLabel("Pick \(entry.name)")
            }
            .width(24)
            TableColumn("Name", value: \.name) { entry in
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.name).lineLimit(1)
                        .foregroundStyle(entry.unsupported == nil ? AOMColor.text : AOMColor.textGuide)
                    if let why = entry.unsupported ?? model.previewProblems[entry.id] {
                        Text(why).font(AOMFont.caption).foregroundStyle(AOMColor.warningText).lineLimit(1).help(why)
                    }
                }
                .aomTapTarget(isSelected: model.picked.contains(entry.id)) {
                    model.toggle(entry)
                    (chosen, tableFocused) = (entry.id, true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityHint(entry.unsupported == nil ? "Picks or unpicks the file" : "")
            }
            TableColumn("Folder in the Archive", value: \.folder) { entry in
                Text(entry.folder.isEmpty ? "—" : entry.folder).lineLimit(1).foregroundStyle(AOMColor.textGuide)
                    .help(entry.path)
            }
            TableColumn("Size", value: \.size) { entry in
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
        .focused($tableFocused)
        // 9.3.1: the help promised Space, and no row could have the keys.
        .onKeyPress(.space, phases: .down) { _ in
            guard let entry = model.list.shown.first(where: { $0.id == chosen }) else { return .ignored }
            model.quickLook(entry)
            return .handled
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
