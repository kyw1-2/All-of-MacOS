import AOMCore
import AppKit
import SwiftUI
import IOKit.ps

// 7.27: the SwiftUI views of WorkflowSupport.swift, moved out of Services/ so the
// service code holds no UI.

/// Apple-native translucent frosted glass HUD with vibrant typography and high background legibility.
struct BTTHUDView: View {
    let title: String
    let detail: String?
    var customIcon: String? = nil
    /// Several lines of plain detail instead of the one-line badge.
    var notice = false

    // Translucent glass backing plate: default 15% black keeps the background desktop/video visible
    @AppStorage("AOMHUDBackgroundOpacity") private var backgroundOpacity: Double = 0.06

    init(title: String, detail: String? = nil, customIcon: String? = nil, notice: Bool = false) {
        self.title = title
        self.detail = detail
        self.customIcon = customIcon
        self.notice = notice
    }

    private var iconName: String {
        if let customIcon, !customIcon.isEmpty { return customIcon }
        return Self.resolveIcon(title: title, detail: detail ?? "")
    }

    var body: some View {
        VStack(spacing: 10) {
            // Apple-style SF Symbol
            Image(systemName: iconName)
                .font(.system(size: notice ? 30 : 42, weight: .medium))
                .foregroundStyle(.white)
                .frame(height: notice ? 34 : 48)
                .shadow(color: .black.opacity(0.45), radius: 3, y: 1.5)

            // Primary gesture / title
            Text(title)
                .font(.system(.title3, design: .rounded).weight(.bold))
                .foregroundColor(.white)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .shadow(color: .black.opacity(0.60), radius: 2.5, y: 1)
                .padding(.horizontal, 10)

            // Detail: a notice's reason or instruction in full, else the action badge
            if let detail, !detail.isEmpty, notice {
                Text(detail)
                    .font(.system(.callout, design: .rounded).weight(.medium))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(6)
                    .fixedSize(horizontal: false, vertical: true)
                    .shadow(color: .black.opacity(0.55), radius: 2, y: 1)
                    .padding(.horizontal, 6)
            } else if let detail, !detail.isEmpty {
                HStack(spacing: 4) {
                    Text(detail)
                        .font(.system(.subheadline, design: .rounded).weight(.semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 3.5)
                .background(
                    Capsule()
                        .fill(Color.white.opacity(0.14))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.5))
                )
                .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.black.opacity(min(max(backgroundOpacity, 0.0), 0.25)))
                .overlay {
                    // Top specular highlight
                    LinearGradient(
                        colors: [Color.white.opacity(0.22), Color.clear],
                        startPoint: .top,
                        endPoint: .center
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .overlay {
                    // Apple native glass rim highlight
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.35),
                                    Color.white.opacity(0.12),
                                    Color.white.opacity(0.04)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.75
                        )
                }
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    static func resolveIcon(title: String, detail: String) -> String {
        let combined = "\(title) \(detail)".lowercased()

        // Volume / Mute
        if combined.contains("mute") || combined.contains("음소거") { return "speaker.slash.fill" }
        if combined.contains("volume") || combined.contains("음량") || combined.contains("소리") { return "speaker.wave.3.fill" }

        // Brightness
        if combined.contains("bright") || combined.contains("밝기") { return "sun.max.fill" }

        // Media controls
        if combined.contains("play") || combined.contains("pause") || combined.contains("재생") || combined.contains("일시정지") { return "playpause.fill" }
        if combined.contains("next track") || combined.contains("다음") { return "forward.fill" }
        if combined.contains("previous") || combined.contains("이전") { return "backward.fill" }

        // Window management & Snap
        if combined.contains("maximize") || combined.contains("최대화") { return "arrow.up.left.and.arrow.down.right" }
        if combined.contains("minimize") || combined.contains("최소화") { return "minus.rectangle.fill" }
        if combined.contains("snap") || combined.contains("스냅") || combined.contains("tile") || combined.contains("left half") || combined.contains("right half") { return "rectangle.split.2x1.fill" }
        if combined.contains("window") || combined.contains("창") { return "macwindow" }

        // Mission Control & Launchpad
        if combined.contains("mission") || combined.contains("control") || combined.contains("미션") || combined.contains("expose") { return "square.grid.3x3.fill" }
        if combined.contains("desktop") || combined.contains("바탕화면") || combined.contains("space") { return "display.2" }
        if combined.contains("launchpad") || combined.contains("런치패드") || combined.contains("app") { return "apps.ipad" }

        // Screenshot & Lock
        if combined.contains("screenshot") || combined.contains("스크린샷") || combined.contains("캡처") { return "camera.viewfinder" }
        if combined.contains("lock") || combined.contains("잠금") || combined.contains("sleep") || combined.contains("잠자기") { return "lock.fill" }

        // Clipboard
        if combined.contains("copy") || combined.contains("복사") { return "doc.on.doc.fill" }
        if combined.contains("paste") || combined.contains("붙여넣기") { return "doc.on.clipboard.fill" }

        // Directional Swipes
        if combined.contains("swipe") || combined.contains("스와이프") {
            if combined.contains("up") || combined.contains("위") { return "arrow.up" }
            if combined.contains("down") || combined.contains("아래") { return "arrow.down" }
            if combined.contains("left") || combined.contains("왼") { return "arrow.left" }
            if combined.contains("right") || combined.contains("오른") { return "arrow.right" }
            return "hand.draw.fill"
        }

        // Pinch / Zoom / Rotate
        if combined.contains("pinch") || combined.contains("핀치") || combined.contains("zoom") || combined.contains("확대") { return "arrow.up.left.and.down.right.magnifyingglass" }
        if combined.contains("rotate") || combined.contains("회전") { return "rotate.right.fill" }

        // Taps & Clicks
        if combined.contains("tiptap") || combined.contains("팁탭") { return "hand.point.up.left.fill" }
        if combined.contains("double") || combined.contains("더블") { return "hand.tap.fill" }
        if combined.contains("tap") || combined.contains("탭") || combined.contains("click") || combined.contains("클릭") { return "hand.tap.fill" }

        // Keyboard & Shortcuts
        if combined.contains("key") || combined.contains("shortcut") || combined.contains("단축키") || combined.contains("press") { return "command" }

        return "sparkles"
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
                        .font(.title2)
                        .foregroundStyle(AOMColor.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("AOM Cheat Sheet")
                            .font(AOMFont.section)
                        Text("Scope: \(app)")
                            .help(bundleID ?? app)
                            .font(AOMFont.caption)
                            .foregroundStyle(AOMColor.textSecondary)
                    }
                }
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(AOMColor.textSecondary)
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
                                        .font(.title3)
                                        .foregroundStyle(AOMColor.accent)
                                        .frame(width: 20)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(trigger.input.displayName)
                                            .font(AOMFont.section)
                                        if trigger.input.category == .keyboard {
                                            Text(trigger.keyboardPhase.rawValue)
                                                .font(AOMFont.caption)
                                                .foregroundStyle(AOMColor.textSecondary)
                                        } else if !trigger.modifierLabel.isEmpty {
                                            Text(trigger.modifierLabel)
                                                .font(AOMFont.caption)
                                                .foregroundStyle(AOMColor.textSecondary)
                                        }
                                    }
                                }
                                .frame(width: 200, alignment: .leading)

                                Image(systemName: "arrow.right")
                                    .font(AOMFont.badge)
                                    .foregroundStyle(AOMColor.textTertiary)
                                    .accessibilityHidden(true)

                                // Actions
                                HStack(spacing: 6) {
                                    ForEach(Array(trigger.actions.filter(\.isEnabled).enumerated()), id: \.offset) { idx, action in
                                        if idx > 0 {
                                            Image(systemName: "chevron.right")
                                                .font(AOMFont.badge)
                                                .foregroundStyle(AOMColor.textSecondary)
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
                                    .font(AOMFont.caption.weight(.medium))
                                    .foregroundStyle(AOMColor.textSecondary)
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

/// 7.4: the HUD as a black shape that grows out of the notch — the notch's
/// height is left empty, the line below it carries the icon and text.
struct NotchHUDView: View {
    let title: String
    let detail: String?
    let icon: String?
    let notchHeight: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: notchHeight)
            HStack(spacing: 8) {
                if let icon {
                    Image(systemName: icon).font(.body.weight(.semibold)).accessibilityHidden(true)
                }
                Text(title).font(.body.weight(.semibold)).lineLimit(1)
                if let detail {
                    Text(detail).font(.callout).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(UnevenRoundedRectangle(bottomLeadingRadius: 18, bottomTrailingRadius: 18).fill(.black))
        .accessibilityElement(children: .combine)
    }
}
