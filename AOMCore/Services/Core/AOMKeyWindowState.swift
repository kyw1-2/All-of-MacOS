import AppKit

/// 7.27: whether one of AOM's own windows has the keyboard, readable from any
/// thread. Actions running off main asked with `DispatchQueue.main.sync`,
/// which deadlocks when main is waiting for that thread.
public enum AOMKeyWindowState {
    private static let state = AOMLocked(false)
    private static var observers: [NSObjectProtocol] = []

    public static var hasKeyWindow: Bool { state.value }

    /// Main thread, at launch.
    @MainActor
    public static func start() {
        guard observers.isEmpty else { return }
        let update: (Notification) -> Void = { _ in
            MainActor.assumeIsolated { state.value = NSApp.keyWindow != nil }
        }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                     NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main, using: update))
        }
        state.value = NSApp.keyWindow != nil
    }
}
