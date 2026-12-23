import Foundation
import AppKit
import CoreMIDI
import GameController

/// One MIDI 1.0 channel-voice message, as AOM triggers see it.
///
/// `status` is the message type without the channel (see `MIDIMessageType`).
/// `number` is the note, controller or program; channel pressure and pitch bend
/// have none and report 0. `value` is the velocity, controller value or
/// pressure (0…127), the program number for Program Change, or the 14-bit pitch
/// bend (0…16383, centre 8192).
struct MIDIInputMessage: Equatable {
    var status: Int
    var channel: Int
    var number: Int
    var value: Int
}

/// MIDI 1 byte-stream decoder for every channel-voice message: Note Off/On,
/// Poly Pressure, Control Change, Program Change, Channel Pressure and Pitch
/// Bend. Running status and incomplete messages are kept between packets.
/// Realtime bytes (F8–FF) may appear anywhere, even inside another message,
/// and change nothing. SysEx (F0…F7) and the other system-common messages are
/// skipped and cancel running status, as the MIDI 1.0 specification requires.
struct MIDIMessageDecoder {
    private var status: UInt8?
    private var payload: [UInt8] = []

    /// Data bytes that follow a channel-voice status byte.
    static func dataLength(_ type: UInt8) -> Int { type == 0xC0 || type == 0xD0 ? 1 : 2 }

    mutating func consume(_ bytes: [UInt8]) -> [MIDIInputMessage] {
        var messages: [MIDIInputMessage] = []
        for byte in bytes {
            if byte >= 0xF8 { continue }
            if byte & 0x80 != 0 {
                // A new status byte also ends an unfinished message or a SysEx
                // dump that lost its F7.
                payload.removeAll(keepingCapacity: true)
                status = byte < 0xF0 ? byte : nil
                continue
            }
            guard let status else { continue } // SysEx or system-common data, or no status yet
            payload.append(byte)
            let type = status & 0xF0
            guard payload.count == Self.dataLength(type) else { continue }
            let channel = Int(status & 0x0F) + 1
            let first = Int(payload[0])
            switch type {
            case 0x90 where payload[1] == 0:
                messages.append(MIDIInputMessage(status: 0x80, channel: channel, number: first, value: 0))
            case 0x80, 0x90, 0xA0, 0xB0:
                messages.append(MIDIInputMessage(status: Int(type), channel: channel, number: first, value: Int(payload[1])))
            case 0xC0:
                messages.append(MIDIInputMessage(status: 0xC0, channel: channel, number: first, value: first))
            case 0xD0:
                messages.append(MIDIInputMessage(status: 0xD0, channel: channel, number: 0, value: first))
            default: // 0xE0: least significant 7 bits first
                messages.append(MIDIInputMessage(status: 0xE0, channel: channel, number: 0, value: first | Int(payload[1]) << 7))
            }
            payload.removeAll(keepingCapacity: true) // running status: the status byte stays
        }
        return messages
    }
}

/// Public CoreMIDI input port, dynamically reconnecting when sources change.
final class MIDIInputMonitor {
    private var client = MIDIClientRef()
    private var port = MIDIPortRef()
    private var sources: [MIDIEndpointRef] = []
    /// Read when the sources change; macOS tells of a new name the same way.
    private var names: [MIDIEndpointRef: String] = [:]
    private var decoders: [MIDIEndpointRef: MIDIMessageDecoder] = [:]
    private let emit: (SystemSignal) -> Void
    init(emit: @escaping (SystemSignal) -> Void) { self.emit = emit }
    func start() {
        guard client == 0 else { return }
        guard MIDIClientCreateWithBlock("AllOfMacOS" as CFString, &client, { [weak self] _ in
            DispatchQueue.main.async { self?.reconnect() }
        }) == noErr else { return }
        let result = MIDIInputPortCreateWithBlock(client, "AOM MIDI Input" as CFString, &port) { [weak self] list, context in
            let bytes = Self.packetBytes(list)
            guard !bytes.isEmpty else { return }
            let source = MIDIEndpointRef(UInt(bitPattern: context))
            DispatchQueue.main.async { self?.receive(bytes, source: source) }
        }
        guard result == noErr else { stop(); return }
        reconnect()
    }
    /// The bytes a trigger can come of. 9.2 (re-review 15-21): a clock (24 to
    /// the beat) and a device's sign of life (three a second) are no message
    /// of these, and each went to the main thread, where it had the device's
    /// name read.
    static func packetBytes(_ list: UnsafePointer<MIDIPacketList>) -> [UInt8] {
        var bytes: [UInt8] = []
        var packet = UnsafeRawPointer(list).advanced(by: MemoryLayout<MIDIPacketList>.offset(of: \.packet)!).assumingMemoryBound(to: MIDIPacket.self)
        for _ in 0..<list.pointee.numPackets {
            let data = UnsafeRawPointer(packet).advanced(by: MemoryLayout<MIDIPacket>.offset(of: \.data)!)
            bytes.append(contentsOf: UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self),
                                                         count: Int(packet.pointee.length)).lazy.filter { $0 < 0xF8 })
            packet = UnsafePointer(MIDIPacketNext(packet))
        }
        return bytes
    }
    func stop() {
        if port != 0 { MIDIPortDispose(port); port = 0 }
        if client != 0 { MIDIClientDispose(client); client = 0 }
        sources.removeAll(); decoders.removeAll(); names.removeAll()
    }
    deinit { stop() }
    private static func name(of source: MIDIEndpointRef) -> String {
        var value: Unmanaged<CFString>?
        MIDIObjectGetStringProperty(source, kMIDIPropertyDisplayName, &value)
        return value?.takeRetainedValue() as String? ?? "MIDI"
    }
    private func reconnect() {
        guard port != 0 else { return }
        let next = (0..<MIDIGetNumberOfSources()).map { MIDIGetSource($0) }.filter { $0 != 0 }
        for source in sources where !next.contains(source) { MIDIPortDisconnectSource(port, source); decoders[source] = nil }
        for source in next where !sources.contains(source) {
            MIDIPortConnectSource(port, source, UnsafeMutableRawPointer(bitPattern: UInt(source)))
        }
        sources = next
        names.removeAll()
        for source in next { names[source] = Self.name(of: source) }
    }
    private func receive(_ bytes: [UInt8], source: MIDIEndpointRef) {
        guard client != 0 else { return }
        let messages = decoders[source, default: MIDIMessageDecoder()].consume(bytes)
        guard !messages.isEmpty else { return }
        let name = names[source] ?? Self.name(of: source)
        for message in messages {
            emit(.midi(device: name, status: message.status, channel: message.channel, number: message.number, value: message.value))
        }
    }
}

/// Public GameController driver. Only controls actually exposed by the attached
/// extended gamepad are registered. Threshold crossings generate press/release.
final class GamepadInputMonitor {
    private let emit: (SystemSignal) -> Void
    private var tokens: [NSObjectProtocol] = []
    private var controllers: [GCController] = []
    private var started = false
    private var previousBackgroundSetting = false
    init(emit: @escaping (SystemSignal) -> Void) { self.emit = emit }
    func start() {
        guard !started else { return }; started = true
        previousBackgroundSetting = GCController.shouldMonitorBackgroundEvents
        GCController.shouldMonitorBackgroundEvents = true
        for name in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            tokens.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.reconnect() })
        }
        reconnect()
    }
    func stop() {
        guard started else { return }; started = false
        tokens.forEach(NotificationCenter.default.removeObserver); tokens.removeAll()
        controllers.forEach { $0.extendedGamepad?.valueChangedHandler = nil; $0.microGamepad?.valueChangedHandler = nil }; controllers.removeAll()
        GCController.shouldMonitorBackgroundEvents = previousBackgroundSetting
    }
    deinit { stop() }
    private func reconnect() {
        controllers.forEach { $0.extendedGamepad?.valueChangedHandler = nil; $0.microGamepad?.valueChangedHandler = nil }
        controllers = GCController.controllers()
        for controller in controllers {
            controller.handlerQueue = .main
            if controller.extendedGamepad == nil, let micro = controller.microGamepad {
                micro.reportsAbsoluteDpadValues = true
                let name = controller.vendorName ?? "Remote"
                var controls = GamepadControls([.button("a", micro.buttonA), .button("x", micro.buttonX), .pad(micro.dpad)])
                micro.valueChangedHandler = { [weak self] _, part in
                    for (control, pressed) in controls.changes(of: part) {
                        DispatchQueue.main.async { self?.emit(.gamepad(device: name, control: control, pressed: pressed)) }
                    }
                }
            }
            guard let pad = controller.extendedGamepad else { continue }
            let name = controller.vendorName ?? "Gamepad"
            var parts: [GamepadControls.Part] = [
                .button("a", pad.buttonA), .button("b", pad.buttonB), .button("x", pad.buttonX), .button("y", pad.buttonY),
                .button("leftShoulder", pad.leftShoulder), .button("rightShoulder", pad.rightShoulder),
                .trigger("leftTrigger", pad.leftTrigger), .trigger("rightTrigger", pad.rightTrigger),
                .pad(pad.dpad), .button("menu", pad.buttonMenu),
                .stick("leftStick", pad.leftThumbstick), .stick("rightStick", pad.rightThumbstick)]
            for (name, button) in [("options", pad.buttonOptions), ("leftThumbstick", pad.leftThumbstickButton),
                                   ("rightThumbstick", pad.rightThumbstickButton)] {
                if let button { parts.append(.button(name, button)) }
            }
            var controls = GamepadControls(parts)
            pad.valueChangedHandler = { [weak self] _, part in
                for (control, pressed) in controls.changes(of: part) {
                    DispatchQueue.main.async { self?.emit(.gamepad(device: name, control: control, pressed: pressed)) }
                }
            }
        }
    }
}

/// The controls of a gamepad by the part they are read from. 9.2 (re-review
/// 15-22): a stick tells of each hair's breadth it moves, and each made a list
/// of all 24 controls. Only the part that moved is looked at.
struct GamepadControls {
    typealias Control = (name: String, isPressed: () -> Bool)

    struct Part {
        /// What GameController may name when this part moves.
        let elements: [AnyObject]
        let controls: [Control]

        static func button(_ name: String, _ button: GCControllerButtonInput) -> Part {
            Part(elements: [button], controls: [(name, { button.isPressed })])
        }

        /// Pressed from half way down.
        static func trigger(_ name: String, _ trigger: GCControllerButtonInput) -> Part {
            Part(elements: [trigger], controls: [(name, { trigger.value >= 0.5 })])
        }

        static func pad(_ pad: GCControllerDirectionPad) -> Part {
            Part(elements: [pad, pad.xAxis, pad.yAxis, pad.up, pad.down, pad.left, pad.right],
                 controls: [("up", { pad.up.isPressed }), ("down", { pad.down.isPressed }),
                            ("left", { pad.left.isPressed }), ("right", { pad.right.isPressed })])
        }

        static func stick(_ name: String, _ stick: GCControllerDirectionPad) -> Part {
            Part(elements: [stick, stick.xAxis, stick.yAxis, stick.up, stick.down, stick.left, stick.right],
                 controls: [(name + "Up", { stick.yAxis.value >= 0.5 }), (name + "Down", { stick.yAxis.value <= -0.5 }),
                            (name + "Left", { stick.xAxis.value <= -0.5 }), (name + "Right", { stick.xAxis.value >= 0.5 })])
        }
    }

    private var pressed: [[Bool]]
    private let parts: [Part]
    private let indices: [ObjectIdentifier: Int]

    init(_ parts: [Part]) {
        self.parts = parts
        pressed = parts.map { Array(repeating: false, count: $0.controls.count) }
        indices = Dictionary(parts.enumerated().flatMap { index, part in part.elements.map { (ObjectIdentifier($0), index) } },
                             uniquingKeysWith: { first, _ in first })
    }

    /// The controls pressed or let go since the last look. A part nobody
    /// knows has them all looked at.
    mutating func changes(of element: AnyObject) -> [(name: String, pressed: Bool)] {
        let moved = indices[ObjectIdentifier(element)].map { $0..<$0 + 1 } ?? parts.indices
        var found: [(name: String, pressed: Bool)] = []
        for part in moved {
            for (index, control) in parts[part].controls.enumerated() {
                let now = control.isPressed()
                guard now != pressed[part][index] else { continue }
                pressed[part][index] = now
                found.append((control.name, now))
            }
        }
        return found
    }
}

/// Force Touch pressure from AppKit's public pressure events
/// (`NSEvent.EventType.pressure`), observed for other apps and inside AOM.
/// A left-button release reports stage 0, so a press always ends even when
/// the final pressure event is not delivered. Readings that change neither
/// the stage nor the pressure by 1 % are dropped. Handlers run on the main
/// queue; nothing here touches the multitouch callback thread.
final class ForceTouchPressureMonitor {
    private let emit: (SystemSignal) -> Void
    private var monitors: [Any] = []
    private var last: (stage: Int, pressure: Double)?
    init(emit: @escaping (SystemSignal) -> Void) { self.emit = emit }

    func start() {
        guard monitors.isEmpty else { return }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.pressure, .leftMouseUp], handler: { [weak self] in self?.receive($0) }) {
            monitors.append(monitor)
        }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: [.pressure, .leftMouseUp], handler: { [weak self] event in
            self?.receive(event); return event
        }) { monitors.append(monitor) }
    }
    func stop() { monitors.forEach(NSEvent.removeMonitor); monitors.removeAll(); last = nil }
    deinit { stop() }

    private func receive(_ event: NSEvent) {
        if event.type == .leftMouseUp { forward(stage: 0, pressure: 0); return }
        guard event.type == .pressure else { return }
        forward(stage: event.stage, pressure: Double(event.pressure))
    }

    /// Test seam for the filtering above.
    func forward(stage: Int, pressure: Double) {
        let stage = min(max(stage, 0), 2)
        let pressure = stage == 0 ? 0 : (pressure.isFinite ? min(max(pressure, 0), 1) : 0)
        if let last, last.stage == stage, abs(last.pressure - pressure) < 0.01 { return }
        last = (stage, pressure)
        emit(.forceTouch(stage: stage, pressure: pressure))
    }
}
