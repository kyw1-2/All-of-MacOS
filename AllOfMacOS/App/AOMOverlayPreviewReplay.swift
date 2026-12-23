#if DEBUG || AOM_INTERNAL_PREVIEWS
import AOMCore
import AppKit

/// 9.0 and 9.2 ("whatever I open, AOM's window jumps up"):
/// `--aom-preview-overlay-raise` puts TextEdit in front of AOM's open main
/// window and then uses everything that made it jump: a capture, the launcher,
/// a question, a file picker, the capture editor, Settings, and an activation
/// that nothing follows. A thread of its own looks at what a person would see:
/// is AOM's window still behind TextEdit's. After each of them TextEdit must
/// have the keys again. Then the same over a closed main window, and last the
/// ways to open it on purpose. All of it is the real thing; keys and clicks are
/// posted inside AOM, on a hosted runner only.
///
/// AOM runs here without its bundle, and macOS never lets such a process come
/// forward: `.accessory` is what the app is.
@MainActor
final class AOMOverlayPreviewReplay {
    static let shared = AOMOverlayPreviewReplay()

    private struct Step {
        /// What a finding is written down under.
        let name: String
        /// At least this long, for what macOS does late.
        var seconds: TimeInterval = 0.6
        /// AOM may be the app in front meanwhile (it asks, or shows an editor).
        var mayTakeFront = true
        /// The person opens or closes the main window.
        var mayRaise = false
        /// TextEdit has the keys again when the step ends.
        var givesBack = false
        /// What must have come true by the end, and its name.
        var fact: String?
        var holds: @MainActor (AOMOverlayPreviewReplay) -> Bool = { _ in true }
        let work: @MainActor (AOMOverlayPreviewReplay) -> Void
    }

    /// Looks at the window list from a thread of its own: macOS raises a window
    /// while AOM's main thread is busy coming forward.
    private final class Watch: @unchecked Sendable {
        struct Seen {
            var looks = 0
            /// Nil: a window may show just now.
            var step: String?
            /// What was wrong, and in how many looks.
            var found: [String: Int] = [:]
            var isOver = false
        }
        let seen = AOMLocked(Seen())

        /// `wrong` names what shouldn't be so; nil: all is well.
        init(step: String?, wrong: @escaping @Sendable (_ step: String, _ list: [[String: Any]]) -> String?) {
            seen.withValue { $0.step = step }
            Thread.detachNewThread { [seen] in
                while !seen.value.isOver {
                    autoreleasepool {
                        let before = seen.value.step
                        let found = before.flatMap { wrong($0, AOMOverlayPreviewReplay.windowList()) }
                        seen.withValue {
                            $0.looks += 1
                            if let found, $0.step == before { $0.found[found, default: 0] += 1 }
                        }
                    }
                    usleep(8_000)
                }
            }
        }
    }

    private var facts: [String: Any] = [:]
    private var steps: [Step] = []
    private var step: Step?
    private var startedAt: TimeInterval = 0
    private var heldSince: TimeInterval?
    private var frontTaken: Set<String> = []
    private var notGivenBack: Set<String> = []
    /// What was so when something didn't come true, and how long each step took.
    private var why: [String] = []
    private var took: [String] = []
    private var watch: Watch?
    private var activations: NSObjectProtocol?
    private var picker: NSOpenPanel?
    private var question: NSAlert?
    private weak var main: NSWindow?
    private var other: NSRunningApplication?
    private var started = false

    private nonisolated static var ownPID: pid_t { ProcessInfo.processInfo.processIdentifier }
    private var front: pid_t? { NSWorkspace.shared.frontmostApplication?.processIdentifier }
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func startIfRequested() {
        guard PresetManager.isUIPreview, !started, ProcessInfo.processInfo.arguments.contains("--aom-preview-overlay-raise"),
              ProcessInfo.processInfo.environment["RUNNER_ENVIRONMENT"] == "github-hosted",
              let window = AOMOverlayActivation.mainWindow, window.isVisible else { return }
        started = true
        NSApp.setActivationPolicy(.accessory)
        AOMLauncherController.previewKeepsAppInactive = true
        main = window
        Task { @MainActor in
            await openTextEdit()
            let number = window.windowNumber
            guard let other, front == other.processIdentifier,
                  Self.isBehind(number, other.processIdentifier, in: Self.windowList()) == true else {
                finish("TextEdit didn't cover the main window")
                return
            }
            let cover = other.processIdentifier
            watch = Watch(step: "start") { Self.shows(number, in: $1) && Self.isBehind(number, cover, in: $1) != true ? $0 : nil }
            activations = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.lookAtFront() }
            }
            steps = overOpenWindow + overClosedWindow + onPurpose
            after(0.1) { self.next() }
        }
    }

    /// `--aom-preview-login-start`: from the launch on, the main window is not
    /// seen until it is asked for.
    func watchLoginStartIfRequested() {
        guard PresetManager.isUIPreview, !started, ProcessInfo.processInfo.arguments.contains("--aom-preview-login-start") else { return }
        started = true
        NSApp.setActivationPolicy(.accessory)
        let watch = Watch(step: "login") { _, list in
            list.first {
                $0[kCGWindowOwnerPID as String] as? pid_t == Self.ownPID && $0[kCGWindowLayer as String] as? Int == 0
                    && $0[kCGWindowAlpha as String] as? Double ?? 1 > 0
            }.map { window in
                let bounds = (window[kCGWindowBounds as String] as? [String: Any]).flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) }
                return "\(window[kCGWindowName as String] ?? "a window") \(bounds?.size ?? .zero) alpha \(window[kCGWindowAlpha as String] ?? "?")"
            }
        }
        self.watch = watch
        after(4) {
            watch.seen.withValue { $0.step = nil }
            self.steps = [Step(name: "opened on purpose", mayRaise: true, fact: "opensOnPurpose", holds: { $0.mainIsOpen }) { me in
                me.main = AOMOverlayActivation.mainWindow
                AppDelegate.current?.showMainWindow()
            }, Step(name: "end", seconds: 0, mayRaise: true) { me in
                let seen = watch.seen.value
                watch.seen.withValue { $0.isOver = true }
                AOMPreviewLayoutReport.note("Login Start", me.facts.merging(
                    ["seen": seen.found, "looks": seen.looks, "why": me.why, "took": me.took]) { $1 })
            }]
            self.next()
        }
    }

    private nonisolated static func windowList() -> [[String: Any]] {
        CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    }

    private nonisolated static func shows(_ number: Int, in list: [[String: Any]]) -> Bool {
        list.contains { $0[kCGWindowNumber as String] as? Int == number && $0[kCGWindowAlpha as String] as? Double ?? 1 > 0 }
    }

    /// The list runs front to back; nil when one of the two isn't in it.
    private nonisolated static func isBehind(_ number: Int, _ cover: pid_t, in list: [[String: Any]]) -> Bool? {
        guard let own = list.firstIndex(where: { $0[kCGWindowNumber as String] as? Int == number }),
              let other = list.firstIndex(where: {
                  $0[kCGWindowOwnerPID as String] as? pid_t == cover && $0[kCGWindowLayer as String] as? Int == 0
              }) else { return nil }
        return other < own
    }

    /// Open, with the keys, and nothing holds it back.
    private var mainIsOpen: Bool { main.map { $0.isKeyWindow && $0.alphaValue == 1 && !$0.ignoresMouseEvents } ?? false }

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
            if let other, front == other.processIdentifier, let main,
               Self.isBehind(main.windowNumber, other.processIdentifier, in: Self.windowList()) == true { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        try? await Task.sleep(for: .milliseconds(300))
    }

    // MARK: The steps

    private var captureAndLauncher: [Step] {
        [Step(name: "capture", mayTakeFront: false, fact: "captureHasTheKeys", holds: { _ in
            NSApp.windows.contains { $0 is NSPanel && $0.isKeyWindow && $0.level == .screenSaver }
         }) { _ in SelectionOverlayController(integrated: true) { _ in }.present() },
         Step(name: "capture closing", mayTakeFront: false, givesBack: true, fact: "escEndsTheCapture",
              holds: { _ in !SelectionOverlayController.isActive }) { me in
             if let overlay = NSApp.windows.first(where: { $0 is NSPanel && $0.level == .screenSaver && $0.isVisible }) {
                 me.post(53, "\u{1B}", to: overlay)
             }
         }]
        + (1...2).flatMap { round in
            [Step(name: "launcher \(round)", mayTakeFront: false, fact: "launcherHasTheKeys",
                  holds: { _ in AOMLauncherController.shared.previewPanel?.isKeyWindow ?? false }) { _ in
                AOMLauncherController.shared.toggleFromGlobalShortcut()
            },
             Step(name: "launcher \(round) closing", mayTakeFront: false, givesBack: true) { _ in
                 AOMLauncherController.shared.dismiss(restoringFocus: true)
             }]
        }
    }

    private var asking: [Step] {
        [Step(name: "question", fact: "questionHasTheKeys", holds: { $0.question?.window.isKeyWindow ?? false }) { me in
            let alert = NSAlert()
            alert.messageText = "Does the window behind stay there?"
            alert.addButton(withTitle: "Yes")
            me.question = alert
            me.facts["answered"] = AOMOverlayActivation.runModal(alert) == .alertFirstButtonReturn
        },
         Step(name: "question closing", givesBack: true, holds: { _ in NSApp.modalWindow == nil }) { me in
             me.question?.buttons.first?.performClick(nil)
         }]
    }

    private var overOpenWindow: [Step] {
        captureAndLauncher + asking + [
            Step(name: "file picker", seconds: 1, fact: "pickerShows", holds: { $0.picker?.isVisible ?? false }) { me in
                let picker = AOMFilePicker.open(prompt: "Open")
                me.picker = picker
                AOMOverlayActivation.begin(picker) { me.facts["pickerCancelled"] = $0 == .cancel }
            },
            Step(name: "file picker closing", givesBack: true, holds: { $0.facts["pickerCancelled"] != nil }) { me in me.picker?.cancel(nil) },
            Step(name: "editor", fact: "editorHasTheKeys", holds: { $0.anotherWindowHasTheKeys }) { _ in
                guard let image = NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil)?
                    .cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
                AnnotationEditorController.shared.open(
                    capture: CaptureHistoryEntry(image: image, kind: .area, capturedAt: Date(), windowTitle: "Overlay raise", fileURL: nil, scale: 1),
                    url: nil)
            },
            Step(name: "editor closing", givesBack: true) { $0.closeKeyWindow() },
            Step(name: "settings", fact: "settingsHasTheKeys", holds: { $0.anotherWindowHasTheKeys }) { _ in
                AppDelegate.current?.openSettingsWindow()
            },
            Step(name: "settings closing", givesBack: true) { $0.closeKeyWindow() },
            Step(name: "nothing to show", seconds: 2.7, givesBack: true) { _ in AOMOverlayActivation.activateForOverlay() },
        ]
    }

    private var overClosedWindow: [Step] {
        [Step(name: "opened on purpose", mayRaise: true, fact: "opensOnPurpose", holds: { $0.mainIsOpen }) { _ in
            AppDelegate.current?.showMainWindow()
        },
         Step(name: "closing the main window", mayRaise: true, givesBack: true, fact: "closedAndVeiled", holds: {
             $0.main.map { !$0.isVisible && AOMOverlayActivation.isMainWindowVeiled } ?? false
         }) { $0.main?.performClose(nil) }]
        + captureAndLauncher + asking
    }

    private var onPurpose: [Step] {
        [Step(name: "a moment", seconds: 3.1) { _ in },
         Step(name: "opened again", mayRaise: true, fact: "opensAgain", holds: { $0.mainIsOpen }) { _ in
             _ = AppDelegate.current?.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
         },
         Step(name: "end", seconds: 0) { $0.finish("done") }]
    }

    /// The next step is set up before this one starts: a question stops here
    /// until the next one answers it.
    private func next() {
        guard !steps.isEmpty else { return }
        let step = steps.removeFirst()
        self.step = step
        startedAt = now
        heldSince = nil
        if started, watch != nil { watch?.seen.withValue { $0.step = step.mayRaise ? nil : step.name } }
        if !steps.isEmpty { wait() }
        step.work(self)
    }

    /// Until what the step is for has come true and stayed so for a moment. A
    /// hosted Mac can take seconds for a window.
    private func wait() {
        after(0.05) {
            guard let step = self.step else { return }
            self.lookAtFront()
            let back = !step.givesBack || self.front == self.other?.processIdentifier
            let time = self.now - self.startedAt
            let held = step.holds(self)
            if held, back { self.heldSince = self.heldSince ?? self.now } else { self.heldSince = nil }
            let isDone = self.heldSince.map { self.now - $0 >= 0.3 && time >= step.seconds } ?? false
            guard isDone || time > step.seconds + 5 else { self.wait(); return }
            if let fact = step.fact { self.facts[fact] = held && self.facts[fact] as? Bool ?? true }
            if !back { self.notGivenBack.insert(step.name) }
            if !held || !back { self.why.append("\(step.name): \(self.situation)") }
            self.took.append("\(step.name) \((time * 10).rounded() / 10)")
            if self.main != nil, self.other != nil { self.report() }
            self.next()
        }
    }

    private func lookAtFront() {
        if let step, !step.mayTakeFront, front == Self.ownPID { frontTaken.insert(step.name) }
    }

    /// Which windows have the keys, and who is in front.
    private var situation: String {
        let keys = NSApp.windows.filter(\.isKeyWindow).map { "\(type(of: $0)) “\($0.title)” level \($0.level.rawValue)" }
        return "keys \(keys), active \(NSApp.isActive), front \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none"), "
            + "modal \(NSApp.modalWindow != nil), main window visible \(main?.isVisible ?? false) alpha \(main?.alphaValue ?? -1), "
            + "stand-in \(AOMStandIn.shared.isUp)"
    }

    private var anotherWindowHasTheKeys: Bool { AOMOverlayActivation.keyWindow.map { $0 !== main } ?? false }

    private func closeKeyWindow() {
        if let window = AOMOverlayActivation.keyWindow, window !== main { window.performClose(nil) }
    }

    private func post(_ code: UInt16, _ text: String, to window: NSWindow) {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, characters: text,
                                           charactersIgnoringModifiers: text, isARepeat: false, keyCode: code) else { return }
        NSApp.postEvent(event, atStart: false)
    }

    private func finish(_ end: String) {
        watch?.seen.withValue { $0.isOver = true }
        if let activations { NSWorkspace.shared.notificationCenter.removeObserver(activations) }
        activations = nil
        other?.terminate()
        facts["end"] = end
        report()
    }

    private func report() {
        let seen = watch?.seen.value
        facts["looks"] = seen?.looks ?? 0
        facts["jumps"] = (seen?.found ?? [:]).keys.sorted()
        facts["frontTaken"] = frontTaken.sorted()
        facts["notGivenBack"] = notGivenBack.sorted()
        facts["why"] = why
        facts["took"] = took
        AOMPreviewLayoutReport.note("Overlay Raise", facts)
    }

    /// A timer, not the main queue, which waits for a question to be answered.
    private func after(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) {
        RunLoop.main.add(Timer(timeInterval: delay, repeats: false) { _ in MainActor.assumeIsolated { work() } }, forMode: .common)
    }
}
#endif
