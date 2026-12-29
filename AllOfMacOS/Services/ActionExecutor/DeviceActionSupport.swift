import AOMCore
import AppKit
import ApplicationServices
import Carbon
import CoreMIDI

enum InputSources {
    struct Source: Identifiable, Equatable {
        let id: String
        let name: String
    }

    static func enabled() -> [Source] { list().map(\.source) }

    private static func list() -> [(source: Source, ref: TISInputSource)] {
        let filter = [kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as String,
                      kTISPropertyInputSourceIsSelectCapable as String: true] as [String: Any]
        guard let sources = TISCreateInputSourceList(filter as CFDictionary, false)?.takeRetainedValue() as? [TISInputSource] else { return [] }
        return sources.compactMap { ref in
            guard let id = property(ref, kTISPropertyInputSourceID) else { return nil }
            return (Source(id: id, name: property(ref, kTISPropertyLocalizedName) ?? id), ref)
        }
    }

    private static func property(_ source: TISInputSource, _ key: CFString) -> String? {
        guard let raw = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    }

    static func currentID() -> String? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return nil }
        return property(source, kTISPropertyInputSourceID)
    }

    /// An empty request cycles to the next enabled source; otherwise an exact
    /// identifier wins over a case-insensitive name.
    static func target(for wanted: String?, in sources: [Source], current: String?) -> Source? {
        let request = (wanted ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sources.isEmpty else { return nil }
        if request.isEmpty {
            let index = sources.firstIndex { $0.id == current } ?? -1
            return sources[(index + 1) % sources.count]
        }
        return sources.first { $0.id == request } ?? sources.first { $0.name.caseInsensitiveCompare(request) == .orderedSame }
    }

    static func select(_ wanted: String?) -> Source? {
        let all = list()
        guard let chosen = target(for: wanted, in: all.map(\.source), current: currentID()),
              let ref = all.first(where: { $0.source == chosen })?.ref,
              TISSelectInputSource(ref) == noErr else { return nil }
        return chosen
    }
}

enum DisplayMirroring {
    /// The master each display should get: unmirror all when any display is in
    /// a mirror set, otherwise mirror every other display to the main one.
    static func plan(displays: [CGDirectDisplayID], main: CGDirectDisplayID, anyMirrored: Bool) -> [(CGDirectDisplayID, CGDirectDisplayID)] {
        displays.filter { $0 != main }.map { ($0, anyMirrored ? kCGNullDirectDisplay : main) }
    }

    static func toggle() -> Bool {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 1 else { return false }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success else { return false }
        let mirrored = displays.contains { CGDisplayIsInMirrorSet($0) != 0 }
        return DisplayControlService.configureDisplays { config in
            for (display, master) in plan(displays: displays, main: CGMainDisplayID(), anyMirrored: mirrored) {
                guard CGConfigureDisplayMirrorOfDisplay(config, display, master) == .success else { return false }
            }
            return true
        }
    }
}

// MARK: - MIDI

enum MIDIMessage {
    enum Kind: String, CaseIterable, Identifiable {
        case noteOn, noteOff, controlChange, programChange
        var title: String {
            switch self {
            case .noteOn: return "Note On"
            case .noteOff: return "Note Off"
            case .controlChange: return "Control Change"
            case .programChange: return "Program Change"
            }
        }
    }

    /// MIDI 1.0 bytes. Channel is 1…16; numbers are clamped to 0…127.
    static func bytes(_ kind: Kind, channel: Int, number: Int, value: Int) -> [UInt8] {
        let channel = UInt8(min(16, max(1, channel)) - 1)
        let number = UInt8(min(127, max(0, number)))
        let value = UInt8(min(127, max(0, value)))
        switch kind {
        case .noteOn: return [0x90 | channel, number, value]
        case .noteOff: return [0x80 | channel, number, value]
        case .controlChange: return [0xB0 | channel, number, value]
        case .programChange: return [0xC0 | channel, number]
        }
    }

    /// A MIDI 1.0 channel-voice message as one Universal MIDI Packet word
    /// (message type 2, group 0), the form CoreMIDI's event lists carry.
    static func universalPacket(_ bytes: [UInt8]) -> UInt32 {
        let status = UInt32(bytes.first ?? 0)
        let data1 = UInt32(bytes.count > 1 ? bytes[1] : 0)
        let data2 = UInt32(bytes.count > 2 ? bytes[2] : 0)
        return 0x2000_0000 | (status << 16) | (data1 << 8) | data2
    }
}

/// AOM's virtual MIDI source, created on first use. Other apps see it as
/// "All of MacOS" in their MIDI input lists.
final class MIDIOutput {
    static let shared = MIDIOutput()
    private let lock = NSLock()
    private var client = MIDIClientRef()
    private var source = MIDIEndpointRef()

    func send(_ bytes: [UInt8]) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if client == 0, MIDIClientCreateWithBlock("All of MacOS" as CFString, &client, nil) != noErr { client = 0; return false }
        if source == 0, MIDISourceCreateWithProtocol(client, "All of MacOS" as CFString, ._1_0, &source) != noErr { source = 0; return false }
        var list = MIDIEventList()
        var word = MIDIMessage.universalPacket(bytes)
        let packet = MIDIEventListInit(&list, ._1_0)
        // One word always fits an empty list, so the returned packet is not needed.
        _ = MIDIEventListAdd(&list, MemoryLayout<MIDIEventList>.size, packet, 0, 1, &word)
        return MIDIReceivedEventList(source, &list) == noErr
    }
}

enum ColorHex {
    static func string(_ color: NSColor) -> String {
        // Pattern and catalog colors without an sRGB form would raise on component access.
        guard let srgb = color.usingColorSpace(.sRGB) else { return "#000000" }
        func byte(_ component: CGFloat) -> Int { Int((min(1, max(0, component)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(srgb.redComponent), byte(srgb.greenComponent), byte(srgb.blueComponent))
    }
}

// MARK: - Safe DDC input targeting

/// Never choose a random external monitor when a KVM shortcut lacks a target:
/// switching the wrong input could leave a machine without a visible display.
enum DisplayInputTargeting {
    struct Screen {
        var id: CGDirectDisplayID
        var frame: CGRect
    }

    static func choose(externalIDs: [CGDirectDisplayID], screens: [Screen],
                       pointer: CGPoint, focusedScreenID: CGDirectDisplayID?) -> CGDirectDisplayID? {
        // Exact hit wins; the second pass accepts a one-point screen corner.
        if let exact = screens.first(where: { externalIDs.contains($0.id) && NSMouseInRect(pointer, $0.frame, false) }) {
            return exact.id
        }
        if let edge = screens.first(where: { externalIDs.contains($0.id) &&
            $0.frame.insetBy(dx: -1, dy: -1).contains(pointer) }) { return edge.id }
        if let focusedScreenID, externalIDs.contains(focusedScreenID) { return focusedScreenID }
        return externalIDs.count == 1 ? externalIDs[0] : nil
    }

    /// AX window bounds use top-left coordinates. A bounded AX read is only
    /// needed when the pointer is on the Mac's internal display and there are
    /// multiple external outputs. It never activates an app or changes focus.
    static func focusedWindowScreenID(screens: [Screen], primaryHeight: CGFloat) -> CGDirectDisplayID? {
        guard AXIsProcessTrusted(), let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        let app = AOMAX.app(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        guard let element = AOMAX.element(app, kAXFocusedWindowAttribute) else { return nil }
        AXUIElementSetMessagingTimeout(element, 0.15)
        guard let frame = AOMAX.frame(of: element),
              frame.size.width > 0, frame.size.height > 0 else { return nil }
        let origin = frame.origin, extent = frame.size
        let centre = CGPoint(x: origin.x + extent.width / 2,
                             y: primaryHeight - origin.y - extent.height / 2)
        return screens.first(where: { $0.frame.contains(centre) })?.id
    }
}
