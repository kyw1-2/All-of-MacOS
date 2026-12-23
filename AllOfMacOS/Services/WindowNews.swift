import AOMCore
import AppKit

/// 9.2 (re-review 09-7): what an app says about one of its windows, on the main
/// thread: it moved, changed its size, went to the Dock or closed, or another
/// window of the app took the keys. Ends with its owner.
@MainActor
final class WindowNews {
    private static let ofTheWindow = [kAXMovedNotification, kAXResizedNotification, kAXWindowMovedNotification, kAXWindowResizedNotification,
                                      kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification, kAXUIElementDestroyedNotification]

    /// Some apps take no such request; their windows have to be asked about more often.
    private(set) var tellsOfMoves = false
    private let observer: AXObserver
    private let told: () -> Void

    init?(of window: AXUIElement, pid: pid_t, onlyWhenItCloses: Bool = false, told: @escaping () -> Void) {
        let heard: AXObserverCallback = { _, _, _, listener in
            guard let listener else { return }
            let news = Unmanaged<WindowNews>.fromOpaque(listener).takeUnretainedValue()
            MainActor.assumeIsolated { news.told() }
        }
        var made: AXObserver?
        guard AXObserverCreate(pid, heard, &made) == .success, let made else { return nil }
        observer = made
        self.told = told
        let app = AXUIElementCreateApplication(pid)
        for element in [app, window] { AXUIElementSetMessagingTimeout(element, 0.05) }
        let listener = Unmanaged.passUnretained(self).toOpaque()
        let names = onlyWhenItCloses ? [kAXUIElementDestroyedNotification] : Self.ofTheWindow
        for name in names where AXObserverAddNotification(made, window, name as CFString, listener) == .success {
            if name == kAXMovedNotification || name == kAXWindowMovedNotification { tellsOfMoves = true }
        }
        if !onlyWhenItCloses { _ = AXObserverAddNotification(made, app, kAXFocusedWindowChangedNotification as CFString, listener) }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(made), .commonModes)
    }

    deinit {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }
}
