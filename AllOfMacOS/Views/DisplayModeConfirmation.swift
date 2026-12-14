import AOMCore
import AppKit
import SwiftUI

/// 7.61 (Oracle UI/UX spec F6, after BetterDisplay's 15-second revert): a
/// resolution, refresh rate or HiDPI change waits to be kept and goes back by
/// itself after 15 seconds. A mode the display can't show leaves it dark, and
/// no menu can be reached to undo it — but the countdown runs, and ⎋ reverts
/// at once, because the card takes the keys.
@MainActor
final class DisplayModeConfirmation {
    static let shared = DisplayModeConfirmation()
    static let seconds: TimeInterval = 15

    private struct Pending {
        let id: CGDirectDisplayID
        let uuid: String?
        let name: String
        let previous: DisplayModeOption
    }

    private var pending: Pending?
    private var panel: NSPanel?
    private var timer: Timer?
    private var screensObserver: NSObjectProtocol?

    /// Sets the mode and, when it changed, asks to keep it. False: not set.
    @discardableResult
    func apply(_ id: CGDirectDisplayID, pointWidth: Int, pointHeight: Int, refreshRate: Double?, hiDPI: Bool?) -> Bool {
        // A second change before the answer still returns to the first mode.
        let previous = pending?.id == id ? pending?.previous : DisplayControlService.currentMode(id)
        guard DisplayControlService.setMode(id, pointWidth: pointWidth, pointHeight: pointHeight,
                                            refreshRate: refreshRate, hiDPI: hiDPI) else { return false }
        if let previous, let now = DisplayControlService.currentMode(id), !now.matches(previous) {
            let name = DisplayControlService.displays().first { $0.displayID == id }?.name ?? "The display"
            ask(Pending(id: id, uuid: DisplayControlService.displayUUID(id), name: name, previous: previous))
        } else if pending?.id == id {
            close() // chosen back to the first mode: nothing is left to keep
        }
        return true
    }

    private func ask(_ change: Pending) {
        if let pending, pending.id != change.id { close() } // another display's change is kept
        pending = change
        timer?.invalidate()
        let timer = Timer(timeInterval: Self.seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.revert() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        let panel = self.panel ?? Self.makePanel()
        panel.contentView = NSHostingView(rootView: DisplayModeConfirmationView(
            name: change.name, previous: change.previous.label, deadline: Date().addingTimeInterval(Self.seconds),
            keep: { [weak self] in self?.close() }, revert: { [weak self] in self?.revert() }))
        self.panel = panel
        place()
        AOMHUDWindow.present(panel, makeKey: true)
        // The new mode moves and resizes the screen under the card.
        screensObserver = screensObserver ?? NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        }
        let spoken = "\(change.name) changed. It returns to \(change.previous.label) in 15 seconds unless you keep it."
        AccessibilityNotification.Announcement(spoken).post()
    }

    /// A third of the way down the changed display, where the eye already is.
    private func place() {
        guard let panel, let pending, let size = panel.contentView?.fittingSize else { return }
        let screen = NSScreen.screens.first { $0.displayID == pending.id } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        panel.setFrame(CGRect(x: visible.midX - size.width / 2, y: visible.maxY - visible.height / 3 - size.height / 2,
                              width: size.width, height: size.height), display: true)
    }

    private func revert() {
        guard let change = pending else { return close() }
        close()
        let previous = change.previous
        // After a reconnect the same ID can name another display.
        let back = DisplayControlService.displayUUID(change.id) == change.uuid
            && DisplayControlService.setMode(change.id, pointWidth: previous.pointWidth, pointHeight: previous.pointHeight,
                                             refreshRate: previous.refreshRate, hiDPI: previous.isHiDPI)
        GestureHUD.shared.show(title: back ? "Display Setting Reverted" : "Not Reverted",
                               detail: back ? "\(change.name) is back at \(previous.label)"
                                   : "Change \(change.name) in System Settings › Displays")
    }

    private func close() {
        timer?.invalidate()
        timer = nil
        pending = nil
        if let screensObserver { NotificationCenter.default.removeObserver(screensObserver) }
        screensObserver = nil
        if let panel { AOMHUDWindow.dismiss(panel) }
        panel = nil
    }

    private static func makePanel() -> NSPanel {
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

private struct DisplayModeConfirmationView: View {
    let name: String
    let previous: String
    let deadline: Date
    let keep: () -> Void
    let revert: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: AOMSpace.x3) {
            Image(systemName: "display")
                .font(.title2)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(AOMColor.textSecondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Keep This Display Setting?").font(AOMFont.section)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let left = max(0, Int(deadline.timeIntervalSince(context.date).rounded(.up)))
                    Text("\(name) returns to \(previous) in \(left) s")
                        .font(AOMFont.caption)
                        .foregroundStyle(AOMColor.textGuide)
                        .monospacedDigit()
                        .contentTransition(reduceMotion ? .opacity : .numericText(countsDown: true))
                        .aomAnimation(.quick, value: left)
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
            Spacer(minLength: 0)
            VStack(spacing: 4) {
                Button("Keep", action: keep).keyboardShortcut(.defaultAction)
                Button("Revert", action: revert).keyboardShortcut(.cancelAction)
            }
            .controlSize(.small)
        }
        .padding(AOMSpace.x3)
        .frame(width: 380)
        .aomFloatingGlass()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Keep this display setting?")
    }
}
