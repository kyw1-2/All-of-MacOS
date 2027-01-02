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
    /// The hour the day's line is held at; nil at now.
    @State private var look: Double?
    /// Goes up when Return asks for the first thing in the row.
    @AppStorage("AOMTodayHidePreviews") private var hidePreviews = false
    @State private var takesFirst = 0
    @StateObject private var made = WorkspaceValueProjection(clipboard: ClipboardStore.shared, captures: CaptureHistory.shared)
    @Environment(\.aomReduceMotion) private var reduceMotion

    private static var gap: CGFloat { AOMSpace.x3 }

    var body: some View {
        let rows = source.board(now: clock)
        VStack(alignment: .leading, spacing: Self.gap) {
            let notes = waiting(rows)
            head(notes)
            if !notes.isEmpty && !fit.inlineRequest(count: notes.count) { waitingRows(notes) }
            // 9.10: each thing on a pane of its own, as in the menu bar panel.
            if shows(.quickActions) { actions }
            // 9.12: what is next comes before how the Mac is.
            lists(rows)
            if shows(.thisMac) { AOMTodayMacStrip(inOneRow: fit.cardsSideBySide) { openPage(.tools) } }
            if shows(.day) { day }
            if shows(.weather) { AOMTodayWeatherCard(now: clock) }
            folded
            // 9.16: Customize is one button, by the title; the invitation stands
            // here only while no card is on.
            if showsInvitation { AOMCardLink(customizeTitle, symbol: nil, action: customize) }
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
        return HStack(spacing: AOMSpace.x4) {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                Text(date).aomText(AOMFont.hero, AOMColor.text)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                if shows(.work), work.work.isToday, let sentence = work.work.tally.sentence {
                    Text(sentence).aomText(AOMFont.body.monospacedDigit(), AOMColor.textGuide)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            .layoutPriority(1)
            // Settings offers the weather here; small, and gone when it is off.
            AOMWeatherChip()
            Spacer(minLength: 0)
            if fit.inlineRequest(count: notes.count), let note = notes.first {
                AOMTodayNoteRow(note: note)
                    .frame(maxWidth: AOMSize.drawerWidth.upperBound)
            }
        }
        .padding(.bottom, AOMSpace.x1)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("today.head", ["runs": work.work.tally.runs, "today": work.work.isToday])
#endif
    }

    // MARK: The two lists

    @ViewBuilder private func lists(_ rows: [AOMBoardItem]) -> some View {
        let next = AOMTodayBoard.nowAndNext(rows, limit: AOMTodayLayout.agendaLimit).rows
        if shows(.work), fit.listsSideBySide {
            let leads = AOMTodayLayout.agendaLeads(rows: next.count, hasLive: hasLive)
            // 9.10: what is next and what was done on one pane, told apart by
            // the room between them. Two or three cards with an edge each
            // made a dashboard of it.
            HStack(alignment: .top, spacing: AOMSpace.x2) {
                nowAndNext(rows, agendaLeads: leads)
                    .frame(maxHeight: .infinity, alignment: .top)
                VStack(alignment: .leading, spacing: 0) {
                    if leads { AOMTodayAgentLine(now: clock) }
                    workCard(compact: leads ? AOMTodayAgentLine.isShown(at: clock) : !hasLive && next.isEmpty)
                        .frame(maxHeight: .infinity, alignment: .top)
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .fixedSize(horizontal: false, vertical: true)
            .aomCardBackground()
        } else {
            VStack(alignment: .leading, spacing: 0) {
                nowAndNext(rows, agendaLeads: false)
                if shows(.work) { workCard() }
            }
            .aomCardBackground()
        }
    }

    private func workCard(compact: Bool = false) -> some View {
        AOMTodayWorkCard(work: work.work, now: clock, compact: compact, openPage: openPage, newAutomation: newAutomation)
    }

    /// What needs the person, what is on, and what comes next, with something
    /// to start under them.
    private func nowAndNext(_ rows: [AOMBoardItem], agendaLeads: Bool) -> some View {
        let short = agendaLeads ? AOMTodayBoard.nowAndNext(rows, limit: AOMTodayLayout.agendaLimit) : AOMTodayBoard.nowAndNext(rows)
        let shown = showsWholeDay ? rows.filter { $0.status != .waiting } : short.rows
        return VStack(alignment: .leading, spacing: AOMSpace.x2) {
            if !agendaLeads { AOMTodayAgentLine(now: clock, standsAlone: false) }
            if !shown.isEmpty || hasLive {
                // 9.12: what can be started stands by the title; at the foot it was
                // the last thing seen, and cut off in a low window.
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
                VStack(spacing: 0) {
                    live
                    ForEach(shown) { item in AOMBoardRow(item: item, now: clock, open: opener(of: item), actions: source.actions(of: item)) }
                }
                .padding(.horizontal, -AOMSpace.x2)
            }
            if shown.isEmpty && !hasLive { AOMFlowLayout(spacing: AOMSpace.x2, lineSpacing: AOMSpace.x2) { starters } }
        }
        .padding(AOMSpace.x4)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("today.board", ["rows": rows.count, "shown": shown.count, "live": hasLive])
#endif
    }

    private func nextTitle(_ short: (rows: [AOMBoardItem], more: Int)) -> some View {
        HStack(spacing: AOMSpace.x2) {
            Text("Up Next").aomText(AOMFont.cardTitle, AOMColor.text).fixedSize().accessibilityAddTraits(.isHeader)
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

    /// What stops AOM, then who is waiting, then what to fix.
    private func waiting(_ rows: [AOMBoardItem]) -> [AOMTodayNote] { broken + asking(rows) + fixes.filter { $0.id.hasPrefix("suggest.") } }

    /// 9.23: what doesn't work is never behind "more".
    private var broken: [AOMTodayNote] { [blocker].compactMap { $0 } + fixes.filter { !$0.id.hasPrefix("suggest.") } }

    private func waitingRows(_ notes: [AOMTodayNote]) -> some View {
        let folded = AOMTodayAttentionPolicy.visibleCount(total: notes.count, critical: broken.count, expanded: false)
        return VStack(alignment: .leading, spacing: AOMSpace.x1) {
            ForEach(showsAllWaiting ? notes : Array(notes.prefix(folded))) { AOMTodayNoteRow(note: $0) }
            if notes.count > folded {
                AOMCardLink(showsAllWaiting ? "Show Less" : "\(notes.count - folded) more", symbol: showsAllWaiting ? "chevron.up" : "chevron.down") {
                    withAnimation(AOMMotion.rowChange(AOMMotion.inlineFold, reduceMotion: reduceMotion)) { showsAllWaiting.toggle() }
                }
            }
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x2)
        .aomCardBackground()
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("today.waiting", ["count": notes.count])
#endif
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

    /// Keep the request and its button together under the date in a narrow window.
    nonisolated func inlineRequest(count: Int) -> Bool { listsSideBySide && count == 1 }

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
    /// At the head of a column, or over what is next inside that part.
    var standsAlone = true
    @ObservedObject private var monitor = AgentLimitsMonitor.shared
    @ObservedObject private var setUp = AgentSetUp.shared
    @ObservedObject private var accounts = AgentAccounts.shared

    @MainActor static func isShown(at now: Date) -> Bool {
        PresetManager.isUIPreview || !AgentLimitsMonitor.shared.cells(now: now).isEmpty
    }

    var body: some View {
        let limits = PresetManager.isUIPreview ? AOMAgentUsage.sample(now) : monitor.limits
        let cells = PresetManager.isUIPreview ? AOMAgentUsage.cells(limits, troubles: [:], present: [], now: now) : monitor.cells(now: now)
        if !cells.isEmpty {
            AOMAgentTable(cells: cells, note: AOMAgentUsage.note(limits, now: now)) {
                AOMSettingsLink.open(AOMSettingsLink.agentAccounts)
            }
            // Its rows' own inset: the words start where the card's do.
            .padding(.horizontal, standsAlone ? AOMSpace.x3 : -AOMSpace.x1)
            .padding(.top, standsAlone ? AOMSpace.x4 : 0)
            .padding(.bottom, standsAlone ? 0 : AOMSpace.x3)
        }
    }
}

/// What doesn't work stays in view; only requests and suggestions fold.
enum AOMTodayAttentionPolicy {
    static func visibleCount(total: Int, critical: Int, expanded: Bool) -> Int {
        let total = max(0, total)
        return expanded ? total : min(total, max(4, critical))
    }
}
