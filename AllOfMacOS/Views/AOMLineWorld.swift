import AOMCore
import AppKit
import SwiftUI

// 7.39 (Oracle design report, AOM 7.21 상용앱 역공학 §5.3): colour is one
// meaning. A tool's colour lives in its sidebar mark (and Workspace's hero),
// never as a band, rail or stations across the page; 7.34's "Line colours"
// decoration is retired. What stays here: Workspace's launcher field, the
// instrument plate (now a surface like any card) and the automation flow line.

// MARK: - Workspace: the launcher field

/// 7.34 (Raycast, Linear): Workspace opens on the launcher, a full-width
/// field that runs commands, finds clips and opens tools.
struct AOMLauncherField: View {
    @AppStorage(AOMLauncherShortcut.defaultsKey) private var shortcut = AOMLauncherShortcut.optionSpace

    var body: some View {
        // 7.48 (Spotlight, Raycast): the page's one large element — an object
        // on the canvas, a step above it with a hairline and a soft shadow
        // that lifts under the pointer, the launcher's keys at its end.
        let shape = RoundedRectangle(cornerRadius: AOMRadius.panel, style: .continuous)
        Button {
            AOMLauncherController.shared.show()
        } label: {
            HStack(spacing: AOMSpace.x3) {
                Image(systemName: "magnifyingglass")
                    .font(AOMFont.command)
                    .foregroundStyle(AOMColor.textSecondary)
                    .accessibilityHidden(true)
                Text("Search or run anything")
                    .font(AOMFont.command)
                    .foregroundStyle(AOMColor.textGuide)
                    .lineLimit(1)
                Spacer(minLength: AOMSpace.x2)
                if AOMLauncherShortcut.isRegistered {
                    AOMKeycap(text: shortcut.displayString, prominent: true)
                }
            }
            .padding(.leading, AOMSpace.x5)
            .padding(.trailing, AOMSpace.x4)
            .frame(height: AOMSize.commandField)
            .frame(maxWidth: .infinity)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .aomObjectCard(radius: AOMRadius.panel)
        .help("Open the launcher")
        .accessibilityLabel("Open the launcher")
        .accessibilityHint(AOMLauncherShortcut.isRegistered ? "Shortcut \(shortcut.displayString)" : "")
    }
}

// MARK: - Instrument pages: the display plate

/// 7.34 (Braun's display, Audio Hijack's meters): an instrument page opens
/// on a dark plate that reads its live state at a glance. The plate keeps
/// its dark ground in both appearances, like the display of a device.
struct AOMDisplayPlate<Content: View>: View {
    /// One line (a master strip) instead of stacked figures.
    var compact = false
    let content: Content

    init(compact: Bool = false, @ViewBuilder content: () -> Content) {
        self.compact = compact
        self.content = content()
    }

    var body: some View {
        // 7.39: a card surface in both appearances (the black plate read as a
        // foreign object on the light canvas).
        HStack(alignment: compact ? .center : .bottom, spacing: AOMSpace.x5) { content }
            .padding(.horizontal, compact ? AOMSpace.x4 : AOMSpace.x5)
            .padding(.vertical, compact ? AOMSpace.x2 + AOMSpace.x0_5 : AOMSpace.x4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .aomCard(padding: 0)
            .accessibilityElement(children: .contain)
    }
}

/// One reading on a master strip: the label, then its value, on one line.
struct AOMPlateReading: View {
    let label: String
    let value: String
    var live: Color?
    var emphasized = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x1 + AOMSpace.x0_5) {
            if let live {
                Circle().fill(live).frame(width: AOMIcon.dot, height: AOMIcon.dot)
                    .accessibilityHidden(true)
            }
            Text(label)
                .font(AOMFont.caption)
                .foregroundStyle(AOMColor.textSecondary)
            Text(value)
                .font(emphasized ? AOMFont.headline : AOMFont.metric)
                .foregroundStyle(AOMColor.text)
                .lineLimit(1)
                .truncationMode(.middle)
                .contentTransition(.numericText())
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Automation: a row as a flow

/// 7.34 (Shortcuts, BetterTouchTool): an automation row reads as its flow,
/// the input that starts it, an arrow, and what it runs, then where and when.
struct AutomationFlowLine: View {
    let input: String?
    let action: String
    let meta: String?
    let enabled: Bool

    var body: some View {
        HStack(spacing: AOMSpace.x1) {
            if let input {
                chip(input, fill: AOMModule.automation.hue.opacity(enabled ? 0.16 : 0.08))
                Image(systemName: "arrow.right")
                    .font(AOMFont.badge)
                    .foregroundStyle(AOMColor.textSecondary)
                    .accessibilityHidden(true)
            }
            chip(action, fill: AOMColor.track)
            if let meta, !meta.isEmpty {
                Text(meta)
                    .font(AOMFont.caption)
                    .foregroundStyle(AOMColor.textSecondary)
                    .lineLimit(1)
                    .layoutPriority(-1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([input.map { "\($0), then" }, action, meta].compactMap { $0 }.joined(separator: " "))
    }

    private func chip(_ text: String, fill: Color) -> some View {
        Text(text)
            .font(AOMFont.caption.weight(.medium))
            .foregroundStyle(enabled ? AOMColor.text : AOMColor.textSecondary)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, AOMSpace.x1 + AOMSpace.x0_5)
            .frame(height: AOMIcon.row + AOMSpace.x0_5)
            .background(fill, in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
    }
}
