import AOMCore
import Combine
import SwiftUI

extension AutomationRun.Outcome {
    var symbol: String {
        switch self {
        case .ran: "square.fill"
        case .kept: "checkmark.square"
        case .noMatch: "square"
        case .otherApp: "square.dashed"
        case .stopped: "square.lefthalf.filled"
        case .busy: "hourglass"
        case .paused: "pause.rectangle"
        case .noPermission: "lock.square.fill"
        case .failed: "xmark.square.fill"
        }
    }

    var title: String {
        switch self {
        case .ran: "Ran"
        case .kept: "Kept from the run before"
        case .noMatch: "Conditions not met"
        case .otherApp: "Another app"
        case .stopped: "Stopped"
        case .busy: "Still running"
        case .paused: "Paused"
        case .noPermission: "Not allowed"
        case .failed: "Failed"
        }
    }

    /// Red is for a failure only.
    var color: Color {
        switch self {
        case .failed: AOMColor.danger
        case .noPermission: AOMColor.warning
        case .ran: AOMColor.textGuide
        default: AOMColor.openTick
        }
    }
}

/// 9.4 (U13): the last 25 times, one column each, with every step in a row: an
/// automation that always stops at the same step shows it.
struct AutomationRunsSection: View {
    let trigger: Trigger
    @Environment(\.aomPageActivity) private var pageActivity
    @StateObject private var observation = AOMPageObservation([
        AutomationRuns.shared.changed.map { _ in }.debounce(for: .milliseconds(300), scheduler: DispatchQueue.main).eraseToAnyPublisher()
    ])
    /// The run under the pointer.
    @State private var pointed: UUID?
    @State private var chosen: UUID?
    @State private var running = [ActionExecutor.VisibleRun]()

    private static let mostRows = 10

    var body: some View {
        let runs = Self.runs(of: trigger)
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            ForEach(running) { run in
                HStack {
                    let time = run.started.formatted(date: .omitted, time: .standard)
                    Text("Started at \(time)").monospacedDigit()
                    Spacer()
                    Button("Stop This Run") { ActionExecutor.stopRun(run.id, of: trigger.id) }
                        .accessibilityLabel("Stop run started at \(time)")
                        .help("Stop this invocation and the steps it called. Completed actions stay applied.")
                }
            }
            if let newest = runs.first {
                let shown = runs.first { $0.id == (chosen ?? pointed) } ?? newest
                AOMSection("Last Runs", detail: runs.count == 1 ? nil : "\(runs.count)",
                           help: "One column for each time its input came, the newest on the right. Point at one to read what happened.") {
                    VStack(alignment: .leading, spacing: AOMSpace.x3) {
                        HStack {
                            line(shown)
                            Menu("Choose a Run") {
                                ForEach(runs, id: \.id) { run in
                                    Button("\(run.at.formatted(date: .abbreviated, time: .standard)) · \(run.outcome.title)") { chosen = run.id }
                                }
                            }
                            .fixedSize()
                        }
                        if let chosen, chosen == shown.id { detail(shown) }
                        ViewThatFits(in: .horizontal) {
                            ForEach([25, 15, 8], id: \.self) { grid(Array(runs.prefix($0).reversed()), columns: $0) }
                        }
                        legend(runs)
                    }
                    .padding(AOMSpace.x4)
                }
            }
        }
        .onAppear { observation.follow(pageActivity) }
        .onChange(of: runs.map(\.id)) { _, ids in
            if let chosen, !ids.contains(chosen) { self.chosen = nil }
        }
        .onChange(of: trigger.id, initial: true) { _, id in
            chosen = nil
            running = ActionExecutor.runningRuns(for: id)
        }
        .onReceive(NotificationCenter.default.publisher(for: ActionExecutor.runsChanged)) { note in
            if note.object as? UUID == trigger.id { running = ActionExecutor.runningRuns(for: trigger.id) }
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("automation.runs", ["runs": runs.count, "line": runs.first?.line ?? ""])
#endif
    }

    private func detail(_ run: AutomationRun) -> some View {
        let matches = AutomationRuns.shared.matchesEditor(run, actions: trigger.actions)
        let known = Dictionary(run.steps.map { ($0.id, $0.outcome) }, uniquingKeysWith: { first, _ in first })
        return VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack {
                Text(matches == nil ? "Historical steps · version unknown" : matches == true ? "Recorded steps" : "Edited since this run · current step names")
                    .aomText(AOMFont.headline, AOMColor.text)
                Spacer()
                Button("Done") { chosen = nil }
            }
            ForEach(rows) { row in
                HStack {
                    Text(row.action.displayName).padding(.leading, CGFloat(min(row.depth, 3)) * AOMSpace.x3)
                    Spacer()
                    Text(known[row.id]?.title ?? "Not recorded")
                }
                .accessibilityElement(children: .combine)
            }
            let removed = run.steps.filter { step in !rows.contains { $0.id == step.id } }.count
            if removed > 0 { Text("\(removed) recorded steps no longer in this automation") }
        }
    }

    private func line(_ run: AutomationRun) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x2) {
            Image(systemName: run.outcome.symbol).foregroundStyle(run.outcome.color).accessibilityHidden(true)
            Text(run.line).foregroundStyle(AOMColor.text).lineLimit(2, reservesSpace: true).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: AOMSpace.x2)
            AOMPageTimeline(every: 30) { Text(AOMRelativeTime.string(run.at, now: $0.date)).foregroundStyle(AOMColor.textGuide).fixedSize() }
        }
        .font(AOMFont.body)
        .accessibilityElement(children: .combine)
    }

    private var rows: [ActionTree.Row] { ActionTree.rows(trigger.actions) }

    private func grid(_ runs: [AutomationRun], columns: Int) -> some View {
        let rows = rows, shown = Array(rows.prefix(Self.mostRows))
        let side = AOMFeatureSize.runCell, first = columns - runs.count
        return HStack(alignment: .top, spacing: AOMSpace.x3) {
            VStack(alignment: .leading, spacing: 0) {
                Text("The whole run").frame(height: side)
                ForEach(shown) { row in
                    Text(row.action.displayName).padding(.leading, CGFloat(min(row.depth, 3)) * AOMSpace.x3)
                        .frame(height: side)
                }
                if rows.count > shown.count { Text("and \(rows.count - shown.count) more").frame(height: side) }
            }
            .aomText(AOMFont.callout, AOMColor.textGuide)
            .lineLimit(1)
            .frame(minWidth: AOMFeatureSize.runNames, maxWidth: .infinity, alignment: .leading)
            Canvas { context, _ in
                for (index, run) in runs.enumerated() {
                    let x = CGFloat(first + index) * side
                    if run.id == (chosen ?? pointed) {
                        context.fill(Path(roundedRect: CGRect(x: x, y: 0, width: side, height: side * CGFloat(shown.count + 1)), cornerRadius: AOMRadius.control),
                                     with: .color(AOMColor.wordWash))
                    }
                    let known = Dictionary(run.steps.map { ($0.id, $0.outcome) }, uniquingKeysWith: { first, _ in first })
                    draw(run.outcome, at: CGPoint(x: x + side / 2, y: side / 2), in: context)
                    for (row, step) in shown.enumerated() {
                        guard let outcome = known[step.id] else { continue }
                        draw(outcome, at: CGPoint(x: x + side / 2, y: side * (CGFloat(row) + 1.5)), in: context)
                    }
                }
            }
            .frame(width: side * CGFloat(columns), height: side * CGFloat(shown.count + 1))
            .contentShape(Rectangle())
            .onTapGesture { point in
                let index = Int(point.x / side) - first
                if runs.indices.contains(index) { chosen = runs[index].id }
            }
            .onContinuousHover { phase in
                guard case .active(let point) = phase else { pointed = nil; return }
                let index = Int(point.x / side) - first
                pointed = runs.indices.contains(index) ? runs[index].id : nil
            }
            .accessibilityChildren {
                VStack {
                    ForEach(runs.reversed()) { run in
                        Text("\(AOMRelativeTime.string(run.at, now: Date())), \(run.line)")
                    }
                }
            }
        }
    }

    private func draw(_ outcome: AutomationRun.Outcome, at point: CGPoint, in context: GraphicsContext) {
        context.draw(Text(Image(systemName: outcome.symbol)).font(AOMFont.callout).foregroundColor(outcome.color), at: point)
    }

    /// Only the signs that are there.
    private func legend(_ runs: [AutomationRun]) -> some View {
        let there = Set(runs.flatMap { [$0.outcome] + $0.steps.map(\.outcome) })
        return AOMFlowLayout(spacing: AOMSpace.x4, lineSpacing: AOMSpace.x1) {
            ForEach(AutomationRun.Outcome.allCases.filter(there.contains), id: \.self) { outcome in
                HStack(spacing: AOMSpace.x1) {
                    Image(systemName: outcome.symbol).foregroundStyle(outcome.color)
                    Text(outcome.title).foregroundStyle(AOMColor.textGuide)
                }
                .font(AOMFont.caption)
            }
        }
        .accessibilityHidden(true)
    }

    @MainActor static func runs(of trigger: Trigger) -> [AutomationRun] {
#if DEBUG || AOM_INTERNAL_PREVIEWS
        if PresetManager.isUIPreview { return AOMWorkbenchPreviewData.enabled ? sample(trigger) : [] }
#endif
        return AutomationRuns.shared.runs(of: trigger.id)
    }

#if DEBUG || AOM_INTERNAL_PREVIEWS
    /// For the pictures: 25 runs, of which some say why nothing happened.
    private static func sample(_ trigger: Trigger) -> [AutomationRun] {
        let steps = ActionTree.rows(trigger.actions).map(\.action)
        return (0..<AutomationRuns.kept).map { number in
            var run = AutomationRun(trigger: trigger.id, app: ["Safari", "Finder", "Notes"][number % 3], outcome: .ran)
            run.at = Date().addingTimeInterval(-Double(number * number) * 640 - 90)
            run.seconds = 0.4
            run.steps = steps.enumerated().map { .init(id: $1.id, outcome: number % 3 != 1 && $0 == 1 ? .noMatch : .ran) }
            switch number {
            case 0:
                (run.outcome, run.power) = (.noMatch, "battery")
                run.steps = steps.prefix(1).map { .init(id: $0.id, outcome: .noMatch) }
            case 4, 9, 15:
                run.outcome = .failed
                run.note = steps.last?.displayName
                if let last = run.steps.indices.last { run.steps[last].outcome = .failed }
            case 7: (run.outcome, run.steps, run.note, run.times) = (.paused, [], "AOM was paused", 3)
            case 12: (run.outcome, run.steps, run.note) = (.otherApp, [], "Finder")
            default: break
            }
            return run
        }
    }
#endif
}
