import AOMCore
import Foundation
import IOKit.hid

struct GenericHIDFilter: Hashable {
    let vendorID: Int
    let productID: Int
}

/// Opt-in IOHID input: only explicitly configured VID/PID pairs are opened,
/// with nonseizing access. Standard keyboards/mice are excluded to prevent a
/// generic binding from duplicating the ordinary keyboard/mouse monitors.
final class GenericHIDInputMonitor {
    private var manager: IOHIDManager?
    private var values = HIDValueMemory()
    /// What each device is, read when it is connected; nil for a keyboard or
    /// a mouse. A device is held for as long as it is a key here.
    private var devices: [IOHIDDevice: GenericHIDFilter?] = [:]
    private let filters: Set<GenericHIDFilter>
    private let emit: (SystemSignal) -> Void
    /// `kIOReturnNotPermitted`: the person has not allowed Input Monitoring.
    private static let notPermitted = IOReturn(bitPattern: 0xE000_02E2)
    init(filters: Set<GenericHIDFilter>, emit: @escaping (SystemSignal) -> Void) { self.filters = filters; self.emit = emit }
    func start() {
        guard manager == nil, !filters.isEmpty else { return }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching = filters.filter { (1...65535).contains($0.vendorID) && (1...65535).contains($0.productID) }.map {
            [kIOHIDVendorIDKey: $0.vendorID, kIOHIDProductIDKey: $0.productID]
        }
        guard !matching.isEmpty else { return }
        IOHIDManagerSetDeviceMatchingMultiple(manager, matching as CFArray)
        IOHIDManagerRegisterInputValueCallback(manager, { context, result, _, value in
            guard result == kIOReturnSuccess, let context else { return }
            Unmanaged<GenericHIDInputMonitor>.fromOpaque(context).takeUnretainedValue().receive(value)
        }, Unmanaged.passUnretained(self).toOpaque())
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            guard let context else { return }
            Unmanaged<GenericHIDInputMonitor>.fromOpaque(context).takeUnretainedValue().forget(device)
        }, Unmanaged.passUnretained(self).toOpaque())
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        let opened = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        guard opened == kIOReturnSuccess else {
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            // 9.3.1: these automations stayed silent, and nothing said why.
            GestureLog.shared.logFromAnyThread(opened == Self.notPermitted
                ? "HID device automations need Input Monitoring in System Settings › Privacy & Security"
                : "The device of an HID automation could not be opened (\(opened))", level: .error)
            return
        }
        self.manager = manager
    }
    func stop() {
        guard let manager else { return }
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDManagerRegisterInputValueCallback(manager, nil, nil)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, nil)
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone)); self.manager = nil
        values = HIDValueMemory()
        devices.removeAll()
    }
    deinit { stop() }
    private func forget(_ device: IOHIDDevice) {
        devices[device] = nil
        values.forget(device: ObjectIdentifier(device))
    }
    private static func filter(of device: IOHIDDevice) -> GenericHIDFilter? {
        guard !IOHIDDeviceConformsTo(device, UInt32(kHIDPage_GenericDesktop), UInt32(kHIDUsage_GD_Keyboard)),
              !IOHIDDeviceConformsTo(device, UInt32(kHIDPage_GenericDesktop), UInt32(kHIDUsage_GD_Mouse)),
              let vendor = IOHIDDeviceGetProperty(device, kIOHIDVendorIDKey as CFString) as? NSNumber,
              let product = IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? NSNumber else { return nil }
        return GenericHIDFilter(vendorID: vendor.intValue, productID: product.intValue)
    }
    private func receive(_ value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        let device = IOHIDElementGetDevice(element)
        let known: GenericHIDFilter?
        if let kept = devices[device] { known = kept } else {
            known = Self.filter(of: device)
            devices.updateValue(known, forKey: device)
        }
        let integer = IOHIDValueGetIntegerValue(value)
        guard let known, values.isNew(integer, device: ObjectIdentifier(device), element: IOHIDElementGetCookie(element)) else { return }
        emit(.hid(vendorID: known.vendorID, productID: known.productID, usagePage: Int(IOHIDElementGetUsagePage(element)),
                  usage: Int(IOHIDElementGetUsage(element)), value: integer))
    }
}

/// The last value of each part of each device: most of what a device sends is
/// what it sent before. 9.2 (re-review 15-22): that was found out after the
/// device's kind, vendor and product had been read again and put in a string.
struct HIDValueMemory {
    private struct Part: Hashable {
        let device: ObjectIdentifier
        let element: IOHIDElementCookie
    }
    private var last: [Part: Int] = [:]

    mutating func isNew(_ value: Int, device: ObjectIdentifier, element: IOHIDElementCookie) -> Bool {
        last.updateValue(value, forKey: Part(device: device, element: element)) != value
    }

    mutating func forget(device: ObjectIdentifier) { last = last.filter { $0.key.device != device } }
}
