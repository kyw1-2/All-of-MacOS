import AOMCore
import AppKit
import SwiftUI

/// 9.0: the home. The sky at this hour with the greeting, the next thing and
/// the day along its foot; then what comes next beside a Focus clock and the
/// Mac's state; then what was captured and copied last; then six ways to
/// start something. One hero, plain white cells under it, each with one job.
///
/// Second pass: the first drew a bold Expanded greeting, a grey ribbon and a
/// table of "Planned" pills over grey boxes, and looked like a wireframe.
struct AOMTodaySection: View {
    let width: CGFloat
    /// The engine's line ("Running", "Paused") and its preview receipt.
    let status: String
    let statusPreview: String
    let modulesOn: Int
    let recent: AOMTodayRecentCard
    let openPage: (AOMMainTab) -> Void

    @ObservedObject private var source = AOMTodaySource.shared
    @State private var showsAll = false
    @State private var readyCount = 0
    @State private var clock = Date()
    @State private var isVisible = false

    var body: some View {
        let rows = source.board(now: clock)
        VStack(alignment: .leading, spacing: AOMSpace.x4) {
            AOMSkyCard(now: clock, greeting: greeting, status: statusLine, blocks: source.ribbon(now: clock),
                       nowHour: source.nowHour(clock), next: rows.first { $0.status != .past }, open: open)
#if DEBUG || AOM_INTERNAL_PREVIEWS
                // The snapshot receipt for the engine's state.
                .aomPreviewSection("workspace.status", ["state": statusPreview, "overview": true])
#endif
            let columns = width >= AOMSize.todayTwoColumns
                ? AnyLayout(HStackLayout(alignment: .top, spacing: AOMSpace.x4))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: AOMSpace.x4))
            columns {
                board(rows)
                VStack(spacing: AOMSpace.x4) {
                    AOMTodayFocusCard { openPage(.focus) }
                    AOMTodayMacCard { openPage(.tools) }
                }
                .frame(width: width >= AOMSize.todayTwoColumns ? AOMSize.todaySide : nil)
            }
            AOMTodayActions()
            if !recent.captures.isEmpty || !recent.clips.isEmpty { recent }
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
                                           "columns": width >= AOMSize.todayTwoColumns ? 2 : 1])
#endif
    }

    private var greeting: String {
        guard !PresetManager.isUIPreview else { return WorkspaceGreeting.greeting(at: clock) }
        let first = NSFullUserName().split(separator: " ").first.map(String.init) ?? ""
        return WorkspaceGreeting.greeting(at: clock) + (first.isEmpty ? "" : ", \(first)")
    }

    private var statusLine: String {
        status == "Running" ? "\(modulesOn) module\(modulesOn == 1 ? "" : "s") on" : status
    }

    // MARK: Up next

    private func board(_ rows: [AOMBoardItem]) -> some View {
        let shown = AOMTodayBoard.shown(rows, limit: showsAll ? rows.count : AOMTodayBoard.todayLimit)
        return AOMBentoCard("Up Next", fillsHeight: width >= AOMSize.todayTwoColumns, trailing: {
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
