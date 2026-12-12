import Foundation
import IOKit.hid

private let pointerKeyLog = AOMApp.log("mouse")

/// 7.46: tells a mouse's side button from the keyboard when the mouse sends
/// keyboard keys. The UGREEN receiver (2b89:0912) sends ⌃← / ⌃→ for its side
/// buttons, so AOM's key tap sees a keyboard shortcut and sent its Back (⌘[)
/// to whatever app was in front — not the window the pointer was on.
///
/// This watches the keyboard page of pointer devices only: the known
/// composite receivers, and devices with a mouse collection that are not also
/// a keyboard. A keyboard's own keys are never delivered (the manager matches
/// those devices only). It keeps the time of each key's last press and nothing
/// else — no characters, no sequence, nothing written anywhere.
public final class PointerKeyOrigin {
    public static let shared = PointerKeyOrigin()

    private var manager: IOHIDManager?
    private var classification: [IOHIDDevice: Bool] = [:]
    private var lastDown: [UInt32: TimeInterval] = [:]
    private var lastAnyDown: TimeInterval = -.infinity
    /// Injectable for tests.
    public var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    public var isRunning: Bool { manager != nil }

    public init() {}

    /// Starts or stops the watch. Off unless a shortcut needs it.
    public func setActive(_ active: Bool) {
        if active { start() } else { stop() }
    }

    private func start() {
        guard manager == nil else { return }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let devices: [[String: Int]] = [
            [kIOHIDVendorIDKey: 0x2b89, kIOHIDProductIDKey: 0x0912],
            [kIOHIDDeviceUsagePageKey: 1, kIOHIDDeviceUsageKey: 2],
        ]
        IOHIDManagerSetDeviceMatchingMultiple(manager, devices as CFArray)
        IOHIDManagerSetInputValueMatching(manager, [kIOHIDElementUsagePageKey: 7] as CFDictionary)
        IOHIDManagerRegisterInputValueCallback(manager, { context, result, _, value in
            guard result == kIOReturnSuccess, let context else { return }
            let owner = Unmanaged<PointerKeyOrigin>.fromOpaque(context).takeUnretainedValue()
            let element = IOHIDValueGetElement(value)
            guard IOHIDElementGetUsagePage(element) == 7, IOHIDValueGetIntegerValue(value) != 0 else { return }
            let usage = IOHIDElementGetUsage(element)
            // 0x04…0xDF are keys; 0xE0…0xE7 are the modifiers the mouse holds with them.
            guard (0x04...0xDF).contains(usage), owner.isPointer(IOHIDElementGetDevice(element)) else { return }
            owner.record(usage: usage)
        }, Unmanaged.passUnretained(self).toOpaque())
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            guard let context else { return }
            Unmanaged<PointerKeyOrigin>.fromOpaque(context).takeUnretainedValue().classification[device] = nil
        }, Unmanaged.passUnretained(self).toOpaque())
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        let opened = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        guard opened == kIOReturnSuccess else {
            // No Input Monitoring: the shortcut keeps acting on the front app.
            // 7.46: say so once in the log; it was silent.
            pointerKeyLog.error("Cannot tell mouse keys from the keyboard (\(opened)); mouse Back acts on the front app")
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            return
        }
        self.manager = manager
    }

    private func stop() {
        guard let manager else { return }
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager = nil
        classification.removeAll()
        lastDown.removeAll()
        lastAnyDown = -.infinity
    }

    private func isPointer(_ device: IOHIDDevice) -> Bool {
        if let known = classification[device] { return known }
        let vendor = (IOHIDDeviceGetProperty(device, kIOHIDVendorIDKey as CFString) as? NSNumber)?.intValue ?? 0
        let product = (IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? NSNumber)?.intValue ?? 0
        let result = Self.isPointerDevice(vendor: vendor, product: product,
                                          hasMouse: IOHIDDeviceConformsTo(device, 1, 2),
                                          hasKeyboard: IOHIDDeviceConformsTo(device, 1, 6))
        classification[device] = result
        return result
    }

    /// Pure: a known composite mouse receiver, or a mouse that is not also a
    /// keyboard (a keyboard with a built-in touchpad keeps its keys).
    public static func isPointerDevice(vendor: Int, product: Int, hasMouse: Bool, hasKeyboard: Bool) -> Bool {
        MouseSideButtonHID.isKnownCompositeReceiver(vendor: vendor, product: product) || (hasMouse && !hasKeyboard)
    }

    /// Test seam and the callback's only effect.
    public func record(usage: UInt32) {
        let time = now()
        lastDown[usage] = time
        lastAnyDown = time
    }

    /// True when a pointer device pressed the key for `keyCode` (a virtual key
    /// code) within `tolerance` seconds of `time`.
    public func pressed(keyCode: UInt16, near time: TimeInterval, tolerance: TimeInterval = 0.25) -> Bool {
        let at: TimeInterval
        if let usage = Self.usage(forKeyCode: keyCode) { at = lastDown[usage] ?? -.infinity } else { at = lastAnyDown }
        return abs(at - time) <= tolerance
    }

    /// Pure: the HID keyboard usage for the virtual keys a mouse button is
    /// usually set to send; nil for others (then any recent key counts).
    public static func usage(forKeyCode keyCode: UInt16) -> UInt32? {
        let table: [UInt16: UInt32] = [
            123: 0x50, 124: 0x4F, 125: 0x51, 126: 0x52, // ← → ↓ ↑
            33: 0x2F, 30: 0x30,                       // [ ]
            115: 0x4A, 119: 0x4D, 116: 0x4B, 121: 0x4E, // Home End PageUp PageDown
            48: 0x2B, 36: 0x28, 53: 0x29, 49: 0x2C, 51: 0x2A, // Tab Return Esc Space Delete
        ]
        return table[keyCode]
    }
}
