import AOMCore
import AppKit
import SwiftUI

/// 9.0: the home. The sky at this hour with the greeting, the weather, the
/// next thing and the day along its foot; anything that needs you right under
/// it; then ways to start something; then what comes next, a Focus clock and
/// the Mac's state side by side; then what was made last. One hero, plain
/// cards under it, each with one job. Customize Today hides any of them but
/// the sky and what needs you.
struct AOMTodaySection<Alerts: View, Actions: View, Ideas: View>: View {
    let width: CGFloat
    let hero: WorkspaceHeroState
    @ObservedObject var layout: AOMWorkspaceLayout
    let recent: AOMTodayRecentCard
    let openPage: (AOMMainTab) -> Void
    @ViewBuilder let alerts: Alerts
    @ViewBuilder let actions: Actions
    @ViewBuilder let ideas: Ideas

    @ObservedObject private var source = AOMTodaySource.shared
    @State private var showsAll = false
    @State private var readyCount = 0
    @State private var clock = Date()
    @State private var isVisible = false

    private static var gap: CGFloat { AOMSpace.x4 }

    var body: some View {
        let rows = source.board(now: clock)
        VStack(alignment: .leading, spacing: Self.gap) {
            AOMSkyCard(now: clock, greeting: greeting, status: hero.line, isRunning: hero.isRunning, blocks: source.ribbon(now: clock),
                       nowHour: source.nowHour(clock), next: rows.first { $0.status != .past }, open: open)
#if DEBUG || AOM_INTERNAL_PREVIEWS
                // The snapshot receipt for the engine's state.
                .aomPreviewSection("workspace.status", ["state": hero.previewName, "overview": true])
#endif
            alerts
            actions
            cards(rows)
            if !recent.captures.isEmpty || !recent.clips.isEmpty { recent }
            ideas
            if readyCount > 0 { readyRow }
        }
        .onAppear {
            source.refresh(now: clock, force: true)
            readyCount = DormantFeature.all().count
            if PresetManager.isUIPreview { MenuBarWeather.shared.loadTodaySample(now: clock) }
        }
        // Pages stay alive behind the selected one: the clock, the weather and
        // the calendar are read only while Today is on screen.
        .aomOnPageVisibilityChange { visible in
            isVisible = visible
            if visible { refresh() }
        }
        .aomEvery(30, while: isVisible) { refresh() }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("today.board", ["rows": rows.count, "shown": min(rows.count, showsAll ? rows.count : columns == 3 ? AOMTodayBoard.panelLimit : AOMTodayBoard.todayLimit),
                                           "columns": columns])
#endif
    }

    private func refresh() {
        clock = Date()
        source.refresh(now: clock)
        MenuBarWeather.shared.refreshForToday(now: clock)
    }

    private var greeting: String {
        let name = PresetManager.isUIPreview ? nil : WorkspaceGreeting.name(NSFullUserName())
        return WorkspaceGreeting.greeting(at: clock) + (name.map { ", \($0)" } ?? "")
    }

    /// Up Next, Focus and This Mac: side by side, or Up Next over the other
    /// two, or one under another.
    private var columns: Int { AOMTodayCards.columns(width: width) }

    @ViewBuilder private func cards(_ rows: [AOMBoardItem]) -> some View {
        let next = layout.shows(.next), focus = layout.shows(.focus), mac = layout.shows(.thisMac)
        if columns == 3 {
            if next || focus || mac {
                row {
                    if next { board(rows) }
                    if focus { focusCard }
                    if mac { macCard }
                }
            }
        } else {
            if next { board(rows) }
            if columns == 2, focus, mac {
                row { focusCard; macCard }
            } else {
                if focus { focusCard }
                if mac { macCard }
            }
        }
    }

    /// Cards in one row share its height.
    private func row<Cards: View>(@ViewBuilder _ cards: () -> Cards) -> some View {
        HStack(alignment: .top, spacing: Self.gap) { cards() }.fixedSize(horizontal: false, vertical: true)
    }

    private var focusCard: some View { AOMTodayFocusCard { openPage(.focus) } }
    private var macCard: some View { AOMTodayMacCard { openPage(.tools) } }

    // MARK: Up next

    private func board(_ rows: [AOMBoardItem]) -> some View {
        let limit = columns == 3 ? AOMTodayBoard.panelLimit : AOMTodayBoard.todayLimit
        let shown = AOMTodayBoard.shown(rows, limit: showsAll ? rows.count : limit)
        return AOMBentoCard("Up Next", trailing: {
            if rows.count > limit {
                Button(showsAll ? "Show Less" : "Show All (\(rows.count))") { withAnimation(AOMMotion.inlineFold) { showsAll.toggle() } }
                    .controlSize(.small)
            }
        }) {
            if rows.isEmpty {
                empty
            } else {
                VStack(spacing: 0) {
                    ForEach(shown.rows) { item in AOMBoardRow(item: item, now: clock) { open(item) } }
                }
            }
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            Text("Nothing planned today").aomText(AOMFont.headline, AOMColor.text)
            Text(PaletteSchedule.shared.access == .granted ? "Events, D-days and Focus rounds show here"
                 : "Calendar events show here once Meeting Alerts can read them")
                .aomText(AOMFont.callout, AOMColor.textGuide)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, AOMSpace.x2)
    }

    private func open(_ item: AOMBoardItem) {
        switch item.kind {
        case .agent: AgentAlerts.shared.open(String(item.id.dropFirst("agent.".count)))
        case .focus: openPage(.focus)
        case .dday: openPage(.menuBar)
        case .event:
            if let event = MeetingAlerts.shared.upcoming, "event." + event.id == item.id { MeetingAlerts.open(event) }
        case .automation: openPage(.insights)
        }
    }

    // MARK: Ready to turn on

    private var readyRow: some View {
        Button { openPage(.insights) } label: {
            HStack(spacing: AOMSpace.x3) {
                AOMIconTile("sparkles", tint: .sunrise, size: AOMIcon.launcherTile)
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    Text("\(readyCount) features are ready to turn on").aomText(AOMFont.headline, AOMColor.text)
                    Text("Nothing turns on until you choose it").aomText(AOMFont.callout, AOMColor.textGuide)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(AOMFont.callout.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, AOMSpace.x4)
            .padding(.vertical, AOMSpace.x3)
        }
        .buttonStyle(AOMCardButtonStyle())
        .accessibilityLabel("\(readyCount) features are ready to turn on")
    }
}
