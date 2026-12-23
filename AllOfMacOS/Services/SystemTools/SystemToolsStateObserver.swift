import AppKit

/// Visible-page notifications; the page retains a slow fallback for settings
/// (Finder preferences, Wi-Fi, etc.) without a reliable notification contract.
@MainActor
final class SystemToolsStateObserver {
    private var notifications: [(NotificationCenter, NSObjectProtocol)] = []
    private let audio = [AudioLevelListener(.output), AudioLevelListener(.input)]
    enum Change { case audio, general }
    private var changed: ((Change) -> Void)?

    func start(changed: @escaping (Change) -> Void) {
        guard self.changed == nil else { return }
        self.changed = changed
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.accessibilityDisplayOptionsDidChangeNotification] {
            observe(workspace, name)
        }
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didChangeScreenParametersNotification,
                     Notification.Name.NSProcessInfoPowerStateDidChange] {
            observe(.default, name)
        }
        observe(DistributedNotificationCenter.default(), .appleInterfaceThemeChanged)
        for listener in audio { listener.start { [weak self] in self?.changed?(.audio) } }
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.changed?(.general) }
        }
        notifications.append((center, token))
    }

    func stop() {
        changed = nil
        notifications.forEach { $0.0.removeObserver($0.1) }
        notifications.removeAll()
        for listener in audio { listener.stop() }
    }

    deinit {
        notifications.forEach { $0.0.removeObserver($0.1) }
    }
}
