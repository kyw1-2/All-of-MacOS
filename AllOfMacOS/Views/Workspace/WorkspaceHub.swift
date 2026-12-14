import AOMCore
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
                    ZStack {
                        Circle().stroke(AOMColor.sunken, lineWidth: AOMSpace.x1)
                        Circle()
                            .trim(from: 0, to: WorkspaceHubLayout.activeFraction(on: on, total: total))
                            .stroke(AOMColor.success, style: StrokeStyle(lineWidth: AOMSpace.x1, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Text(on.formatted())
                            .monospacedDigit()
                            .font(AOMFont.headline)
                    }
                    .frame(width: AOMSpace.x8, height: AOMSpace.x8)
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                        HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x2) {
                            Text("Running").font(AOMFont.pageStatus)
                            Text("\(on)/\(total) modules")
                                .font(AOMFont.callout)
                                .monospacedDigit()
                                .foregroundStyle(AOMColor.textGuide)
                        }
                        Text("\(automations) automation\(automations == 1 ? "" : "s") enabled")
                            .font(AOMFont.callout)
                            .monospacedDigit()
                            .foregroundStyle(AOMColor.textGuide)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(state.sentence)
                    .accessibilityValue(detail)
                    Spacer(minLength: 0)
                    action.fixedSize()
                }
                .padding(.leading, AOMSpace.x2)
                .frame(minHeight: AOMSize.commandField)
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
        .aomAnimation(.standard, value: state)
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

// MARK: - Destination keys

struct WorkspaceDestinationKey: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: AOMSpace.x2) {
                Image(systemName: symbol)
                    .frame(width: AOMIcon.identityRow)
                    .accessibilityHidden(true)
                Text(title)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(AOMFont.callout.weight(.medium))
            .foregroundStyle(AOMColor.text)
            .padding(.horizontal, AOMSpace.x2)
            .padding(.vertical, AOMSpace.rowPadding)
            .frame(maxWidth: .infinity, minHeight: AOMSize.rowStandard, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(AOMRowButtonStyle())
        .accessibilityLabel("Open \(title)")
    }
}

// MARK: - Live rows

/// One session that runs (Keep Awake, a focus session, a muted mic) or
/// something waiting to resume (a paused clipboard or automations).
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
            ForEach(items) { item in
                AOMSettingRow(item.title, detail: item.detail, symbol: item.symbol, showsDivider: false) {
                    Button(item.button, action: item.run)
                        .accessibilityLabel("\(item.button): \(item.title)")
                        .buttonStyle(AOMSoftButtonStyle())
                }
            }
        }
        .aomCard(padding: 0)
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
                            .font(AOMFont.body)
                            .foregroundStyle(AOMColor.text)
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

// MARK: - Tool grid

extension WorkspaceHubLayout {
    /// Keep at least 420 points for the editor, clear control and Launcher.
    static func inlineStatusWidth(rail: CGFloat) -> CGFloat { 420 + rail + AOMSpace.x4 }

    static func activeFraction(on: Int, total: Int) -> CGFloat {
        guard total > 0 else { return 0 }
        return CGFloat(min(total, max(0, on))) / CGFloat(total)
    }

    static func visibleCommands(total: Int, columns: Int, expanded: Bool) -> Int {
        max(0, expanded ? total : min(total, max(1, columns)))
    }

    /// Keep space for a live verb, symbol and a multi-modifier shortcut.
    /// Four columns is a ceiling, not a preference to squeeze a fifth in.
    /// 7.56: typed steps — the closure over mixed Int and CGFloat sums took
    /// 3 s of the compiler's type checking on every build.
    static func commandColumns(width: CGFloat, count: Int) -> Int {
        let available: CGFloat = width - 2 * AOMSpace.x1
        let minimum: CGFloat = AOMSize.toolCardMin + AOMSpace.x5
        let gap: CGFloat = AOMSpace.x2
        var capacity = 1
        for columns in 2...4 {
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
