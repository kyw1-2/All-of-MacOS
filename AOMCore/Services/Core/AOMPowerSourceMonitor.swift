import Foundation
import IOKit.ps

/// 7.27: one IOKit power-source notification for all of AOM. Keep Awake,
/// system triggers, trigger signals and battery care each installed their
/// own run-loop source (two only in the default mode, so a change during
/// menu tracking was missed). Handlers run on the main thread.
public final class AOMPowerSourceMonitor {
    public static let shared = AOMPowerSourceMonitor()
    private init() {}

    private let lock = NSLock()
    private var handlers: [UUID: () -> Void] = [:]
    private var source: CFRunLoopSource?

    /// Calls `handler` on main after every power-source change until the
    /// returned token is passed to `remove`.
    @discardableResult
    public func add(_ handler: @escaping () -> Void) -> UUID {
        let id = UUID()
        lock.lock(); handlers[id] = handler; lock.unlock()
        DispatchQueue.main.async { self.updateSource() }
        return id
    }

    public func remove(_ id: UUID?) {
        guard let id else { return }
        lock.lock(); handlers[id] = nil; lock.unlock()
        DispatchQueue.main.async { self.updateSource() }
    }

    private func updateSource() {
        lock.lock(); let wanted = !handlers.isEmpty; lock.unlock()
        if wanted, source == nil {
            let context = Unmanaged.passUnretained(self).toOpaque() // a process-lifetime singleton
            guard let created = IOPSNotificationCreateRunLoopSource({ context in
                guard let context else { return }
                let monitor = Unmanaged<AOMPowerSourceMonitor>.fromOpaque(context).takeUnretainedValue()
                DispatchQueue.main.async { monitor.fire() }
            }, context)?.takeRetainedValue() else { return }
            source = created
            CFRunLoopAddSource(CFRunLoopGetMain(), created, .commonModes)
        } else if !wanted, let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            CFRunLoopSourceInvalidate(source)
            self.source = nil
        }
    }

    private func fire() {
        lock.lock(); let current = Array(handlers.values); lock.unlock()
        current.forEach { $0() }
    }
}
