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
        if let digit = Int(characters), (1...min(count, 9)).contains(digit) { return .one(digit - 1) }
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
            guard let self else { return false }
            switch ConflictPaletteSettings.choice(for: event.charactersIgnoringModifiers ?? "", keyCode: event.keyCode,
                                                  count: self.triggers.count) {
            case .one(let index): self.close(run: [self.triggers[index]])
            case .all: self.close(run: self.triggers)
            case .cancel: self.close(run: [])
            case nil: return false
            }
            return true
        }
        let view = ConflictPaletteView(shortcut: shortcut, names: triggers.map(Self.name),
                                       choose: { [weak self] index in
                                           guard let self else { return }
                                           self.close(run: index.map { [self.triggers[$0]] } ?? self.triggers)
                                       })
        let host = NSHostingView(rootView: view.aomHUDShadow(radius: AOMRadius.hud))
        panel.contentView = host
        let size = host.fittingSize
        panel.setContentSize(size)
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2 + frame.height * 0.12))
        }
        panel.makeKeyAndOrderFront(nil)
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.close(run: []) } }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: work)
    }

    private func close(run chosen: [Trigger], restoreFocus: Bool = true) {
        timeout?.cancel(); timeout = nil
        guard let panel, panel.isVisible || pick != nil else { return }
        panel.orderOut(nil)
        let pick = self.pick
        self.pick = nil
        triggers = []
        let target = previousApp
        previousApp = nil
        guard restoreFocus else { return }
        guard let target, !target.isTerminated, target.bundleIdentifier != Bundle.main.bundleIdentifier else {
            if !chosen.isEmpty { pick?(chosen) }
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
    /// (polled every 20 ms, about 1 s at most), after one short settle.
    static func whenFront(_ app: NSRunningApplication, attemptsLeft: Int, then done: @escaping (Bool) -> Void) {
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier, NSApp.keyWindow == nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { done(true) }
            return
        }
        guard attemptsLeft > 0 else { done(false); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
            MainActor.assumeIsolated { whenFront(app, attemptsLeft: attemptsLeft - 1, then: done) }
        }
    }

    static func name(_ trigger: Trigger) -> String {
        if !trigger.name.isEmpty { return trigger.name }
        let steps = trigger.actions.filter(\.isEnabled).map(\.actionType.rawValue)
        return steps.isEmpty ? trigger.input.displayName : steps.prefix(2).joined(separator: " → ")
    }
}

private struct ConflictPaletteView: View {
    let shortcut: String
    let names: [String]
    let choose: (Int?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            Text("\(shortcut) runs \(names.count) automations").font(AOMFont.headline)
            Text("Pick one, or A for all. Esc cancels.").font(AOMFont.caption).foregroundStyle(AOMColor.textSecondary)
            VStack(spacing: 2) {
                ForEach(Array(names.prefix(9).enumerated()), id: \.offset) { index, name in
                    Button { choose(index) } label: {
                        HStack(spacing: AOMSpace.x2) {
                            Text("\(index + 1)").font(AOMFont.caption.weight(.semibold)).monospacedDigit()
                                .frame(width: 20, height: 20)
                                .background(AOMColor.track, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            Text(name).font(AOMFont.body).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, AOMSpace.x2).padding(.vertical, AOMSpace.x1)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(AOMRowButtonStyle(radius: AOMRadius.control))
                }
            }
            HStack {
                Spacer()
                Button("Run All") { choose(nil) }.aomGlassButton().controlSize(.small)
            }
        }
        .padding(AOMSpace.x4)
        .frame(width: 340)
        .aomFloatingSurface(.hud, radius: AOMRadius.hud)
    }
}
