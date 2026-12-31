import AOMCore
import AppKit
import SwiftUI

/// 9.3 (U5): a setting that could leave the Mac hard to use waits to be kept,
/// as a display mode has since 7.61: without an answer it goes back by itself.
@MainActor
final class AOMKeepOrRevert {
    static let shared = AOMKeepOrRevert()
    static let seconds: TimeInterval = 15

    private var panel: NSPanel?
    private var timer: Timer?
    private var back: (@MainActor () -> Void)?
    /// Whose question it is.
    private var owner = ""

    /// - line: what happens in so many seconds, "The fans return to Auto in 12 s".
    /// - revert: not called when `withdraw` or another question comes before the
    ///   answer. Who asks again keeps what to go back to.
    /// 9.6.2: a question of another owner goes back first. It was forgotten, and
    /// fans by hand stayed without a yes once the screen was asked about.
    func ask(_ title: String, owner: String, symbol: String, line: @escaping (Int) -> String, kept: @escaping @MainActor () -> Void = {},
             revert: @escaping @MainActor () -> Void) {
        if back != nil, owner != self.owner { goBack() } else { close() }
        self.owner = owner
        back = revert
        let timer = Timer(timeInterval: Self.seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.goBack() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        let panel = Self.makePanel()
        panel.contentView = NSHostingView(rootView: AOMKeepCard(
            title: title, symbol: symbol, line: line, deadline: Date().addingTimeInterval(Self.seconds),
            keep: { [weak self] in self?.close(); kept() }, revert: { [weak self] in self?.goBack() }))
        self.panel = panel
        Self.place(panel, on: NSScreen.main)
        AOMHUDWindow.present(panel, makeKey: true)
        AccessibilityNotification.Announcement("\(title) \(line(Int(Self.seconds)))").post()
    }

    /// The question is settled some other way.
    func withdraw(owner: String) { if owner == self.owner { close() } }

    private func goBack() {
        let back = back
        close()
        back?()
    }

    private func close() {
        timer?.invalidate()
        (timer, back) = (nil, nil)
        if let panel { AOMHUDWindow.dismiss(panel) }
        panel = nil
    }

    /// A third of the way down the screen, where the eye already is.
    static func place(_ panel: NSPanel, on screen: NSScreen?) {
        guard let size = panel.contentView?.fittingSize else { return }
        let visible = screen?.visibleFrame ?? .zero
        panel.setFrame(CGRect(x: visible.midX - size.width / 2, y: visible.maxY - visible.height / 3 - size.height / 2,
                              width: size.width, height: size.height), display: true)
    }

    static func makePanel() -> NSPanel {
        let panel = KeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        AOMHUDWindow.configure(panel)
        panel.level = .modalPanel
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return panel
    }

    /// A borderless panel isn't key by default, which would leave ↩ and ⎋ dead.
    private final class KeyPanel: NSPanel {
        override var canBecomeKey: Bool { true }
    }
}

struct AOMKeepCard: View {
    let title: String
    let symbol: String
    let line: (Int) -> String
    let deadline: Date
    let keep: () -> Void
    let revert: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: AOMSpace.x3) {
            Image(systemName: symbol)
                .font(AOMFont.pageTitle.weight(.regular))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(AOMColor.textSecondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(AOMFont.section)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let left = max(0, Int(deadline.timeIntervalSince(context.date).rounded(.up)))
                    Text(line(left))
                        .aomText(AOMFont.caption, AOMColor.textGuide)
                        .monospacedDigit()
                        .contentTransition(reduceMotion ? .opacity : .numericText(countsDown: true))
                        .aomAnimation(.quick, value: left)
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
            Spacer(minLength: 0)
            VStack(spacing: 4) {
                Button("Keep", action: keep).aomPrimaryButton().keyboardShortcut(.defaultAction)
                Button("Revert", action: revert).keyboardShortcut(.cancelAction)
            }
            .controlSize(.small)
        }
        .aomButtonDefaults()
        .padding(AOMSpace.x3)
        .frame(width: 380)
        .aomFloatingGlass()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}
