import AOMCore
import AppKit
import SwiftUI

/// 9.0: the home. The sky at this hour with the greeting, the next thing and
/// the day along its foot; anything that needs you right under it; then what
/// comes next beside a Focus clock and the Mac's state; then ways to start
/// something and what was made last. One hero, plain white cells under it,
/// each with one job. Customize Today hides any of them but the sky and what
/// needs you.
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

    var body: some View {
        let rows = source.board(now: clock)
        VStack(alignment: .leading, spacing: AOMSpace.x4) {
            AOMSkyCard(now: clock, greeting: greeting, status: hero.line, blocks: source.ribbon(now: clock),
                       nowHour: source.nowHour(clock), next: rows.first { $0.status != .past }, open: open)
#if DEBUG || AOM_INTERNAL_PREVIEWS
                // The snapshot receipt for the engine's state.
                .aomPreviewSection("workspace.status", ["state": hero.previewName, "overview": true])
#endif
            alerts
            middle(rows)
            actions
            if !recent.captures.isEmpty || !recent.clips.isEmpty { recent }
            ideas
            if readyCount > 0 { readyRow }
        }
        .onAppear {
            source.refresh(now: clock, force: true)
            readyCount = DormantFeature.all().count
        }
        // Pages stay alive behind the selected one: the clock, the sky and
        // the calendar are read only while Today is on screen.
        .aomOnPageVisibilityChange { visible in
            isVisible = visible
            if visible { clock = Date(); source.refresh(now: clock) }
        }
        .aomEvery(30, while: isVisible) {
            clock = Date()
            source.refresh(now: clock)
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("today.board", ["rows": rows.count, "shown": min(rows.count, showsAll ? rows.count : AOMTodayBoard.todayLimit),
                                           "columns": columns])
#endif
    }

    private var greeting: String {
        guard !PresetManager.isUIPreview else { return WorkspaceGreeting.greeting(at: clock) }
        let first = NSFullUserName().split(separator: " ").first.map(String.init) ?? ""
        return WorkspaceGreeting.greeting(at: clock) + (first.isEmpty ? "" : ", \(first)")
    }

    private var showsSide: Bool { layout.shows(.focus) || layout.shows(.thisMac) }
    /// Two columns only when both have something in them.
    private var columns: Int { layout.shows(.next) && showsSide && width >= AOMSize.todayTwoColumns ? 2 : 1 }

    @ViewBuilder private func middle(_ rows: [AOMBoardItem]) -> some View {
        if layout.shows(.next) || showsSide {
            let layoutKind = columns == 2 ? AnyLayout(HStackLayout(alignment: .top, spacing: AOMSpace.x4))
                                          : AnyLayout(VStackLayout(alignment: .leading, spacing: AOMSpace.x4))
            layoutKind {
                if layout.shows(.next) { board(rows) }
                if showsSide {
                    VStack(spacing: AOMSpace.x4) {
                        if layout.shows(.focus) { AOMTodayFocusCard { openPage(.focus) } }
                        if layout.shows(.thisMac) { AOMTodayMacCard { openPage(.tools) } }
                    }
                    .frame(width: columns == 2 ? AOMSize.todaySide : nil)
                }
            }
        }
    }

    // MARK: Up next

    private func board(_ rows: [AOMBoardItem]) -> some View {
        let shown = AOMTodayBoard.shown(rows, limit: showsAll ? rows.count : AOMTodayBoard.todayLimit)
        return AOMBentoCard("Up Next", fillsHeight: columns == 2, trailing: {
            if rows.count > AOMTodayBoard.todayLimit {
                Button(showsAll ? "Show Less" : "Show All (\(rows.count))") { withAnimation(AOMMotion.inlineFold) { showsAll.toggle() } }
                    .buttonStyle(.link)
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
