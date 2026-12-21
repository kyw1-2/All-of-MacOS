import AOMCore
import AppKit
import SwiftUI

/// 9.0-e (redesign spec, "Today"; Flighty's departure board, Things 3's
/// Today): the home. A 96 pt header — the greeting large in Expanded type,
/// the date, and on the right the context and how many modules are on —
/// then the day from 09 to 24 as a ribbon (hidden below 900 pt), then the
/// board: what comes next, one line each, the time large and the state in a
/// word. Six rows, then Show All. Then "Ready to turn on" and six tools.
/// At 980 × 600 the header and three rows show without scrolling.
struct AOMTodaySection: View {
    let width: CGFloat
    /// The engine's line ("Running", "Paused") and its preview receipt.
    let status: String
    let statusPreview: String
    let modulesOn: Int
    let openPage: (AOMMainTab) -> Void

    @ObservedObject private var source = AOMTodaySource.shared
    @ObservedObject private var context = AOMContextStore.shared
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var showsAll = false
    @State private var readyCount = 0
    @State private var clock = Date()

    var body: some View {
        let rows = source.board(now: clock)
        let shown = AOMTodayBoard.shown(rows, limit: showsAll ? rows.count : AOMTodayBoard.todayLimit)
        VStack(alignment: .leading, spacing: AOMSpace.x5) {
            header
            if AOMDayRibbon.shows(width: width) {
                AOMDayRibbonView(blocks: source.ribbon(now: clock), nowHour: source.nowHour(clock))
                    .frame(minHeight: AOMSize.dayRibbon - AOMSpace.x4, alignment: .top)
            }
            board(shown.rows, more: shown.more, total: rows.count)
            if readyCount > 0 { readyRow }
            chips
        }
        .onAppear {
            source.refresh(now: clock, force: true)
            readyCount = DormantFeature.all().count
        }
        .aomEvery(30, while: true) {
            clock = Date()
            source.refresh(now: clock)
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("today.board", ["rows": rows.count, "shown": shown.rows.count, "ribbon": AOMDayRibbon.shows(width: width),
                                           "context": context.state.current.rawValue])
#endif
    }

    // MARK: Header (96 pt)

    private var name: String? {
        if PresetManager.isUIPreview { return nil }
        let first = NSFullUserName().split(separator: " ").first.map(String.init) ?? ""
        return first.isEmpty ? nil : first
    }

    private var header: some View {
        HStack(alignment: .center, spacing: AOMSpace.x4) {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                Text(WorkspaceGreeting.greeting(at: clock) + (name.map { ", \($0)" } ?? ""))
                    .font(AOMFont.pageDisplay)
                    .foregroundStyle(AOMColor.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(clock.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                    .aomText(AOMFont.headline, AOMColor.textGuide)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: AOMSpace.x2)
            contextPill
        }
        .frame(minHeight: AOMSize.todayHeader, alignment: .center)
    }

    /// "● Build · 11 modules on" — the dot in the context's colour (the name
    /// says it too); with Increase Contrast the dot steps back.
    private var contextPill: some View {
        let kind = context.state.current
        return HStack(spacing: AOMSpace.x2) {
            if contrast != .increased {
                Circle().fill(AOMDayRibbonView.color(kind == .classwork ? .classwork : kind == .build ? .focus : .event))
                    .frame(width: AOMSize.islandDot, height: AOMSize.islandDot)
                    .accessibilityHidden(true)
            }
            Text("\(kind.title) · \(status == "Running" ? "\(modulesOn) modules on" : status)")
                .aomText(AOMFont.callout.weight(.medium), AOMColor.text)
                .lineLimit(1)
        }
        .padding(.horizontal, AOMSpace.x3)
        .frame(height: AOMSize.rowSingle)
        .background(Capsule().fill(AOMColor.group))
        .overlay(Capsule().strokeBorder(AOMColor.text.opacity(contrast == .increased ? 0.6 : 0.08)))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Context \(kind.title), AOM \(status), \(modulesOn) modules on")
#if DEBUG || AOM_INTERNAL_PREVIEWS
        // The 8.x snapshot receipt for the engine's state, now on the pill.
        .aomPreviewSection("workspace.status", ["state": statusPreview, "overview": true])
#endif
    }

    // MARK: Board

    private func board(_ rows: [AOMBoardItem], more: Int, total: Int) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            HStack {
                Text("Next").aomText(AOMFont.section, AOMColor.text)
                Spacer(minLength: 0)
                if more > 0 || showsAll, total > AOMTodayBoard.todayLimit {
                    Button(showsAll ? "Show Less" : "Show All (\(total))") { withAnimation(AOMMotion.inlineFold) { showsAll.toggle() } }
                        .buttonStyle(.borderless)
                }
            }
            if rows.isEmpty {
                empty
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, item in
                        AOMBoardRow(item: item, now: clock) { open(item) }
                        if index < rows.count - 1 { AOMDivider().padding(.leading, AOMSpace.x3) }
                    }
                }
                .padding(AOMSpace.x1)
                .background(RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous).fill(AOMColor.surface))
            }
        }
    }

    private var empty: some View {
        HStack(spacing: AOMSpace.x3) {
            Image(systemName: "sun.horizon").font(AOMFont.title).foregroundStyle(AOMColor.textGuide)
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text("Nothing planned today").aomText(AOMFont.headline, AOMColor.text)
                Text(PaletteSchedule.shared.access == .granted ? "Events, D-days and Focus rounds show here"
                     : "Calendar events show here once Meeting Alerts can read them")
                    .aomText(AOMFont.caption, AOMColor.textGuide)
            }
            Spacer(minLength: 0)
            Button("Start Focus") { FocusSession.shared.startPlan() }
                .buttonStyle(.borderedProminent)
        }
        .padding(AOMSpace.x4)
        .frame(minHeight: AOMSize.boardRow * 2)
        .background(RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous).fill(AOMColor.surface))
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

    // MARK: Ready to turn on, tools

    private var readyRow: some View {
        Button { openPage(.insights) } label: {
            HStack(spacing: AOMSpace.x2) {
                Image(systemName: "sparkles").foregroundStyle(AOMColor.accent)
                Text("Ready to turn on").aomText(AOMFont.headline, AOMColor.text)
                Text("· \(readyCount)").aomText(AOMFont.headline.monospacedDigit(), AOMColor.textGuide)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(AOMColor.textGuide)
            }
            .padding(.horizontal, AOMSpace.x4)
            .frame(minHeight: AOMSize.rowDetail)
            .background(RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous).fill(AOMColor.group))
            .contentShape(Rectangle())
        }
        .buttonStyle(AOMTodayPressStyle())
        .accessibilityLabel("Ready to turn on, \(readyCount) features")
    }

    private static let chipKinds: [WorkspaceQuickActionKind] = [.captureArea, .recordScreen, .copyText,
                                                                .clipboardHistory, .windowSwitcher, .dropShelf]

    private var chips: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            Text("Tools").aomText(AOMFont.section, AOMColor.text)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: AOMSize.todayChip), spacing: AOMSpace.x2)],
                      alignment: .leading, spacing: AOMSpace.x2) {
                ForEach(Self.chipKinds) { kind in
                    Button { kind.run() } label: {
                        HStack(spacing: AOMSpace.x2) {
                            Image(systemName: kind.symbol).frame(width: AOMIcon.sidebarGlyph)
                            Text(kind.title).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .font(AOMFont.body.weight(.medium))
                        .foregroundStyle(AOMColor.text)
                        .padding(.horizontal, AOMSpace.x3)
                        .frame(minHeight: AOMSize.rowDetail)
                        .background(RoundedRectangle(cornerRadius: AOMRadius.tile, style: .continuous).fill(AOMColor.group))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(AOMTodayPressStyle())
                    .help(kind.help + (kind.shortcut.map { " (\($0))" } ?? ""))
                }
            }
        }
    }
}

private struct AOMTodayPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? AOMMotion.pressScale : 1)
            .animation(reduceMotion ? nil : AOMMotion.hoverCurve, value: configuration.isPressed)
    }
}
