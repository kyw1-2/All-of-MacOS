import AppKit

/// 7.27: NSEvent monitors that are removed when their owner goes away.
/// Nine files paired global and local monitors by hand and some forgot to
/// remove them in deinit.
final class EventMonitorBag {
    private var monitors: [Any] = []

    init() {}

    /// A global monitor (other apps' events).
    func addGlobal(_ mask: NSEvent.EventTypeMask, handler: @escaping (NSEvent) -> Void) {
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: handler) { monitors.append(monitor) }
    }

    /// A local monitor (AOM's own events); return nil to swallow.
    func addLocal(_ mask: NSEvent.EventTypeMask, handler: @escaping (NSEvent) -> NSEvent?) {
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: mask, handler: handler) { monitors.append(monitor) }
    }

    /// Both, with one handler that never swallows.
    func addBoth(_ mask: NSEvent.EventTypeMask, handler: @escaping (NSEvent) -> Void) {
        addGlobal(mask, handler: handler)
        addLocal(mask) { handler($0); return $0 }
    }

    var isEmpty: Bool { monitors.isEmpty }

    func removeAll() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }

    deinit { removeAll() }
}

/// 7.27: a CGEvent tap whose teardown is complete and happens exactly once:
/// disabled, invalidated (the mach port and the WindowServer registration go
/// now) and its source removed from the run loop it joined. Several taps
/// skipped the invalidate.
final class ManagedEventTap {
    private(set) var port: CFMachPort?
    private var source: CFRunLoopSource?

    /// nil when macOS refuses the tap (no Accessibility or Input Monitoring).
    init?(location: CGEventTapLocation = .cgSessionEventTap, place: CGEventTapPlacement = .headInsertEventTap,
          options: CGEventTapOptions = .defaultTap, mask: CGEventMask,
          callback: @escaping CGEventTapCallBack, userInfo: UnsafeMutableRawPointer? = nil) {
        guard let port = CGEvent.tapCreate(tap: location, place: place, options: options,
                                           eventsOfInterest: mask, callback: callback, userInfo: userInfo) else { return nil }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
            CFMachPortInvalidate(port)
            return nil
        }
        self.port = port
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    /// After tapDisabledByTimeout / ByUserInput.
    func reenable() { if let port { CGEvent.tapEnable(tap: port, enable: true) } }

    var isEnabled: Bool { port.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    func invalidate() {
        if let port {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        port = nil; source = nil
    }

    deinit { invalidate() }
}
