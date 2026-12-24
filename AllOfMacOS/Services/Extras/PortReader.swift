import AOMCore
import Foundation
import IOKit

/// 9.4 (D2): the Mac's ports as macOS keeps them, for `PortReport`. Only read.
enum PortReader {
    /// Off the main thread. Empty on a Mac that doesn't keep them.
    static func ports() -> [PortNode] {
        var iterator: io_iterator_t = 0
        // The class every kind of port is a kind of.
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOPort"), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var ports: [PortNode] = []
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            ports.append(node(entry, depth: 4))
            IOObjectRelease(entry)
        }
        return ports
    }

    static func battery() -> BatteryTelemetry? {
        let entry = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard entry != 0 else { return nil }
        defer { IOObjectRelease(entry) }
        return BatteryTelemetry.from(properties(entry))
    }

    private static func properties(_ entry: io_registry_entry_t) -> [String: Any] {
        var values: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(entry, &values, kCFAllocatorDefault, 0) == KERN_SUCCESS else { return [:] }
        return values?.takeRetainedValue() as? [String: Any] ?? [:]
    }

    private static func node(_ entry: io_registry_entry_t, depth: Int) -> PortNode {
        var name = [CChar](repeating: 0, count: 128)
        IORegistryEntryGetNameInPlane(entry, "IOPort", &name)
        let kind = IOObjectCopyClass(entry)?.takeRetainedValue() as String? ?? ""
        var values = properties(entry).filter { !PortNode.unspoken.contains($0.key) }
        if let metadata = values["Metadata"] as? [String: Any] { values["Metadata"] = metadata.filter { !PortNode.unspoken.contains($0.key) } }
        var children: [PortNode] = []
        var iterator: io_iterator_t = 0
        if depth > 0, IORegistryEntryGetChildIterator(entry, "IOPort", &iterator) == KERN_SUCCESS {
            while case let child = IOIteratorNext(iterator), child != 0 {
                children.append(node(child, depth: depth - 1))
                IOObjectRelease(child)
            }
            IOObjectRelease(iterator)
        }
        return PortNode(kind: kind, name: String(cString: name), values: values, children: children)
    }
}
