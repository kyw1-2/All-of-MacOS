import AOMCore
import AppKit
import IOKit
import IOKit.hid

// 7.27: the one place AOM posts keyboard, mouse and scroll events, each tagged
// `selfTag` so AOM's own monitors and taps skip them (moved from
// ActionInputSynthesis.swift; every literal 0x475454 now names `selfTag`).
/// Posts events tagged so AOM's own monitors ignore them.
enum SyntheticInput {
    /// 7.54: said once in AOMCore, where the Files dialog helper tags its keys too.
    static let selfTag: Int64 = AOMSyntheticKeys.selfTag

    /// Posts the event and returns whether it can have been delivered: false
    /// for a missing event or when AOM may not post events. The event is
    /// still posted in that case, so a stale permission reading never blocks
    /// input that macOS would accept.
    @discardableResult
    static func post(_ event: CGEvent?, tap: CGEventTapLocation = .cgSessionEventTap) -> Bool {
        guard let event else { return false }
        event.setIntegerValueField(.eventSourceUserData, value: selfTag)
        event.post(tap: tap)
        return ActionPermissions.canPostEvents
    }

    @discardableResult
    static func key(_ code: UInt16, flags: CGEventFlags = [], tap: CGEventTapLocation = .cgSessionEventTap) -> Bool {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false) else { return false }
        down.flags = flags; up.flags = flags
        let pressed = post(down, tap: tap)
        let released = post(up, tap: tap)
        return pressed && released
    }

    /// A key press that doesn't ask macOS whether it may be sent: for the
    /// input thread, which every app's typing waits for.
    static func press(_ code: UInt16) {
        let source = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { continue }
            event.flags = []
            event.setIntegerValueField(.eventSourceUserData, value: selfTag)
            event.post(tap: .cgSessionEventTap)
        }
    }

    @discardableResult
    static func modifier(_ name: String, down: Bool, held: Set<String>) -> Bool {
        guard let info = ModifierKeys.table[name] else { return false }
        let source = CGEventSource(stateID: .hidSystemState)
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: info.keyCode, keyDown: down) else { return false }
        event.type = .flagsChanged
        event.flags = ModifierKeys.flags(held: held)
        return post(event, tap: .cghidEventTap)
    }

    /// Toggles Caps Lock through the HID system. Posting a Caps Lock key event
    /// does not reliably latch the state on current macOS.
    @discardableResult
    static func toggleCapsLock() -> Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(kIOHIDSystemClass))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        var connect: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &connect) == KERN_SUCCESS else { return false }
        defer { IOServiceClose(connect) }
        var state = false
        guard IOHIDGetModifierLockState(connect, Int32(kIOHIDCapsLockState), &state) == KERN_SUCCESS else { return false }
        return IOHIDSetModifierLockState(connect, Int32(kIOHIDCapsLockState), !state) == KERN_SUCCESS
    }
}
