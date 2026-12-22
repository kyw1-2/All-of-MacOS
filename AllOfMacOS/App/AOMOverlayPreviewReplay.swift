#if DEBUG || AOM_INTERNAL_PREVIEWS
import AOMCore
import AppKit

/// 9.0 ("capturing or opening the launcher makes AOM's window jump up"):
/// `--aom-preview-overlay-raise` closes the main window as ⌘W does, puts
/// another app in front, opens and closes the selection overlay and the
/// launcher, then activates AOM for a panel as some overlays still do. Sixty
/// times a second it looks at what a person would: is the main window on
/// screen, and which app is in front. The overlay, the launcher and the
/// windows are the real ones; Esc is posted inside AOM.
@MainActor
final class AOMOverlayPreviewReplay {
    static let shared = AOMOverlayPreviewReplay()

    private var facts: [String: Any] = [:]
    private var stage = "idle"
    private var jumps: Set<String> = []
    private var frontTaken: Set<String> = []
    private var looks = 0
    private var watch: Timer?
    private var panel: NSPanel?
    private weak var main: NSWindow?

    private var ownPID: pid_t { ProcessInfo.processInfo.processIdentifier }

    func startIfRequested() {
        guard PresetManager.isUIPreview, stage == "idle",
              ProcessInfo.processInfo.arguments.contains("--aom-preview-overlay-raise"),
              let window = AOMOverlayActivation.mainWindow, window.isVisible else { return }
        AOMLauncherController.previewKeepsAppInactive = true
        main = window
        stage = "closing"
        window.performClose(nil)
        facts["closedAndVeiled"] = !window.isVisible && AOMOverlayActivation.isMainWindowVeiled
        leaveFront(remaining: 180)
    }

    private func leaveFront(remaining: Int) {
        let front = NSWorkspace.shared.frontmostApplication
        guard NSApp.isActive || front?.processIdentifier == ownPID || front == nil else {
            facts["front"] = front?.bundleIdentifier ?? "unknown"
            capture()
            return
        }
        guard remaining > 0 else { finish("stayed in front"); return }
        if remaining % 30 == 0, let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first {
            NSApp.yieldActivation(to: finder)
            finder.activate()
            NSApp.deactivate()
        }
        after(1.0 / 60) { self.leaveFront(remaining: remaining - 1) }
    }

    private func capture() {
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in MainActor.assumeIsolated { self.look() } }
        RunLoop.main.add(timer, forMode: .common)
        watch = timer
        stage = "capture"
        SelectionOverlayController(integrated: true) { _ in }.present()
        after(0.7) {
            let overlay = NSApp.keyWindow
            self.facts["captureHasTheKeys"] = overlay is NSPanel && overlay?.level == .screenSaver
            self.stage = "capture closing"
            if let overlay, let esc = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                       timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: overlay.windowNumber,
                                                       context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}",
                                                       isARepeat: false, keyCode: 53) {
                NSApp.postEvent(esc, atStart: false)
            }
            self.after(0.8) {
                self.facts["escEndsTheCapture"] = !SelectionOverlayController.isActive
                self.launcher(round: 1)
            }
        }
    }

    private func launcher(round: Int) {
        stage = "launcher \(round)"
        AOMLauncherController.shared.toggleFromGlobalShortcut()
        after(0.8) {
            self.facts["launcher \(round) open"] = AOMLauncherController.shared.previewPanel?.isKeyWindow ?? false
            self.stage = "launcher \(round) closing"
            AOMLauncherController.shared.dismiss(restoringFocus: true)
            self.after(0.7) { if round < 2 { self.launcher(round: round + 1) } else { self.activation() } }
        }
    }

    private func activation() {
        stage = "activation"
        let panel = NSPanel(contentRect: NSRect(x: 200, y: 200, width: 240, height: 80),
                            styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.orderFrontRegardless()
        self.panel = panel
        AOMOverlayActivation.activateForOverlay()
        after(0.9) {
            // The keys need a new window now, and AppKit's choice is the main one.
            self.stage = "activation closing"
            panel.orderOut(nil)
            self.after(0.8) { self.open() }
        }
    }

    private func open() {
        stage = "open"
        AppDelegate.current?.showMainWindow()
        after(0.6) {
            self.facts["opensOnPurpose"] = self.main.map { $0.isVisible && $0.alphaValue == 1 && !$0.ignoresMouseEvents } ?? false
            self.finish("done")
        }
    }

    private func look() {
        guard let main, stage != "open" else { return }
        looks += 1
        if main.isVisible, main.alphaValue > 0 { jumps.insert(stage) }
        if !stage.hasPrefix("activation"), NSWorkspace.shared.frontmostApplication?.processIdentifier == ownPID { frontTaken.insert(stage) }
    }

    private func finish(_ end: String) {
        watch?.invalidate()
        watch = nil
        facts["end"] = end
        facts["looks"] = looks
        facts["jumps"] = jumps.sorted()
        facts["frontTaken"] = frontTaken.sorted()
        AOMPreviewLayoutReport.note("Overlay Raise", facts)
    }

    private func after(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { work() } }
    }
}
#endif
