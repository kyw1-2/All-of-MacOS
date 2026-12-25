import AppKit
import Carbon.HIToolbox

/// The digits 1–9 with some modifiers as system hot keys, registered only
/// while they mean something: a file dialog's favourites, the workspaces
/// (9.5). A combination another app already holds is skipped.
@MainActor
public final class AOMDigitHotKeys {
    /// ⌘⌥1–9 for the first nine favourites, while a dialog is attached, so the
    /// dialog never sees the keys.
    public static let dialog = AOMDigitHotKeys(signature: 0x414F_4D46) // "AOMF"
    public static let workspaces = AOMDigitHotKeys(signature: 0x414F_4D57) // "AOMW"

    /// Digit row key codes for 1…9.
    public static let digitKeyCodes: [UInt32] = [UInt32(kVK_ANSI_1), UInt32(kVK_ANSI_2), UInt32(kVK_ANSI_3),
                                                 UInt32(kVK_ANSI_4), UInt32(kVK_ANSI_5), UInt32(kVK_ANSI_6),
                                                 UInt32(kVK_ANSI_7), UInt32(kVK_ANSI_8), UInt32(kVK_ANSI_9)]

    /// The place of the modifiers in what was registered, and the digit's, from 0.
    public var onPress: ((Int, Int) -> Void)?
    private let signature: OSType
    private var handler: EventHandlerRef?
    private var references: [EventHotKeyRef] = []

    private init(signature: OSType) { self.signature = signature }

    /// Registers the first `count` digits (at most nine) with each of the
    /// Carbon modifiers. Tells how many of them macOS refused.
    @discardableResult
    public func register(count: Int, modifiers: [Int]) -> Int {
        unregister()
        guard count > 0, !modifiers.isEmpty else { return 0 }
        installHandlerIfNeeded()
        guard handler != nil else { return min(9, count) * modifiers.count }
        var refused = 0
        for (set, flags) in modifiers.enumerated() {
            for index in 0..<min(9, count) {
                var reference: EventHotKeyRef?
                let id = EventHotKeyID(signature: signature, id: UInt32(set * 10 + index + 1))
                if RegisterEventHotKey(Self.digitKeyCodes[index], UInt32(flags), id, GetApplicationEventTarget(), 0, &reference) == noErr,
                   let reference { references.append(reference) } else { refused += 1 }
            }
        }
        return refused
    }

    public func unregister() {
        for reference in references { UnregisterEventHotKey(reference) }
        references.removeAll()
    }

    private func installHandlerIfNeeded() {
        guard handler == nil else { return }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var hotKey = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKey) == noErr else { return OSStatus(eventNotHandledErr) }
            // Both live as long as AOM does.
            let keys = Unmanaged<AOMDigitHotKeys>.fromOpaque(context).takeUnretainedValue()
            guard hotKey.signature == keys.signature else { return OSStatus(eventNotHandledErr) }
            let id = Int(hotKey.id)
            DispatchQueue.main.async { MainActor.assumeIsolated { keys.onPress?(id / 10, id % 10 - 1) } }
            return OSStatus(noErr)
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
        if status != noErr { handler = nil }
    }
}
