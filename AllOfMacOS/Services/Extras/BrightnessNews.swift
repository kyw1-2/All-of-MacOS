import AOMCore
import AppKit

/// 9.4: told when the built-in screen's brightness changes, by macOS itself. The
/// function for it has no header; where it is missing or stays silent, the
/// brightness is looked at instead, for as long as this is kept.
@MainActor
final class BrightnessNews {
    private typealias Callback = @convention(c) (UnsafeRawPointer?, UnsafeRawPointer?, UnsafeRawPointer?, UnsafeRawPointer?, UnsafeRawPointer?) -> Void
    private typealias Register = @convention(c) (UInt32, UInt, Callback) -> Int32
    private typealias Unregister = @convention(c) (UInt32, UInt) -> Int32

    private static let functions: (register: Register, unregister: Unregister)? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW),
              let register = dlsym(handle, "DisplayServicesRegisterForBrightnessChangeNotifications"),
              let unregister = dlsym(handle, "DisplayServicesUnregisterForBrightnessChangeNotifications") else { return nil }
        return (unsafeBitCast(register, to: Register.self), unsafeBitCast(unregister, to: Unregister.self))
    }()

    /// Everyone who listens now; what macOS calls has no room for an owner.
    private static let listeners = NSHashTable<BrightnessNews>.weakObjects()

    private let display: CGDirectDisplayID
    private let told: () -> Void
    private var isRegistered = false
    private var timer: Timer?
    private var last: Float?

    init(of display: CGDirectDisplayID, told: @escaping () -> Void) {
        self.display = display
        self.told = told
        last = DisplayControlService.brightness(display)
        if let functions = Self.functions {
            // None of what it brings is used: the brightness is read afterwards.
            isRegistered = functions.register(display, UInt(display), { _, _, _, _, _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { BrightnessNews.heard() } }
            }) == 0
        }
        Self.listeners.add(self)
        // Registered, it is only looked at until macOS has spoken once.
        let timer = Timer(timeInterval: isRegistered ? 3 : 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func end() {
        timer?.invalidate()
        timer = nil
        Self.listeners.remove(self)
        if isRegistered { _ = Self.functions?.unregister(display, UInt(display)) }
        isRegistered = false
    }

    private static func heard() {
        for listener in listeners.allObjects {
            listener.timer?.invalidate()
            listener.timer = nil
            listener.told()
        }
    }

    private func look() {
        let now = DisplayControlService.brightness(display)
        guard now != last else { return }
        last = now
        told()
    }
}
