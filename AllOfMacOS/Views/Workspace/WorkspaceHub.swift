import AOMCore
import Foundation
import SwiftUI

// Commands are separate from destinations: one runs an action immediately,
// the other navigates. The live status precedes both.

// MARK: - Status line

/// Use the same state and actions as the menu bar and Workspace. Never
/// ellipsize the reason a shortcut stopped working to fit a single line.
struct WorkspaceStatusLine<Action: View>: View {
    let state: WorkspaceHeroState
    @ViewBuilder var action: Action

    var body: some View {
        AOMPageTimeline(every: 30) { context in
            let detail = state.detail(now: context.date)
            if case let .running(on, total, automations, _) = state {
                HStack(spacing: AOMSpace.x3) {
                    // 8.15 (Things' progress pie): the share of modules ready
                    // as a ring beside the count, which stays in words.
                    WorkspaceReadinessRing(fraction: WorkspaceHubLayout.activeFraction(on: on, total: total))
                    VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                        Text("\(on) of \(total) modules ready")
                            .aomText(AOMFont.headline.monospacedDigit(), AOMColor.text)
                        Text(WorkspaceHeroState.enabledLabel(automations))
                            .aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(state.sentence)
                    .accessibilityValue(detail)
                    Spacer(minLength: 0)
                    action.fixedSize()
                }
                .padding(.horizontal, AOMSpace.rowInset)
                .frame(minHeight: AOMSize.rowDetail)
                .accessibilityElement(children: .contain)
                .help(detail)
            } else {
                HStack(spacing: AOMSpace.x2) {
                    AOMHeroBand(identity: AOMMainTab.home.identity, active: state.tone != .neutral) {
                        VStack(alignment: .leading, spacing: AOMSpace.x1) {
                            status
                            description(detail)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    action.controlSize(.small).fixedSize()
                }
                .padding(.trailing, AOMSpace.rowInset)
            }
        }
        .aomAnimation(.standard, value: state.tone)
        .accessibilityElement(children: .contain)
    }

    private var status: some View {
        AOMStatusPill(state.sentence, tone: state.tone)
            .accessibilityAddTraits(.isHeader)
    }

    private func description(_ text: String) -> some View {
        Text(text).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
    }
}

/// The share of modules ready: a thin ring in the label's secondary ink on a
/// hairline track. The count beside it carries the meaning.
struct WorkspaceReadinessRing: View {
    let fraction: CGFloat
    static let lineWidth: CGFloat = 3

    var body: some View {
        ZStack {
            Circle().stroke(AOMColor.hairline, lineWidth: Self.lineWidth)
            Circle()
                .trim(from: 0, to: max(0, min(1, fraction)))
                .stroke(AOMColor.textSecondary, style: StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: AOMIcon.identityRow, height: AOMIcon.identityRow)
        .padding(Self.lineWidth / 2)
        .accessibilityHidden(true)
    }
}

// MARK: - Destination keys

enum WorkspaceEntryPolicy {
    @MainActor
    static func audioMixer(in app: AppState, defaults: UserDefaults = .standard) {
        defaults.set(false, forKey: "AOMAudioDevicesShown")
        app.selectedMainTab = .audio
    }

    /// A context menu may stay open while sync replaces its target. Never
    /// silently substitute another automation, even one that reused an ID.
    static func stillCurrent(_ reviewed: Trigger, in current: [Trigger]) -> Bool {
        var found = false
        for trigger in current where trigger.id == reviewed.id {
            guard !found, trigger == reviewed else { return false }
            found = true
        }
        return found
    }

    /// An empty or disabled layout needs a choice, not activation of a
    /// different starter set. A paused engine cannot make a zone active.
    enum TilingOffer: Equatable { case configure, enable }
    static func tilingOffer(engine: Bool, drag: Bool, swipe: Bool, zones: [CustomSnapZone]) -> TilingOffer? {
        guard engine, !drag, !swipe else { return nil }
        return zones.contains { $0.isEnabled && $0.isValid } ? .enable : .configure
    }

    static func needsFirstAutomation(hasTriggers: Bool, hasFired: Bool, hasRuns: Bool) -> Bool {
        !hasTriggers && !hasFired && !hasRuns
    }
}

struct WorkspaceDestinationKey: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: AOMSpace.x2) {
                Image(systemName: symbol)
                    .aomText(AOMFont.section, AOMColor.textGuide)
                    .frame(width: AOMIcon.identityRow)
                    .accessibilityHidden(true)
                Text(title)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: AOMSpace.x1)
                Image(systemName: "chevron.right")
                    .aomText(AOMFont.caption.weight(.medium), AOMColor.textGuide)
                    .accessibilityHidden(true)
            }
            .aomText(AOMFont.callout.weight(.medium), AOMColor.text)
            .padding(.horizontal, AOMSpace.rowInset)
            .padding(.vertical, AOMSpace.rowPadding)
            .frame(maxWidth: .infinity, minHeight: AOMSize.rowDetail, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(AOMRowButtonStyle())
        .accessibilityLabel("Open \(title)")
    }
}

// MARK: - Live rows

/// One session that runs (Keep Awake, a muted mic) or
/// something waiting to resume (a paused clipboard).
struct WorkspaceLiveItem: Identifiable {
    let id: String
    let symbol: String
    let title: String
    let detail: String
    let button: String
    let run: () -> Void
}

/// Use the same 38 pt row, glyph alignment and wrapping as Settings. Keep
/// the actual end/resume action a separate, explicitly named button.
struct WorkspaceLiveRows: View {
    let items: [WorkspaceLiveItem]

    var body: some View {
        VStack(spacing: 0) {
            AOMDivider()
            ForEach(items) { item in
                AOMSettingRow(item.title, detail: item.detail, symbol: item.symbol, showsDivider: item.id != items.first?.id) {
                    Button(item.button, action: item.run)
                        .accessibilityLabel("\(item.button): \(item.title)")
                        .buttonStyle(AOMSoftButtonStyle())
                }
            }
        }
    }
}

// MARK: - Utilities

/// A destination one click away: a monochrome symbol and a name, no
/// sentence under it — the tooltip says what it opens.
struct WorkspaceLink: Identifiable {
    let id: String
    let title: String
    let detail: String
    let symbol: String
    let action: () -> Void
}

/// The utilities as quiet links in columns (Finder's Go menu as a grid):
/// a single hover target per link and the destination in its tooltip.
struct WorkspaceLinkGrid: View {
    let links: [WorkspaceLink]
    let columns: Int

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AOMSpace.x1), count: max(1, columns)),
                  alignment: .leading, spacing: 0) {
            ForEach(links) { link in
                Button(action: link.action) {
                    HStack(spacing: AOMSpace.x2 + AOMSpace.x0_5) {
                        Image(systemName: link.symbol)
                            .font(AOMFont.body)
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(AOMColor.textSecondary)
                            .frame(width: AOMIcon.identityRow)
                            .accessibilityHidden(true)
                        Text(link.title)
                            .aomText(AOMFont.body, AOMColor.text)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: AOMSpace.x1)
                    }
                    .padding(.horizontal, AOMSpace.rowInset)
                    .frame(minHeight: AOMSize.rowStandard)
                    .contentShape(Rectangle())
                }
                .buttonStyle(AOMRowButtonStyle())
                .help(link.detail)
                .accessibilityHint(link.detail)
            }
        }
    }
}

// MARK: - Start

/// Compact Start is a list of four. The full-width alternative shows whole
/// rows. Pins and built-ins share one budget, without moving hidden actions.
struct WorkspaceStartPlan {
    let columns: Int
    let total: Int
    let canExpand: Bool
    let visiblePins: Int
    let visibleActions: Int

    init(pinCount: Int, actionCount: Int, width: CGFloat, expanded: Bool) {
        total = pinCount + actionCount
        columns = WorkspaceHubLayout.commandColumns(width: width, count: total)
        let limit = columns == 3 ? 6 : 4
        canExpand = total > limit
        let visible = expanded ? total : min(total, limit)
        visiblePins = min(pinCount, visible)
        visibleActions = visible - visiblePins
    }
}

// MARK: - Tool grid

extension WorkspaceHubLayout {
    /// Keep at least 420 points for the editor, clear control and Launcher.
    static func inlineStatusWidth(rail: CGFloat) -> CGFloat { 420 + rail + AOMSpace.sectionGap }

    static func activeFraction(on: Int, total: Int) -> CGFloat {
        guard total > 0 else { return 0 }
        return CGFloat(min(total, max(0, on))) / CGFloat(total)
    }

    /// Keep space for a live verb, symbol and a multi-modifier shortcut.
    /// Three columns at most in All Tools, one in the Workbench rail.
    /// 7.56: typed steps — the closure over mixed Int and CGFloat sums took
    /// 3 s of the compiler's type checking on every build.
    static func commandColumns(width: CGFloat, count: Int) -> Int {
        let available: CGFloat = width - 2 * AOMSpace.x1
        let minimum: CGFloat = AOMSize.toolCardMin + AOMSpace.x5
        let gap: CGFloat = AOMSpace.x2
        var capacity = 1
        for columns in 2...3 {
            let n = CGFloat(columns)
            if n * minimum + (n - 1) * gap <= available { capacity = columns }
        }
        return max(1, min(capacity, count))
    }

    /// Use a short row when only one item fits. Balance four visible
    /// modules as 2 + 2 instead of leaving a single card on its own.
    static func toolColumns(width: CGFloat, count: Int, singleColumn: Bool) -> Int {
        guard !singleColumn, count > 1, width >= 2 * AOMSize.toolCardMin + AOMSpace.tileGap else { return 1 }
        if count >= 3 && count != 4 && width >= 3 * AOMSize.toolCardMin + 2 * AOMSpace.tileGap { return 3 }
        return 2
    }
}

/// Only Workspace's multi-column grid opts in. A saved Single Column for
/// Tools keeps the compact rows and the same controls.
private struct WorkspaceCardLayoutKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var workspaceCardLayout: Bool {
        get { self[WorkspaceCardLayoutKey.self] }
        set { self[WorkspaceCardLayoutKey.self] = newValue }
    }
}
