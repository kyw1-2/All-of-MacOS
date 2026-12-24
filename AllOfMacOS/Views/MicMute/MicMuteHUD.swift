import AOMCore
import AppKit
import SwiftUI

/// The microphone HUD (design-3.4.0 b.5, b.12 `AOMHUDContent`): a small
/// non-activating panel near the bottom of the screen with the pointer, the
/// state in words and glyph, gone after about 1.2 s. It never takes focus
/// and ignores the mouse, so it can't get in the way of a call.
@MainActor
final class MicMuteHUDPanel: MicMuteHUDPresenting {
    static let shared = MicMuteHUDPanel()

    private var panel: NSPanel?
    private var generation = UUID()

    func show(muted: Bool, title: String, detail: String?) {
        show(muted: muted, title: title, detail: detail, seconds: 1.2)
    }

    func show(muted: Bool, title: String, detail: String?, seconds: TimeInterval) {
        present(AOMHUDContent(symbol: muted ? "mic.slash.fill" : "mic.fill", title: title, detail: detail,
                              tone: muted ? .warning : .success),
                seconds: seconds)
    }

    func showFailure(title: String, detail: String) {
        present(AOMHUDContent(symbol: "exclamationmark.triangle.fill", title: title, detail: detail, tone: .danger),
                seconds: 2.6)
    }

    private func present(_ content: AOMHUDContent, seconds: TimeInterval) {
        guard NSApp != nil else { return }
        let host = NSHostingView(rootView: content.aomFloatingSurface(.hud, radius: AOMRadius.panel).fixedSize()
            .aomHUDShadow(radius: AOMRadius.panel))
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        let panel = self.panel ?? Self.makePanel()
        self.panel = panel
        host.frame = NSRect(origin: .zero, size: size)
        panel.setContentSize(size)
        panel.contentView = host
        let screen = NSScreen.underPointer
        if let frame = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.minY + frame.height * 0.14 - AOMHUDWindow.margin))
        }
        let token = UUID()
        generation = token
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.alphaValue = reduceMotion ? 1 : 0
        panel.orderFrontRegardless()
        if !reduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                panel.animator().alphaValue = 1
            }
        }
        NSAccessibility.post(element: host, notification: .announcementRequested,
                             userInfo: [.announcement: [content.title, content.detail].compactMap { $0 }.joined(separator: ", "),
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self, weak panel] in
            MainActor.assumeIsolated {
                guard let self, self.generation == token, let panel else { return }
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = reduceMotion ? 0.01 : 0.2
                    panel.animator().alphaValue = 0
                } completionHandler: {
                    MainActor.assumeIsolated {
                        guard self.generation == token else { return }
                        panel.orderOut(nil)
                        // 9.3.1: the next notice builds its view anew anyway;
                        // the last one stayed in memory until then.
                        self.panel = nil
                    }
                }
            }
        }
    }

    private static func makePanel() -> NSPanel {
        AOMHUDWindow.passivePanel(size: NSSize(width: 200, height: 120), level: .statusBar)
    }
}
