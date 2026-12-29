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
    static let seconds = AOMKeepOrRevert.seconds

    private struct Pending {
        let id: CGDirectDisplayID
        let uuid: String?
        let name: String
        let previous: DisplayModeOption
    }

    /// 7.65.1: one change per display, oldest first. A second display's
    /// change used to keep the first one's without asking; now one card asks
    /// for every display, and the countdown takes them all back.
    private var pending: [Pending] = []
    private var panel: NSPanel?
    private var timer: Timer?
    private var screensObserver: NSObjectProtocol?
    private var quitObserver: NSObjectProtocol?

    /// Sets the mode and, when it changed, asks to keep it. False: not set.
    @discardableResult
    func apply(_ id: CGDirectDisplayID, pointWidth: Int, pointHeight: Int, refreshRate: Double?, hiDPI: Bool?) -> Bool {
        // A second change before the answer still returns to the first mode.
        let earlier = pending.first { $0.id == id }
        let previous = DisplayControlService.revertMode(monitor: DisplayControlService.displayUUID(id), pendingMonitor: earlier?.uuid,
                                                        original: earlier?.previous, current: DisplayControlService.currentMode(id))
        guard DisplayControlService.setMode(id, pointWidth: pointWidth, pointHeight: pointHeight,
                                            refreshRate: refreshRate, hiDPI: hiDPI) else { return false }
        pending.removeAll { $0.id == id }
        // A mode that can't be read back counts as changed: the way back stays.
        if let previous, DisplayControlService.currentMode(id)?.matches(previous) != true {
            let name = DisplayControlService.displays().first { $0.displayID == id }?.name ?? "The display"
            pending.append(Pending(id: id, uuid: DisplayControlService.displayUUID(id), name: name, previous: previous))
            ask()
        } else if earlier != nil {
            // Chosen back to the first mode: nothing is left to keep there.
            if pending.isEmpty { close() } else { ask() }
        }
        return true
    }

    private func ask() {
        guard let latest = pending.last else { return close() }
        timer?.invalidate()
        let timer = Timer(timeInterval: Self.seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.revert() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        let single = pending.count == 1
        let name = single ? latest.name : "\(pending.count) displays"
        let previous = single ? latest.previous.label : "their previous settings"
        let panel = self.panel ?? AOMKeepOrRevert.makePanel()
        panel.contentView = NSHostingView(rootView: AOMKeepCard(
            title: single ? "Keep This Display Setting?" : "Keep These Display Settings?", symbol: "display",
            line: { "\(name) \(single ? "returns" : "return") to \(previous) in \($0) s" },
            deadline: Date().addingTimeInterval(Self.seconds),
            keep: { [weak self] in self?.close() }, revert: { [weak self] in self?.revert() }))
        self.panel = panel
        place()
        AOMHUDWindow.present(panel, makeKey: true)
        // The new mode moves and resizes the screen under the card.
        screensObserver = screensObserver ?? NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        }
        // 9.3.1: a mode nobody kept goes back when AOM quits before the count
        // ends; it was set for good.
        quitObserver = quitObserver ?? NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.revert() }
        }
        let spoken = single
            ? "\(name) changed. It returns to \(previous) in 15 seconds unless you keep it."
            : "\(name) changed. They return to \(previous) in 15 seconds unless you keep them."
        AccessibilityNotification.Announcement(spoken).post()
    }

    /// A third of the way down the changed display, where the eye already is.
    private func place() {
        guard let panel, let latest = pending.last else { return }
        AOMKeepOrRevert.place(panel, on: NSScreen.screens.first { $0.displayID == latest.id } ?? NSScreen.main)
    }

    private func revert() {
        let changes = pending
        close()
        guard let first = changes.first else { return }
        var failed: [String] = []
        for change in changes.reversed() {
            let previous = change.previous
            // After a reconnect the same ID can name another display.
            let back = DisplayControlService.displayUUID(change.id) == change.uuid
                && DisplayControlService.setMode(change.id, pointWidth: previous.pointWidth, pointHeight: previous.pointHeight,
                                                 refreshRate: previous.refreshRate, hiDPI: previous.isHiDPI, returning: true)
            if !back { failed.append(change.name) }
        }
        if !failed.isEmpty {
            GestureHUD.shared.show(title: "Not Reverted",
                                   detail: "Change \(failed.joined(separator: ", ")) in System Settings › Displays")
        } else if changes.count == 1 {
            GestureHUD.shared.show(title: "Display Setting Reverted", detail: "\(first.name) is back at \(first.previous.label)")
        } else {
            GestureHUD.shared.show(title: "Display Settings Reverted", detail: "\(changes.count) displays are back where they were")
        }
    }

    private func close() {
        timer?.invalidate()
        timer = nil
        pending = []
        if let screensObserver { NotificationCenter.default.removeObserver(screensObserver) }
        screensObserver = nil
        if let quitObserver { NotificationCenter.default.removeObserver(quitObserver) }
        quitObserver = nil
        if let panel { AOMHUDWindow.dismiss(panel) }
        panel = nil
    }
}
