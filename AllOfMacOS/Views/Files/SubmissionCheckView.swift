import AOMCore
import SwiftUI
import UniformTypeIdentifiers

/// 9.7: can these files be handed in together? The files as they were chosen
/// on the shelf, what the other side takes, and a line for each file. It looks
/// and says; nothing is sent, changed or made smaller here.
@MainActor
final class SubmissionCheckModel: ObservableObject {
    static let shared = SubmissionCheckModel()

    @Published private(set) var snapshot = SubmissionCheck.Snapshot(shelfID: nil, items: [])
    @Published private(set) var result = SubmissionCheck.Result()
    @Published private(set) var isReading = false
    /// What is typed. Each check starts without a limit.
    @Published var total = "" { didSet { judge() } }
    @Published var each = "" { didSet { judge() } }
    @Published var count = "" { didSet { judge() } }
    @Published var kinds = "" { didSet { judge() } }
    /// Why the shelf's files couldn't be taken over.
    @Published private(set) var note: String?

    private let inspector: SubmissionInspector
    /// What is chosen on the shelf at this moment.
    private var current: @MainActor () -> SubmissionCheck.Snapshot? = { nil }
    private var seen: [UUID: SubmissionCheck.Seen] = [:]
    /// The last file that was found under each name, and what the rows on
    /// screen are compared with.
    private var marks: [UUID: SubmissionCheck.Seen] = [:]
    private var before: [UUID: SubmissionCheck.Seen] = [:]
    /// Of the newest look; what an older one brings is left aside.
    private var turn = 0
    private(set) var task: Task<Void, Never>?

    init(inspector: SubmissionInspector = SubmissionInspector()) { self.inspector = inspector }

    var isTooMany: Bool { snapshot.items.count > SubmissionCheck.most }
    var typedTotal: SubmissionCheck.Typed<Int64> { SubmissionCheck.typedSize(total) }
    var typedEach: SubmissionCheck.Typed<Int64> { SubmissionCheck.typedSize(each) }
    var typedCount: SubmissionCheck.Typed<Int> { SubmissionCheck.typedCount(count) }
    var typedKinds: SubmissionCheck.Typed<[String]> { SubmissionCheck.typedKinds(kinds) }
    /// A limit that can't be read isn't met.
    var hasWrongLimit: Bool { typedTotal == .wrong || typedEach == .wrong || typedCount == .wrong || typedKinds == .wrong }
    var rules: SubmissionCheck.Rules {
        .init(total: typedTotal.wanted, each: typedEach.wanted, count: typedCount.wanted, kinds: typedKinds.wanted)
    }

    func start(_ snapshot: SubmissionCheck.Snapshot, current: @escaping @MainActor () -> SubmissionCheck.Snapshot?) {
        self.current = current
        (total, each, count, kinds) = ("", "", "", "")
        take(snapshot)
    }

    /// What is chosen on the shelf now, held against the same limits.
    func takeCurrent() {
        guard let now = current(), !now.items.isEmpty else { note = "Nothing is on the shelf."; return }
        take(now)
    }

    private func take(_ snapshot: SubmissionCheck.Snapshot) {
        note = nil
        self.snapshot = snapshot
        (seen, marks, before) = ([:], [:], [:])
        result = .init()
        check()
    }

    /// The same files once more.
    func check() {
        turn += 1
        task?.cancel()
        guard !isTooMany, !snapshot.items.isEmpty else { isReading = false; return }
        note = nil
        isReading = true
        read(turn, quietly: false)
    }

    /// Back in the window: a file saved or replaced meanwhile isn't left with
    /// the old answer.
    func lookAgain() {
        guard !isReading, !isTooMany, !seen.isEmpty else { return }
        turn += 1
        read(turn, quietly: true)
    }

    private func read(_ turn: Int, quietly: Bool) {
        let items = snapshot.items, inspector = self.inspector
        task = Task { [weak self] in
            let now = await inspector.look(at: items)
            guard let self, self.turn == turn else { return }
            if quietly, Task.isCancelled || now == self.seen { return }
            self.isReading = false
            self.seen = now
            self.before = self.marks
            self.marks.merge(now.filter { $0.value.mark != nil }) { $1 }
            self.judge()
            AccessibilityNotification.Announcement("\(self.headline). \(self.summary)").post()
        }
    }

    /// What was looked at so far stays; the rest says it wasn't checked.
    func stop() { task?.cancel() }

    /// The window closed: nobody waits for an answer.
    func closed() {
        turn += 1
        task?.cancel()
        isReading = false
    }

    private func judge() {
        guard !seen.isEmpty || !isReading, !snapshot.items.isEmpty, !isTooMany else { return }
        result = SubmissionCheck.evaluate(snapshot, seen: seen, before: before, rules: rules)
    }

    /// A smaller copy can be made of it and would help: it is too large itself,
    /// or alone holds more than all of them are over by, or is the largest.
    func canFit(_ row: SubmissionCheck.Row) -> Bool {
        guard let bytes = row.bytes, FitToSize.kind(of: row.item.url) != nil else { return false }
        if row.breaches.contains(where: { if case .tooLarge = $0 { true } else { false } }) { return true }
        guard let over = result.overTotal else { return false }
        return bytes > over || bytes == result.rows.compactMap(\.bytes).max()
    }

    /// Only the file that was judged is handed on.
    @discardableResult
    func fit(_ row: SubmissionCheck.Row, open: @escaping @MainActor (URL) -> Void = { AOMFileToolsLauncher.fitToSize([$0]) }) -> Task<Void, Never> {
        let turn = self.turn, inspector = self.inspector
        return Task {
            let now = await inspector.look(at: [row.item])[row.id]
            guard self.turn == turn else { return }
            if now == row.seen { open(row.item.url) } else { check() }
        }
    }

    // MARK: Words

    var headline: String {
        if isTooMany { return "\(SubmissionCheck.files(snapshot.items.count)) are too many" }
        if isReading, seen.isEmpty { return "Checking \(SubmissionCheck.files(snapshot.items.count))…" }
        return SubmissionCheck.headline(result)
    }

    var summary: String {
        if isTooMany { return "Choose \(SubmissionCheck.most) or fewer on the shelf, then press Check the Shelf Now." }
        if isReading, seen.isEmpty { return "Only their sizes and names are read" }
        if hasWrongLimit, result.verdict == .meets || result.verdict == .noRules { return "One limit can’t be read yet" }
        return SubmissionCheck.summary(result)
    }

    var tone: AOMTone {
        if isTooMany { return .warning }
        if isReading, seen.isEmpty { return .info }
        switch result.verdict {
        case .incomplete: return .warning
        case .breaks: return .danger
        case .meets: return hasWrongLimit ? .info : .success
        case .noRules: return .info
        }
    }
}

struct SubmissionCheckView: View {
    @ObservedObject var model: SubmissionCheckModel
    @State private var showsMore = false
    @State private var preparing = false
    @Environment(\.controlActiveState) private var activeState

    var body: some View {
        VStack(spacing: 0) {
            header
            if !model.isTooMany {
                ScrollView {
                    VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                        limits
                        ForEach(SubmissionCheck.Group.allCases, id: \.self) { group in
                            let rows = model.result.rows(in: group)
                            if !rows.isEmpty { section(group, rows) }
                        }
                    }
                    .padding(.horizontal, AOMSpace.x4)
                    .padding(.bottom, AOMSpace.x4)
                }
                .scrollIndicators(.aomQuiet)
            } else {
                Spacer(minLength: 0)
            }
            bar
        }
        .frame(minWidth: 520, minHeight: 420)
        .background(AOMColor.canvas)
        .onChange(of: activeState) { _, now in if now == .key { model.lookAgain() } }
        .onDisappear { model.closed() }
        .aomSheet(isPresented: $preparing) {
            SharePreparationView(snapshot: model.snapshot, rules: model.rules) { preparing = false }
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("submission.check", ["files": model.snapshot.items.count, "rows": model.result.rows.count])
#endif
    }

    private var header: some View {
        HStack(alignment: .center, spacing: AOMSpace.x3) {
            AOMTitleMark(model.tone.symbol, color: model.tone.color)
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text(model.headline).aomText(AOMFont.focus, AOMColor.text)
                    .lineLimit(1).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
                Text(model.summary).aomText(AOMFont.body, AOMColor.textGuide)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: AOMSpace.x2)
            if model.isReading {
                ProgressView().controlSize(.small)
                Button("Stop") { model.stop() }
            }
            AOMInfoButton("AOM reads the size and name of each file and opens none. 1 MB is 1,000,000 bytes. "
                          + "Mail grows by about a third on its way, and a site may have limits of its own, so leave some room.", topic: "Check Submission")
        }
        .padding(AOMSpace.x4)
    }

    // MARK: Limits

    private var limits: some View {
        AOMSection("Limits") {
            AOMSettingRow("All files together", showsDivider: false) {
                field($model.total, "No limit", "Such as 25 MB", isWrong: model.typedTotal == .wrong, label: "Most all files may have together") {
                    if model.total.isEmpty { Button("25 MB") { model.total = "25 MB" }.help("What most mail services take") }
                }
            }
            AOMDisclosureRows("More Limits", detail: more, isExpanded: $showsMore) {
                AOMSettingRow("Each file") {
                    field($model.each, "No limit", "Such as 10 MB", isWrong: model.typedEach == .wrong, label: "Most one file may have")
                }
                AOMSettingRow("Number of files") {
                    field($model.count, "No limit", "Such as 5", isWrong: model.typedCount == .wrong, label: "Most files that are taken")
                }
                AOMSettingRow("Accepted types") {
                    field($model.kinds, "pdf, jpg", "Such as pdf, jpg", isWrong: model.typedKinds == .wrong, label: "File types that are taken")
                }
            }
        }
    }

    /// The folded limits that count.
    private var more: String? {
        guard !showsMore else { return nil }
        let set = [model.typedEach.wanted.map { "\(SubmissionCheck.size($0)) each" }, model.typedCount.wanted.map { "Up to \(SubmissionCheck.files($0))" },
                   model.typedKinds.wanted.map { $0.map { $0.uppercased() }.joined(separator: ", ") }].compactMap { $0 }
        return set.isEmpty ? "Each file, number and types" : set.joined(separator: " · ")
    }

    private func field<Extra: View>(_ text: Binding<String>, _ prompt: String, _ example: String, isWrong: Bool, label: String,
                                    @ViewBuilder extra: () -> Extra = { EmptyView() }) -> some View {
        HStack(spacing: AOMSpace.x2) {
            if isWrong { Label(example, systemImage: "exclamationmark.triangle.fill").aomText(AOMFont.callout, AOMColor.warningText) }
            extra()
            TextField(label, text: text, prompt: Text(prompt))
                .textFieldStyle(.roundedBorder)
                .frame(width: 128)
                .accessibilityLabel(label)
                .accessibilityHint(isWrong ? "Can’t be read. \(example)" : "")
        }
    }

    // MARK: Files

    private func section(_ group: SubmissionCheck.Group, _ rows: [SubmissionCheck.Row]) -> some View {
        AOMSection(SubmissionCheck.title(group, in: model.result), detail: rows.count.formatted()) {
            LazyVStack(spacing: 0) {
                ForEach(rows) { row in
                    SubmissionCheckRow(row: row, isFirst: row.id == rows.first?.id, canFit: model.canFit(row)) { model.fit(row) }
                }
            }
        }
    }

    private var bar: some View {
        HStack(spacing: AOMSpace.x2) {
            Button("Check the Shelf Now") { model.takeCurrent() }
                .help("Takes what is chosen on the shelf now, or all of it, and keeps the limits")
            if let note = model.note { Text(note).aomText(AOMFont.callout, AOMColor.warningText).lineLimit(1) }
            Spacer(minLength: AOMSpace.x2)
            Button("Prepare Copies…") { preparing = true }
                .disabled(model.isReading || model.isTooMany || model.snapshot.items.isEmpty)
                .help("Inspect selected images and prepare new PNGs without changing the originals")
            Button("Check Again") { model.check() }
                .aomPrimaryButton()
                .keyboardShortcut("r", modifiers: .command)
                .disabled(model.isReading || model.isTooMany || model.snapshot.items.isEmpty)
                .help("The same files once more (⌘R)")
        }
        .controlSize(.large)
        .padding(AOMSpace.x4)
        .background(AOMColor.surface)
        .overlay(alignment: .top) { AOMDivider() }
    }
}

private struct SubmissionCheckRow: View {
    let row: SubmissionCheck.Row
    let isFirst: Bool
    let canFit: Bool
    let fit: @MainActor () -> Void

    /// By its kind where the file isn't at hand: a server that doesn't answer
    /// isn't asked for a picture.
    private var icon: NSImage {
        row.obstacle == nil ? AOMIconCache.file(row.item.url.path)
            : NSWorkspace.shared.icon(for: UTType(filenameExtension: row.item.url.pathExtension) ?? .data)
    }

    private var tone: AOMTone? {
        switch row.group {
        case .unknown, .warning: .warning
        case .breach: .danger
        case .fine: nil
        }
    }

    var body: some View {
        HStack(spacing: AOMSpace.x3) {
            Image(nsImage: icon).resizable().scaledToFit()
                .frame(width: 28, height: 28)
                .opacity(row.obstacle == nil ? 1 : AOMDim.off)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(row.item.name).aomText(AOMFont.body, AOMColor.text).lineLimit(1).truncationMode(.middle).help(row.item.url.path)
                HStack(spacing: AOMSpace.x1) {
                    if let tone { Image(systemName: tone.symbol).foregroundStyle(tone.color).imageScale(.small).accessibilityHidden(true) }
                    Text(SubmissionCheck.detail(row)).foregroundStyle(tone?.textColor ?? AOMColor.textGuide)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                .font(AOMFont.callout)
            }
            Spacer(minLength: AOMSpace.x2)
            if canFit { Button("Fit to a Size…") { fit() }.help("Makes a smaller copy beside it; the file stays as it is") }
            if row.seen.mark != nil {
                AOMIconButton("folder", label: "Show \(row.item.name) in Finder") { FilesFileActions.reveal([row.item.url]) }
            }
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x2)
        .overlay(alignment: .top) { if !isFirst { AOMRowDivider() } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(row.item.name), \(SubmissionCheck.detail(row))")
    }
}

extension AOMFileToolsLauncher {
    /// One window: a check asked for while it is open takes its place.
    static func checkSubmission(_ snapshot: SubmissionCheck.Snapshot, current: @escaping @MainActor () -> SubmissionCheck.Snapshot?) {
        let model = SubmissionCheckModel.shared
        model.start(snapshot, current: current)
        show(model)
    }

#if DEBUG || AOM_INTERNAL_PREVIEWS
    /// UI preview only: made-up files, two of which are gone or online only.
    static func submissionSample(_ kind: String) {
        let files: [(String, SubmissionCheck.Seen)] = [
            ("이력서_2026년_상반기_신입_공개채용_최종_수정본_진짜마지막.pdf", .file(.init(volume: 1, file: 1, bytes: 13_000_000, changed: 0))),
            ("Portfolio.pdf", .file(.init(volume: 1, file: 2, bytes: 13_000_000, changed: 0))),
            ("성적증명서.pdf", kind == "partial" ? .obstacle(.disconnected("Backup")) : .file(.init(volume: 1, file: 3, bytes: 420_000, changed: 0))),
            ("증명사진.heic", kind == "partial" ? .obstacle(.onlineOnly) : .file(.init(volume: 1, file: 4, bytes: 2_400_000, changed: 0))),
            ("portfolio.PDF", .file(.init(volume: 1, file: 5, bytes: 860_000, changed: 0))),
        ].prefix(kind == "over" ? 5 : 4).map { $0 }
        let items = files.enumerated().map { SubmissionCheck.Item(id: UUID(), url: URL(fileURLWithPath: "/tmp/aom-sample/\($0.offset)/\($0.element.0)")) }
        let seen = Dictionary(uniqueKeysWithValues: zip(items, files).map { ($0.url, $1.1) })
        let model = SubmissionCheckModel(inspector: .init(mounts: { .init() }, look: { url, _ in seen[url] ?? .obstacle(.missing) }))
        model.start(.init(shelfID: nil, items: items)) { nil }
        if kind == "over" { (model.total, model.kinds) = ("25 MB", "pdf, jpg") }
        if kind == "good" { model.total = "50 MB" }
        show(model)
    }
#endif

    static func show(_ model: SubmissionCheckModel) {
        AOMToolWindows.shared.show("submission", title: "Check Submission", size: NSSize(width: 620, height: 600),
                                   minSize: NSSize(width: 520, height: 420), autosave: "AOMSubmissionCheck") { SubmissionCheckView(model: model) }
    }
}
