import AppKit
import SwiftUI
import IOKit.ps

// 7.27: split out of WorkflowSupport.swift (one type per file).

struct SystemConditions {
    var batteryPercent: Int?
    var powerSource: String?
    var displayCount: Int

    static func current() -> SystemConditions {
        var result = SystemConditions(displayCount: NSScreen.screens.count)
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return result }
        if let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? {
            result.powerSource = source == kIOPSACPowerValue ? "ac" : source == kIOPSBatteryPowerValue ? "battery" : nil
        }
        for item in list {
            guard let description = IOPSGetPowerSourceDescription(info, item)?.takeUnretainedValue() as? [String: Any],
                  description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            if let current = description[kIOPSCurrentCapacityKey] as? Int,
               let maximum = description[kIOPSMaxCapacityKey] as? Int, maximum > 0 {
                result.batteryPercent = min(100, max(0, current * 100 / maximum))
            }
            if let state = description[kIOPSPowerSourceStateKey] as? String {
                result.powerSource = state == kIOPSACPowerValue ? "ac" : state == kIOPSBatteryPowerValue ? "battery" : nil
            }
        }
        return result
    }
    static func matches(_ p: ActionParameters, snapshot: SystemConditions?) -> Bool {
        if let min = p.minimumBatteryPercent, (snapshot?.batteryPercent ?? -1) < min { return false }
        if let max = p.maximumBatteryPercent, (snapshot?.batteryPercent ?? 101) > max { return false }
        if let power = p.powerSource, snapshot?.powerSource != power { return false }
        if let min = p.minimumDisplayCount, (snapshot?.displayCount ?? 0) < min { return false }
        if let max = p.maximumDisplayCount, (snapshot?.displayCount ?? Int.max) > max { return false }
        return true
    }
}
