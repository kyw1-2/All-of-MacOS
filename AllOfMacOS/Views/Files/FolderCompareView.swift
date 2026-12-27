import AOMCore
import AppKit
import SwiftUI

/// 7.5 (Codex F08): Compare Folders — two folders by relative path, then
/// copy only what one side is missing, in the direction you pick.
@MainActor
final class FolderCompareModel: ObservableObject {
    enum Filter: String, CaseIterable, Identifiable {
        case differences, missing, all
        var title: String {
            switch self {
            case .differences: return "Differences"
            case .missing: return "Missing"
            case .all: return "Everything"
            }
        }
    }

    @Published var left: URL?
    @Published var right: URL?
    @Published private(set) var comparison: FolderCompare.Comparison? { didSet { relist() } }
    @Published private(set) var problem: String?
    @Published var filter: Filter = .differences { didSet { relist() } }
    @Published var direction: FolderCompare.Direction = .leftToRight {
        didSet {
            picked = []
            relist()
        }
    }
    @Published var picked: Set<String> = []
    /// Item id → what happened when it was copied (or why it wasn't).
    @Published private(set) var notes: [String: String] = [:]

    /// One at a time. 9.3 (U1): each is a task, with its row at the foot of the
    /// window, and in the list once it takes long or the window closed.
    private enum Work { case comparing, copying }
    @Published private var work: Work?
    @Published private(set) var job: AOMJob?
    var comparing: Bool { work == .comparing }
    var copying: Bool { work == .copying }
    var isBusy: Bool { work != nil }
    /// The window it is in, to come back to from the list.
    weak var host: CompareModel?

    // 9.2 (re-review 10-37): worked out when the comparison, the filter or the
    // direction changes. The window went through every item some ten times each
    // time it was drawn.
    private(set) var shown: [FolderCompare.Item] = []
    @Published var sortOrder: [KeyPathComparator<FolderCompare.Item>] = [] { didSet { relist() } }
    private(set) var copyable: [FolderCompare.Item] = []
    /// "3 only on the left, 12 same"
    private(set) var counts = ""

    private func relist() {
        let items = comparison?.items ?? []
        copyable = items.filter { $0.canCopy && $0.status == direction.copies }
        switch filter {
        case .all: shown = items
        case .missing: shown = items.filter { $0.status == direction.copies }
        case .differences: shown = items.filter { $0.status != .same }
        }
        if !sortOrder.isEmpty { shown.sort(using: sortOrder) }
        let count = items.reduce(into: [FolderCompare.Status: Int]()) { $0[$1.status, default: 0] += 1 }
        counts = FolderCompare.Status.allCases.compactMap { status in
            count[status].map { "\($0) \(status.title.lowercased())" }
        }.joined(separator: ", ")
    }

    var pickedItems: [FolderCompare.Item] { copyable.filter { picked.contains($0.id) } }

    func choose(_ isLeft: Bool) {
        guard let url = AOMFileToolsLauncher.pick("Choose the \(isLeft ? "left" : "right") folder.", types: [], directories: true)?.first else { return }
        if isLeft { left = url } else { right = url }
        startOver()
    }

    func swapSides() {
        (left, right) = (right, left)
        startOver()
    }

    private func startOver() {
        comparison = nil
        picked = []
        notes = [:]
        job?.dismiss()
        job = nil
        if left != nil, right != nil { compare() }
    }

    func compare() {
        guard let left, let right, !isBusy else { return }
        // 9.3.1: one that is stopped, or fails, leaves the last one as it was,
        // with what was picked in it.
        problem = nil
        let job = start(.comparing, "Compare \(Self.names(left, right))", AOMJobProgress("Reading", unit: .items))
        let line = job.line
        Task.detached(priority: .userInitiated) {
            let outcome = Result {
                try FolderCompare.compare(left, right, isCancelled: { line.isStopped }, report: { line.report($0) })
            }
            await MainActor.run {
                guard self.job === job, self.comparing else { return }
                self.work = nil
                switch outcome {
                case .success(let comparison?):
                    self.notes = [:]
                    self.comparison = comparison
                    // Missing items start picked: that is what the window is for.
                    self.picked = Set(self.copyable.map(\.id))
                    // The window shows what came of it.
                    self.job = nil
                    job.end(AOMJobEnd(.done, self.counts.isEmpty ? "Both folders are empty" : self.counts), saidInWindow: true)
                case .success(nil):
                    job.end(AOMJobEnd(.stopped, "Stopped before the comparison finished"))
                case .failure(let error):
                    self.problem = error.localizedDescription
                    self.job = nil
                    job.end(AOMJobEnd(.failed, error.localizedDescription), saidInWindow: true)
                }
            }
        }
    }

    /// Picks those of them that can be copied, or lets go of them when all are.
    func togglePicks(_ ids: Set<String>) {
        let these = ids.intersection(copyable.map(\.id))
        if these.isSubset(of: picked) { picked.subtract(these) } else { picked.formUnion(these) }
    }

    /// Pure: what an empty list says. 9.3.1: with nothing missing on one side it
    /// said that nothing differs, whatever did.
    nonisolated static func emptyText(_ filter: Filter, _ direction: FolderCompare.Direction, holdsItems: Bool) -> String {
        guard holdsItems else { return "Both folders are empty" }
        guard filter == .missing else { return "Nothing differs: every file is on both sides with the same contents" }
        return "Nothing is missing on the \(direction == .leftToRight ? "right" : "left")"
    }

    func copy() { copy(pickedItems) }

    private func copy(_ items: [FolderCompare.Item]) {
        guard !items.isEmpty, !isBusy, let comparison else { return }
        let direction = direction
        let target = direction == .leftToRight ? comparison.right : comparison.left
        let job = start(.copying, "Copy \(AOMJobUnit.items.titled(items.count)) to \(target.lastPathComponent)",
                        AOMJobProgress("Copying", total: Int64(items.count), unit: .items))
        let line = job.line
        Task.detached(priority: .userInitiated) {
            let result = FolderCompare.copyMissing(items, direction: direction, isCancelled: { line.isStopped }, report: { line.report($0) })
            // 9.2: with thousands of items the comparison took seconds to go
            // through, and the main thread did it.
            let after = comparison.copying(result, direction)
            let sources = Dictionary(items.map { ($0.id, ($0.path, ($0.left ?? $0.right)?.url)) }, uniquingKeysWith: { first, _ in first })
            await MainActor.run {
                // What was copied is on the disk, also when nobody waited for it.
                FilesActivityLog.shared.record("Copied \(result.copied.count) of \(items.count) \(direction.title)", tool: "Compare Folders",
                                               files: result.written, failures: result.skipped.compactMap { id, why in
                                                   sources[id]?.1.map { FilesTransfer.Failure(url: $0, reason: why) }
                                               })
                guard self.job === job, self.copying else { return }
                self.work = nil
                self.notes.merge(result.copied.map { ($0, "Copied") } + result.skipped.map { ($0.key, $0.value) }) { $1 }
                self.comparison = after
                self.picked.subtract(result.copied)
                let failures = items.compactMap { item in result.skipped[item.id].map { AOMJobFailure(id: item.id, item.path, $0) } }
                job.onRetry = {
                    let failed = Set(failures.map(\.id))
                    self.copy(self.copyable.filter { failed.contains($0.id) })
                }
                job.showInFinder(result.written, in: target)
                job.end(.counted(result.copied.count, of: items.count, "copied", unit: .items, isStopped: result.cancelled, failures: failures))
            }
        }
    }

    /// "Work and Archive"; the folders they are in too when both have one name.
    nonisolated static func names(_ left: URL, _ right: URL) -> String {
        let isSame = left.lastPathComponent == right.lastPathComponent
        return [left, right].map { url in
            isSame ? url.deletingLastPathComponent().lastPathComponent + "/" + url.lastPathComponent : url.lastPathComponent
        }.joined(separator: " and ")
    }

    private func start(_ work: Work, _ title: String, _ progress: AOMJobProgress) -> AOMJob {
        self.job?.dismiss()
        let job = AOMJobs.shared.start(.compare, title, progress)
        job.onLetGo = { [weak self, weak job] in
            guard let self, self.job === job else { return }
            self.work = nil
        }
        // The list brings the window back with everything that was in it.
        if let host { job.onOpen = { AOMFileToolsLauncher.show(host) } }
        self.work = work
        self.job = job
        return job
    }

    func cancel() { job?.stop() }

    /// A comparison nobody waited long for goes with its window; what copies, or
    /// took long already, goes on in the list.
    func windowClosed() {
        guard comparing, let job, !job.isLong else { return }
        work = nil
        self.job = nil
        job.drop()
    }
}

struct FolderCompareView: View {
    @ObservedObject var model: FolderCompareModel
    /// The rows the arrow keys are on.
    @State private var chosen: Set<FolderCompare.Item.ID> = []

    var body: some View {
        AOMToolScaffold(help: "Files of the same size are compared byte by byte. Only what's missing is copied; nothing is replaced.",
                        helpTopic: "Compare Folders", showsStatus: false, job: model.job) {
            Group {
                AOMSourceWell(role: "Left", url: model.left, symbol: "folder") { model.choose(true) }
                    .frame(maxWidth: AOMSize.sourceWell)
                Button { model.swapSides() } label: { Image(systemName: "arrow.left.arrow.right") }
                    .help("Swap the two folders")
                    .accessibilityLabel("Swap the two folders")
                    .disabled(model.left == nil && model.right == nil)
                AOMSourceWell(role: "Right", url: model.right, symbol: "folder") { model.choose(false) }
                    .frame(maxWidth: AOMSize.sourceWell)
            }
            .disabled(model.isBusy)
            Spacer(minLength: AOMSpace.x2).layoutPriority(-1)
            Button(model.comparison == nil ? "Compare" : "Compare Again") { model.compare() }
                .aomPrimaryButton()
                .keyboardShortcut(.defaultAction)
                .disabled(model.left == nil || model.right == nil || model.isBusy)
        } content: {
            if let problem = model.problem {
                AOMNotice(.error, "Can't Compare These", detail: problem) {
                    Button("Choose Left…") { model.choose(true) }
                    Button("Choose Right…") { model.choose(false) }
                }
            }
            if let comparison = model.comparison {
                HStack(spacing: AOMSpace.x3) {
                    AOMSegmented("Show", selection: $model.filter, FolderCompareModel.Filter.allCases) { Text($0.title).tag($0) }
                    .fixedSize()
                    Text(model.counts).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide).lineLimit(1)
                    Spacer()
                }
                Table(model.shown, selection: $chosen, sortOrder: $model.sortOrder.endingInOwnOrder()) {
                    TableColumn("") { item in
                        if item.canCopy && item.status == model.direction.copies {
                            Toggle("", isOn: Binding(get: { model.picked.contains(item.id) },
                                                     set: { on in if on { model.picked.insert(item.id) } else { model.picked.remove(item.id) } }))
                                .labelsHidden()
                                .accessibilityLabel("Copy \(item.path)")
                        }
                    }
                    .width(24)
                    TableColumn("Status", value: \.status.title) { item in
                        Label(item.status.title, systemImage: symbol(item.status))
                            .foregroundStyle(color(item.status))
                            .lineLimit(1)
                    }
                    .width(min: 120, ideal: 150)
                    TableColumn("Path", value: \.path) { item in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.path).lineLimit(1).truncationMode(.middle).help(item.path)
                            if let note = model.notes[item.id] ?? item.note {
                                Text(note).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide).lineLimit(1).help(note)
                            }
                        }
                    }
                    TableColumn("Left", value: \.leftSize) { item in Text(describe(item.left)).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide) }
                        .width(min: 110, ideal: 150)
                    TableColumn("Right", value: \.rightSize) { item in Text(describe(item.right)).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide) }
                        .width(min: 110, ideal: 150)
                }
                // Gemini 7.5 idea (ForkLift): a row that differs opens in the tool that shows how.
                .contextMenu(forSelectionType: FolderCompare.Item.ID.self) { ids in
                    let items = comparison.items.filter { ids.contains($0.id) }
                    let urls = items.flatMap { sides($0) }
                    if items.count == 1, let item = items.first {
                        if urls.count == 2, urls.allSatisfy({ $0.pathExtension.lowercased() == "pdf" }) {
                            Button("Compare the Two PDFs") { AOMFileToolsLauncher.comparePDFs(urls) }
                        } else if urls.count == 2, item.left?.isFolder == false, item.right?.isFolder == false {
                            // 7.29 (DeepSeek R3): what differs inside the two files.
                            Button("Compare the Two Files") { AOMFileToolsLauncher.compareFiles(urls) }
                        }
                    }
                    if !urls.isEmpty {
                        Button(items.count == 1 && urls.count == 2 ? "Show Both in Finder" : "Show in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting(urls)
                        }
                        Button(items.count == 1 ? "Copy Path" : "Copy Paths") {
                            AOMPlainText.write(urls.map(\.path).joined(separator: "\n"))
                        }
                    }
                } primaryAction: { ids in
                    guard let item = comparison.items.first(where: { ids.contains($0.id) }) else { return }
                    let urls = sides(item)
                    if urls.count == 2, urls.allSatisfy({ $0.pathExtension.lowercased() == "pdf" }) { AOMFileToolsLauncher.comparePDFs(urls) }
                    else if urls.count == 2, item.left?.isFolder == false, item.right?.isFolder == false { AOMFileToolsLauncher.compareFiles(urls) }
                    else { NSWorkspace.shared.activateFileViewerSelecting(urls) }
                }
                // 9.3.1: the arrow keys had no row to be on, and Space none to pick.
                .onKeyPress(.space, phases: .down) { _ in
                    guard !chosen.isEmpty, !model.isBusy else { return .ignored }
                    model.togglePicks(chosen)
                    return .handled
                }
                .overlay {
                    if model.shown.isEmpty {
                        Text(FolderCompareModel.emptyText(model.filter, model.direction, holdsItems: !comparison.items.isEmpty))
                            .foregroundStyle(AOMColor.textGuide)
                    }
                }
                footer(comparison)
            } else if !model.comparing {
                AOMSection("Differences", padding: AOMSpace.cardPadding, fillsHeight: true) {
                    AOMEmptyState("Choose two folders", systemImage: "folder.badge.questionmark",
                                  message: "Such as a work folder and its copy on an external drive.")
                        .frame(maxWidth: .infinity, minHeight: 200)
                }
            }
        }
    }

    private func footer(_ comparison: FolderCompare.Comparison) -> some View {
        HStack(spacing: AOMSpace.x3) {
            AOMSegmented("Copy", selection: $model.direction, FolderCompare.Direction.allCases) { Text($0.title).tag($0) }
                .fixedSize()
                .disabled(model.isBusy)
            Text(comparison.ignoresCase ? "Names matched without case" : "Names matched with case")
                .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            Spacer()
            Text("\(model.picked.count) of \(model.copyable.count) missing picked")
                .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
            // The other direction starts with none picked, however many there are.
            Button(model.picked.count < model.copyable.count ? "Pick All" : "Pick None") { model.togglePicks(Set(model.copyable.map(\.id))) }
                .disabled(model.copyable.isEmpty || model.isBusy)
            Button("Copy Missing") { model.copy() }
                .aomPrimaryButton()
                .disabled(model.picked.isEmpty || model.isBusy)
        }
    }

    private func sides(_ item: FolderCompare.Item) -> [URL] { [item.left?.url, item.right?.url].compactMap { $0 } }

    private func describe(_ side: FolderCompare.Side?) -> String {
        guard let side else { return "—" }
        if side.isLink { return "Link" }
        let size = SystemStatus.size(side.size)
        if side.isFolder { return "Folder · \(side.files) file\(side.files == 1 ? "" : "s") · \(size)" }
        guard let date = side.modified else { return size }
        return "\(size) · \(date.formatted(date: .abbreviated, time: .shortened))"
    }

    private func symbol(_ status: FolderCompare.Status) -> String {
        switch status {
        case .leftOnly: return "arrow.left.circle"
        case .rightOnly: return "arrow.right.circle"
        case .differs: return "notequal.circle"
        case .same: return "equal.circle"
        case .problem: return "exclamationmark.triangle"
        }
    }

    private func color(_ status: FolderCompare.Status) -> Color {
        switch status {
        case .leftOnly, .rightOnly: return AOMColor.accent
        case .differs: return AOMColor.warningText
        case .same: return AOMColor.textSecondary
        case .problem: return AOMColor.dangerText
        }
    }
}
