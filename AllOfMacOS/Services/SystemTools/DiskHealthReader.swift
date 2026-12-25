import AOMCore
import Foundation
import IOKit
import IOKit.storage

/// 9.5: asks the disks for their health log with macOS's own NVMe library
/// (IOKit's NVMeSMARTLibExternal.h). Only read; it needs no password. A disk
/// in a USB case answers to nobody: macOS has no way through such a case.
enum DiskHealthReader {
    struct Reading: Equatable, Sendable {
        var disks: [DiskHealth] = []
        var silent: [SilentDisk] = []
    }

    /// Off the main thread.
    static func read() -> Reading {
        var reading = Reading(), iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDevice"), &iterator) == KERN_SUCCESS else { return reading }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            // A card reader without a card, and a disk image, are no disks.
            guard let disk = property("BSD Name", of: service, below: true) as? String, let place = place(of: service), place != "File" else { continue }
            let isInternal = place == "Internal", name = isInternal ? "Built-in SSD" : name(of: service)
            if property("NVMe SMART Capable", of: service) as? Bool == true, let log = log(of: service),
               let health = DiskHealth(log: log, id: disk, name: name, isInternal: isInternal) {
                reading.disks.append(health)
            } else {
                reading.silent.append(SilentDisk(id: disk, name: isInternal ? "The built-in disk" : name))
            }
        }
        reading.disks.sort { ($0.isInternal ? 0 : 1, $0.id) < ($1.isInternal ? 0 : 1, $1.id) }
        return reading
    }

    private static func property(_ name: String, of service: io_service_t, below: Bool = false) -> Any? {
        guard below else { return IORegistryEntryCreateCFProperty(service, name as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
        return IORegistryEntrySearchCFProperty(service, kIOServicePlane, name as CFString, kCFAllocatorDefault, IOOptionBits(kIORegistryIterateRecursively))
    }

    private static func place(of service: io_service_t) -> String? {
        (property("Protocol Characteristics", of: service) as? [String: Any])?["Physical Interconnect Location"] as? String
    }

    private static func name(of service: io_service_t) -> String {
        let facts = property("Device Characteristics", of: service) as? [String: Any]
        let words = ["Vendor Name", "Product Name"].compactMap { (facts?[$0] as? String)?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return words.isEmpty ? "External Disk" : words.joined(separator: " ")
    }

    private static func uuid(_ text: String) -> CFUUID { CFUUIDCreateFromString(nil, text as CFString) }

    /// The header isn't in the SDK's module, so its three ids and the place of
    /// `SMARTReadData` in its table are written out here.
    private static func log(of service: io_service_t) -> [UInt8]? {
        var plug: UnsafeMutablePointer<UnsafeMutablePointer<IOCFPlugInInterface>?>?, score: Int32 = 0
        guard IOCreatePlugInInterfaceForService(service, uuid("AA0FA6F9-C2D6-457F-B10B-59A13253292F"), uuid("C244E858-109C-11D4-91D4-0050E4C6426F"),
                                                &plug, &score) == KERN_SUCCESS, let plug, let table = plug.pointee else { return nil }
        defer { IODestroyPlugInInterface(plug) }
        var found: UnsafeMutableRawPointer?
        let result = withUnsafeMutablePointer(to: &found) { pointer in
            pointer.withMemoryRebound(to: LPVOID?.self, capacity: 1) {
                table.pointee.QueryInterface(plug, CFUUIDGetUUIDBytes(uuid("CCD1DB19-FD9A-4DAF-BF95-12454B230AB6")), $0)
            }
        }
        guard result == 0, let smart = found else { return nil }
        let functions = smart.load(as: UnsafeRawPointer.self)
        typealias Release = @convention(c) (UnsafeMutableRawPointer) -> UInt32
        typealias Read = @convention(c) (UnsafeMutableRawPointer, UnsafeMutableRawPointer) -> IOReturn
        // IUNKNOWN_C_GUTS: a reserved pointer, QueryInterface, AddRef, Release;
        // then version and revision in one, and SMARTReadData.
        defer { _ = unsafeBitCast(functions.load(fromByteOffset: 24, as: UnsafeRawPointer.self), to: Release.self)(smart) }
        let read = unsafeBitCast(functions.load(fromByteOffset: 40, as: UnsafeRawPointer.self), to: Read.self)
        var bytes = [UInt8](repeating: 0, count: DiskHealth.logSize)
        guard bytes.withUnsafeMutableBytes({ read(smart, $0.baseAddress!) }) == KERN_SUCCESS else { return nil }
        return bytes
    }
}
