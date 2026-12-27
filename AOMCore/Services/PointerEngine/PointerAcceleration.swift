import AppKit

/// Per-service acceleration overrides. All access is on the main run loop.
public final class PointerAcceleration: NSObject, ObservableObject {
    public static let shared = PointerAcceleration()
    @Published public private(set) var status = "Off"
    /// 9.5: the mice and trackpads that are there, once something asked.
    @Published public private(set) var devices: [Device] = []
    private var linear = false
    private var speeds: [String: Double] = [:]
    private var enabled: Bool { linear || !speeds.isEmpty }
    private var client: CFTypeRef?
    private var owned: [UInt64: (service: CFTypeRef, key: String, original: NSNumber, given: Int64)] = [:]
    /// 9.2 (re-review 08-20): hears a mouse come or go, so it isn't looked for
    /// every time AOM comes to the front.
    private var watch: AOMDeviceWatch?
    private var pending: DispatchWorkItem?
    private lazy var api = API()
    private let recoveryKey = "AOMPointerAccelerationRecovery"
    /// What an earlier run left has been given back.
    private var recovered = false
    private struct Recovery: Codable {
        let boot: String
        let id: UInt64
        let key: String
        let original: Int64
        /// Nil from before 9.5: linear.
        var given: Int64?
    }

    /// One mouse or trackpad. macOS has one speed for all mice and one for all trackpads.
    public struct Device: Identifiable, Equatable {
        /// By maker and model, so it is known again on another day.
        public let id: String
        public let name: String
        public let isTrackpad: Bool
        /// 0 to 3, as in System Settings; what it has now.
        public let speed: Double

        public init(id: String, name: String, isTrackpad: Bool, speed: Double) { (self.id, self.name, self.isTrackpad, self.speed) = (id, name, isTrackpad, speed) }
    }

    public static let speeds = 0.0...3.0
    private static let keys: Set<String> = ["HIDMouseAcceleration", "HIDPointerAcceleration", "HIDTrackpadAcceleration"]
    private static let linearValue: Int64 = -65_536

    /// What a device is to have; nil leaves it to macOS. Pure.
    static func wanted(_ id: String, isTrackpad: Bool, isBuiltIn: Bool, linear: Bool, speeds: [String: Double]) -> Int64? {
        if linear, !isTrackpad, !isBuiltIn { return linearValue }
        return speeds[id].map { Int64((min(max($0, Self.speeds.lowerBound), Self.speeds.upperBound) * 65_536).rounded()) }
    }
    private lazy var boot: String = {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 1 else { return "" }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &bytes, &size, nil, 0) == 0 else { return "" }
        return String(cString: bytes)
    }()

    private func saveRecovery() {
        guard !boot.isEmpty else { return }
        let records = owned.map { Recovery(boot: boot, id: $0.key, key: $0.value.key, original: $0.value.original.int64Value, given: $0.value.given) }
        UserDefaults.standard.set(try? JSONEncoder().encode(records), forKey: recoveryKey)
    }

    private func recoverPreviousRun() -> Bool {
        guard owned.isEmpty, let data = UserDefaults.standard.data(forKey: recoveryKey),
              let records = try? JSONDecoder().decode([Recovery].self, from: data), !records.isEmpty else { return true }
        guard let api else { return false }
        if client == nil { client = api.create(nil, 1, nil)?.takeRetainedValue() }
        guard let client, let services = api.services(client)?.takeRetainedValue() as? [AnyObject] else { return false }
        for record in records where !boot.isEmpty && record.boot == boot &&
            Self.keys.contains(record.key) {
            guard let service = services.first(where: { api.registryID($0) == record.id }),
                  let current = api.get(service, record.key as CFString)?.takeRetainedValue() as? NSNumber,
                  current.int64Value == record.given ?? Self.linearValue else { continue }
            let original = NSNumber(value: record.original)
            if !api.set(service, record.key as CFString, original) ||
                (api.get(service, record.key as CFString)?.takeRetainedValue() as? NSNumber)?.int64Value != record.original {
                owned[record.id] = (service, record.key, original, record.given ?? Self.linearValue)
            }
        }
        saveRecovery()
        return owned.isEmpty
    }

    private struct API {
        typealias Create = @convention(c) (CFAllocator?, Int32, CFDictionary?) -> Unmanaged<CFTypeRef>?
        typealias Services = @convention(c) (CFTypeRef) -> Unmanaged<CFArray>?
        typealias Get = @convention(c) (CFTypeRef, CFString) -> Unmanaged<CFTypeRef>?
        typealias Set = @convention(c) (CFTypeRef, CFString, CFTypeRef) -> Bool
        typealias Conforms = @convention(c) (CFTypeRef, UInt32, UInt32) -> Bool
        typealias RegistryID = @convention(c) (CFTypeRef) -> UInt64
        let create: Create
        let services: Services
        let get: Get
        let set: Set
        let conforms: Conforms
        let registryID: RegistryID

        init?() {
            guard let library = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY),
                  let c = dlsym(library, "IOHIDEventSystemClientCreateWithType"),
                  let s = dlsym(library, "IOHIDEventSystemClientCopyServices"),
                  let g = dlsym(library, "IOHIDServiceClientCopyProperty"),
                  let w = dlsym(library, "IOHIDServiceClientSetProperty"),
                  let m = dlsym(library, "IOHIDServiceClientConformsTo"),
                  let i = dlsym(library, "IOHIDServiceClientGetRegistryID") else { return nil }
            create = unsafeBitCast(c, to: Create.self)
            services = unsafeBitCast(s, to: Services.self)
            get = unsafeBitCast(g, to: Get.self)
            set = unsafeBitCast(w, to: Set.self)
            conforms = unsafeBitCast(m, to: Conforms.self)
            registryID = unsafeBitCast(i, to: RegistryID.self)
        }
    }

    public func follow(linear: Bool, speeds: [String: Double]) {
        // 9.3.1: asked with every setting that changes in AOM. Every pointing
        // device was looked at again for it, or, with this off, an empty
        // record written again.
        let value = linear || !speeds.isEmpty
        if linear == self.linear, speeds == self.speeds, recovered, value ? watch != nil : owned.isEmpty { return }
        (self.linear, self.speeds) = (linear, speeds)
        guard recoverPreviousRun() else { status = "Could not restore the previous pointer speed; retry after reconnecting"; return }
        recovered = true
        guard value else {
            status = restore() ? "Off" : "Pointer speed restoration failed; retry after reconnecting"
            if !devices.isEmpty { look() }
            return
        }
        guard !boot.isEmpty else { status = "Cannot record pointer speed recovery on this Mac"; return }
        guard connect() else { return }
        if watch == nil {
            watch = AOMDeviceWatch("IOHIDDevice") { [weak self] _, _ in self?.refreshSoon() }
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refresh), name: NSWorkspace.didWakeNotification, object: nil)
        }
        refresh()
    }

    private func connect() -> Bool {
        guard let api else { status = "Pointer control is unavailable on this macOS version"; return false }
        if client == nil { client = api.create(nil, 1, nil)?.takeRetainedValue() }
        guard client != nil else { status = "macOS refused pointer access"; return false }
        return true
    }

    private struct Found {
        let service: AnyObject
        let number: UInt64
        let id: String
        let name: String
        let key: String
        let value: Int64
        let isTrackpad: Bool
        let isBuiltIn: Bool
    }

    private func find() -> (all: Set<UInt64>, pointers: [Found]) {
        guard let api, let client, let services = api.services(client)?.takeRetainedValue() as? [AnyObject] else { return ([], []) }
        return (Set(services.map { api.registryID($0) }), services.compactMap { service in
            func property(_ key: String) -> AnyObject? { api.get(service, key as CFString)?.takeRetainedValue() }
            guard api.conforms(service, 1, 2) || api.conforms(service, 13, 5) else { return nil }
            let key = property("HIDPointerAccelerationType") as? String ?? "HIDMouseAcceleration"
            guard Self.keys.contains(key), let value = property(key) as? NSNumber else { return nil }
            let vendor = (property("VendorID") as? NSNumber)?.intValue ?? 0, product = (property("ProductID") as? NSNumber)?.intValue ?? 0
            let isTrackpad = key == "HIDTrackpadAcceleration" || api.conforms(service, 13, 5)
            return Found(service: service, number: api.registryID(service), id: "\(vendor):\(product)" + (isTrackpad ? ":trackpad" : ""),
                         name: property("Product") as? String ?? (isTrackpad ? "Trackpad" : "Mouse"), key: key, value: value.int64Value, isTrackpad: isTrackpad,
                         isBuiltIn: (property("Built-In") as? NSNumber)?.boolValue == true || property("Transport") as? String == "SPI")
        })
    }

    /// For the settings, while they are open: what is connected, and its speed.
    public func look() {
        let wasThere = client != nil
        guard connect() else { return }
        let found = find().pointers
        if !wasThere, !enabled { client = nil }
        var seen = Set<String>()
        let now = found.filter { seen.insert($0.id).inserted }.map { one in
            Device(id: one.id, name: one.isBuiltIn && one.isTrackpad ? "Built-in Trackpad" : one.name, isTrackpad: one.isTrackpad,
                   speed: Double(max(0, one.value)) / 65_536)
        }.sorted { ($0.isTrackpad ? 1 : 0, $0.name) < ($1.isTrackpad ? 1 : 0, $1.name) }
        if now != devices { devices = now }
    }

    /// A receiver comes as several devices, and the pointer's service can be
    /// published a little after them: one look when all of them are in.
    private func refreshSoon() {
        pending?.cancel()
        let look = DispatchWorkItem { [weak self] in self?.refresh() }
        pending = look
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: look)
    }

    @objc private func refresh() {
        guard enabled, let api else { return }
        let (present, found) = find()
        var count = 0
        for one in found {
            let held = owned[one.number]
            guard let want = Self.wanted(one.id, isTrackpad: one.isTrackpad, isBuiltIn: one.isBuiltIn, linear: linear, speeds: speeds) else {
                // Not AOM's any more.
                if let held {
                    // 9.6.2: kept until its own speed is really back; asked for
                    // again at the next look.
                    if one.value == held.given,
                       !api.set(one.service, one.key as CFString, held.original) ||
                        (api.get(one.service, one.key as CFString)?.takeRetainedValue() as? NSNumber)?.int64Value != held.original.int64Value {
                        continue
                    }
                    owned[one.number] = nil
                    saveRecovery()
                }
                continue
            }
            if one.value == want {
                if held != nil, want == Self.linearValue { count += 1 }
                continue
            }
            // 9.3.1: one AOM had set before, too. macOS puts the speed of its
            // own settings back, after a wake for one, and the mouse stayed
            // accelerated until the switch went off and on. That speed is
            // then the one to give back.
            let original = held.flatMap { one.value == $0.given ? $0.original : nil } ?? NSNumber(value: one.value)
            owned[one.number] = (one.service, one.key, original, want)
            saveRecovery() // Record ownership before changing a persistent HID property.
            if api.set(one.service, one.key as CFString, NSNumber(value: want)),
               (api.get(one.service, one.key as CFString)?.takeRetainedValue() as? NSNumber)?.int64Value == want, want == Self.linearValue { count += 1 }
        }
        let gone = owned.keys.filter { !present.contains($0) }
        if !gone.isEmpty {
            gone.forEach { owned[$0] = nil }
            saveRecovery()
        }
        // One that came or went is shown where they are listed.
        if !devices.isEmpty { look() }
        let now = !linear ? "On" : count > 0 ? "Linear motion active on \(count) mouse\(count == 1 ? "" : "s")" : "No supported external mouse, or macOS refused the change"
        if status != now { status = now }
    }

    private func restore() -> Bool {
        var failed: [UInt64: (service: CFTypeRef, key: String, original: NSNumber, given: Int64)] = [:]
        if let api {
            for (id, item) in owned {
                let now = api.get(item.service, item.key as CFString)?.takeRetainedValue() as? NSNumber
                if now?.int64Value == item.given {
                    if !api.set(item.service, item.key as CFString, item.original) ||
                        (api.get(item.service, item.key as CFString)?.takeRetainedValue() as? NSNumber)?.int64Value != item.original.int64Value {
                        failed[id] = item
                    }
                }
            }
        }
        owned = failed
        saveRecovery()
        watch = nil
        pending?.cancel()
        pending = nil
        client = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        return failed.isEmpty
    }
}
