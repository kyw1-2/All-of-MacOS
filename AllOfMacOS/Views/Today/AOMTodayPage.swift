import AOMCore
import AppKit
import SwiftUI

/// A pending request and its action belong together above the shortcuts.
/// The activity log and agenda follow in reading order.
struct AOMTodaySection<Live: View, Actions: View, Folded: View>: View {
    let fit: AOMTodayLayout
    /// From Customize Today.
    let shows: (AOMWorkspaceLayout.Part) -> Bool
    /// Whether `live` draws a line: a recording, Keep Awake, a muted mic.
    let hasLive: Bool
    /// Why AOM isn't doing its work, first among what waits.
    let blocker: AOMTodayNote?
    let statusText: String
    let fixes: [AOMTodayNote]
    /// The last line's words: which cards there still are.
    let customizeTitle: String
    let showsInvitation: Bool
    let openPage: (AOMMainTab) -> Void
    let newAutomation: () -> Void
    let customize: () -> Void
    let say: (String, AOMTone) -> Void
    @ViewBuilder let live: Live
    @ViewBuilder let actions: Actions
    @ViewBuilder let folded: Folded

    /// Followed only while Today is on screen (9.2): a page that was opened
    /// once stays alive behind the others.
    private let source = AOMTodaySource.shared
    @StateObject private var observation = AOMPageObservation([AOMTodaySource.shared.aomChanges, KeepAwakeService.shared.aomChanges])
    @StateObject private var work = AOMWorkToday()
    @State private var clock = Date()
    @State private var isVisible = false
    @State private var showsWholeDay = false
    @State private var showsAllWaiting = false
    @AppStorage("AOMTodayTimelineExpanded") private var showsTimeline = false
    /// The hour the day's line is held at; nil at now.
    @State private var look: Double?
    /// Goes up when Return asks for the first thing in the row.
    @AppStorage("AOMTodayHidePreviews") private var hidePreviews = false
    @State private var takesFirst = 0
    @StateObject private var made = WorkspaceValueProjection(clipboard: ClipboardStore.shared, captures: CaptureHistory.shared)
    @Environment(\.aomReduceMotion) private var reduceMotion


    var body: some View {
        let rows = source.board(now: clock)
        let urgent = [blocker].compactMap { $0 } + fixes.filter { !$0.id.hasPrefix("suggest.") }
        let other = asking(rows) + fixes.filter { $0.id.hasPrefix("suggest.") }
        let notes = urgent + other
        return VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
            head(notes)
            if !notes.isEmpty { waitingRows(notes, criticalCount: urgent.count) }
            nowAndNext(rows, agendaLeads: true)
            if shows(.quickActions) { actions }
            // Agent usage keeps its independent account rows but no longer
            // competes with today's agenda inside a second dense column.
            AOMTodayAgentLine(now: clock)
            if shows(.work) { workCard(compact: true) }
            if shows(.thisMac) { AOMTodayMacStrip(inOneRow: fit.cardsSideBySide) { openPage(.tools) } }
            folded
            if shows(.day) || shows(.weather) { timelineDetails }
            if showsInvitation { Button(customizeTitle, action: customize).buttonStyle(AOMSoftButtonStyle()) }
        }
        .aomObserving(observation)
        .onAppear {
            // Now, not when this view was made (9.3.1).
            source.refresh(force: true)
            if PresetManager.isUIPreview { MenuBarWeather.shared.loadSample(now: clock) }
        }
        // Pages stay alive behind the selected one: the clock, the weather,
        // the calendar and AOM's own work are read only while Today is on
        // screen.
        .aomOnPageVisibilityChange { visible in
            isVisible = visible
            work.follow(visible)
        }
        .task(id: isVisible) {
            while isVisible, !Task.isCancelled {
                clock = Date()
                source.refresh(now: clock)
                work.look(now: clock)
                MenuBarWeather.shared.refreshForToday(now: clock)
                // On the minute, so what is next counts down with the menu
                // bar's clock.
                let rest = 60 - clock.timeIntervalSince1970.truncatingRemainder(dividingBy: 60)
                do { try await Task.sleep(for: .seconds(rest), tolerance: .milliseconds(200)) } catch { break }
            }
        }
    }

    // MARK: The headline

    private func head(_ notes: [AOMTodayNote]) -> some View {
        let date = clock.formatted(.dateTime.weekday(.wide).month(.wide).day())
        return HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x4) {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                Text(date).aomText(AOMFont.section, AOMColor.text)
                    .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x2) {
                    Label(statusText, systemImage: blocker == nil ? "checkmark.circle" : "exclamationmark.circle")
                        .aomText(AOMFont.body.weight(.medium), blocker == nil ? AOMColor.textGuide : AOMColor.warningText)
                    if !notes.isEmpty {
                        Text("\(notes.count) to review").aomText(AOMFont.callout, AOMColor.textGuide)
                    }
                }
                if shows(.work), work.work.isToday, let sentence = work.work.tally.sentence {
                    Text(sentence).aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            AOMWeatherChip()
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("today.head", ["runs": work.work.tally.runs, "today": work.work.isToday])
#endif
    }

    private func workCard(compact: Bool = false) -> some View {
        AOMTodayWorkCard(work: work.work, now: clock, compact: compact, openPage: openPage, newAutomation: newAutomation)
    }

    /// What needs the person, what is on, and what comes next, with something
    /// to start under them.
    private func nowAndNext(_ rows: [AOMBoardItem], agendaLeads: Bool) -> some View {
        let short = agendaLeads ? AOMTodayBoard.nowAndNext(rows, limit: AOMTodayLayout.agendaLimit) : AOMTodayBoard.nowAndNext(rows)
        let shown = showsWholeDay ? rows.filter { $0.status != .waiting } : short.rows
        return VStack(alignment: .leading, spacing: AOMSpace.x3) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AOMSpace.x2) {
                    nextTitle(short)
                    Spacer(minLength: 0)
                    HStack(spacing: AOMSpace.x2) { starters }.fixedSize()
                }
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    nextTitle(short)
                    AOMFlowLayout(spacing: AOMSpace.x2, lineSpacing: AOMSpace.x2) { starters }
                }
            }
            if !shown.isEmpty || hasLive {
                VStack(spacing: 0) {
                    live
                    ForEach(shown) { item in AOMBoardRow(item: item, now: clock, open: opener(of: item), actions: source.actions(of: item)) }
                }
            } else {
                Text("No upcoming items observed.").aomText(AOMFont.body, AOMColor.textGuide)
            }
        }
        .padding(AOMSpace.x3)
        .aomCardBackground()
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("today.board", ["rows": rows.count, "shown": shown.count, "live": hasLive])
#endif
    }

    private func nextTitle(_ short: (rows: [AOMBoardItem], more: Int)) -> some View {
        HStack(spacing: AOMSpace.x2) {
            Text("Now & Next").aomText(AOMFont.section, AOMColor.text).fixedSize().accessibilityAddTraits(.isHeader)
            if short.more > 0 {
                Button(showsWholeDay ? "Show Less" : "Show All (\(short.rows.count + short.more))") {
                    withAnimation(AOMMotion.rowChange(AOMMotion.inlineFold, reduceMotion: reduceMotion)) { showsWholeDay.toggle() }
                }
                .controlSize(.small)
                .fixedSize()
            }
        }
    }

    /// What can be started from here, only while it isn't on already.
    private var starters: some View {
        let access = PaletteSchedule.shared.access
        return Group {
            if FocusSession.shared.run == nil {
                Button { FocusSession.shared.startPlan() } label: { Label("Focus \(FocusSession.plan.focusMinutes) min", systemImage: "timer") }
                    .help("Starts a Focus round of \(FocusSession.plan.focusMinutes) minutes")
            }
            if !KeepAwakeService.shared.isActive {
                Button { KeepAwakeService.shared.start(minutes: nil, keepDisplay: false) } label: { Label("Keep Awake", systemImage: "cup.and.saucer") }
                    .help("Keeps the Mac awake until you turn it off")
            }
            if access != .granted {
                Button(action: showCalendar) { Label("Show Calendar…", systemImage: "calendar") }
                    .help(access == .notDetermined ? "Asks macOS for your calendars. They are only read, and only on this Mac."
                          : "Calendars are off for AOM. This opens System Settings.")
            }
        }
        .labelStyle(.titleAndIcon)
        .buttonStyle(AOMSoftButtonStyle())
        .lineLimit(1)
    }

    private func showCalendar() {
        guard PaletteSchedule.shared.access == .notDetermined else { QuickEntryStore.openPrivacy(for: .event); return }
        Task {
            guard await PaletteSchedule.shared.requestAccess() else { say("Calendar access wasn't given", .warning); return }
            source.refresh(now: Date(), force: true)
        }
    }

    /// What pressing a row does; nil when there is nothing to open. An event
    /// opens in Calendar, or its call when that is on or near (9.2, re-review
    /// 11-33: only the next one did anything).
    private func opener(of item: AOMBoardItem) -> (() -> Void)? { source.opener(of: item, openPage: openPage) }

    /// Who is waiting right now: a coding agent, a Focus round to start.
    private func asking(_ rows: [AOMBoardItem]) -> [AOMTodayNote] {
        rows.filter { $0.status == .waiting }.map { item in
            item.kind == .focus
                ? AOMTodayNote(id: item.id, symbol: "timer", tint: AOMTint.Day.focus.tint, title: "The break is over", detail: item.title, button: "Start") {
                    FocusSession.shared.startNextRound()
                }
                : AOMTodayNote(id: item.id, symbol: "terminal.fill", tint: AOMTint.Day.agent.tint, title: item.title, detail: item.detail, button: item.title.count <= 16 ? "Open \(item.title)" : "Open") { opener(of: item)?() }
        }
    }

    /// Actual failures and access requests remain visible. Only additional
    /// routine requests/suggestions can fold under a named control.
    private func waitingRows(_ notes: [AOMTodayNote], criticalCount: Int) -> some View {
        let foldedCount = AOMTodayAttentionPolicy.visibleCount(total: notes.count, critical: criticalCount, expanded: false)
        let shownCount = AOMTodayAttentionPolicy.visibleCount(total: notes.count, critical: criticalCount, expanded: showsAllWaiting)
        return VStack(alignment: .leading, spacing: AOMSpace.x2) {
            Text("Needs Attention").aomText(AOMFont.section, AOMColor.text).accessibilityAddTraits(.isHeader)
            ForEach(Array(notes.prefix(shownCount))) { AOMTodayNoteRow(note: $0) }
            if notes.count > foldedCount {
                Button(showsAllWaiting ? "Show Fewer Requests" : "Show All \(notes.count) Requests") {
                    withAnimation(AOMMotion.rowChange(AOMMotion.inlineFold, reduceMotion: reduceMotion)) { showsAllWaiting.toggle() }
                }.buttonStyle(AOMSoftButtonStyle())
            }
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x2)
        .aomCardBackground()
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("today.waiting", ["count": notes.count])
#endif
    }

    private var timelineExpanded: Bool {
#if DEBUG || AOM_INTERNAL_PREVIEWS
        if PresetManager.isUIPreview && ProcessInfo.processInfo.arguments.contains("--aom-preview-today-cards") { return true }
#endif
        return showsTimeline
    }

    private var timelineDetails: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            Button {
                withAnimation(AOMMotion.rowChange(AOMMotion.inlineFold, reduceMotion: reduceMotion)) { showsTimeline.toggle() }
            } label: {
                HStack {
                    Label(shows(.day) && shows(.weather) ? "Day Timeline & Weather" : shows(.day) ? "Day Timeline" : "Weather",
                          systemImage: "calendar.day.timeline.left")
                        .aomText(AOMFont.section, AOMColor.text)
                    Spacer()
                    Text(timelineExpanded ? "Hide Details" : "Show Details").aomText(AOMFont.callout, AOMColor.textGuide)
                    Image(systemName: timelineExpanded ? "chevron.up" : "chevron.down")
                        .foregroundStyle(AOMColor.textSecondary).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(AOMRowButtonStyle())
            .accessibilityValue(timelineExpanded ? "Expanded" : "Collapsed")
            if timelineExpanded {
                if shows(.day) { day }
                if shows(.weather) { AOMTodayWeatherCard(now: clock) }
            }
        }
    }

    // MARK: The day

    /// What was made, as itself, over the day it was made in.
    @ViewBuilder private var day: some View {
        // The store's day can be yesterday's just after midnight.
        let marks = made.value.marks.filter { Calendar.current.isDate($0.date, inSameDayAs: clock) }
        if !marks.isEmpty {
            VStack(alignment: .leading, spacing: AOMSpace.x3) {
                if hidePreviews {
                    HStack {
                        Text("Made Today").aomText(AOMFont.headline, AOMColor.text)
                        Text("\(marks.count) items · Previews hidden").aomText(AOMFont.callout, AOMColor.textGuide)
                        Spacer()
                        AOMIconButton("eye.slash", label: "Show Previews") { hidePreviews = false }
                    }
                    // 9.6.2: the day's events and apps aren't previews.
                    AOMDayRulerView(now: clock, marks: [], look: $look) { takesFirst += 1 }
                } else {
                    AOMMadeRow(marks: marks, now: clock, look: $look, takesFirst: takesFirst,
                               hidePreviews: { look = nil; hidePreviews = true }, openPage: openPage, say: say)
                    AOMDayRulerView(now: clock, marks: marks, look: $look) { takesFirst += 1 }
                }
            }
            .accessibilityElement(children: .contain)
        }
    }
}

/// How Today shares its width.
struct AOMTodayLayout: Equatable {
    /// The two lists side by side, or what is next over what waits.
    let listsSideBySide: Bool
    /// Focus beside Recent, and This Mac's instruments in one row.
    let cardsSideBySide: Bool
    /// The quick actions in one row.
    let actionColumns: Int

    /// What is to come, in a column of its own.
    nonisolated static let agendaLimit = 5
    /// The agenda has the first column to itself from three lines on, with the
    /// agents' usage over the activity. Under that it would stand half empty.
    nonisolated static func agendaLeads(rows: Int, hasLive: Bool) -> Bool { rows + (hasLive ? 1 : 0) >= 3 }

    /// Critical requests use a dedicated section at every width.
    nonisolated func inlineRequest(count: Int) -> Bool { false }

    nonisolated init(width: CGFloat) {
        listsSideBySide = width >= AOMSize.todayTwoColumns
        cardsSideBySide = width >= AOMSize.todayPair
        actionColumns = AOMTodayActionGrid.columns(width: width)
    }
}

/// An overview only. Today already has a minute clock. Showing the readings
/// starts no watcher. A manual refresh asks for current readings.
private struct AOMTodayAgentLine: View {
    let now: Date
    @AppStorage("AOMTodayAgentUsageDetails") private var expanded = true
    @ObservedObject private var monitor = AgentLimitsMonitor.shared
    @ObservedObject private var setUp = AgentSetUp.shared
    @ObservedObject private var accounts = AgentAccounts.shared

    var body: some View {
        let limits = PresetManager.isUIPreview ? AOMAgentUsage.sample(now) : monitor.limits
        let cells = PresetManager.isUIPreview ? AOMAgentUsage.cells(limits, troubles: [:], present: [], now: now) : monitor.cells(now: now)
        if !cells.isEmpty {
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: AOMSpace.x2) {
                        agentHeading(cells.count)
                        Spacer(minLength: 0)
                        agentActions
                    }
                    VStack(alignment: .leading, spacing: AOMSpace.x2) {
                        agentHeading(cells.count)
                        agentActions
                    }
                }
                if expanded {
                    AOMAgentTable(cells: cells, note: AOMAgentUsage.note(limits, now: now)) {
                        AOMSettingsLink.open(AOMSettingsLink.agentAccounts)
                    }
                } else {
                    let tight = cells.filter { ($0.percent ?? 0) >= 90 }.count
                    let unknown = cells.filter { $0.percent == nil }.count
                    if tight > 0 { Text("\(tight) at 90% used or higher").aomText(AOMFont.body, AOMColor.warningText) }
                    if unknown > 0 { Text("\(unknown) usage readings unavailable").aomText(AOMFont.callout, AOMColor.textGuide) }
                    if let note = AOMAgentUsage.note(limits, now: now) {
                        Text(note).aomText(AOMFont.callout, AOMColor.warningText).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(AOMSpace.x3)
            .aomCardBackground()
        }
    }

    private func agentHeading(_ count: Int) -> some View {
        HStack(spacing: AOMSpace.x2) {
            Text("Agents").aomText(AOMFont.section, AOMColor.text).accessibilityAddTraits(.isHeader)
            Text("\(count) accounts and agents").aomText(AOMFont.callout, AOMColor.textGuide)
        }
    }

    private var agentActions: some View {
        HStack(spacing: AOMSpace.x2) {
            Button(expanded ? "Hide Usage" : "Show Usage") { expanded.toggle() }
                .controlSize(.small).accessibilityValue(expanded ? "Expanded" : "Collapsed")
            Button("Manage Accounts") { AOMSettingsLink.open(AOMSettingsLink.agentAccounts) }
                .controlSize(.small)
        }
    }

}

/// Preserve critical failures under all widths and disclosure states; only
/// the noncritical tail can be abbreviated.
enum AOMTodayAttentionPolicy {
    static func visibleCount(total: Int, critical: Int, expanded: Bool) -> Int {
        let total = max(0, total)
        return expanded ? total : min(total, max(4, critical))
    }
}
