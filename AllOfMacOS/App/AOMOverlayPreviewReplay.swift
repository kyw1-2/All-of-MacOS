#if DEBUG || AOM_INTERNAL_PREVIEWS
import AOMCore
import AppKit

/// 9.0 and 9.2 ("whatever I open, AOM's window jumps up"):
/// `--aom-preview-overlay-raise` puts TextEdit in front of AOM's open main
/// window and then uses everything that made it jump: a capture, the launcher,
/// a question, a file picker, the capture editor, Settings, and an activation
/// that nothing follows. Sixty times a second it looks at what a person would:
/// is AOM's window still behind TextEdit's, and which app is in front. After
/// each of them TextEdit must have the keys again. Then the same over a closed
/// main window, and last the ways to open it on purpose. All of it is the real
/// thing; keys and clicks are posted inside AOM, on a hosted runner only.
@MainActor
final class AOMOverlayPreviewReplay {
    static let shared = AOMOverlayPreviewReplay()

    private struct Step {
        /// What a finding is written down under.
        let name: String
        let seconds: TimeInterval
        /// AOM may be the app in front meanwhile (it asks, or shows an editor).
        var mayTakeFront = true
        /// TextEdit has the keys again when the step ends.
        var givesBack = false
        let work: @MainActor (AOMOverlayPreviewReplay) -> Void
    }

    private var facts: [String: Any] = [:]
    private var steps: [Step] = []
    private var step: Step?
    private var jumps: Set<String> = []
    private var frontTaken: Set<String> = []
    private var notGivenBack: Set<String> = []
    private var looks = 0
    private var watch: Timer?
    private var picker: NSOpenPanel?
    private var question: NSAlert?
    private weak var main: NSWindow?
    private var other: NSRunningApplication?
    private var started = false

    private var ownPID: pid_t { ProcessInfo.processInfo.processIdentifier }
    private var front: pid_t? { NSWorkspace.shared.frontmostApplication?.processIdentifier }

    func startIfRequested() {
        guard PresetManager.isUIPreview, !started, ProcessInfo.processInfo.arguments.contains("--aom-preview-overlay-raise"),
              ProcessInfo.processInfo.environment["RUNNER_ENVIRONMENT"] == "github-hosted",
              let window = AOMOverlayActivation.mainWindow, window.isVisible else { return }
        started = true
        AOMLauncherController.previewKeepsAppInactive = true
        main = window
        Task { @MainActor in
            await openTextEdit()
            guard let other, front == other.processIdentifier, mainIsBehind() == true else {
                finish("TextEdit didn't cover the main window")
                return
            }
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in MainActor.assumeIsolated { self.look() } }
            RunLoop.main.add(timer, forMode: .common)
            watch = timer
            steps = overOpenWindow + overClosedWindow + onPurpose
            after(0.1) { self.next() }
        }
    }

    private func openTextEdit() async {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("AOM-overlay-raise.txt")
        try? "The window in front\n".write(to: file, atomically: true, encoding: .utf8)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.addsToRecentItems = false
        configuration.createsNewApplicationInstance = true
        other = try? await NSWorkspace.shared.open([file], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"),
                                                   configuration: configuration)
        for _ in 0..<120 {
            if let other, front == other.processIdentifier, mainIsBehind() == true { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        try? await Task.sleep(for: .milliseconds(300))
    }

    // MARK: The steps

    private var captureAndLauncher: [Step] {
        [Step(name: "capture", seconds: 0.6, mayTakeFront: false) { _ in SelectionOverlayController(integrated: true) { _ in }.present() },
         Step(name: "capture closing", seconds: 0.6, mayTakeFront: false, givesBack: true) { me in
             let overlay = NSApp.windows.first { $0.isKeyWindow }
             me.holds("captureHasTheKeys", overlay is NSPanel && overlay?.level == .screenSaver)
             if let overlay { me.post(53, "\u{1B}", to: overlay) }
         }]
        + (1...2).flatMap { round in
            [Step(name: "launcher \(round)", seconds: 0.6, mayTakeFront: false) { me in
                me.holds("escEndsTheCapture", !SelectionOverlayController.isActive)
                AOMLauncherController.shared.toggleFromGlobalShortcut()
            },
             Step(name: "launcher \(round) closing", seconds: 0.6, mayTakeFront: false, givesBack: true) { me in
                 me.holds("launcherHasTheKeys", AOMLauncherController.shared.previewPanel?.isKeyWindow ?? false)
                 AOMLauncherController.shared.dismiss(restoringFocus: true)
             }]
        }
    }

    private var asking: [Step] {
        [Step(name: "question", seconds: 0.7) { me in
            let alert = NSAlert()
            alert.messageText = "Does the window behind stay there?"
            alert.addButton(withTitle: "Yes")
            me.question = alert
            me.holds("answered", AOMOverlayActivation.runModal(alert) == .alertFirstButtonReturn)
        },
         Step(name: "question closing", seconds: 0.8, givesBack: true) { me in
             me.holds("questionHasTheKeys", me.question?.window.isKeyWindow ?? false)
             me.question?.buttons.first?.performClick(nil)
         }]
    }

    private var overOpenWindow: [Step] {
        captureAndLauncher + asking + [
            Step(name: "file picker", seconds: 1.4) { me in
                let picker = AOMFilePicker.open(prompt: "Open")
                me.picker = picker
                AOMOverlayActivation.begin(picker) { me.holds("pickerCancelled", $0 == .cancel) }
            },
            Step(name: "file picker closing", seconds: 0.7, givesBack: true) { me in me.picker?.cancel(nil) },
            Step(name: "editor", seconds: 0.9) { _ in
                guard let image = NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil)?
                    .cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
                AnnotationEditorController.shared.open(
                    capture: CaptureHistoryEntry(image: image, kind: .area, capturedAt: Date(), windowTitle: "Overlay raise", fileURL: nil, scale: 1),
                    url: nil)
            },
            Step(name: "editor closing", seconds: 0.7, givesBack: true) { me in me.closeKeyWindow("editorHasTheKeys") },
            Step(name: "settings", seconds: 1.6) { _ in AppDelegate.current?.openSettingsWindow() },
            Step(name: "settings closing", seconds: 0.7, givesBack: true) { me in me.closeKeyWindow("settingsHasTheKeys") },
            Step(name: "nothing to show", seconds: 2.7, givesBack: true) { _ in AOMOverlayActivation.activateForOverlay() },
        ]
    }

    private var overClosedWindow: [Step] {
        [Step(name: "opened on purpose", seconds: 0.6) { me in
            me.jumpsAllowed = true
            AppDelegate.current?.showMainWindow()
        },
         Step(name: "closing the main window", seconds: 0.6, givesBack: true) { me in
             me.holds("opensOnPurpose", me.main?.isKeyWindow ?? false)
             me.main?.performClose(nil)
             me.jumpsAllowed = false
             me.holds("closedAndVeiled", me.main.map { !$0.isVisible && AOMOverlayActivation.isMainWindowVeiled } ?? false)
         }]
        + captureAndLauncher + asking
    }

    private var onPurpose: [Step] {
        [Step(name: "a moment", seconds: 3.1) { _ in },
         Step(name: "opened again", seconds: 0.7) { me in
             me.jumpsAllowed = true
             _ = AppDelegate.current?.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
         },
         Step(name: "end", seconds: 0) { me in
             me.holds("opensAgain", me.main.map { $0.isKeyWindow && $0.alphaValue == 1 && !$0.ignoresMouseEvents } ?? false)
             me.finish("done")
         }]
    }

    /// The person opened the main window.
    private var jumpsAllowed = false

    /// True only if it was so every time.
    private func holds(_ fact: String, _ now: Bool) { facts[fact] = now && facts[fact] as? Bool ?? true }

    /// The next step is set up before this one starts: a question stops here
    /// until the next one answers it.
    private func next() {
        if let step, step.givesBack, front != other?.processIdentifier { notGivenBack.insert(step.name) }
        guard !steps.isEmpty else { return }
        let step = steps.removeFirst()
        self.step = step
        if step.seconds > 0 { after(step.seconds) { self.next() } }
        step.work(self)
    }

    private func look() {
        guard let step, let main else { return }
        looks += 1
        if !jumpsAllowed, main.isVisible, main.alphaValue > 0, mainIsBehind() != true { jumps.insert(step.name) }
        if !step.mayTakeFront, front == ownPID { frontTaken.insert(step.name) }
    }

    /// The window list runs front to back; nil when one of the two isn't in it.
    private func mainIsBehind() -> Bool? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let own = list.firstIndex(where: { $0[kCGWindowNumber as String] as? Int == main?.windowNumber }),
              let others = list.firstIndex(where: {
                  $0[kCGWindowOwnerPID as String] as? pid_t == other?.processIdentifier && $0[kCGWindowLayer as String] as? Int == 0
              }) else { return nil }
        return others < own
    }

    private func closeKeyWindow(_ fact: String) {
        let window = AOMOverlayActivation.keyWindow
        holds(fact, window != nil && window !== main)
        if window !== main { window?.performClose(nil) }
    }

    private func post(_ code: UInt16, _ text: String, to window: NSWindow) {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, characters: text,
                                           charactersIgnoringModifiers: text, isARepeat: false, keyCode: code) else { return }
        NSApp.postEvent(event, atStart: false)
    }

    private func finish(_ end: String) {
        watch?.invalidate()
        watch = nil
        other?.terminate()
        facts["end"] = end
        facts["looks"] = looks
        facts["jumps"] = jumps.sorted()
        facts["frontTaken"] = frontTaken.sorted()
        facts["notGivenBack"] = notGivenBack.sorted()
        AOMPreviewLayoutReport.note("Overlay Raise", facts)
    }

    /// A timer, not the main queue, which waits for a question to be answered.
    private func after(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) {
        RunLoop.main.add(Timer(timeInterval: delay, repeats: false) { _ in MainActor.assumeIsolated { work() } }, forMode: .common)
    }
}
#endif
