import AppKit
import Combine

/// Whether someone can be at the screen (9.2): the Mac and its displays are
/// awake, this session is the one in front and it isn't locked. What looks at
/// something every now and then follows this and stops while nobody is there.
@MainActor
final class AOMScreenUse: ObservableObject {
    static let shared = AOMScreenUse(locked: ScreenLock.isLocked)

    /// Follow it with `$isInUse`, which tells the current value at once.
    @Published private(set) var isInUse = true

    private enum Absence: Hashable { case asleep, displaysOff, otherSession, locked }
    private var absences = Set<Absence>() {
        didSet { if isInUse != absences.isEmpty { isInUse = absences.isEmpty } }
    }
    private var observers: [(center: NotificationCenter, token: NSObjectProtocol)] = []

    init(workspace: NotificationCenter = NSWorkspace.shared.notificationCenter,
         session: NotificationCenter = DistributedNotificationCenter.default(), locked: Bool = false) {
        on(workspace, NSWorkspace.willSleepNotification) { $0.insert(.asleep) }
        on(workspace, NSWorkspace.didWakeNotification) { $0.remove(.asleep) }
        on(workspace, NSWorkspace.screensDidSleepNotification) { $0.insert(.displaysOff) }
        // Displays that are on, or a password typed, say more than that.
        on(workspace, NSWorkspace.screensDidWakeNotification) { $0.subtract([.displaysOff, .asleep]) }
        on(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.insert(.otherSession) }
        on(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.remove(.otherSession) }
        on(session, Notification.Name("com.apple.screenIsLocked")) { $0.insert(.locked) }
        on(session, Notification.Name("com.apple.screenIsUnlocked")) { $0.subtract([.locked, .asleep, .displaysOff]) }
        if locked {
            absences.insert(.locked)
            isInUse = false
        }
    }

    private func on(_ center: NotificationCenter, _ name: Notification.Name, _ change: @escaping (inout Set<Absence>) -> Void) {
        observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                change(&self.absences)
            }
        }))
    }

    deinit { for observer in observers { observer.center.removeObserver(observer.token) } }
}
