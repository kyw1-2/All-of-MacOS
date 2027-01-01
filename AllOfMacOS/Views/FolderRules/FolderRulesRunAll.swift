import AOMCore
import Combine
import SwiftUI

// 9.16 (UI/UX spec 3): Run All ran every rule that was on at one press, while
// the preview beside it was of one rule. It opens this first: each rule, its
// folder and how many items it would take, what clashes and what is left
// alone, and when that was read. What is run is what was shown: the folders
// are read once more at the press, and a list that changed is shown instead.

/// One rule in the summary. Pure.
struct FolderRulesRunAllRow: Identifiable, Equatable {
    let id: UUID
    let rule: String
    let folder: String
    /// Items the rule would take now, by id, with where each ends up.
    let items: [String: [String]]
    let targets: [URL]
    /// The rule asks before it changes anything: its items wait for an OK.
    let asksFirst: Bool
    /// Why nothing is read there.
    let problem: String?
    /// What is left alone, in words: "3 already handled, 1 still changing".
    let left: String

    var count: Int { items.count }

    init(_ rule: FolderRule, folder: FolderRuleFolder?, preview: FolderRulePreview) {
        id = rule.id
        self.rule = rule.name
        self.folder = folder.map { FolderRulesSafety.display($0.url) } ?? "No folder"
        let taken = preview.willRun
        items = Dictionary(taken.map { ($0.id, $0.steps) }, uniquingKeysWith: { first, _ in first })
        targets = taken.compactMap { $0.change?.target }
        asksFirst = rule.needsApproval
        problem = preview.folderState.problem
        var parts: [String] = []
        func add(_ words: String, _ matches: (FolderRulePreviewItem.State) -> Bool) {
            let count = preview.items.filter { matches($0.state) }.count
            if count > 0 { parts.append("\(count) \(words)") }
        }
        add("already handled") { $0 == .handled }
        add("still changing") { $0 == .waiting }
        add("taken by an earlier rule") { if case .earlierRule = $0 { true } else { false } }
        add("for review") { if case .needsReview = $0 { true } else { false } }
        add("only in the cloud") { if case .cloudOnly = $0 { true } else { false } }
        if preview.inProgress > 0 { parts.append("\(preview.inProgress) unfinished \(preview.inProgress == 1 ? "download" : "downloads")") }
        left = parts.joined(separator: ", ")
    }

    /// What the row says of its items.
    var words: String {
        if let problem { return problem }
        guard count > 0 else { return left.isEmpty ? "Nothing to do" : "Nothing to do. Left alone: \(left)" }
        let items = count == 1 ? "1 item" : "\(count) items"
        let first = asksFirst ? "\(items), asks for your OK first" : items
        return left.isEmpty ? first : "\(first). Left alone: \(left)"
    }
}

/// The whole plan at one moment. Pure but for the look at what is there.
struct FolderRulesRunAllPlan: Equatable {
    let rows: [FolderRulesRunAllRow]
    let read: Date
    /// Names that two items would get, or that are taken where one goes.
    let clashes: Int

    init(rows: [FolderRulesRunAllRow], read: Date, exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) {
        self.rows = rows
        self.read = read
        let targets = rows.flatMap(\.targets)
        let counts = Dictionary(targets.map { ($0.standardizedFileURL.path.lowercased(), 1) }, uniquingKeysWith: +)
        clashes = targets.filter { (counts[$0.standardizedFileURL.path.lowercased()] ?? 0) > 1 || exists($0) }.count
    }

    /// What runs at once, and what waits for an OK first.
    var runs: Int { rows.reduce(0) { $0 + ($1.asksFirst ? 0 : $1.count) } }
    var asks: Int { rows.reduce(0) { $0 + ($1.asksFirst ? $1.count : 0) } }
    var total: Int { runs + asks }
    var problems: Int { rows.filter { $0.problem != nil }.count }

    /// The same items with the same steps.
    func sameWork(as other: Self) -> Bool {
        rows.map(\.id) == other.rows.map(\.id) && rows.map(\.items) == other.rows.map(\.items)
            && rows.map(\.asksFirst) == other.rows.map(\.asksFirst) && rows.map(\.problem) == other.rows.map(\.problem)
    }

    var headline: String {
        let rules = rows.count == 1 ? "1 rule" : "\(rows.count) rules"
        guard total > 0 else { return "Nothing to do for \(rules)" }
        return "\(total == 1 ? "1 item" : "\(total) items") for \(rules)"
    }

    var notes: [String] {
        var notes: [String] = []
        if asks > 0 { notes.append("\(asks == 1 ? "1 item waits" : "\(asks) items wait") for your OK before anything changes.") }
        if clashes > 0 { notes.append("\(clashes == 1 ? "1 name is" : "\(clashes) names are") taken where the file goes. It gets a number, as in Finder.") }
        if problems > 0 { notes.append("\(problems == 1 ? "1 folder" : "\(problems) folders") can’t be read. Nothing is done there.") }
        return notes
    }

    var action: String {
        if runs > 0 { return runs == 1 ? "Run on 1 Item" : "Run on \(runs) Items" }
        return asks == 1 ? "Ask About 1 Item" : "Ask About \(asks) Items"
    }
}

@MainActor
final class FolderRulesRunAllModel: ObservableObject {
    enum Phase: Equatable {
        case reading(done: Int, of: Int)
        case ready
        case running
        case finished(FolderRulesRunReport)
        /// It can't be run now, and why.
        case stopped(String)
    }

    @Published private(set) var phase = Phase.reading(done: 0, of: 0)
    @Published private(set) var plan: FolderRulesRunAllPlan?
    /// Said over a list that isn't the one the press was made for.
    @Published private(set) var changed = false
    private let engine: FolderRulesEngine
    private var config: FolderRulesConfig?
    private var work: Task<Void, Never>?
    private var watches: Set<AnyCancellable> = []

    init(engine: FolderRulesEngine) {
        self.engine = engine
        // A rule or a folder that changes makes the list old at once.
        engine.$config.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.rulesChanged() }
        }.store(in: &watches)
        engine.$runReport.dropFirst().compactMap { $0 }.receive(on: DispatchQueue.main).sink { [weak self] report in
            MainActor.assumeIsolated { if self?.phase == .running { self?.phase = .finished(report) } }
        }.store(in: &watches)
        engine.$memoryProblem.dropFirst().compactMap { $0 }.receive(on: DispatchQueue.main).sink { [weak self] problem in
            MainActor.assumeIsolated { if self?.phase == .running { self?.phase = .stopped(problem) } }
        }.store(in: &watches)
    }

    /// For pictures: a list that was never read.
    init(showing plan: FolderRulesRunAllPlan, phase: Phase, engine: FolderRulesEngine) {
        self.engine = engine
        self.plan = plan
        self.phase = phase
    }

    private func rulesChanged() {
        guard config != nil, config != engine.config else { return }
        switch phase {
        case .ready, .reading: changed = plan != nil; read()
        case .running, .finished, .stopped: break
        }
    }

    func read() {
        work?.cancel()
        work = Task { [weak self] in
            guard let self, let fresh = await self.look() else { return }
            self.plan = fresh
            self.phase = .ready
        }
    }

    private func look() async -> FolderRulesRunAllPlan? {
        let source = engine.config
        config = source
        let rules = engine.activeRules
        var rows: [FolderRulesRunAllRow] = []
        phase = .reading(done: 0, of: rules.count)
        for (index, rule) in rules.enumerated() {
            let preview = await engine.preview(rule)
            guard !Task.isCancelled, source == engine.config else { return nil }
            rows.append(FolderRulesRunAllRow(rule, folder: source.folder(rule.folderID), preview: preview))
            phase = .reading(done: index + 1, of: rules.count)
        }
        let found = rows
        let plan = await Task.detached(priority: .userInitiated) { FolderRulesRunAllPlan(rows: found, read: Date()) }.value
        return Task.isCancelled || source != engine.config ? nil : plan
    }

    /// Reads the folders once more; only the list that was shown is run.
    func run() {
        guard phase == .ready, let shown = plan, shown.total > 0 else { return }
        work?.cancel()
        changed = false
        work = Task { [weak self] in
            guard let self, let fresh = await self.look() else { return }
            self.plan = fresh
            guard fresh.sameWork(as: shown) else {
                self.changed = true
                self.phase = .ready
                return
            }
            guard self.engine.isActive, self.engine.gateIsOpen() else {
                self.phase = .stopped("AOM is paused, or Folder Rules is off. Nothing ran.")
                return
            }
            if let problem = self.engine.memoryProblem {
                self.phase = .stopped(problem)
                return
            }
            self.phase = .running
            self.engine.runNow(saysResult: true)
        }
    }

    /// Before the run begins nothing is changed by closing.
    func cancel() {
        work?.cancel()
        work = nil
    }
}

struct FolderRulesRunAllSheet: View {
    @StateObject var model: FolderRulesRunAllModel
    let showActivity: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x4) {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                Text(title).aomText(AOMFont.cardTitle, AOMColor.text).accessibilityAddTraits(.isHeader)
                Text(detail).aomText(AOMFont.body, AOMColor.textGuide).fixedSize(horizontal: false, vertical: true)
            }
            content
            HStack(spacing: AOMSpace.x3) {
                if case .ready = model.phase {
                    Button("Read Again", systemImage: "arrow.clockwise") { model.read() }
                        .help("Reads every rule’s folder again")
                }
                Spacer()
                buttons
            }
        }
        .controlSize(.regular)
        .padding(AOMSpace.x5)
        .frame(width: 560, height: height)
        .aomButtonDefaults()
        .onAppear { if model.plan == nil { model.read() } }
        .onDisappear { model.cancel() }
    }

    private var title: String {
        if case .finished = model.phase { return "Run All Rules: Finished" }
        return "Run All Rules"
    }

    private var detail: String {
        switch model.phase {
        case .reading(let done, let count):
            return count == 0 ? "Reading the folders…" : "Reading the folders, \(done) of \(count) \(count == 1 ? "rule" : "rules")…"
        case .ready:
            guard let plan = model.plan else { return "" }
            let read = "\(plan.headline), read at \(plan.read.aomTime)."
            return model.changed ? "Something changed since the last list. This is the new one: " + read : read
        case .running: return "Running. Closing this window doesn’t stop it."
        case .finished(let report): return Self.result(report)
        case .stopped(let reason): return reason
        }
    }

    static func result(_ report: FolderRulesRunReport) -> String {
        var parts = [report.done == 1 ? "1 item done" : "\(report.done) items done"]
        if !report.failed.isEmpty { parts.append("\(report.failed.count) failed") }
        if !report.skipped.isEmpty { parts.append("\(report.skipped.count) skipped") }
        if report.waiting > 0 { parts.append(report.waiting == 1 ? "1 waits for your OK" : "\(report.waiting) wait for your OK") }
        if report.isChanging { parts.append("some are still being written and run later") }
        return parts.joined(separator: ", ") + "."
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .reading(let done, let count):
            ProgressView(value: Double(done), total: Double(max(1, count))).accessibilityLabel("Reading the folders")
            Spacer(minLength: 0)
        case .ready, .stopped:
            if let plan = model.plan {
                if !plan.notes.isEmpty {
                    VStack(alignment: .leading, spacing: AOMSpace.x1) {
                        ForEach(plan.notes, id: \.self) { note in
                            Label(note, systemImage: "info.circle").aomText(AOMFont.body, AOMColor.text)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                field {
                    ForEach(plan.rows) { row in
                        line(row.rule, row.folder, row.words, tone: row.problem != nil ? .warning : row.count > 0 ? .info : .neutral)
                    }
                }
            } else { Spacer(minLength: 0) }
        case .running:
            ProgressView().controlSize(.small).accessibilityLabel("Running the rules")
            Spacer(minLength: 0)
        case .finished(let report):
            let lines = report.failed + report.unread + report.stopped + report.skipped
            if lines.isEmpty {
                Label(report.done > 0 ? "Moves, renames and the Trash can be undone from Activity." : "No file was changed.",
                      systemImage: report.done > 0 ? "checkmark.circle" : "circle")
                    .aomText(AOMFont.body, AOMColor.text)
                Spacer(minLength: 0)
            } else {
                field {
                    ForEach(report.failed) { line($0.file, "Failed · \($0.rule)", $0.reason, tone: .danger) }
                    ForEach(report.unread) { line($0.folder, "Not read", $0.reason, tone: .warning) }
                    ForEach(report.stopped) { line($0.rule, "Turned off", $0.reason, tone: .warning) }
                    ForEach(report.skipped) { line($0.file, "Skipped · \($0.rule)", $0.reason, tone: .neutral) }
                }
            }
        }
    }

    @ViewBuilder private var buttons: some View {
        switch model.phase {
        case .reading:
            Button("Cancel", action: close).keyboardShortcut(.cancelAction)
        case .ready:
            if let plan = model.plan, plan.total > 0 {
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button(plan.action) { model.run() }.keyboardShortcut(.defaultAction).aomPrimaryButton()
            } else {
                Button("Done", action: close).keyboardShortcut(.defaultAction).aomPrimaryButton()
            }
        case .running:
            Button("Close", action: close).keyboardShortcut(.cancelAction)
        case .finished:
            Button("Show Activity") { showActivity(); close() }
            Button("Done", action: close).keyboardShortcut(.defaultAction).aomPrimaryButton()
        case .stopped:
            Button("Read Again") { model.read() }
            Button("Done", action: close).keyboardShortcut(.defaultAction).aomPrimaryButton()
        }
    }

    private func field<Lines: View>(@ViewBuilder _ lines: () -> Lines) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: AOMSpace.x3) { lines() }
                .padding(AOMSpace.x4)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AOMColor.sunken, in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
    }

    private func line(_ name: String, _ place: String, _ words: String, tone: AOMTone) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x2) {
            Image(systemName: tone == .neutral ? "circle" : tone.symbol).foregroundStyle(tone.color)
                .frame(width: AOMFeatureSize.chipIcon).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text(verbatim: name).aomText(AOMFont.headline, AOMColor.text).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: place).aomText(AOMFont.callout, AOMColor.textGuide).lineLimit(2).truncationMode(.middle).help(place)
                Text(verbatim: words).aomText(AOMFont.body, tone == .danger ? AOMColor.dangerText : AOMColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// As high as what it lists; from there on the list scrolls.
    private var height: CGFloat {
        let lines: Int
        switch model.phase {
        case .reading, .running: lines = model.plan?.rows.count ?? 1
        case .ready, .stopped: lines = (model.plan?.rows.count ?? 1)
        case .finished(let report): lines = report.failed.count + report.unread.count + report.stopped.count + report.skipped.count
        }
        let notes = CGFloat(model.plan?.notes.count ?? 0) * 24
        return min(560, 190 + notes + 76 * CGFloat(max(1, lines)))
    }
}
