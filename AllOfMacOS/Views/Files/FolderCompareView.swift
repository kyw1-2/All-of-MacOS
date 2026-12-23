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
    @Published private(set) var comparing = false
    @Published private(set) var problem: String?
    @Published var filter: Filter = .differences { didSet { relist() } }
    @Published var direction: FolderCompare.Direction = .leftToRight {
        didSet {
            picked = []
            relist()
        }
    }
    @Published var picked: Set<String> = []
    @Published private(set) var copying = false
    let progress = Progress()
    /// Item id → what happened when it was copied (or why it wasn't).
    @Published private(set) var notes: [String: String] = [:]
    @Published private(set) var message: String?
    private var stop: AOMCancelFlag?

    /// How far it is, seen by the line that shows it. 9.2 (re-review 10-18):
    /// each file that was copied drew the whole window.
    @MainActor
    final class Progress: ObservableObject {
        @Published fileprivate(set) var path = ""
        @Published fileprivate(set) var copied = 0
        fileprivate(set) var total = 1
    }

    // 9.2 (re-review 10-37): worked out when the comparison, the filter or the
    // direction changes. The window went through every item some ten times each
    // time it was drawn.
    private(set) var shown: [FolderCompare.Item] = []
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
        let count = items.reduce(into: [FolderCompare.Status: Int]()) { $0[$1.status, default: 0] += 1 }
        counts = FolderCompare.Status.allCases.compactMap { status in
            count[status].map { "\($0) \(status.title.lowercased())" }
        }.joined(separator: ", ")
    }

    var pickedItems: [FolderCompare.Item] { copyable.filter { picked.contains($0.id) } }

    func choose(_ isLeft: Bool) {
        guard let url = AOMFileToolsLauncher.pick("Choose the \(isLeft ? "left" : "right") folder.", types: [], directories: true)?.first else { return }
        if isLeft { left = url } else { right = url }
        comparison = nil
        if left != nil, right != nil { compare() }
    }

    func swapSides() {
        (left, right) = (right, left)
        comparison = nil
        if left != nil, right != nil { compare() }
    }

    func compare() {
        guard let left, let right, !comparing else { return }
        comparing = true
        problem = nil
        message = nil
        notes = [:]
        picked = []
        let flag = AOMCancelFlag()
        stop = flag
        Task.detached(priority: .userInitiated) {
            var last = Date.distantPast
            let outcome = Result {
                try FolderCompare.compare(left, right, isCancelled: { flag.isSet }) { path in
                    let now = Date()
                    guard now.timeIntervalSince(last) > 0.1 else { return }
                    last = now
                    Task { @MainActor in self.progress.path = path }
                }
            }
            await MainActor.run {
                self.comparing = false
                self.stop = nil
                switch outcome {
                case .success(let comparison?):
                    self.comparison = comparison
                    // Missing items start picked: that is what the window is for.
                    self.picked = Set(self.copyable.map(\.id))
                case .success(nil): self.message = "Stopped before the comparison finished"
                case .failure(let error): self.problem = error.localizedDescription
                }
            }
        }
    }

    func copy() {
        let items = pickedItems
        guard !items.isEmpty, !copying else { return }
        copying = true
        progress.total = items.count
        progress.copied = 0
        let flag = AOMCancelFlag()
        stop = flag
        let direction = direction
        Task.detached(priority: .userInitiated) {
            var last = Date.distantPast
            let result = FolderCompare.copyMissing(items, direction: direction, isCancelled: { flag.isSet }) { number in
                let now = Date()
                guard now.timeIntervalSince(last) > 0.1 else { return }
                last = now
                Task { @MainActor in self.progress.copied = number }
            }
            // 9.2: with thousands of items the comparison took seconds to go
            // through, and the main thread did it.
            let before = await MainActor.run { self.comparison }
            let after = before?.copying(result, direction)
            let sources = Dictionary(items.map { ($0.id, ($0.left ?? $0.right)?.url) }, uniquingKeysWith: { first, _ in first })
            await MainActor.run {
                self.copying = false
                self.stop = nil
                self.notes.merge(result.copied.map { ($0, "Copied") } + result.skipped.map { ($0.key, $0.value) }) { $1 }
                if let after { self.comparison = after }
                self.picked.subtract(result.copied)
                var text = "Copied \(result.copied.count) of \(items.count) \(direction.title)"
                if result.cancelled { text = "Stopped: " + text }
                if !result.skipped.isEmpty { text += " · \(result.skipped.count) left as they were (see the rows)" }
                self.message = text
                FilesActivityLog.shared.record(text, tool: "Compare Folders", files: result.written,
                                               failures: result.skipped.compactMap { id, why in
                                                   sources[id]?.map { FilesTransfer.Failure(url: $0, reason: why) }
                                               })
            }
        }
    }

    func cancel() { stop?.set() }
}

struct FolderCompareView: View {
    @ObservedObject var model: FolderCompareModel

    var body: some View {
        AOMToolScaffold(help: "Files of the same size are compared byte by byte. Only what's missing is copied; nothing is replaced.",
                        helpTopic: "Compare Folders", showsStatus: model.comparing) {
            Group {
                AOMSourceWell(role: "Left", url: model.left, symbol: "folder") { model.choose(true) }
                    .frame(maxWidth: 280)
                Button { model.swapSides() } label: { Image(systemName: "arrow.left.arrow.right") }
                    .help("Swap the two folders")
                    .accessibilityLabel("Swap the two folders")
                    .disabled(model.left == nil && model.right == nil)
                AOMSourceWell(role: "Right", url: model.right, symbol: "folder") { model.choose(false) }
                    .frame(maxWidth: 280)
            }
            .disabled(model.comparing || model.copying)
            Spacer(minLength: AOMSpace.x2)
            Button(model.comparison == nil ? "Compare" : "Compare Again") { model.compare() }
                .aomPrimaryButton()
                .keyboardShortcut(.defaultAction)
                .disabled(model.left == nil || model.right == nil || model.comparing || model.copying)
        } content: {
            if let problem = model.problem {
                AOMNotice(.error, "Can't Compare These", detail: problem)
            }
            if let comparison = model.comparison {
                HStack(spacing: AOMSpace.x3) {
                    AOMSegmented("Show", selection: $model.filter, FolderCompareModel.Filter.allCases) { Text($0.title).tag($0) }
                    .fixedSize()
                    Text(model.counts).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide).lineLimit(1)
                    Spacer()
                }
                Table(model.shown) {
                    TableColumn("") { item in
                        if item.canCopy && item.status == model.direction.copies {
                            Toggle("", isOn: Binding(get: { model.picked.contains(item.id) },
                                                     set: { on in if on { model.picked.insert(item.id) } else { model.picked.remove(item.id) } }))
                                .labelsHidden()
                                .accessibilityLabel("Copy \(item.path)")
                        }
                    }
                    .width(24)
                    TableColumn("Status") { item in
                        Label(item.status.title, systemImage: symbol(item.status))
                            .foregroundStyle(color(item.status))
                            .lineLimit(1)
                    }
                    .width(min: 120, ideal: 150)
                    TableColumn("Path") { item in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.path).lineLimit(1).truncationMode(.middle).help(item.path)
                            if let note = model.notes[item.id] ?? item.note {
                                Text(note).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide).lineLimit(1)
                            }
                        }
                    }
                    TableColumn("Left") { item in Text(describe(item.left)).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide) }
                        .width(min: 110, ideal: 150)
                    TableColumn("Right") { item in Text(describe(item.right)).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide) }
                        .width(min: 110, ideal: 150)
                }
                // Gemini 7.5 idea (ForkLift): a row that differs opens in the tool that shows how.
                .contextMenu(forSelectionType: FolderCompare.Item.ID.self) { ids in
                    if let item = comparison.items.first(where: { ids.contains($0.id) }) {
                        let urls = [item.left?.url, item.right?.url].compactMap { $0 }
                        if urls.count == 2, urls.allSatisfy({ $0.pathExtension.lowercased() == "pdf" }) {
                            Button("Compare the Two PDFs") { AOMFileToolsLauncher.comparePDFs(urls) }
                        } else if urls.count == 2, item.left?.isFolder == false, item.right?.isFolder == false {
                            // 7.29 (DeepSeek R3): what differs inside the two files.
                            Button("Compare the Two Files") { AOMFileToolsLauncher.compareFiles(urls) }
                        }
                        Button(urls.count == 2 ? "Show Both in Finder" : "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(urls) }
                        Button("Copy Path") {
                            AOMPlainText.write(urls.map(\.path).joined(separator: "\n"))
                        }
                    }
                } primaryAction: { ids in
                    guard let item = comparison.items.first(where: { ids.contains($0.id) }) else { return }
                    let urls = [item.left?.url, item.right?.url].compactMap { $0 }
                    if urls.count == 2, urls.allSatisfy({ $0.pathExtension.lowercased() == "pdf" }) { AOMFileToolsLauncher.comparePDFs(urls) }
                    else if urls.count == 2, item.left?.isFolder == false, item.right?.isFolder == false { AOMFileToolsLauncher.compareFiles(urls) }
                    else { NSWorkspace.shared.activateFileViewerSelecting(urls) }
                }
                .overlay {
                    if model.shown.isEmpty {
                        Text(comparison.items.isEmpty ? "Both folders are empty" : "Nothing differs: every file is on both sides with the same contents")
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
        } status: {
            ProgressView().controlSize(.small)
            FolderCompareProgressLine(progress: model.progress)
            Spacer(minLength: 0)
            Button("Stop") { model.cancel() }
        }
        .onDisappear { model.cancel() }
    }

    private func footer(_ comparison: FolderCompare.Comparison) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            if let message = model.message {
                Text(message).font(AOMFont.callout).textSelection(.enabled)
            }
            HStack(spacing: AOMSpace.x3) {
                AOMSegmented("Copy", selection: $model.direction, FolderCompare.Direction.allCases) { Text($0.title).tag($0) }
                .fixedSize()
                .disabled(model.copying)
                Text(comparison.ignoresCase ? "Names matched without case" : "Names matched with case")
                    .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                Spacer()
                if model.copying {
                    FolderCompareProgressBar(progress: model.progress).frame(width: 140)
                    Button("Stop") { model.cancel() }
                } else {
                    Text("\(model.picked.count) of \(model.copyable.count) missing picked")
                        .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                    Button("Copy Missing") { model.copy() }
                        .aomPrimaryButton()
                        .disabled(model.picked.isEmpty || model.comparing)
                }
            }
        }
    }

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

private struct FolderCompareProgressLine: View {
    @ObservedObject var progress: FolderCompareModel.Progress

    var body: some View {
        Text("Comparing \(progress.path)").lineLimit(1).truncationMode(.middle)
    }
}

private struct FolderCompareProgressBar: View {
    @ObservedObject var progress: FolderCompareModel.Progress

    var body: some View {
        ProgressView(value: Double(min(progress.copied, progress.total)), total: Double(max(1, progress.total)))
    }
}
