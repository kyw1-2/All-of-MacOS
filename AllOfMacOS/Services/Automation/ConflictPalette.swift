import AOMCore
import AppKit
import SwiftUI

/// 7.25 (DeepSeek 2026-11-28 §5.4, Keyboard Maestro's conflict palette):
/// when one shortcut starts two or more automations, AOM asks which one
/// instead of running them all. 1–9 picks, A runs all, Esc cancels.
/// Settings › Automation can turn it off (then all run, as before 7.25).
enum ConflictPaletteSettings {
    static let key = "AOMShortcutConflictPalette"
    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    /// Pure: whether a press with these immediate matches asks first.
    static func shouldAsk(matchCount: Int, enabled: Bool = isEnabled) -> Bool { enabled && matchCount >= 2 }

    /// Pure: what a typed key does in the palette. nil: ignored.
    enum Choice: Equatable { case one(Int), all, cancel }
    static func choice(for characters: String, keyCode: UInt16, count: Int) -> Choice? {
        if keyCode == 53 { return .cancel }
        if characters.lowercased() == "a" { return .all }
        // 7.61 (line audit W13): 1...min(count, 9) trapped on an empty list (a key during the fade-out).
        if let digit = Int(characters), (1...9).contains(digit), digit <= count { return .one(digit - 1) }
        return nil
    }
}

private final class ConflictPalettePanel: NSPanel {
    var onKey: ((NSEvent) -> Bool)?
    override var canBecomeKey: Bool { true }
    override func keyDown(with event: NSEvent) {
        if onKey?(event) != true { super.keyDown(with: event) }
    }
}

@MainActor
final class ConflictPalette {
    static let shared = ConflictPalette()
    private var panel: ConflictPalettePanel?
    private var pick: (([Trigger]) -> Void)?
    private var triggers: [Trigger] = []
    private var timeout: DispatchWorkItem?
    private var previousApp: NSRunningApplication?

    func present(_ triggers: [Trigger], shortcut: String, pick: @escaping ([Trigger]) -> Void) {
        // With a palette already up AOM may be in front: keep the app the
        // user was working in, never AOM itself (7.25 review).
        let front = NSWorkspace.shared.frontmostApplication
        let workingApp = front?.bundleIdentifier == Bundle.main.bundleIdentifier ? previousApp : front
        close(run: [], restoreFocus: false)
        self.triggers = triggers
        self.pick = pick
        previousApp = workingApp
        let panel = self.panel ?? {
            let panel = ConflictPalettePanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 200),
                                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            AOMHUDWindow.configure(panel)
            panel.level = .popUpMenu
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            return panel
        }()
        self.panel = panel
        panel.onKey = { [weak self] event in
            guard let self, self.pick != nil else { return false }
            switch ConflictPaletteSettings.choice(for: event.charactersIgnoringModifiers ?? "", keyCode: event.keyCode,
                                                  count: self.triggers.count) {
            case .one(let index): self.close(run: [self.triggers[index]])
            case .all: self.close(run: self.triggers)
            case .cancel: self.close(run: [])
            case nil: return false
            }
            return true
        }
        // 7.61 (line audit W17): a click lands only on the list it was shown
        // for — not one that closed (it read an empty list) or replaced it.
        let view = ConflictPaletteView(shortcut: shortcut, names: triggers.map(Self.name),
                                       choose: { [weak self] index in
                                           guard let self, self.pick != nil, self.triggers.map(\.id) == triggers.map(\.id) else { return }
                                           self.close(run: index.map { [triggers[$0]] } ?? triggers)
                                       })
        let host = NSHostingView(rootView: view)
        panel.contentView = host
        let size = host.fittingSize
        panel.setContentSize(size)
        let screen = NSScreen.underPointer
        if let frame = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2 + frame.height * 0.12))
        }
        AOMHUDWindow.present(panel, makeKey: true)
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.close(run: []) } }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: work)
    }

    private func close(run chosen: [Trigger], restoreFocus: Bool = true) {
        timeout?.cancel(); timeout = nil
        guard let panel, panel.isVisible || pick != nil else { return }
        // 7.56: it faded in but vanished at once (7.55's notes said both ways).
        AOMHUDWindow.dismiss(panel)
        let pick = self.pick
        self.pick = nil
        triggers = []
        let target = previousApp
        previousApp = nil
        guard restoreFocus else { return }
        // No app to bring back: the shortcut was pressed in AOM itself.
        guard let target else {
            if !chosen.isEmpty { pick?(chosen) }
            return
        }
        // 7.61 (line audit W17): the app quit while you chose; its steps would land in another one.
        guard !target.isTerminated else {
            if !chosen.isEmpty {
                GestureHUD.shared.show(title: "Nothing ran", detail: "\(target.localizedName ?? "The app") quit while you chose.",
                                       icon: "exclamationmark.triangle.fill")
            }
            return
        }
        // The palette held key focus. activate() is asynchronous, so the
        // chosen steps wait until the app is really in front again — keys
        // sent sooner could land elsewhere (the race ClipboardPasteDelivery
        // closed for pasting in 7.24.1).
        target.activate()
        guard !chosen.isEmpty, let pick else { return }
        Self.whenFront(target, attemptsLeft: 50) { ok in
            if ok {
                pick(chosen)
            } else {
                GestureHUD.shared.show(title: "Nothing ran",
                                       detail: "\(target.localizedName ?? "The app") didn't come back to the front in time.",
                                       icon: "exclamationmark.triangle.fill")
            }
        }
    }

    /// Calls back once `app` is frontmost and no AOM window holds key focus
    /// (polled every 20 ms, about 1 s at most), and still is after one short
    /// settle (7.61, line audit W17: it was checked only before the settle).
    static func whenFront(_ app: NSRunningApplication, attemptsLeft: Int, settled: Bool = false, then done: @escaping (Bool) -> Void) {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier && NSApp.keyWindow == nil
        if front, settled { done(true); return }
        guard attemptsLeft > 0 else { done(false); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + (front ? 0.05 : 0.02)) {
            MainActor.assumeIsolated { whenFront(app, attemptsLeft: attemptsLeft - 1, settled: front, then: done) }
        }
    }

    static func name(_ trigger: Trigger) -> String {
        if !trigger.name.isEmpty { return trigger.name }
        let steps = trigger.actions.filter(\.isEnabled).map(\.actionType.rawValue)
        return steps.isEmpty ? trigger.input.displayName : steps.prefix(2).joined(separator: " → ")
    }
}
