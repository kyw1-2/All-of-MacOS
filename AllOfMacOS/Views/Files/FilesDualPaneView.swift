import AOMCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 7.23: the two-pane browser (Files › Tools › Two-Pane Browser…, or ⌘K).
/// Each side lists one folder; drag files across to copy them, hold ⌘ while
/// dropping to move them. Transfers run one at a time in the bar below.
struct FilesDualPaneView: View {
    @StateObject private var left = FilesPaneModel(side: "left")
    @StateObject private var right = FilesPaneModel(side: "right")
    @ObservedObject private var queue = FilesTransferQueue.shared
    @State private var pending: PendingDrop?
    /// Questions that came up while `pending` was being asked.
    @State private var waiting: [PendingDrop] = []
    /// Drops whose names are being looked up in the destination.
    @State private var looking = 0
    @State private var showsQueue = false
    @State private var failuresOnly = false
    @StateObject private var toast = AOMToastModel()

    struct PendingDrop: Identifiable {
        let id = UUID()
        let sources: [URL]
        let folder: URL
        let move: Bool
        let names: [String]
        let reviewed: [String: String]
        let retryID: UUID?
    }

    var body: some View {
        VStack(spacing: 0) {
            // 8.17 (U07): the two folders saved under a name.
            FilesWorkspaceBar(left: left, right: right, toast: toast)
            Divider()
            HSplitView {
                FilesPaneColumn(model: left, destination: right.folder, opposite: right,
                                drop: { drop($0, into: left.folder) }, send: send)
                    .frame(minWidth: 280)
                FilesPaneColumn(model: right, destination: left.folder, opposite: left,
                                drop: { drop($0, into: right.folder) }, send: send)
                    .frame(minWidth: 280)
            }
            Divider()
            transferBar
        }
        .frame(minWidth: 640, minHeight: 420)
        .aomToast(toast)
        .confirmationDialog(dialogTitle, isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            presenting: pending) { drop in
            ForEach(FilesConflictChoice.allCases) { choice in
                Button(choice.title, role: choice == .replace ? .destructive : nil) {
                    if let retryID = drop.retryID {
                        queue.retry(retryID, choice: choice, reviewed: drop.reviewed)
                    } else {
                        queue.enqueue(drop.sources, to: drop.folder, move: drop.move, choice: choice, reviewed: drop.reviewed)
                    }
                    pending = nil
                }
            }
            Button("Cancel", role: .cancel) { pending = nil }
        } message: { drop in
            let path = FolderRulesSafety.display(drop.folder)
            Text(drop.names.count == 1 ? "“\(drop.names[0])” is already in \(path). Replace moves the old one to the Trash."
                 : "\(drop.names.count) items are already in \(path). Replace moves the old ones to the Trash.")
        }
        .onChange(of: pending?.id) { _, id in
            guard id == nil, !waiting.isEmpty else { return }
            // Once this question's sheet has gone.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                if pending == nil, !waiting.isEmpty { pending = waiting.removeFirst() }
            }
        }
        .onChange(of: queue.failed) { _, failed in
            if failed == 0 { failuresOnly = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: FilesTransferQueue.didFinish)) { note in
            guard let folder = note.object as? URL else { return }
            for model in [left, right] where model.folder.standardizedFileURL == folder.standardizedFileURL { model.reload() }
        }
    }

    private var dialogTitle: String {
        guard let pending else { return "" }
        return pending.names.count == 1 ? "An item with that name exists" : "\(pending.names.count) names are taken"
    }

    private func drop(_ urls: [URL], into folder: URL) -> Bool {
        send(urls, into: folder, move: NSEvent.modifierFlags.contains(.command))
    }

    @discardableResult
    private func send(_ sources: [URL], into folder: URL, move: Bool) -> Bool {
        plan(sources, into: folder, move: move, retryID: nil)
    }

    /// A retry rechecks conflicts just like a new drop, without adding a second
    /// queue row. Cancel leaves the original failed row available.
    @discardableResult
    private func plan(_ sources: [URL], into folder: URL, move: Bool, retryID: UUID?) -> Bool {
        guard !sources.isEmpty, pending == nil else { return false }
        if let issue = FilesDualPanePlan.firstObstacle(sources, into: folder) {
            toast.show(issue.message, tone: .warning)
            return false
        }
        looking += 1
        FilesDualPanePlan.lookUp(sources, in: folder) { names, reviewed in
            looking -= 1
            if names.isEmpty {
                if let retryID { queue.retry(retryID, choice: nil) }
                else { queue.enqueue(sources, to: folder, move: move, choice: nil) }
            } else {
                let drop = PendingDrop(sources: sources, folder: folder, move: move, names: names,
                                       reviewed: reviewed, retryID: retryID)
                if pending == nil { pending = drop } else { waiting.append(drop) }
            }
            if retryID == nil { failuresOnly = false }
            showsQueue = true
        }
        return true
    }

    private var transferBar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: AOMSpace.x2) {
                Button {
                    withAnimation(AOMMotion.standard) { showsQueue.toggle() }
                } label: {
                    HStack(spacing: AOMSpace.x2) {
                        Image(systemName: showsQueue ? "chevron.down" : "chevron.right").font(AOMFont.caption)
                        Text(queueTitle).font(AOMFont.callout)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(showsQueue ? "Expanded" : "Collapsed")
                if queue.failed > 0 {
                    Button {
                        failuresOnly = !showsQueue || !failuresOnly
                        showsQueue = true
                    } label: {
                        if showsQueue && failuresOnly {
                            Label("All Transfers", systemImage: "list.bullet")
                        } else {
                            Label("Review \(queue.failed) Failed", systemImage: "exclamationmark.triangle")
                        }
                    }
                    .controlSize(.small)
                    .help("Filter this list without retrying any transfer")
                    .accessibilityIdentifier("FilesReviewFailedTransfers")
                }
                Spacer(minLength: AOMSpace.x2)
                if queue.active > 0 || looking > 0 { ProgressView().controlSize(.small) }
                Text("Drag to copy · ⌘ while dropping moves")
                    .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            }
            .padding(.horizontal, AOMSpace.x3)
            .frame(minHeight: AOMSize.rowStandard)
            if showsQueue, !queue.jobs.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(FilesTransferList.visible(queue.jobs, failuresOnly: failuresOnly).reversed()) { job in
                            jobRow(job)
                        }
                    }
                }
                .frame(maxHeight: 150)
                // Clearing finished jobs while looking only at failures
                // would remove rows the person cannot see.
                if !failuresOnly {
                    HStack {
                        Spacer()
                        Button("Clear Finished") { queue.clearFinished() }.controlSize(.small)
                            .disabled(!queue.jobs.contains(where: \.canClear))
                    }
                    .padding(.horizontal, AOMSpace.x3).padding(.bottom, AOMSpace.x2)
                }
            }
        }
        .background(AOMColor.surface)
    }

    private var queueTitle: String {
        if looking > 0, queue.active == 0 { return "Checking the destination…" }
        if queue.jobs.isEmpty { return "Transfers" }
        if showsQueue && failuresOnly && queue.failed > 0 { return "Failed · \(queue.failed)" }
        let remaining = queue.active
        if remaining == 0 { return "Transfers · \(queue.jobs.count)" }
        return remaining == 1 ? "1 transfer remaining" : "\(remaining) transfers remaining"
    }

    private func jobRow(_ job: FilesTransferJob) -> some View {
        let source = FolderRulesSafety.display(job.source)
        let destination = FolderRulesSafety.display(job.folder)
        return HStack(spacing: AOMSpace.x2) {
            Image(systemName: symbol(job.state)).foregroundStyle(tint(job.state)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text("\(job.verb) \(source)")
                    .font(AOMFont.callout).lineLimit(1).truncationMode(.middle)
                    .help(source)
                Text("To \(destination)")
                    .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    .lineLimit(1).truncationMode(.middle)
                    .help(destination)
                if case .failed(let reason) = job.state {
                    Text(reason).font(AOMFont.caption).foregroundStyle(AOMColor.warningText)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true).help(reason)
                }
            }
            Spacer(minLength: AOMSpace.x2)
            if case .failed = job.state {
                Button("Try Again") {
                    guard FilesTransferList.canRetry(job, in: queue.jobs) else { return }
                    plan([job.source], into: job.folder, move: job.move, retryID: job.id)
                }
                .controlSize(.small).fixedSize()
                .accessibilityLabel("Retry \(job.verb.lowercased()) of \(source) to \(destination)")
                // 7.53.7 (A21): an item a failed replace left behind is one click away.
                if let leftover = job.leftover {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([leftover]) }
                        .controlSize(.small).fixedSize()
                        .help("Shows where the item was kept")
                }
                // 7.53.6: a failure that can't be fixed is closed, not kept forever.
                AOMIconButton("xmark", label: "Close") { queue.dismissFailed(job.id) }
                    .help("Removes this failed transfer from the list. Nothing on disk changes.")
            } else {
                Text(label(job.state)).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            }
        }
        .padding(.horizontal, AOMSpace.x3)
        .padding(.vertical, AOMSpace.x1)
        .frame(minHeight: AOMSize.rowDetail)
    }

    private func symbol(_ state: FilesTransferJob.State) -> String {
        switch state {
        case .waiting: "clock"
        case .running: "arrow.right.circle"
        case .done: "checkmark.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        case .skipped: "forward.circle"
        }
    }

    private func tint(_ state: FilesTransferJob.State) -> Color {
        switch state {
        case .done: AOMColor.successText
        case .failed: AOMColor.warningText
        default: AOMColor.textSecondary
        }
    }

    private func label(_ state: FilesTransferJob.State) -> String {
        switch state {
        case .waiting: "Waiting"
        case .running: "Working…"
        case .done: "Done"
        case .skipped: "Skipped"
        case .failed: ""
        }
    }
}

/// A view of the existing queue, never a second set of transfer jobs.
enum FilesTransferList {
    static func visible(_ jobs: [FilesTransferJob], failuresOnly: Bool) -> [FilesTransferJob] {
        guard failuresOnly else { return jobs }
        let failed = jobs.filter { if case .failed = $0.state { return true }; return false }
        return failed.isEmpty ? jobs : failed
    }

    static func canRetry(_ reviewed: FilesTransferJob, in jobs: [FilesTransferJob]) -> Bool {
        guard case .failed = reviewed.state else { return false }
        return jobs.first(where: { $0.id == reviewed.id }) == reviewed
    }
}

private extension FilesDualPanePlan.Obstacle {
    var message: String {
        switch self {
        case .sameFolder: "Choose a different destination folder."
        case .insideSelection: "Choose a folder outside the selection."
        }
    }
}

enum FilesPaneContent: Equatable {
    case reading, failed(String), empty, list

    init(loading: Bool, hasItems: Bool, problem: String?) {
        // Keep a populated list in place during a refresh, but never show a
        // previous failure (or an empty result) while a retry is in flight.
        if hasItems { self = .list }
        else if loading { self = .reading }
        else if let problem { self = .failed(problem) }
        else { self = .empty }
    }
}

@MainActor
final class FilesPaneModel: ObservableObject {
    struct Item: Identifiable, Hashable {
        let url: URL
        let isFolder: Bool
        let size: Int64
        let modified: Date?
        /// 8.17 (U08): the item's Finder tags, read with the listing.
        let tags: [String]
        /// The path, made once: a URL makes its text anew each time.
        let id: String

        init(url: URL, isFolder: Bool, size: Int64, modified: Date?, tags: [String] = []) {
            self.url = url
            self.isFolder = isFolder
            self.size = size
            self.modified = modified
            self.tags = tags
            id = url.path
        }
    }

    let side: String
    @Published private(set) var folder: URL { didSet { chosen = nil } }
    @Published private(set) var items: [Item] = [] {
        didSet {
            tagCounts = FinderTags.counts(items.map(\.tags))
            relist()
        }
    }
    @Published var selection: Set<String> = [] { didSet { chosen = nil } }
    /// 8.17 (U08): tag chips over the list; items with any chosen tag show.
    @Published var tagFilter: [String] = [] { didSet { relist() } }
    @Published private(set) var problem: String?
    /// 7.37 (F2): the folder is read off the main thread; true meanwhile.
    @Published private(set) var loading = false
    /// The folder `items` and `problem` belong to (nil before the first read).
    @Published private(set) var listedFolder: URL? { didSet { chosen = nil } }

    // 9.2 (re-review 10-14): worked out when something they come from changes.
    // Every row that was drawn went through the whole folder for them.
    /// 8.17 (U08): the rows the list shows — every item, or those with a chosen tag.
    private(set) var visibleItems: [Item] = []
    private(set) var tagCounts: [(tag: String, count: Int)] = []
    private var chosen: Chosen?

    private struct Chosen {
        let urls: [URL]
        var obstacle: (folder: URL, issue: FilesDualPanePlan.Obstacle?)?
    }

    private func relist() {
        chosen = nil
        visibleItems = tagFilter.isEmpty ? items : items.filter { item in
            item.tags.contains { tag in tagFilter.contains { FinderTags.same($0, tag) } }
        }
    }
    /// Reads are numbered: only the newest one lands, so moving A → B → C
    /// ends with C's list, error and selection even when A answers last.
    private var request = 0
    /// A refresh asked for while the same folder is being read runs once
    /// after it, however many transfers finished meanwhile.
    private var refreshPending = false
    private let lister: @Sendable (URL) -> Result<[Item], Error>

    init(side: String, lister: @escaping @Sendable (URL) -> Result<[Item], Error> = { FilesPaneModel.list($0) }) {
        self.side = side
        self.lister = lister
        folder = FilesDualPaneStore.folder(side)
        read()
    }

    /// Inspecting one folder on the other side is navigation only. Leave
    /// this pane, its selection, and both remembered folders untouched.
    @discardableResult
    func inspect(_ item: Item, in other: FilesPaneModel, expecting destination: URL) -> Bool {
        guard self !== other, !loading, singleSelection == item, item.isFolder,
              item.url.isFileURL, item.url.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path,
              other.folder == destination, item.url.standardizedFileURL.path != destination.standardizedFileURL.path else { return false }
        other.open(item.url, remember: false)
        return true
    }

    func open(_ url: URL, remember: Bool = true) {
        folder = url.standardizedFileURL
        tagFilter = []
        if remember { FilesDualPaneStore.save(folder, side: side) }
        // The old folder's items go at once: no copy or move can pick from
        // them while the new folder is read.
        selection = []
        items = []
        problem = nil
        listedFolder = nil
        refreshPending = false
        read()
    }

    func up() {
        let parent = folder.deletingLastPathComponent()
        if parent.path != folder.path { open(parent) }
    }

    func choose() {
        let panel = AOMFilePicker.open(files: false, folders: true, directory: folder)
        if AOMOverlayActivation.runModal(panel) == .OK, let url = panel.url { open(url) }
    }

    /// Reads the folder again — once after the read in progress when there
    /// is one, however many transfers finished meanwhile.
    func reload() {
        if loading {
            refreshPending = true
            return
        }
        read()
    }

    /// Folder reads block on the disk (a slow or network volume for
    /// seconds), so they run on their own queue, not Swift's few
    /// cooperative threads.
    private static let readQueue = DispatchQueue(label: "AOM.FilesPane.read", qos: .userInitiated, attributes: .concurrent)

    private func read() {
        request &+= 1
        let request = request
        let folder = folder
        let lister = lister
        loading = true
        Self.readQueue.async {
            let result = lister(folder)
            Task { @MainActor in self.apply(result, of: folder, request: request) }
        }
    }

    private func apply(_ result: Result<[Item], Error>, of folder: URL, request: Int) {
        // A newer read (another folder, or this one again) replaced it.
        guard request == self.request, self.folder == folder else { return }
        loading = false
        switch result {
        case .success(let listed):
            items = listed
            problem = nil
        case .failure(let error):
            items = []
            problem = FilesFileActions.reason(error)
        }
        listedFolder = folder
        selection.formIntersection(Set(items.map(\.id)))
        if refreshPending {
            refreshPending = false
            read()
        }
    }

    /// The folder's items, folders first, as Finder sorts names (off the main thread).
    nonisolated static func list(_ folder: URL) -> Result<[Item], Error> {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .fileSizeKey, .contentModificationDateKey, .tagNamesKey]
        return Result {
            let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
            return sorted(urls.map { url in
                let values = try? url.resourceValues(forKeys: Set(keys))
                return Item(url: url, isFolder: values?.isDirectory == true && values?.isPackage != true,
                            size: Int64(values?.fileSize ?? 0), modified: values?.contentModificationDate,
                            tags: values?.tagNames ?? [])
            })
        }
    }

    /// Folders first, then by name as Finder sorts it.
    nonisolated static func sorted(_ items: [Item]) -> [Item] {
        items.sorted { a, b in
            if a.isFolder != b.isFolder { return a.isFolder }
            return a.url.lastPathComponent.localizedStandardCompare(b.url.lastPathComponent) == .orderedAscending
        }
    }

    func toggleTagFilter(_ tag: String) {
        if let index = tagFilter.firstIndex(where: { FinderTags.same($0, tag) }) { tagFilter.remove(at: index) }
        else { tagFilter.append(tag) }
        selection.formIntersection(Set(visibleItems.map(\.id)))
    }

    var content: FilesPaneContent {
        FilesPaneContent(loading: loading, hasItems: !items.isEmpty, problem: problem)
    }

    var selectedURLs: [URL] {
        if let chosen { return chosen.urls }
        let isListed = listedFolder == folder && !selection.isEmpty
        let urls = isListed ? visibleItems.filter { selection.contains($0.id) }.map(\.url) : []
        chosen = Chosen(urls: urls)
        return urls
    }

    /// What keeps the selection from going to `destination`.
    func obstacle(into destination: URL) -> FilesDualPanePlan.Obstacle? {
        if let known = chosen?.obstacle, known.folder == destination { return known.issue }
        let issue = FilesDualPanePlan.firstObstacle(selectedURLs, into: destination)
        chosen?.obstacle = (destination, issue)
        return issue
    }

    var singleSelection: Item? {
        guard listedFolder == folder, selection.count == 1, let id = selection.first else { return nil }
        return items.first { $0.id == id }
    }

    /// What a command on `item` acts on: the selection when the item is in
    /// it, else the item — nothing while the list isn't the folder's yet.
    func urls(for item: Item) -> [URL] {
        guard listedFolder == folder, items.contains(where: { $0.id == item.id }) else { return [] }
        return selection.contains(item.id) ? selectedURLs : [item.url]
    }

    /// Resolve drag IDs at gesture time, in list order. Never send a partial
    /// selection if a refresh replaced a row between mouse-down and the drag.
    func dragURLs(for ids: [String]) -> [URL] {
        guard listedFolder == folder, let first = ids.first,
              let row = items.first(where: { $0.id == first }) else { return [] }
        if ids.count > 1 {
            guard ids.count == selection.count, Set(ids) == selection else { return [] }
        }
        let urls = self.urls(for: row)
        guard !selection.contains(first) || urls.count == selection.count else { return [] }
        return urls
    }
}

/// A row's icon, name and second line, drawn again when the item differs or
/// a minute has passed, not at each change of the selection.
private struct FilesPaneRowLabel: View {
    let item: FilesPaneModel.Item
    let minute: Int

    var body: some View {
        HStack(spacing: AOMSpace.x2) {
            // 7.37 (F2): the shared icon cache, not a lookup per redraw.
            Image(nsImage: AOMIconCache.file(item.id))
                .resizable().frame(width: AOMIcon.row + AOMSpace.x2, height: AOMIcon.row + AOMSpace.x2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(item.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                // Kind, size and age in one quiet line, as Finder's list does.
                Text(meta).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide).lineLimit(1)
            }
        }
    }

    /// Kind · size · age; a folder has no size.
    private var meta: String {
        let kind = item.isFolder ? "Folder" : (item.url.pathExtension.isEmpty ? "File" : item.url.pathExtension.uppercased())
        var parts = [kind]
        if !item.isFolder { parts.append(ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file)) }
        if let modified = item.modified { parts.append(AOMRelativeTime.string(modified)) }
        return AOMMeta.line(parts)
    }
}

/// A row's menu, worked out when it opens.
private struct FilesPaneRowMenu: View {
    let model: FilesPaneModel
    let item: FilesPaneModel.Item
    let destination: URL
    let opposite: FilesPaneModel
    let send: ([URL], URL, Bool) -> Bool

    var body: some View {
        let urls = model.urls(for: item)
        let issue = FilesDualPanePlan.firstObstacle(urls, into: destination)
        if item.isFolder, model.singleSelection == item {
            FilesPaneInspectButton(model: model, item: item, destination: destination, opposite: opposite)
            Divider()
        }
        if let issue { Text(issue.message) }
        Button("Copy to Other Side") { _ = send(model.urls(for: item), destination, false) }
            .disabled(urls.isEmpty || issue != nil)
        Button("Move to Other Side") { _ = send(model.urls(for: item), destination, true) }
            .disabled(urls.isEmpty || issue != nil)
        Divider()
        Button("Show in Finder") {
            let current = model.urls(for: item)
            if !current.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(current) }
        }
        .disabled(urls.isEmpty)
    }
}

/// Distinct from Copy/Move: no drag, transfer or preference write.
private struct FilesPaneInspectButton: View {
    let model: FilesPaneModel
    let item: FilesPaneModel.Item
    let destination: URL
    let opposite: FilesPaneModel

    var body: some View {
        let side = model.side == "left" ? "Right" : "Left"
        Button("Open in \(side) Pane") {
            guard !FilesPageSamples.enabled else { return }
            model.inspect(item, in: opposite, expecting: destination)
        }
        .controlSize(.small)
        .disabled(model.loading || item.url.standardizedFileURL.path == destination.standardizedFileURL.path)
        .help("Browse \(FolderRulesSafety.display(item.url)) without moving or copying anything")
        .accessibilityLabel("Open \(item.url.lastPathComponent) in the \(side.lowercased()) pane")
    }
}

extension FilesPaneColumn {
    /// The destination is part of the action, not just a name in another
    /// pane. Keep the full path available even with two identically named folders.
    @ViewBuilder private var selectionBar: some View {
        let chosen = model.selectedURLs
        if !chosen.isEmpty {
            let issue = model.obstacle(into: destination)
            let path = FolderRulesSafety.display(destination)
            AOMDivider()
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                HStack(spacing: AOMSpace.x2) {
                    Text("\(chosen.count) selected")
                        .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    Spacer(minLength: 0)
                    if let item = model.singleSelection, item.isFolder {
                        FilesPaneInspectButton(model: model, item: item, destination: destination, opposite: opposite)
                    }
                    // 8.17 (U08): Finder tags for every selected item at once.
                    FilesTagsButton(urls: chosen) { model.reload() }
                }
                if let issue {
                    Text(issue.message).font(AOMFont.caption).foregroundStyle(AOMColor.warningText)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("To \(path)").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                        .lineLimit(1).truncationMode(.middle).help(path)
                }
                HStack(spacing: AOMSpace.x2) {
                    Spacer(minLength: 0)
                    Button("Move") { _ = send(chosen, destination, true) }
                        .accessibilityLabel("Move \(chosen.count) selected to \(path)")
                        .help("Move the selection to \(path)")
                    Button("Copy to Other Pane") { _ = send(chosen, destination, false) }
                        .aomPrimaryButton()
                        .accessibilityLabel("Copy \(chosen.count) selected to \(path)")
                        .help("Copy the selection to \(path)")
                }
                .controlSize(.small)
                .disabled(issue != nil)
            }
            .padding(.horizontal, AOMSpace.x3)
            .padding(.vertical, AOMSpace.x2)
        }
    }
}

struct FilesPaneColumn: View {
    @ObservedObject var model: FilesPaneModel
    let destination: URL
    let opposite: FilesPaneModel
    let drop: ([URL]) -> Bool
    /// Use the same destination the controls name, including in a context menu.
    let send: ([URL], URL, Bool) -> Bool
    @State private var targeted = false
    @Namespace private var dragScope
    /// 8.16 (N08): holding dragged files over a folder row opens it.
    @StateObject private var spring = AOMSpringLoader()

    var body: some View {
        VStack(spacing: 0) {
            // The path bar (Finder): the folder's name, its full path under it in
            // guide ink, and the folder's own actions at the trailing end.
            HStack(spacing: AOMSpace.x2) {
                Button { model.up() } label: { Image(systemName: "chevron.up") }
                    .buttonStyle(.borderless).help("Enclosing Folder")
                    .accessibilityLabel("Enclosing folder for \(model.side) pane")
                    .disabled(model.folder.deletingLastPathComponent().path == model.folder.path)
                VStack(alignment: .leading, spacing: 0) {
                    Text(model.folder.lastPathComponent.isEmpty ? "/" : model.folder.lastPathComponent)
                        .font(AOMFont.callout.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                    Text(FolderRulesSafety.display(model.folder))
                        .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                        .lineLimit(1).truncationMode(.head)
                }
                Spacer(minLength: AOMSpace.x2)
                if model.loading && !model.items.isEmpty {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel("Reading the folder")
                }
                if case .failed = model.content {
                    Button("Retry") { model.reload() }.controlSize(.small)
                        .accessibilityLabel("Retry reading \(model.side) pane")
                } else {
                    Button { model.reload() } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.borderless).help("Reload").accessibilityLabel("Reload \(model.side) pane")
                        .disabled(model.loading)
                }
                Button("Choose Folder…") { model.choose() }.controlSize(.small)
                    .help("Choose another folder for this pane")
                    .aomCoachAnchor("files.chooseFolder")
                    .accessibilityLabel("Choose folder for \(model.side) pane")
            }
            .padding(.horizontal, AOMSpace.x3)
            .frame(minHeight: AOMSize.rowSingle + AOMSpace.x2)
            AOMDivider()
            switch model.content {
            case .reading:
                ProgressView("Reading folder…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let problem):
                AOMNotice(.warning, "Can't list this folder", detail: "Because \(problem).")
                    .padding(AOMSpace.x3)
                Spacer()
            case .empty:
                AOMEmptyState("No visible items", systemImage: "folder",
                              message: "Drop files here to copy, or choose another folder.")
            case .list:
                FilesTagFilterBar(model: model)
                fileList
                selectionBar
            }
        }
        .aomDropTarget(targeted, radius: AOMRadius.card)
        .overlay(alignment: .top) {
            if spring.state.openKey != nil, !spring.state.dropped {
                Label(AOMSpringLoading.sentence("copy into", model.folder.lastPathComponent) + " · ⌘ moves",
                      systemImage: "arrow.down.circle.fill")
                    .aomText(AOMFont.callout.weight(.medium), AOMColor.text)
                    .padding(.horizontal, AOMSpace.x3).padding(.vertical, AOMSpace.x1)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(AOMColor.accent, lineWidth: 1))
                    .padding(.top, AOMSize.rowSingle + AOMSpace.x4)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            spring.drop()
            return drop(urls)
        } isTargeted: { targeted = $0 }
        .aomCoachAnchor(model.side == "left" ? "files.leftPane" : "files.rightPane")
    }

    @ViewBuilder private var fileList: some View {
        if #available(macOS 26, *) {
            rows
                .dragContainer(for: URL.self, itemID: \URL.path, in: dragScope) { (ids: [String]) in
                    model.dragURLs(for: ids)
                }
                .dragContainerSelection(Array(model.selection), containerNamespace: dragScope)
        } else {
            rows
        }
    }

    private var rows: some View {
        let minute = Int(Date().timeIntervalSinceReferenceDate / 60)
        return List(model.visibleItems, selection: $model.selection) { item in
            FilesPaneRowLabel(item: item, minute: minute)
                .tag(item.id)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { open(item) }
                .accessibilityAction(named: "Open") { open(item) }
                .modifier(FilesPaneRowDrag(model: model, item: item, scope: dragScope))
                .modifier(FilesSpringFolderRow(item: item, model: model, spring: spring, send: send))
                .contextMenu {
                    FilesPaneRowMenu(model: model, item: item, destination: destination, opposite: opposite, send: send)
                }
        }
        .listStyle(.inset)
        .accessibilityLabel("Files in \(model.side) pane")
        .onKeyPress(.return, phases: .down) { press in
            guard press.modifiers.intersection([.command, .control, .option, .shift]).isEmpty,
                  (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true,
                  let item = model.singleSelection else { return .ignored }
            open(item)
            return .handled
        }
    }

    private func open(_ item: FilesPaneModel.Item) {
        guard !FilesPageSamples.enabled, model.listedFolder == model.folder,
              let current = model.items.first(where: { $0.id == item.id }) else { return }
        if current.isFolder { model.open(current.url) } else { NSWorkspace.shared.open(current.url) }
    }
}

/// One file URL per dragged item. macOS 14/15 have no drag containers;
/// keep their single-row drag and the selection bar's multi-file actions.
private struct FilesPaneRowDrag: ViewModifier {
    let model: FilesPaneModel
    let item: FilesPaneModel.Item
    let scope: Namespace.ID

    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.draggable(containerItemID: item.id, containerNamespace: scope)
        } else {
            content.onDrag {
                guard let url = model.dragURLs(for: [item.id]).first(where: { $0.path == item.id }) else {
                    return NSItemProvider()
                }
                return NSItemProvider(object: url as NSURL)
            }
        }
    }
}


/// 8.16 (N08): a folder row is a drop target of its own. Dropped files go
/// into that folder; held there for a moment, the pane opens it so the drop
/// can land further in. Letting go anywhere else returns the pane to where
/// it was.
private struct FilesSpringFolderRow: ViewModifier {
    let item: FilesPaneModel.Item
    let model: FilesPaneModel
    @ObservedObject var spring: AOMSpringLoader
    let send: ([URL], URL, Bool) -> Bool
    @State private var targeted = false

    func body(content: Content) -> some View {
        if item.isFolder, !FilesPageSamples.enabled {
            content
                .aomSpringFeedback(dwelling: spring.state.dwellingKey == item.id, open: false, sentence: "")
                .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
                    spring.drop()
                    let destination = item.url
                    let move = NSEvent.modifierFlags.contains(.command)
                    FilesDroppedURLs.load(providers) { urls in _ = send(urls, destination, move) }
                    return true
                }
                .onChange(of: targeted) { _, inside in
                    let back = model.folder
                    let folder = item.url
                    spring.targeted(item.id, inside, sentence: AOMSpringLoading.sentence("copy into", folder.lastPathComponent),
                                    open: { model.open(folder, remember: false) },
                                    revert: { model.open(back, remember: false) })
                }
        } else {
            content
        }
    }
}

/// File URLs from a drop's providers, delivered once on the main queue.
enum FilesDroppedURLs {
    private final class Box: @unchecked Sendable {
        let lock = NSLock()
        var urls: [URL] = []
        func add(_ url: URL) { lock.lock(); urls.append(url); lock.unlock() }
    }

    static func load(_ providers: [NSItemProvider], then deliver: @escaping @MainActor ([URL]) -> Void) {
        let box = Box()
        let group = DispatchGroup()
        for provider in providers where provider.canLoadObject(ofClass: URL.self) {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url, url.isFileURL { box.add(url) }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            let urls = box.urls
            MainActor.assumeIsolated { if !urls.isEmpty { deliver(urls) } }
        }
    }
}
