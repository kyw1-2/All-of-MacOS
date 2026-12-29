import AppKit

/// Text typed into a step is saved a moment after the last letter. A save goes
/// through the whole preset and has the page drawn again, which is too much
/// for every letter of a script.
///
/// Whatever else a hand does comes after the text: a click or a ⌘ key saves it
/// first, and so do a run, another preset and quitting (`AppState.applyEdits`).
@MainActor
final class AOMTypingSave {
    private static var waiting: [ObjectIdentifier: AOMTypingSave] = [:]
    private static var clicks: Any?

    private var work: (() -> Void)?
    private var timer: DispatchWorkItem?

    /// Only the last one asked for is done.
    func soon(after delay: TimeInterval = 0.3, _ work: @escaping () -> Void) {
        self.work = work
        timer?.cancel()
        let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.now() } }
        timer = item
        // The list keeps it alive: an editor that closed still saves.
        Self.waiting[ObjectIdentifier(self)] = self
        Self.watchClicks()
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    func now() {
        timer?.cancel()
        timer = nil
        let work = work
        self.work = nil
        Self.waiting[ObjectIdentifier(self)] = nil
        Self.watchClicks()
        work?()
    }

    static var isWaiting: Bool { !waiting.isEmpty }
    static func allNow() { for one in Array(waiting.values) { one.now() } }

    private static func watchClicks() {
        if waiting.isEmpty {
            if let clicks { NSEvent.removeMonitor(clicks) }
            clicks = nil
        } else if clicks == nil {
            clicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { event in
                if event.type != .keyDown || event.modifierFlags.contains(.command) { MainActor.assumeIsolated { allNow() } }
                return event
            }
        }
    }
}
