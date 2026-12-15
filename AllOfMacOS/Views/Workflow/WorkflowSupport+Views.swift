import AOMCore
import AppKit
import SwiftUI

/// Bounded visual payload. Never passed to SwiftUI until the presentation
/// policy has approved this notice in the current context.
struct HUDContent: Equatable {
    let title: String
    let detail: String?
    let icon: String?
    let kind: HUDFeedbackKind
    let value: Double?

    var symbol: String {
        if let icon, !icon.isEmpty { return icon }
        switch kind {
        case .failure: return "exclamationmark.triangle"
        case .permission: return "lock.shield"
        case .unsupported: return "nosign"
        case .busy, .progress: return "clock"
        case .completed: return "checkmark"
        case .gesture: return "hand.tap"
        case .volume: return "speaker.wave.2"
        case .brightness: return "sun.max"
        case .explicit: return "info.circle"
        }
    }

    var percentage: String? { value.map { $0.formatted(.percent.precision(.fractionLength(0))) } }

    var announcement: String {
        [title, detail, percentage].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

struct HUDFeedbackView: View {
    let content: HUDContent?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder
    var body: some View {
        if let content {
            let label = feedback(content).accessibilityHidden(true).allowsHitTesting(false)
            if reduceTransparency || contrast == .increased {
                let shape = RoundedRectangle(cornerRadius: AOMRadius.panel, style: .continuous)
                label.background(AOMColor.raised, in: shape)
                    .overlay(shape.strokeBorder(AOMColor.strongLine, lineWidth: 1))
                    .allowsHitTesting(false)
            } else {
                label.aomFloatingSurface(.hud)
            }
        }
    }

    private func feedback(_ content: HUDContent) -> some View {
        HStack(spacing: AOMSpace.x3) {
            Image(systemName: content.symbol)
                .font(AOMFont.section)
                .foregroundStyle(content.kind.isFailure ? AOMColor.dangerText : AOMColor.text)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: AOMSpace.x2) {
                    Text(content.title).font(AOMFont.body.weight(.semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                    if let percentage = content.percentage {
                        Text(percentage).font(AOMFont.caption.monospacedDigit()).lineLimit(1)
                    }
                }
                if let detail = content.detail, !detail.isEmpty {
                    Text(detail)
                        .font(AOMFont.caption)
                        .foregroundStyle(AOMColor.textSecondary)
                        .lineLimit(content.value == nil ? 2 : 1)
                }
                if let value = content.value {
                    GeometryReader { geometry in
                        Capsule().fill(AOMColor.text.opacity(0.13))
                            .overlay(alignment: .leading) {
                                Capsule().fill(AOMColor.accent).frame(width: geometry.size.width * CGFloat(value))
                            }
                    }
                    .frame(height: 4)
                }
            }
            .foregroundStyle(AOMColor.text)
        }
        .padding(.horizontal, AOMSpace.x3)
        .padding(.vertical, AOMSpace.x2)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct CheatSheetView: View {
    let triggers: [Trigger]
    let app: String
    let bundleID: String?
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            // Header bar
            HStack {
                HStack(spacing: 10) {
                    Image(systemName: "command.square.fill")
                        .aomText(AOMFont.pageTitle.weight(.regular), AOMColor.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("AOM Cheat Sheet")
                            .font(AOMFont.section)
                        Text("Scope: \(app)")
                            .help(bundleID ?? app)
                            .aomText(AOMFont.caption, AOMColor.textSecondary)
                    }
                }
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark.circle.fill")
                        .aomText(AOMFont.title.weight(.regular), AOMColor.textSecondary)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .help("Close (Esc)")
                .accessibilityLabel("Close")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(.ultraThinMaterial)

            Divider()

            // Triggers list
            if triggers.isEmpty {
                // 7.40: the shared empty state instead of a faded glyph and line.
                AOMEmptyState("No triggers for \(app)", systemImage: "hand.tap",
                              message: "Gestures and keys you set for this app show here.") {
                    Button("Open Automation") {
                        close()
                        AppDelegate.current?.appState?.selectedMainTab = .gestures
                        AppDelegate.current?.showMainWindow()
                    }
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(triggers) { trigger in
                            HStack(spacing: 12) {
                                // Trigger icon & name
                                HStack(spacing: 8) {
                                    Image(systemName: triggerIcon(for: trigger))
                                        .aomText(AOMFont.title.weight(.regular), AOMColor.accent)
                                        .frame(width: 20)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(trigger.input.displayName)
                                            .font(AOMFont.section)
                                        if trigger.input.category == .keyboard {
                                            Text(trigger.keyboardPhase.rawValue)
                                                .aomText(AOMFont.caption, AOMColor.textSecondary)
                                        } else if !trigger.modifierLabel.isEmpty {
                                            Text(trigger.modifierLabel)
                                                .aomText(AOMFont.caption, AOMColor.textSecondary)
                                        }
                                    }
                                }
                                .frame(width: 200, alignment: .leading)

                                Image(systemName: "arrow.right")
                                    .aomText(AOMFont.badge, AOMColor.textTertiary)
                                    .accessibilityHidden(true)

                                // Actions
                                HStack(spacing: 6) {
                                    ForEach(Array(trigger.actions.filter(\.isEnabled).enumerated()), id: \.offset) { idx, action in
                                        if idx > 0 {
                                            Image(systemName: "chevron.right")
                                                .aomText(AOMFont.badge, AOMColor.textSecondary)
                                        }
                                        Text(action.displayName)
                                            .font(AOMFont.caption.weight(.medium))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(
                                                RoundedRectangle(cornerRadius: AOMRadius.keycap, style: .continuous)
                                                    .fill(AOMColor.track)
                                            )
                                    }
                                }

                                Spacer()

                                // App badge
                                Text(trigger.appBundleID.map(AOMAppDisplayName.name) ?? "All Apps")
                                    .help(trigger.appBundleID ?? "All Apps")
                                    .aomText(AOMFont.caption.weight(.medium), AOMColor.textSecondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(AOMColor.track))
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.primary.opacity(0.04))
                            )
                        }
                    }
                    .padding(16)
                }.scrollIndicators(.aomQuiet)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial)
    }

    private func triggerIcon(for trigger: Trigger) -> String {
        trigger.input.category.iconName
    }
}
