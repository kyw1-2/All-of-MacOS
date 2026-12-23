import AppKit

/// ABI observed on the built-in trackpad and matching MTVector-based layouts.
/// Both normalized and absolute vectors contain POSITION AND VELOCITY (96 bytes).
/// The old 80-byte struct omitted both velocities, then guessed strides by
/// probing memory beyond the callback buffer. Never probe past a known record.
public enum TouchFrameDecoder {
    public static let stride = 96
    /// The pressure a finger reports while it holds the pad down.
    public static let pressPressure: Float = 0.7

    /// How many fingers a frame has on the pad, and whether one presses it,
    /// without building anything: it is read for every frame there is. Nil for
    /// a frame `decode` would refuse for its size or its states.
    public static func touch(_ bytes: UnsafeRawBufferPointer, count: Int) -> (fingers: Int, pressed: Bool)? {
        guard (0...32).contains(count), bytes.count >= count * stride else { return nil }
        var fingers = 0
        var pressed = false
        for i in 0..<count {
            let offset = i * stride
            let state = bytes.loadUnaligned(fromByteOffset: offset + 20, as: Int32.self)
            guard (0...7).contains(state) else { return nil }
            guard state == 3 || state == 4 else { continue }
            fingers += 1
            if bytes.loadUnaligned(fromByteOffset: offset + 64, as: Float.self) >= pressPressure { pressed = true }
        }
        return (fingers, pressed)
    }

    public struct Frame {
        public var contacts: [TouchPoint]
        public var rawCount: Int
        public var states: [Int]
    }
    public static func decode(_ bytes: UnsafeRawBufferPointer, count: Int) -> Frame? {
        guard (0...32).contains(count), bytes.count >= count * stride else { return nil }
        var points: [TouchPoint] = []
        points.reserveCapacity(count)
        var states: [Int] = []
        states.reserveCapacity(count)
        for i in 0..<count {
            let offset = i * stride
            let state = Int(bytes.loadUnaligned(fromByteOffset: offset + 20, as: Int32.self))
            guard (0...7).contains(state) else { return nil }
            states.append(state)
            // 1/2 are approach/hover; 5/6/7 are break/linger/lift. In particular,
            // a nonempty frame of lifted contacts is a ZERO-contact frame.
            guard state == 3 || state == 4 else { continue }
            let id = Int(bytes.loadUnaligned(fromByteOffset: offset + 16, as: Int32.self))
            let x = bytes.loadUnaligned(fromByteOffset: offset + 32, as: Float.self)
            let y = bytes.loadUnaligned(fromByteOffset: offset + 36, as: Float.self)
            let major = bytes.loadUnaligned(fromByteOffset: offset + 60, as: Float.self)
            let force = bytes.loadUnaligned(fromByteOffset: offset + 64, as: Float.self)
            // A linear check: at most 32 contacts, no Set to allocate per frame.
            guard id >= 0, !points.contains(where: { $0.id == id }), x.isFinite, y.isFinite,
                  (0...1).contains(x), (0...1).contains(y), major.isFinite else { return nil }
            // A non-finite or out-of-range force is treated as "no reading"
            // rather than failing the frame: not every trackpad reports it.
            let pressure: Float = force.isFinite ? max(0, min(force, 1)) : 0
            points.append(TouchPoint(id: id, x: x, y: y, size: max(0, min(major / 20, 1)), pressure: pressure))
        }
        return Frame(contacts: points, rawCount: count, states: states)
    }
}

/// 9.1: which of a trackpad's frames are worth a trip to the main queue.
///
/// A finger that moves the pointer sends about a hundred frames a second, and
/// only a one-finger trigger or the touch display looks at them. While neither
/// does, a touch hands on the frame it lands in, every change (another finger,
/// a press, the lift) and, just before a change, the last frame held back, so
/// where the finger got to is known. A touch that has had two fingers is
/// followed to its end, and so is every frame while something follows one.
public struct TouchFrameRelay {
    /// `touch` is nil for a frame the decoder refused.
    public struct Delivery {
        public let touch: TouchFrameDecoder.Frame?
        public let time: Double
    }

    /// Whether something looks at where a single finger goes.
    public var followsOneFinger = true
    private var pads: [UInt: Pad] = [:]

    public init() {}

    /// Forgets every touch: the next frame of each pad goes on.
    public mutating func reset() { pads.removeAll() }

    /// What to hand on for this frame, in order. Both are nil for a frame
    /// that tells nobody anything new.
    public mutating func take(pad: UInt, bytes: UnsafeRawBufferPointer, count: Int,
                              time: Double) -> (before: Delivery?, now: Delivery?) {
        pads[pad, default: Pad()].take(bytes, count: count, time: time, followsOneFinger: followsOneFinger)
    }

    private struct Pad {
        /// The fingers on the pad and whether they pressed it, one frame ago.
        private var last: (fingers: Int, pressed: Bool)?
        /// The most fingers at once since the pad was empty.
        private var most = 0
        /// The bytes of the frame held back; empty when none is.
        private var held: [UInt8] = []
        private var heldTime = 0.0

        mutating func take(_ bytes: UnsafeRawBufferPointer, count: Int, time: Double,
                           followsOneFinger: Bool) -> (before: Delivery?, now: Delivery?) {
            guard let touch = TouchFrameDecoder.touch(bytes, count: count) else {
                return (nil, Delivery(touch: nil, time: time))
            }
            let before = last
            last = touch
            most = touch.fingers == 0 ? 0 : max(most, touch.fingers)
            if let before, before == touch {
                // A pad keeps sending empty frames after the lift.
                if touch.fingers == 0 { return (nil, nil) }
                if most == 1, !touch.pressed, !followsOneFinger {
                    // Kept as bytes, in the room the last one took.
                    held.removeAll(keepingCapacity: true)
                    held.append(contentsOf: UnsafeRawBufferPointer(rebasing: bytes.prefix(count * TouchFrameDecoder.stride)))
                    heldTime = time
                    return (nil, nil)
                }
            }
            defer { held.removeAll(keepingCapacity: true) }
            return (heldBack(), Delivery(touch: TouchFrameDecoder.decode(bytes, count: count), time: time))
        }

        private func heldBack() -> Delivery? {
            guard !held.isEmpty else { return nil }
            return held.withUnsafeBytes { bytes in
                TouchFrameDecoder.decode(bytes, count: bytes.count / TouchFrameDecoder.stride)
                    .map { Delivery(touch: $0, time: heldTime) }
            }
        }
    }
}

/// 9.2 (re-review 08-11): the frames that wait for the main thread. Each was a
/// trip of its own, and they piled up while the main thread was busy: a pause
/// of half a second was followed by fifty frames of a scroll, one by one. One
/// trip takes all that wait, and a frame between two others of the same touch
/// makes room for the next. A finger that lands or lifts and a press always
/// go on.
public struct TouchFrameQueue {
    public struct Item {
        public let device: UInt64
        public let frame: TouchFrameRelay.Delivery

        /// Whether nothing but the fingers' places changed since `other`.
        fileprivate func continues(_ other: Item) -> Bool {
            guard device == other.device, let now = frame.touch?.contacts, let before = other.frame.touch?.contacts else { return false }
            func isPressed(_ contacts: [TouchPoint]) -> Bool { contacts.contains { $0.pressure >= TouchFrameDecoder.pressPressure } }
            return now.count == before.count && zip(now, before).allSatisfy { $0.id == $1.id } && isPressed(now) == isPressed(before)
        }
    }
    private var items: [Item] = []

    public init() {}

    /// True when nothing waited yet: the caller asks for the trip.
    public mutating func add(_ frame: TouchFrameRelay.Delivery, from device: UInt64) -> Bool {
        let item = Item(device: device, frame: frame), wasEmpty = items.isEmpty
        if let last = items.last, items.count >= 2, item.continues(last), last.continues(items[items.count - 2]) {
            items[items.count - 1] = item
        } else {
            items.append(item)
        }
        return wasEmpty
    }

    public mutating func takeAll() -> [Item] {
        defer { items.removeAll(keepingCapacity: true) }
        return items
    }

    public mutating func removeAll() { items.removeAll() }
}

private typealias Device = UnsafeMutableRawPointer
private typealias ContactCallback = @convention(c) (Device?, UnsafeMutableRawPointer?, Int, Double, Int) -> Void
private let sourceLock = NSLock()
private weak var activeSource: MultitouchSource?
private let contactCallback: ContactCallback = { device, raw, count, timestamp, _ in
    sourceLock.lock()
    let source = activeSource
    sourceLock.unlock()
    source?.receive(device: device, raw: raw, count: count, timestamp: timestamp)
}

/// 7.27: the framework is opened once per process and its six functions are
/// resolved once (every 120 Hz frame looked one up with dlsym, and each
/// source's dlopen handle was never closed).
private enum MultitouchSymbols {
    typealias CreateList = @convention(c) () -> Unmanaged<CFArray>
    typealias Register = @convention(c) (Device, ContactCallback) -> Void
    typealias Start = @convention(c) (Device, Int32) -> Int32
    typealias Stop = @convention(c) (Device) -> Int32
    typealias Running = @convention(c) (Device) -> Bool
    typealias DeviceID = @convention(c) (Device, UnsafeMutablePointer<UInt64>) -> Int32

    static let framework = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY)
    private static func symbol<T>(_ name: String, _: T.Type) -> T? {
        guard let framework, let ptr = dlsym(framework, name) else { return nil }
        return unsafeBitCast(ptr, to: T.self)
    }
    static let createList = symbol("MTDeviceCreateList", CreateList.self)
    static let register = symbol("MTRegisterContactFrameCallback", Register.self)
    static let unregister = symbol("MTUnregisterContactFrameCallback", Register.self)
    static let start = symbol("MTDeviceStart", Start.self)
    static let stop = symbol("MTDeviceStop", Stop.self)
    static let isRunning = symbol("MTDeviceIsRunning", Running.self)
    static let deviceID = symbol("MTDeviceGetDeviceID", DeviceID.self)

    static func identifier(_ device: Device) -> UInt64 {
        var id: UInt64 = 0
        if let get = deviceID, get(device, &id) == 0 { return id }
        return UInt64(UInt(bitPattern: device))
    }
}

/// Owns hardware resources only. All recognition happens after a bounded value
/// copy; device callbacks never execute actions, create event taps, or touch UI.
public final class MultitouchSource {
    private var deviceList: CFArray?
    private var devices: [Device] = []
    /// Bumped to drop frames already on their way to main (was a new UUID).
    private var generation: UInt64 = 0
    /// Device IDs looked up once at start; read on the HID thread.
    private var idsByDevice: [UInt: UInt64] = [:]
    /// Which frames go on to main; used on the HID thread, under `lock`.
    private var relay = TouchFrameRelay()
    /// Filled on the HID thread and emptied on the main one, under `lock`.
    private var waiting = TouchFrameQueue()
    private let lock = NSLock()
    /// Whether something looks at where a single finger goes. Off, a finger
    /// that only moves the pointer stays on the HID thread.
    public var followsOneFinger: Bool {
        get { lock.lock(); defer { lock.unlock() }; return relay.followsOneFinger }
        set { lock.lock(); relay.followsOneFinger = newValue; lock.unlock() }
    }
    public var onFrame: ((UInt64, TouchFrameDecoder.Frame, Double) -> Void)?
    public private(set) var error: String?
    public private(set) var rejectedFrames = 0

    private func identifier(_ device: Device) -> UInt64 {
        let key = UInt(bitPattern: device)
        lock.lock(); let cached = idsByDevice[key]; lock.unlock()
        return cached ?? MultitouchSymbols.identifier(device)
    }
    public var deviceIDs: [UInt64] { devices.map(identifier) }
    public var running: Bool {
        guard !devices.isEmpty, let check = MultitouchSymbols.isRunning else { return false }
        return devices.allSatisfy(check)
    }
    public func availableDeviceIDs() -> Set<UInt64> {
        guard let list = MultitouchSymbols.createList else { return [] }
        let array = list().takeRetainedValue()
        return Set((0..<CFArrayGetCount(array)).compactMap {
            CFArrayGetValueAtIndex(array, $0).map { MultitouchSymbols.identifier(Device(mutating: $0)) }
        })
    }
    public func start() {
        stop()
        guard let create = MultitouchSymbols.createList,
              let register = MultitouchSymbols.register,
              let start = MultitouchSymbols.start else {
            error = "MultitouchSupport unavailable"; return
        }
        error = nil
        let list = create().takeRetainedValue()
        deviceList = list
        var ids: [UInt: UInt64] = [:]
        for i in 0..<CFArrayGetCount(list) {
            guard let ref = CFArrayGetValueAtIndex(list, i) else { continue }
            let device = Device(mutating: ref)
            ids[UInt(bitPattern: device)] = MultitouchSymbols.identifier(device)
        }
        lock.lock(); idsByDevice = ids; relay.reset(); lock.unlock()
        sourceLock.lock(); activeSource = self; sourceLock.unlock()
        for i in 0..<CFArrayGetCount(list) {
            guard let ref = CFArrayGetValueAtIndex(list, i) else { continue }
            let device = Device(mutating: ref)
            register(device, contactCallback)
            let status = start(device, 0)
            if status == 0 { devices.append(device) }
            else {
                MultitouchSymbols.unregister?(device, contactCallback)
                error = "MTDeviceStart failed: \(status)"
            }
        }
        if devices.isEmpty { error = error ?? "No trackpad found" }
    }
    public func invalidatePendingFrames() {
        lock.lock(); defer { lock.unlock() }
        generation &+= 1
        waiting.removeAll()
        relay.reset()
    }
    public func stop() {
        sourceLock.lock()
        if activeSource === self { activeSource = nil }
        sourceLock.unlock()
        invalidatePendingFrames()
        for device in devices {
            MultitouchSymbols.unregister?(device, contactCallback)
            _ = MultitouchSymbols.stop?(device)
        }
        devices.removeAll(); deviceList = nil
        invalidatePendingFrames()
        lock.lock(); idsByDevice.removeAll(); lock.unlock()
    }
    fileprivate func receive(device: Device?, raw: UnsafeMutableRawPointer?, count: Int, timestamp: Double) {
        guard let device, (0...32).contains(count), timestamp.isFinite, count == 0 || raw != nil else { return }
        let key = UInt(bitPattern: device)
        let bytes = UnsafeRawBufferPointer(start: raw, count: count * TouchFrameDecoder.stride)
        lock.lock()
        let (before, now) = relay.take(pad: key, bytes: bytes, count: count, time: timestamp)
        let id = idsByDevice[key] ?? UInt64(key)
        var needsTrip = false
        for frame in [before, now].compactMap({ $0 }) where waiting.add(frame, from: id) { needsTrip = true }
        lock.unlock()
        guard needsTrip else { return }
        DispatchQueue.main.async { [weak self] in self?.handOn() }
    }

    private func handOn() {
        lock.lock()
        let items = waiting.takeAll(), current = generation
        lock.unlock()
        for item in items {
            // A gesture among them may have changed what is registered.
            lock.lock()
            let isValid = generation == current
            lock.unlock()
            guard isValid else { return }
            guard let touch = item.frame.touch else { rejectedFrames += 1; continue }
            onFrame?(item.device, touch, item.frame.time)
        }
    }
    deinit { stop() }

    public init() {}
}
