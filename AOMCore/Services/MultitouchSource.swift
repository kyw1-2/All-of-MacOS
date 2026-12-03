import AppKit

/// ABI observed on the built-in trackpad and matching MTVector-based layouts.
/// Both normalized and absolute vectors contain POSITION AND VELOCITY (96 bytes).
/// The old 80-byte struct omitted both velocities, then guessed strides by
/// probing memory beyond the callback buffer. Never probe past a known record.
public enum TouchFrameDecoder {
    public static let stride = 96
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
    /// Devices whose last frame passed on had no contacts. Further empty
    /// frames (the trackpad keeps sending them) stop on the HID thread.
    private var idleDevices = Set<UInt>()
    private let lock = NSLock()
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
        lock.lock(); idsByDevice = ids; idleDevices.removeAll(); lock.unlock()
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
    public func invalidatePendingFrames() { lock.lock(); generation &+= 1; idleDevices.removeAll(); lock.unlock() }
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
        lock.lock(); generation &+= 1; idsByDevice.removeAll(); idleDevices.removeAll(); lock.unlock()
    }
    fileprivate func receive(device: Device?, raw: UnsafeMutableRawPointer?, count: Int, timestamp: Double) {
        guard let device, (0...32).contains(count), timestamp.isFinite, count == 0 || raw != nil else { return }
        let key = UInt(bitPattern: device)
        lock.lock()
        // Only the first frame of an idle run (the lift) goes on to main.
        if count == 0 {
            guard idleDevices.insert(key).inserted else { lock.unlock(); return }
        } else {
            idleDevices.remove(key)
        }
        let current = generation
        let id = idsByDevice[key] ?? UInt64(key)
        lock.unlock()
        let decoded = TouchFrameDecoder.decode(UnsafeRawBufferPointer(start: raw, count: count * TouchFrameDecoder.stride), count: count)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lock.lock(); let valid = self.generation == current; self.lock.unlock()
            guard valid else { return }
            guard let decoded else { self.rejectedFrames += 1; return }
            self.onFrame?(id, decoded, timestamp)
        }
    }
    deinit { stop() }

    public init() {}
}
