import AOMCore
import AppKit
import Charts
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
                    .font(AOMFont.headline)
                    .foregroundStyle(AOMColor.text)
                HStack(spacing: AOMSpace.x2) {
                    ProgressView(value: Double(doneCount), total: Double(max(1, steps.count)))
                        .progressViewStyle(.linear)
                        .controlSize(.small)
                        .frame(width: 96)
                        .accessibilityHidden(true)
                    Text(expanded || next == nil ? "\(doneCount) of \(steps.count) done · about a minute"
                         : "\(doneCount) of \(steps.count) done · Next: \(next?.title ?? "")")
                        .font(AOMFont.callout)
                        .foregroundStyle(AOMColor.textSecondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: AOMSpace.x2)
            if let next, !expanded {
                if prominentNext {
                    Button(next.actionTitle, action: next.action).buttonStyle(AOMPrimaryButtonStyle()).help(next.detail)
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
                            .foregroundStyle(isNext ? Color.white : AOMColor.textSecondary)
                    }
                }
                .frame(width: AOMIcon.row + AOMSpace.x0_5, height: AOMIcon.row + AOMSpace.x0_5)
                .accessibilityHidden(true)
                // Two lines in narrow windows instead of a truncated title.
                Text(item.title)
                    .font(AOMFont.headline)
                    .foregroundStyle(item.done ? AOMColor.textSecondary : AOMColor.text)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(item.detail)
                .font(AOMFont.callout)
                .foregroundStyle(AOMColor.textSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if item.done {
                Label("Done", systemImage: "checkmark.circle.fill")
                    .font(AOMFont.body)
                    .foregroundStyle(AOMColor.successText)
                    .frame(minHeight: AOMIcon.hitArea - AOMSpace.x0_5)
            } else if isNext && prominent {
                Button(item.actionTitle, action: item.action).buttonStyle(AOMPrimaryButtonStyle())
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

/// One chip per permission AOM uses: glyph, name, state. A missing one opens
/// the right System Settings pane; when everything is allowed, one chip says
/// so. Wraps in narrow windows.
struct WorkspacePermissionChips: View {
    let chips: [(AOMPermission, AOMPermissionStatus)]

    var body: some View {
        if !chips.isEmpty && chips.allSatisfy({ $0.1 == .granted }) {
            AOMStatusPill("All permissions allowed", tone: .success, symbol: "checkmark.circle.fill")
        } else {
            WorkspaceFlowRow(spacing: AOMSpace.x2) {
                ForEach(chips, id: \.0) { permission, status in
                    chip(permission, status: status)
                }
            }
        }
    }

    @ViewBuilder
    private func chip(_ permission: AOMPermission, status: AOMPermissionStatus) -> some View {
        if status == .granted {
            AOMStatusPill(permission.shortTitle, tone: .success, symbol: "checkmark.circle.fill")
        } else if status == .manualReview {
            // 7.16 (GPT V10): macOS doesn't say for this one — not "allowed".
            Button { _ = permission.openSettings() } label: {
                AOMStatusPill("\(permission.shortTitle): check manually", tone: .neutral, symbol: "info.circle")
            }
            .buttonStyle(.plain)
            .help("macOS doesn't report \(permission.title) to apps. Check it in System Settings.")
            .accessibilityLabel("\(permission.title), check manually")
            .accessibilityHint("Opens System Settings")
        } else {
            // 7.19 (N07): never asked and turned off read differently.
            let asked = status == .denied
            Button { _ = permission.openSettings() } label: {
                AOMStatusPill(asked ? "\(permission.shortTitle): off" : "\(permission.shortTitle): not asked yet",
                              tone: asked ? .warning : .neutral,
                              symbol: asked ? "exclamationmark.circle.fill" : "questionmark.circle")
            }
            .buttonStyle(.plain)
            .help(asked ? "\(permission.title) is turned off. Allow it in System Settings."
                        : "AOM hasn't asked for \(permission.title) yet. Allow it in System Settings.")
            .accessibilityLabel("\(permission.title), \(asked ? "not allowed" : "not requested yet")")
            .accessibilityHint("Opens System Settings")
        }
    }
}

/// Lays out chips left to right, wrapping onto new lines.
private struct WorkspaceFlowRow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(maxX, width), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// 7.53: the recording strip's clock observes the recorder on its own, so
/// its tick each second redraws this text and not the whole Workspace page.
struct WorkspaceRecordingClock: View {
    @ObservedObject private var recording = ScreenRecordingService.shared

    var body: some View {
        Text(AOMHomeView.elapsed(recording.elapsedSeconds))
            .font(AOMFont.caption.monospacedDigit())
            .foregroundStyle(AOMColor.textSecondary)
            .accessibilityLabel(FocusDurationFormat.spoken(TimeInterval(recording.elapsedSeconds)))
    }
}

struct WorkspaceRecordingGlyph: View {
    let paused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let image = Image(systemName: paused ? "pause.circle.fill" : "record.circle")
            .foregroundStyle(AOMColor.recording)
            .accessibilityHidden(true)
        if #available(macOS 15.0, *) {
            image.symbolEffect(.breathe, options: .repeating, isActive: !paused && !reduceMotion)
        } else {
            image.symbolEffect(.pulse, options: .repeating, isActive: !paused && !reduceMotion)
        }
    }
}

// MARK: - Recent activity rows

struct WorkspaceActivity: Identifiable {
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

    var count: Int { max(1, dates.count) }

    /// Pure (Codex Workspace P2): neighbours with the same module and key
    /// — "Ran “Button 4”" five times in a row — become one line with their
    /// count and latest time; `events` is newest first. Two captures or two
    /// clips with the same title stay two lines (their ids differ), and so
    /// do two automations with the same name.
    static func grouped(_ events: [WorkspaceActivity]) -> [WorkspaceActivity] {
        var result: [WorkspaceActivity] = []
        for event in events {
            if var last = result.last, last.module == event.module,
               (last.groupKey ?? last.title) == (event.groupKey ?? event.title) {
                last.dates = (last.dates.isEmpty ? [last.date] : last.dates) + (event.dates.isEmpty ? [event.date] : event.dates)
                result[result.count - 1] = last
            } else {
                result.append(event)
            }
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
        if let id = event.triggerID { return (byID[id], "run.\(id.uuidString)") }
        if let only = byInput[event.gesture], only.count == 1, let trigger = only.first {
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

struct WorkspaceActivityRow: View {
    let event: WorkspaceActivity
    var showsDivider = true
    @State private var hovering = false
    /// 7.36: a grouped line lists each of its times on request.
    @State private var expanded = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: AOMSpace.x2) {
                Button(action: event.open) {
                    HStack(spacing: AOMSpace.x2) {
                        Image(systemName: event.module.symbol)
                            .font(AOMFont.section)
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(event.module.hue)
                            .frame(width: AOMIcon.identityRow)
                            .accessibilityHidden(true)
                        Text(event.title)
                            .font(AOMFont.headline)
                            .foregroundStyle(AOMColor.text)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: AOMSpace.x1)
                        if hovering {
                            Image(systemName: event.openLabel == "Copy" ? "doc.on.doc" : "arrow.up.forward")
                                .foregroundStyle(AOMColor.textGuide)
                                .accessibilityHidden(true)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(event.openLabel) · \(event.title)")
                if event.count > 1 {
                    Button { withAnimation(AOMMotion.quick) { expanded.toggle() } } label: {
                        HStack(spacing: AOMSpace.x0_5) {
                            Text("\(event.count) times").monospacedDigit()
                            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                .imageScale(.small)
                                .accessibilityHidden(true)
                        }
                        .font(AOMFont.caption.weight(.medium))
                        .foregroundStyle(AOMColor.textSecondary)
                        .padding(.horizontal, AOMSpace.x1 + AOMSpace.x0_5)
                        .padding(.vertical, AOMSpace.x0_5)
                        .background(AOMColor.sunken, in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(expanded ? "Hide the times" : "Show each time")
                    .accessibilityLabel(expanded ? "Hide the \(event.count) times" : "Show the \(event.count) times")
                }
                AOMPageTimeline(every: 30) { context in
                    Text(AOMRelativeTime.string(event.date, now: context.date))
                        .font(AOMFont.caption.monospacedDigit())
                        .foregroundStyle(AOMColor.textSecondary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .padding(.horizontal, AOMSpace.rowInset)
            .frame(minHeight: AOMSize.rowDetail)
            if expanded, event.count > 1 {
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    ForEach(Array(event.dates.enumerated()), id: \.offset) { _, date in
                        Text(date.formatted(date: .abbreviated, time: .standard))
                            .font(AOMFont.caption.monospacedDigit())
                            .foregroundStyle(AOMColor.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, AOMSpace.rowSymbolInset)
                .padding(.trailing, AOMSpace.rowInset)
                .padding(.bottom, AOMSpace.x2)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Times: \(event.dates.map { $0.formatted(date: .omitted, time: .standard) }.joined(separator: ", "))")
            }
        }
        .background(hovering ? AOMColor.sunken.opacity(0.6) : .clear)
        .onHover { hovering = $0 }
        .overlay(alignment: .top) {
            if showsDivider { AOMRowDivider(inset: AOMSpace.rowSymbolInset) }
        }
        .contextMenu {
            Button(event.openLabel, action: event.open)
            ForEach(Array(event.menu.enumerated()), id: \.offset) { _, item in
                Button(item.0, action: item.1)
            }
        }
        .help(event.openLabel == "Open" ? event.title : "\(event.openLabel): \(event.title)")
        .accessibilityElement(children: .contain)
        .accessibilityLabel(event.count > 1
            ? "\(event.title), \(event.count) times, last \(AOMRelativeTime.string(event.date))"
            : "\(event.title), \(AOMRelativeTime.string(event.date))")
        .accessibilityAction(named: event.openLabel, event.open)
    }
}

// MARK: - Today

/// One day of AOM activity for the Today card and its chart.
struct WorkspaceDay: Identifiable, Equatable {
    enum Kind: String, CaseIterable, Identifiable {
        case actions, captures, copies
        var id: String { rawValue }
        var title: String {
            switch self {
            case .actions: return "Actions"
            case .captures: return "Captures"
            case .copies: return "Copies"
            }
        }
        var module: AOMModule {
            switch self {
            case .actions: return .automation
            case .captures: return .capture
            case .copies: return .clipboard
            }
        }
        var hue: Color { module.hue }
    }

    let date: Date
    let actions: Int
    let captures: Int
    let copies: Int
    var id: Date { date }
    var total: Int { actions + captures + copies }

    func count(_ kind: Kind) -> Int {
        switch kind {
        case .actions: return actions
        case .captures: return captures
        case .copies: return copies
        }
    }
}

/// A big figure over its label with the hue dot that keys the chart.
struct WorkspaceFigure: View {
    let value: Int
    let label: String
    let hue: Color

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
            Text(value.formatted())
                .font(AOMFont.metricLarge)
                .foregroundStyle(value == 0 ? AOMColor.textSecondary : AOMColor.text)
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            HStack(spacing: AOMSpace.x1) {
                Circle().fill(hue).frame(width: AOMIcon.dot, height: AOMIcon.dot)
                Text(label)
                    .font(AOMFont.callout)
                    .foregroundStyle(AOMColor.textSecondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) today: \(value)")
    }
}

/// Seven stacked bars (actions, captures, copies), starting at zero with
/// weekday labels and at most three grid lines (HIG Charts); today's label
/// is bold. A quiet sentence replaces the empty plot.
struct WorkspaceWeekChart: View, Equatable {
    let days: [WorkspaceDay]

    var body: some View {
        let peak = days.map(\.total).max() ?? 0
        let today = days.last?.date
        Chart {
            ForEach(days) { day in
                ForEach(WorkspaceDay.Kind.allCases) { kind in
                    BarMark(x: .value("Day", day.date, unit: .day),
                            y: .value("Count", day.count(kind)),
                            width: .ratio(0.55))
                        .foregroundStyle(by: .value("Kind", kind.title))
                }
            }
        }
        .chartForegroundStyleScale(domain: WorkspaceDay.Kind.allCases.map(\.title),
                                   range: WorkspaceDay.Kind.allCases.map(\.hue))
        .chartLegend(.hidden)
        .chartYScale(domain: 0...max(4, peak))
        .chartXAxis {
            AxisMarks(values: days.map(\.date)) { value in
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        Text(date, format: .dateTime.weekday(.narrow))
                            .font(AOMFont.caption.weight(date == today ? .bold : .regular))
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine()
                AxisValueLabel().font(AOMFont.caption)
            }
        }
        .overlay {
            if peak == 0 {
                Text("Nothing this week yet")
                    .font(AOMFont.callout)
                    .foregroundStyle(AOMColor.textSecondary)
                    .padding(.horizontal, AOMSpace.x2)
                    .padding(.vertical, AOMSpace.x1)
                    .background(AOMColor.overlaySurface, in: Capsule())
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Last 7 days")
        .accessibilityValue(days.map { day in
            "\(day.date.formatted(.dateTime.weekday(.wide))): \(day.actions) actions, \(day.captures) captures, \(day.copies) copies"
        }.joined(separator: "; "))
    }
}

// MARK: - This Mac

/// Keep two-second monitor publications inside this card. Observing the
/// monitor at Workspace root also rebuilt every tile and seven-day chart,
/// even when the user had hidden the This Mac card.
struct WorkspaceSystemCard: View {
    let openTools: () -> Void
    @StateObject private var system = SystemStatusMonitor()
    var body: some View {
        AOMSectionCard("This Mac", fillsHeight: true, contentPadding: 0, accessory: {
            AOMCardLink("System Tools", action: openTools)
        }) {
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
        }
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
                    .font(AOMFont.body)
                    .foregroundStyle(AOMColor.text)
                Spacer(minLength: AOMSpace.x2)
                if tone == .warning {
                    Image(systemName: AOMTone.warning.symbol)
                        .imageScale(.small)
                        .foregroundStyle(AOMColor.warning)
                        .accessibilityHidden(true)
                }
                Text(value)
                    .font(AOMFont.body.monospacedDigit())
                    .foregroundStyle(tone == .warning ? AOMColor.warningText : AOMColor.textSecondary)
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

    init(_ kind: WorkspaceQuickActionKind, recording: Bool, focusing: Bool, muted: Bool) {
        self.kind = kind
        switch kind {
        case .recordScreen: engaged = recording
        case .focusSession: engaged = focusing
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
        guard engaged else { return kind == .focusSession ? "Start Focus Session" : kind.title }
        switch kind {
        case .recordScreen: return "Stop Recording"
        case .focusSession: return "End Focus Session"
        case .muteMicrophone: return "Unmute Microphone"
        default: return kind.title
        }
    }

    var symbol: String {
        guard engaged else { return kind.symbol }
        return kind == .muteMicrophone ? "mic" : "stop.fill"
    }

    var help: String { engaged ? title : kind.help }

    func matches(recording: Bool, focusing: Bool, muted: Bool) -> Bool {
        engaged == Self(kind, recording: recording, focusing: focusing, muted: muted).engaged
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
