import AOMCore
import SwiftUI

// The command field leads, then direct destinations and live status.
// Keep the full Quick Actions list visible beside recent work, including
// its drag handles, pinned automations and shortcuts.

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
            Label(title, systemImage: symbol)
                .labelStyle(.titleAndIcon)
                .font(AOMFont.callout.weight(.medium))
                .foregroundStyle(AOMColor.text)
                .padding(.horizontal, AOMSpace.rowInset)
                .frame(minHeight: AOMSize.rowStandard)
                .fixedSize()
        }
        .buttonStyle(WorkspaceKeyButtonStyle())
    }
}

private struct WorkspaceKeyButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        WorkspaceKeyBody(configuration: configuration)
    }
}

private struct WorkspaceKeyBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovering = false

    private var fill: Color {
        configuration.isPressed ? AOMColor.groupPressed : (hovering && isEnabled ? AOMColor.groupHover : AOMColor.group)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AOMRadius.well + AOMSpace.x0_5, style: .continuous)
        configuration.label
            .background(fill, in: shape)
            .overlay {
                if contrast == .increased { shape.strokeBorder(AOMColor.strongLine, lineWidth: 1) }
            }
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.42)
            .onHover { inside in hovering = inside && isEnabled }
            .aomAnimation(.hover, value: hovering)
            .aomAnimation(.hover, value: configuration.isPressed)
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
