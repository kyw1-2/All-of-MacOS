import AOMCore
import AppKit
import SwiftUI

// 7.36 (review P2-02): split out of HomeDashboardView.swift — the setup card,
// the recent-activity rows (with their grouping), Today and This Mac.

// MARK: - Setup card

/// One first-run step.
struct WorkspaceSetupItem: Identifiable {
    var id: Int { number }
    let number: Int
    let title: String
    let detail: String
    let done: Bool
    let actionTitle: String
    let action: () -> Void
}

/// First-run setup (HIG Onboarding: short, optional, teach by doing): a
/// header with determinate progress, Show the Tour and Skip, then the three
/// steps side by side, each with its real button. The next step's button is
/// the prominent one. "Hide Steps" folds it to the header and the next step.
struct WorkspaceSetupCard: View {
    let steps: [WorkspaceSetupItem]
    @Binding var expanded: Bool
    var prominentNext = true
    let skip: () -> Void
    let tour: () -> Void

    private var doneCount: Int { steps.filter(\.done).count }
    private var next: WorkspaceSetupItem? { steps.first { !$0.done } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if expanded {
                AOMDivider()
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                        if index > 0 { AOMDivider(axis: .vertical).padding(.vertical, AOMSpace.x3) }
                        WorkspaceSetupStep(item: step, isNext: step.number == next?.number, prominent: prominentNext)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .transition(.opacity)
            }
        }
        .aomCard(padding: 0)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Set up AOM, \(doneCount) of \(steps.count) done")
    }

    private var header: some View {
        HStack(spacing: AOMSpace.x3) {
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text("Set up AOM")
                    .aomText(AOMFont.headline, AOMColor.text)
                HStack(spacing: AOMSpace.x2) {
                    ProgressView(value: Double(doneCount), total: Double(max(1, steps.count)))
                        .progressViewStyle(.linear)
                        .controlSize(.small)
                        .frame(width: 96)
                        .accessibilityHidden(true)
                    Text(expanded || next == nil ? "\(doneCount) of \(steps.count) done · about a minute"
                         : "\(doneCount) of \(steps.count) done · Next: \(next?.title ?? "")")
                        .aomText(AOMFont.callout, AOMColor.textSecondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: AOMSpace.x2)
            if let next, !expanded {
                if prominentNext {
                    Button(next.actionTitle, action: next.action).aomPrimaryButton().help(next.detail)
                } else {
                    Button(next.actionTitle, action: next.action).buttonStyle(AOMSoftButtonStyle()).help(next.detail)
                }
            }
            Button("Show the Tour", action: tour)
                .buttonStyle(.link)
                .help("A short tour of the main window. Help › Show Welcome Again opens it later.")
            Button("Skip", action: skip)
                .buttonStyle(AOMSoftButtonStyle())
                .help("Hide setup. Help › Show Welcome Again opens the tour.")
            AOMCardLink(expanded ? "Hide Steps" : "Show Steps", symbol: expanded ? "chevron.up" : "chevron.down") {
                withAnimation(AOMMotion.standard) { expanded.toggle() }
            }
        }
        .padding(.horizontal, AOMSpace.cardPadding)
        .padding(.vertical, AOMSpace.x3)
    }
}

/// One setup step as a column: number (or check) and title, the one-line
/// reason, then its button at the bottom so the three buttons line up.
private struct WorkspaceSetupStep: View {
    let item: WorkspaceSetupItem
    let isNext: Bool
    var prominent = true

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack(spacing: AOMSpace.x2) {
                ZStack {
                    Circle().fill(item.done ? AOMColor.success : (isNext ? AOMColor.accent : AOMColor.sunken))
                    if item.done {
                        Image(systemName: "checkmark").font(AOMFont.caption.weight(.bold)).foregroundStyle(.white)
                    } else {
                        Text("\(item.number)").font(AOMFont.caption.weight(.semibold))
                            .foregroundStyle(isNext ? Color.white : AOMColor.textGuide)
                    }
                }
                .frame(width: AOMIcon.row + AOMSpace.x0_5, height: AOMIcon.row + AOMSpace.x0_5)
                .accessibilityHidden(true)
                // Two lines in narrow windows instead of a truncated title.
                Text(item.title)
                    .aomText(AOMFont.headline, item.done ? AOMColor.textSecondary : AOMColor.text)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(item.detail)
                .aomText(AOMFont.callout, AOMColor.textSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if item.done {
                Label("Done", systemImage: "checkmark.circle.fill")
                    .aomText(AOMFont.body, AOMColor.successText)
                    .frame(minHeight: AOMIcon.hitArea - AOMSpace.x0_5)
            } else if isNext && prominent {
                Button(item.actionTitle, action: item.action).aomPrimaryButton()
            } else {
                Button(item.actionTitle, action: item.action).buttonStyle(AOMSoftButtonStyle())
            }
        }
        .padding(AOMSpace.cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Step \(item.number): \(item.title)\(item.done ? ", done" : "")")
    }
}

/// 7.53: the recording strip's clock observes the recorder on its own, so
/// its tick each second redraws this text and not the whole Workspace page.
struct WorkspaceRecordingClock: View {
    @ObservedObject private var recording = ScreenRecordingService.shared

    var body: some View {
        Text(AOMHomeView.elapsed(recording.elapsedSeconds))
            .aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide)
            .accessibilityLabel(FocusDurationFormat.spoken(TimeInterval(recording.elapsedSeconds)))
    }
}

struct WorkspaceRecordingGlyph: View {
    let paused: Bool

    var body: some View {
        Image(systemName: paused ? "pause.circle.fill" : "record.circle")
            .foregroundStyle(AOMColor.recording)
            .accessibilityHidden(true)
    }
}

// MARK: - Recent activity rows

protocol WorkspaceGrouping {
    var module: AOMModule { get }
    var groupingKey: String { get }
    var date: Date { get }
    var dates: [Date] { get set }
}

struct WorkspaceActivity: Identifiable, WorkspaceGrouping {
    let id: String
    let module: AOMModule
    let title: String
    /// The latest time, for a grouped line.
    let date: Date
    let open: () -> Void
    var menu: [(String, () -> Void)] = []
    var openLabel = "Open"
    /// 7.36: every time of a grouped line, newest first (empty: just `date`).
    var dates: [Date] = []
    /// 7.37 (D1): what makes two lines the same — a run's trigger
    /// ("run.<id>", or "run.input.<name>" for an older record), a capture's
    /// or a clip's own id. Lines without one join by title.
    var groupKey: String? = nil
    /// A shorter subject for the row. The full event remains the spoken
    /// label and help, including deleted/unknown automation attribution.
    var subject: String? = nil

    var count: Int { max(1, dates.count) }
    var groupingKey: String { groupKey ?? title }

    /// A deleted or ambiguous automation opens the list, not its editor.
    var verb: String { module == .automation && subject == nil ? "Open List" : openLabel }

    var primaryLabel: String {
        switch module {
        case .automation:
            if let subject { return "Open automation: \(subject)" }
            return "Open Automation list: \(title)"
        case .capture: return "Edit capture: \(subject ?? title)"
        default: return "\(openLabel): \(subject ?? title)"
        }
    }

    func disclosureLabel(expanded: Bool) -> String {
        "\(expanded ? "Hide" : "Show") \(count) run times for \(subject ?? title)"
    }

    /// Pure (Codex Workspace P2): neighbours with the same module and key
    /// — "Ran “Button 4”" five times in a row — become one line with their
    /// count and latest time; `events` is newest first. Two captures or two
    /// clips with the same title stay two lines (their ids differ), and so
    /// do two automations with the same name.
    static func grouped<Row: WorkspaceGrouping>(_ events: [Row], limit: Int = .max) -> [Row] {
        var result: [Row] = []
        for event in events {
            guard let i = result.indices.last, result[i].module == event.module,
                  result[i].groupingKey == event.groupingKey else {
                // Keep consuming the final group's timestamps until its
                // first different neighbour, even with a single visible row.
                if result.count >= limit { break }
                result.append(event)
                continue
            }
            if result[i].dates.isEmpty {
                let first = result[i].date
                result[i].dates.append(first)
            }
            if event.dates.isEmpty { result[i].dates.append(event.date) }
            else { result[i].dates.append(contentsOf: event.dates) }
        }
        return result
    }
}

/// Pure (7.37, D1): which automation a run in the log belongs to. A record
/// that names its trigger is that trigger's (or a deleted one's, grouped by
/// its id). An older record has only the input's name: it belongs to the one
/// automation on that input, and when several share it, to none — the line
/// then shows the input's name instead of picking one of them.
enum WorkspaceRunAttribution {
    static func resolve(_ event: GestureEvent, byID: [UUID: Trigger],
                        byInput: [String: [Trigger]]) -> (trigger: Trigger?, groupKey: String) {
        resolve(event, byID: byID, byInput: byInput, triggerAt: { $0 })
    }

    static func resolve<T>(_ event: GestureEvent, byID: [UUID: T], byInput: [String: [T]],
                           triggerAt: (T) -> Trigger) -> (trigger: Trigger?, groupKey: String) {
        if let id = event.triggerID { return (byID[id].map(triggerAt), "run.\(id.uuidString)") }
        if let only = byInput[event.gesture], only.count == 1, let entry = only.first {
            let trigger = triggerAt(entry)
            return (trigger, "run.\(trigger.id.uuidString)")
        }
        return (nil, "run.input.\(event.gesture)")
    }

    /// The activity line for a run.
    static func title(_ event: GestureEvent, trigger: Trigger?) -> String {
        if let trigger { return "Ran “\(trigger.displayName)”" }
        if let name = event.triggerName, !name.isEmpty {
            return event.triggerID == nil ? "Ran “\(name)”" : "Ran “\(name)” (deleted)"
        }
        if event.triggerID != nil { return "Ran a deleted automation (\(event.gesture))" }
        return "Ran \(event.gesture)"
    }
}

/// Only this render pairs a shallow lookup plan with the current preset.
/// The cached plan never owns an executable action, closure or clip.
struct WorkspaceRunIndex {
    final class Plan {
        let byID: [UUID: Int]
        let byInput: [String: [Int]]
        let pinOffsets: [Int]
        let enabledCount: Int
        let timestamps: [Date]
        let latest: Date?
        fileprivate var recentOrder: WorkspaceRecentOrder?

        init(triggers: [Trigger], events: [GestureEvent]) {
            var pins: [Int] = []
            var enabled = 0
            var ids: [UUID: Int] = [:]
            for i in triggers.indices {
                if triggers[i].isFavorite { pins.append(i) }
                if triggers[i].isEnabled { enabled += 1 }
                if !events.isEmpty, ids[triggers[i].id] == nil { ids[triggers[i].id] = i }
            }
            pinOffsets = pins
            enabledCount = enabled
            byID = ids

            var inputs: [String: [Int]]?
            var newest: Date?
            var dates: [Date] = []
            dates.reserveCapacity(events.count)
            // A historical record without a trigger ID is attributable only
            // to a unique input. A deleted ID must never use this fallback.
            for event in events.reversed() where event.fired {
                dates.append(event.timestamp)
                if event.triggerID == nil && inputs == nil {
                    inputs = Dictionary(grouping: triggers.indices, by: { triggers[$0].input.displayName })
                }
                // A restored history can arrive out of timestamp order.
                if let newest, newest >= event.timestamp { continue }
                if let id = event.triggerID {
                    guard ids[id] != nil else { continue }
                } else {
                    guard inputs?[event.gesture]?.count == 1 else { continue }
                }
                newest = event.timestamp
            }
            byInput = inputs ?? [:]
            timestamps = dates
            latest = newest
        }
    }

    let plan: Plan
    private let triggers: [Trigger]
    /// These copy-on-write arrays belong to this render, not the cache.
    let events: [GestureEvent]

    init(triggers: [Trigger], events: [GestureEvent], plan: Plan? = nil) {
        self.triggers = triggers
        self.events = events
        self.plan = plan ?? Plan(triggers: triggers, events: events)
    }

    var latest: Date? { plan.latest }

    func pins(limit: Int) -> [Trigger] {
        plan.pinOffsets.prefix(limit).map { triggers[$0] }
    }

    func resolve(_ event: GestureEvent) -> (trigger: Trigger?, groupKey: String) {
        WorkspaceRunAttribution.resolve(event, byID: plan.byID, byInput: plan.byInput, triggerAt: { triggers[$0] })
    }

    @MainActor
    func recent(captures: [WorkspaceCaptureSummary.Item], clips: [WorkspaceClipboardSummary.Item],
                limit: Int, lookback: Int) -> WorkspaceRecentOrder {
        let key = WorkspaceRecentOrder.Key(
            captures: captures.prefix(limit).map { .init(id: $0.id, date: $0.capturedAt) },
            clips: clips.prefix(limit).map { .init(id: $0.id, date: $0.lastCopiedAt) },
            limit: limit, lookback: lookback)
        if let order = plan.recentOrder, order.key == key { return order }
        let order = WorkspaceRecentOrder(key: key, runs: self)
        plan.recentOrder = order
        return order
    }
}

/// Cache only the order of this plan's runs and the two tiny media prefixes.
/// Titles, concealed text, executable actions and image data always come
/// from the current render, and only for the rows the user can see.
final class WorkspaceRecentOrder {
    struct Stamp: Equatable { let id: UUID; let date: Date }
    struct Key: Equatable {
        let captures: [Stamp]
        let clips: [Stamp]
        let limit: Int
        let lookback: Int
    }

    struct Row: WorkspaceGrouping, Equatable {
        enum Source: Equatable { case run(Int), capture(Int), clip(Int) }
        let id: String
        let groupingKey: String
        let date: Date
        let source: Source
        var dates: [Date] = []

        var module: AOMModule {
            switch source {
            case .run: return .automation
            case .capture: return .capture
            case .clip: return .clipboard
            }
        }
    }

    let key: Key
    let rows: [Row]

    init(key: Key, runs: WorkspaceRunIndex) {
        self.key = key
        var seeds: [Row] = []
        var seen: [String: Int] = [:]
        // Preserve the old stable order for ties, even in a restored history:
        // reversed event log, then captures, then clipboard. A repeated
        // timestamp on the same automation does not collapse its row identity.
        for offset in runs.events.indices.suffix(key.limit * key.lookback).reversed() {
            let event = runs.events[offset]
            guard event.fired else { continue }
            let group = runs.resolve(event).groupKey
            let base = "\(group).\(event.timestamp.timeIntervalSince1970)"
            let repeats = seen[base, default: 0]
            seen[base] = repeats + 1
            seeds.append(Row(id: repeats == 0 ? base : "\(base).\(repeats)", groupingKey: group,
                             date: event.timestamp, source: .run(offset)))
        }
        for (offset, capture) in key.captures.enumerated() {
            let id = "capture.\(capture.id)"
            seeds.append(Row(id: id, groupingKey: id, date: capture.date, source: .capture(offset)))
        }
        for (offset, clip) in key.clips.enumerated() {
            let id = "clip.\(clip.id)"
            seeds.append(Row(id: id, groupingKey: id, date: clip.date, source: .clip(offset)))
        }
        seeds.sort { $0.date > $1.date }
        rows = WorkspaceActivity.grouped(seeds, limit: key.limit)
    }
}

/// Keep the primary row compact. Only on disclosure, group consecutive run
/// times by local calendar day and combine identical displayed seconds. Do
/// not collapse the repeated wall-clock hour when daylight saving ends.
struct WorkspaceRunDay {
    struct Instant {
        let date: Date
        var count: Int = 1
    }

    let start: Date
    var times: [Instant]

    static func grouped(_ dates: [Date], calendar: Calendar = .current) -> [Self] {
        var days: [Self] = []
        for date in dates {
            let start = calendar.startOfDay(for: date)
            if days.last?.start != start { days.append(Self(start: start, times: [])) }
            let index = days.count - 1
            if let last = days[index].times.last,
               last.date.timeIntervalSinceReferenceDate.rounded(.down) == date.timeIntervalSinceReferenceDate.rounded(.down) {
                let lastIndex = days[index].times.count - 1
                days[index].times[lastIndex].count += 1
            } else {
                days[index].times.append(.init(date: date))
            }
        }
        return days
    }
}

struct WorkspaceActivityRow: View {
    let event: WorkspaceActivity
    var showsDivider = true
    @State private var expanded = false

    /// The user's work is the label. Time and source are secondary, and the
    /// verb is visible before the click: a clip copies; a capture edits.
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: AOMSpace.x1) {
                Button(action: event.open) {
                    HStack(spacing: AOMSpace.rowInset) {
                        Image(systemName: AOMSidebarRoutes.symbol(for: event.module.tab))
                            .aomText(AOMFont.section, AOMColor.textGuide)
                            .frame(width: AOMIcon.identityRow)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: AOMSpace.x1) {
                            Text(event.subject ?? event.title)
                                .aomText(AOMFont.headline, AOMColor.text)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            HStack(spacing: AOMSpace.x1) {
                                Text(event.module.title)
                                Text("·")
                                AOMPageTimeline(every: 30) { context in
                                    Text(AOMRelativeTime.string(event.date, now: context.date))
                                }
                            }
                            .aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
                            .lineLimit(1)
                        }
                        Spacer(minLength: AOMSpace.x1)
                        Text(event.verb)
                            .aomText(AOMFont.callout.weight(.medium), AOMColor.text)
                            .fixedSize()
                    }
                    .padding(.horizontal, AOMSpace.rowInset)
                    .padding(.vertical, AOMSpace.x2)
                    .frame(minHeight: AOMSize.rowDouble + AOMSpace.x3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(AOMRowButtonStyle())
                .help(event.primaryLabel)
                .accessibilityLabel(event.primaryLabel)
                .accessibilityValue(event.count > 1
                    ? "\(event.count) runs, last \(AOMRelativeTime.string(event.date))"
                    : AOMRelativeTime.string(event.date))
                if event.count > 1 {
                    AOMDivider(axis: .vertical)
                        .frame(height: AOMIcon.row)
                        .accessibilityHidden(true)
                        .allowsHitTesting(false)
                    Button { expanded.toggle() } label: {
                        HStack(spacing: AOMSpace.x1) {
                            Text("\(event.count) runs")
                                .font(AOMFont.callout.monospacedDigit())
                            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                .font(AOMFont.caption.weight(.semibold))
                        }
                        .foregroundStyle(AOMColor.textGuide)
                        .padding(.horizontal, AOMSpace.x2)
                        .frame(minHeight: AOMIcon.hitArea)
                        .fixedSize()
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(AOMRowButtonStyle())
                    .help(event.disclosureLabel(expanded: expanded))
                    .accessibilityLabel(event.disclosureLabel(expanded: expanded))
                    .padding(.trailing, AOMSpace.x1)
                }
            }
            if expanded, event.count > 1 {
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    ForEach(Array(WorkspaceRunDay.grouped(event.dates).enumerated()), id: \.offset) { _, day in
                        runTimes(day)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, AOMSpace.rowSymbolInset)
                .padding(.trailing, AOMSpace.rowInset)
                .padding(.bottom, AOMSpace.x2)
            }
        }
        .overlay(alignment: .top) {
            if showsDivider { AOMRowDivider(inset: AOMSpace.rowSymbolInset) }
        }
        .contextMenu {
            Button(event.verb, action: event.open)
            ForEach(Array(event.menu.enumerated()), id: \.offset) { _, item in
                Button(item.0, action: item.1)
            }
        }
        // The primary and disclosure buttons are separate targets. The
        // container must not advertise a third redundant Open action.
        .accessibilityElement(children: .contain)
    }

    private func runTimes(_ day: WorkspaceRunDay) -> some View {
        let date = day.start.formatted(date: .abbreviated, time: .omitted)
        let times = day.times.map { instant in
            let value = instant.date.formatted(date: .omitted, time: .standard)
            return instant.count > 1 ? "\(value) (\(instant.count) runs)" : value
        }
        return VStack(alignment: .leading, spacing: AOMSpace.x1) {
            Text(date).font(AOMFont.callout.weight(.medium))
            Text(times.joined(separator: "   ·   "))
                .aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(date): \(times.joined(separator: ", "))")
    }
}

// MARK: - Today

/// One day of AOM activity for the Today card and its chart.
struct WorkspaceDay: Identifiable, Equatable {
    enum Kind: String, CaseIterable, Identifiable {
        case actions, captures, copies
        var destination: AOMMainTab {
            switch self {
            case .actions: return .insights
            case .captures: return .capture
            case .copies: return .clipboard
            }
        }

        var title: String {
            switch self {
            case .actions: return "Actions"
            case .captures: return "Captures"
            case .copies: return "Copies"
            }
        }

        var singular: String {
            switch self {
            case .actions: return "action"
            case .captures: return "capture"
            case .copies: return "copy"
            }
        }
    }

    let date: Date
    let actions: Int
    let captures: Int
    let copies: Int
    var id: Date { date }

    func count(_ kind: Kind) -> Int {
        switch kind {
        case .actions: return actions
        case .captures: return captures
        case .copies: return copies
        }
    }
}

/// The three figures are one navigation strip, not three dashboard cards.
struct WorkspaceFigure: View {
    let value: Int
    let kind: WorkspaceDay.Kind
    /// 8.15: the last seven days, oldest first, today last (Stats' and
    /// iStat Menus' small charts: the figure says today, the bars the week).
    var week: [Int] = []
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: AOMSpace.x2) {
                Image(systemName: kind.destination.identity.outlineSymbol)
                    .aomText(AOMFont.section, AOMColor.textGuide)
                    .frame(width: AOMIcon.identityRow)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    Text(value.formatted())
                        .aomText(AOMFont.metricLarge.monospacedDigit(), value == 0 ? AOMColor.textSecondary : AOMColor.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(kind.title)
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if week.count > 1 { WorkspaceWeekBars(values: week) }
                Image(systemName: "chevron.right")
                    .aomText(AOMFont.caption.weight(.medium), AOMColor.textGuide)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, AOMSpace.rowInset)
            .frame(minHeight: AOMSize.commandField)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(AOMRowButtonStyle())
        .help("Open \(kind.destination.title)")
        .accessibilityLabel("\(kind.title) today: \(value)")
        .accessibilityValue(week.count > 1 ? "\(week.reduce(0, +)) in the last \(week.count) days" : "")
        .accessibilityHint("Open \(kind.destination.title)")
    }
}

/// 8.15: seven thin bars, one a day. Today is drawn in the label colour,
/// the earlier days in the guide ink; the tallest day fills the height.
/// A data series, not decoration (DESIGN, Palette: meaningful data only).
struct WorkspaceWeekBars: View {
    let values: [Int]
    static let barWidth: CGFloat = 4
    static let height: CGFloat = 22

    var body: some View {
        let peak = max(values.max() ?? 0, 1)
        HStack(alignment: .bottom, spacing: AOMSpace.x0_5) {
            ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                Capsule(style: .continuous)
                    .fill(index == values.count - 1 ? AOMColor.text : AOMColor.textGuide.opacity(0.45))
                    .frame(width: Self.barWidth,
                           height: max(Self.barWidth, Self.height * CGFloat(value) / CGFloat(peak)))
            }
        }
        .frame(height: Self.height, alignment: .bottom)
        .accessibilityHidden(true)
    }
}

/// 8.15 (the owner: Workspace "too plain"): the page leads with the moment —
/// a greeting, the date and one line on today — as the Today screens of
/// Things, Cadence and OneMacTools do. Context, not a second window title.
struct WorkspaceGreeting: View {
    let today: WorkspaceDay?
    var now = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
            Text(Self.greeting(at: now))
                .aomText(AOMFont.hero, AOMColor.text)
            Text(Self.summary(today, now: now))
                .aomText(AOMFont.callout.monospacedDigit(), AOMColor.textSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    static func greeting(at date: Date, calendar: Calendar = .current) -> String {
        switch calendar.component(.hour, from: date) {
        case 5..<12: return "Good morning"
        case 12..<18: return "Good afternoon"
        default: return "Good evening"
        }
    }

    /// "Sunday, December 20 · 26 actions, 2 captures and 5 copies so far".
    static func summary(_ day: WorkspaceDay?, now: Date) -> String {
        let date = now.formatted(.dateTime.weekday(.wide).month(.wide).day())
        guard let day, day.actions + day.captures + day.copies > 0 else { return "\(date) · Nothing yet today" }
        let parts = WorkspaceDay.Kind.allCases.compactMap { kind -> String? in
            let n = day.count(kind)
            return n == 0 ? nil : "\(n.formatted()) \(n == 1 ? kind.singular : kind.title.lowercased())"
        }
        let list = parts.count > 1 ? parts.dropLast().joined(separator: ", ") + " and " + parts.last! : parts[0]
        return "\(date) · \(list) so far"
    }
}

// MARK: - This Mac

/// Keep two-second monitor publications inside this section. Observing the
/// monitor at Workspace root also rebuilt every tile and seven-day chart,
/// even when the user had hidden the This Mac card.
struct WorkspaceSystemCard: View {
    @StateObject private var system = SystemStatusMonitor()

    var body: some View {
        VStack(spacing: 0) {
            let cpu = system.cpuPercent
            WorkspaceGaugeRow(symbol: "cpu", title: "CPU",
                              value: cpu.map { "\(Int($0.rounded()))%" } ?? "…",
                              fraction: cpu.map { $0 / 100 },
                              tone: (cpu ?? 0) > 85 ? .warning : nil, showsDivider: false)
            if let memory = system.memory {
                WorkspaceGaugeRow(symbol: "memorychip", title: "Memory",
                                  value: "\(SystemStatus.memorySize(memory.used)) of \(SystemStatus.memorySize(memory.total))",
                                  fraction: memory.total > 0 ? Double(memory.used) / Double(memory.total) : nil,
                                  tone: (memory.pressureLevel ?? 1) > 1 ? .warning : nil)
            }
            if let disk = system.disk {
                WorkspaceGaugeRow(symbol: "internaldrive", title: "Disk",
                                  value: "\(SystemStatus.size(disk.available)) free of \(SystemStatus.size(disk.total))",
                                  fraction: disk.total > 0 ? Double(disk.total - disk.available) / Double(disk.total) : nil,
                                  tone: disk.total > 0 && Double(disk.available) / Double(disk.total) < 0.1 ? .warning : nil)
            }
            if let battery = system.battery {
                WorkspaceGaugeRow(symbol: battery.isCharging ? "battery.100percent.bolt" : "battery.75percent",
                                  title: "Battery",
                                  value: "\(battery.percent)%" + (battery.isCharging ? ", charging" : (battery.onPower ? ", on power" : "")),
                                  fraction: Double(battery.percent) / 100,
                                  tone: !battery.onPower && battery.percent <= 15 ? .warning : .success)
            } else if !system.hasBattery {
                WorkspaceGaugeRow(symbol: "powerplug", title: "Power", value: "Power adapter", fraction: nil, tone: nil)
            }
        }
        .padding(.vertical, AOMSpace.x1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("This Mac")
        .aomOnPageVisibilityChange { visible in
            if visible { system.start() } else { system.stop() }
        }
        .onDisappear { system.stop() }
    }
}

/// A LabeledContent-style row (System Settings › About) with a continuous
/// capacity bar under it (HIG Gauges; Storage and Disk Utility): green,
/// accent or orange by meaning, never colour alone.
private struct WorkspaceGaugeRow: View {
    let symbol: String
    let title: String
    let value: String
    let fraction: Double?
    let tone: AOMTone?
    var showsDivider = true

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1 + AOMSpace.x0_5) {
            HStack(spacing: AOMSpace.x2) {
                Image(systemName: symbol)
                    .font(AOMFont.body)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(AOMColor.textSecondary)
                    .frame(width: AOMIcon.row)
                    .accessibilityHidden(true)
                Text(title)
                    .aomText(AOMFont.body, AOMColor.text)
                Spacer(minLength: AOMSpace.x2)
                if tone == .warning {
                    Image(systemName: AOMTone.warning.symbol)
                        .imageScale(.small)
                        .foregroundStyle(AOMColor.warning)
                        .accessibilityHidden(true)
                }
                Text(value)
                    .aomText(AOMFont.body.monospacedDigit(), tone == .warning ? AOMColor.warningText : AOMColor.textSecondary)
                    .lineLimit(1)
            }
            if let fraction {
                WorkspaceCapacityBar(fraction: fraction, color: tone == .warning ? AOMColor.warning
                                                                : (tone == .success ? AOMColor.success : AOMColor.accent))
                    .padding(.leading, AOMIcon.row + AOMSpace.x2)
            }
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x2)
        .frame(minHeight: AOMSize.rowDouble, alignment: .center)
        .overlay(alignment: .top) {
            if showsDivider { AOMRowDivider(inset: AOMSpace.rowSymbolInset) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value + (tone == .warning ? ", needs attention" : ""))
    }
}

private struct WorkspaceCapacityBar: View {
    let fraction: Double
    let color: Color
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(AOMColor.track)
                Capsule().fill(color)
                    .frame(width: max(AOMIcon.dot, proxy.size.width * min(1, max(0, fraction))))
            }
            .overlay { if contrast == .increased { Capsule().strokeBorder(AOMColor.strongLine, lineWidth: 1) } }
        }
        .frame(height: AOMIcon.dot)
        .aomAnimation(.standard, value: fraction)
        .accessibilityHidden(true)
    }
}

/// Leave the main column room for a grouped run, its time and an action.
/// A hidden rail never consumes width, even on a wide external display.
enum WorkspaceHubLayout {
    static func showsRail(contentWidth: CGFloat, railWidth: CGFloat, hasContent: Bool) -> Bool {
        hasContent && contentWidth >= 370 + railWidth + AOMSpace.sectionGap
    }
}

/// A pin that only opens its editor must not advertise a keyboard shortcut
/// for running it. The label, context menu and click share this decision.
struct WorkspacePinnedCommand {
    let canRun: Bool
    let label: String
    let shortcut: String?

    init(_ trigger: Trigger) {
        canRun = trigger.isEnabled && !trigger.actions.isEmpty && !trigger.aomTypesText
        label = canRun ? "Run “\(trigger.displayName)”" : "Open “\(trigger.displayName)” in Automation"
        if canRun, case .keyboardShortcut(let keys) = trigger.input {
            shortcut = keys.displayString
        } else {
            shortcut = nil
        }
    }
}

/// Resolve the command once for the menu, the tile and VoiceOver.
struct WorkspaceCommand {
    let kind: WorkspaceQuickActionKind
    private let engaged: Bool

    init(_ kind: WorkspaceQuickActionKind, recording: Bool, muted: Bool) {
        self.kind = kind
        switch kind {
        case .recordScreen: engaged = recording
        case .muteMicrophone: engaged = muted
        default: engaged = false
        }
    }

    var opensPanel: Bool {
        switch kind {
        case .clipboardHistory, .dropShelf, .windowSwitcher: return true
        default: return false
        }
    }

    var endsRecording: Bool { kind == .recordScreen && engaged }

    var title: String {
        guard engaged else { return kind.title }
        switch kind {
        case .recordScreen: return "Stop Recording"
        case .muteMicrophone: return "Unmute Microphone"
        default: return kind.title
        }
    }

    var symbol: String {
        guard engaged else { return kind.symbol }
        return kind == .muteMicrophone ? "mic" : "stop.fill"
    }

    var help: String { engaged ? title : kind.help }

    func matches(recording: Bool, muted: Bool) -> Bool {
        engaged == Self(kind, recording: recording, muted: muted).engaged
    }
}

// MARK: - Clipboard storage

/// Workspace never authorizes a replacement archive. Even if an old retry
/// button is clicked after the status changes, only the store's transient-only
/// retry is reachable. Clipboard owns the separate recovery confirmation.
enum WorkspaceStorageNotice: Equatable {
    case retry, reading, review

    init?(status: ClipboardStore.StorageStatus, loading: Bool) {
        switch status {
        case .ok: return nil
        case .transientFailure: self = loading ? .reading : .retry
        case .unreadableArchive: self = .review
        }
    }

    var message: String {
        switch self {
        case .retry: return "Clipboard history is locked. New copies are only in memory."
        case .reading: return "Unlocking clipboard history. New copies are not yet saved."
        case .review: return "Clipboard history can’t be read. Review recovery in Clipboard."
        }
    }

    var actionTitle: String {
        self == .retry ? "Try Again" : "Open Clipboard"
    }

    func perform(openClipboard: () -> Void, retry: () -> Void) {
        switch self {
        case .retry: retry()
        case .reading, .review: openClipboard()
        }
    }
}
