import Foundation
import IOKit

/// Told by IOKit, on the main queue, when a device of one kind comes or goes, for
/// as long as this is kept. What is attached already when it starts isn't told.
public final class AOMDeviceWatch {
    /// What the C callback gets: safe to use after the watch is gone.
    private final class Side {
        weak var watch: AOMDeviceWatch?
        let connected: Bool
        init(_ watch: AOMDeviceWatch, connected: Bool) { self.watch = watch; self.connected = connected }
    }

    private let told: (_ device: io_service_t, _ connected: Bool) -> Void
    private var port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    private var sides: [Side] = []

    /// `className`: IOKit's class, such as "IOUSBHostDevice".
    public init(_ className: String, told: @escaping (_ device: io_service_t, _ connected: Bool) -> Void) {
        self.told = told
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.port = port
        IONotificationPortSetDispatchQueue(port, .main)
        for (notification, connected) in [(kIOFirstMatchNotification, true), (kIOTerminatedNotification, false)] {
            let side = Side(self, connected: connected)
            sides.append(side)
            var iterator: io_iterator_t = 0
            let status = IOServiceAddMatchingNotification(port, notification, IOServiceMatching(className), { context, iterator in
                guard let context else { return }
                let side = Unmanaged<Side>.fromOpaque(context).takeUnretainedValue()
                AOMDeviceWatch.empty(iterator) { side.watch?.told($0, side.connected) }
            }, Unmanaged.passUnretained(side).toOpaque(), &iterator)
            guard status == KERN_SUCCESS else { continue }
            // Emptied, it tells the next one.
            Self.empty(iterator) { _ in }
            iterators.append(iterator)
        }
    }

    deinit {
        let port = port, iterators = iterators, sides = sides
        func end() {
            iterators.forEach { IOObjectRelease($0) }
            if let port { IONotificationPortDestroy(port) }
            // 7.27: a callback already on its way to main still reads its side.
            DispatchQueue.main.async { withExtendedLifetime(sides) {} }
        }
        // The port tells on main, so it ends there.
        if Thread.isMainThread { end() } else { DispatchQueue.main.async { end() } }
    }

    private static func empty(_ iterator: io_iterator_t, _ work: (io_service_t) -> Void) {
        while case let device = IOIteratorNext(iterator), device != 0 {
            work(device)
            IOObjectRelease(device)
        }
    }
}
