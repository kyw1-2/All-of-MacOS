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
            HStack(spacing: AOMSpace.x2) {
                AOMHeroBand(identity: AOMMainTab.home.identity, active: state.tone != .neutral) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: AOMSpace.x2) {
                            status
                            description(detail)
                        }
                        .fixedSize()
                        VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                            status
                            description(detail)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                action.controlSize(.small).fixedSize()
            }
            .padding(.trailing, AOMSpace.rowInset)
        }
        .aomAnimation(.standard, value: state)
        .accessibilityElement(children: .contain)
    }

    private var status: some View {
        HStack(spacing: AOMSpace.x1) {
            Circle().fill(state.tone.color)
                .frame(width: AOMIcon.dot, height: AOMIcon.dot)
                .accessibilityHidden(true)
            Text(state.sentence)
                .font(AOMFont.headline)
                .foregroundStyle(AOMColor.text)
                .accessibilityAddTraits(.isHeader)
        }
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
                    .frame(width: AOMIcon.row)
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
    let tint: Color
    let title: String
    let detail: String
    let button: String
    let run: () -> Void
}

/// Live rows in one soft group: the symbol in its tool's hue, the name and
/// its state on one line, and the one button that ends or resumes it.
struct WorkspaceLiveRows: View {
    let items: [WorkspaceLiveItem]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                HStack(spacing: AOMSpace.x3) {
                    Image(systemName: item.symbol)
                        .font(AOMFont.body)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(item.tint)
                        .frame(width: AOMIcon.identityRow)
                        .accessibilityHidden(true)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: AOMSpace.x2) {
                            Text(item.title).font(AOMFont.headline).foregroundStyle(AOMColor.text).fixedSize()
                            Text(item.detail).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                                .lineLimit(1).fixedSize()
                        }
                        VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                            Text(item.title).font(AOMFont.headline).foregroundStyle(AOMColor.text).lineLimit(1)
                            Text(item.detail).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide).lineLimit(2)
                        }
                    }
                    Spacer(minLength: AOMSpace.x2)
                    Button(item.button, action: item.run)
                        .accessibilityLabel("\(item.button): \(item.title)")
                        .buttonStyle(AOMSoftButtonStyle())
                        .controlSize(.small)
                        .fixedSize()
                }
                .padding(.horizontal, AOMSpace.rowInset + AOMSpace.x0_5)
                .padding(.vertical, AOMSpace.x1)
                .frame(minHeight: AOMSize.rowDetail)
                .overlay(alignment: .top) {
                    if index > 0 { AOMRowDivider(inset: AOMSpace.rowSymbolInset) }
                }
                .accessibilityElement(children: .contain)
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
    /// Keep space for a live verb, symbol and a multi-modifier shortcut.
    /// Four columns is a ceiling, not a preference to squeeze a fifth in.
    static func commandColumns(width: CGFloat, count: Int) -> Int {
        let available = width - 2 * AOMSpace.x1
        let minimum = AOMSize.toolCardMin + AOMSpace.x5
        let capacity = (1...4).last { columns in
            CGFloat(columns) * minimum + CGFloat(columns - 1) * AOMSpace.x2 <= available
        } ?? 1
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
