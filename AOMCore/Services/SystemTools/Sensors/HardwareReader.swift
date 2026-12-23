import Foundation
import IOKit

/// The battery's entry in the IO registry.
public enum BatteryRegistry {
    /// What `HardwareSample` and `BatteryTelemetry` use of it. 9.2 (re-review
    /// 12-32): the whole entry was copied, twice for each reading.
    static let keys = ["CurrentCapacity", "MaxCapacity", "Temperature", "Voltage", "InstantAmperage", "ExternalConnected", "IsCharging",
                       "FullyCharged", "CycleCount", "DesignCapacity", "AppleRawMaxCapacity", "NominalChargeCapacity", "BatteryData",
                       "AdapterDetails", "ChargerData", "PowerTelemetryData"]

    /// Nil on a Mac without a battery.
    public static func read() -> [String: Any]? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var found: [String: Any] = [:]
        for key in keys {
            found[key] = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
        return found.isEmpty ? nil : found
    }
}

public final class HardwareReader {
    private var smc: SMCTransport?
    private var attemptedSMC = false

    public func sample() -> HardwareSample { sample(sensors: true, battery: BatteryRegistry.read()) }

    /// Only what is asked for: `battery` is the battery's entry, nil to leave it out.
    public func sample(sensors: Bool, battery data: [String: Any]?) -> HardwareSample {
        let interval = AOMPerformance.begin("Hardware.sample")
        defer { AOMPerformance.end("Hardware.sample", interval) }
        var sample = HardwareSample()
        if sensors { readSensors(&sample) }
        guard let data else { return sample }
        func number(_ key: String) -> Double? { (data[key] as? NSNumber)?.doubleValue }
        if let current = number("CurrentCapacity"), let maximum = number("MaxCapacity"), maximum > 0 {
            let percent = Int((current / maximum * 100).rounded())
            if (0...100).contains(percent) { sample.batteryPercent = percent }
        }
        if let temp = number("Temperature").map({ $0 / 100 }), (0...80).contains(temp) { sample.batteryTemperature = temp }
        if let volts = number("Voltage"), let current = data["InstantAmperage"] as? NSNumber {
            // Some IOKit versions bridge the signed current as an unsigned 64-bit number.
            let amperage = Int64(bitPattern: current.uint64Value)
            let watts = Double(amperage) * volts / 1_000_000
            if watts.isFinite, abs(watts) < 1000 { sample.batteryWatts = watts }
        }
        sample.onAC = (data["ExternalConnected"] as? NSNumber)?.boolValue ?? false
        sample.charging = (data["IsCharging"] as? NSNumber)?.boolValue ?? false
        return sample
    }

    private func readSensors(_ sample: inout HardwareSample) {
        if !attemptedSMC { smc = try? SMCTransport(); attemptedSMC = true }
        let channels = [
            ("Tp09", "CPU sensor", "°C"), ("Tg05", "GPU sensor", "°C"), ("TB0T", "Battery sensor", "°C"),
            ("PCPC", "CPU package", "W"), ("PG0R", "GPU power", "W"), ("PSTR", "System power", "W")
        ]
        if let smc {
            for (key, label, unit) in channels {
                guard let value = try? smc.read(key).number, value.isFinite,
                      (unit == "°C" ? 1...125 : 0...1000).contains(value) else { continue }
                sample.sensors.append(.init(id: key, name: label, value: value, unit: unit))
            }
            if let count = try? smc.read("FNum").number, (0...4).contains(count), count.rounded() == count {
                sample.fanCount = Int(count)
                for i in 0..<Int(count) {
                    guard let rpm = try? smc.read("F\(i)Ac").number, (0...20000).contains(rpm) else { continue }
                    sample.fans.append(.init(id: i, rpm: rpm, minimum: try? smc.read("F\(i)Mn").number,
                                            maximum: try? smc.read("F\(i)Mx").number))
                }
            }
        }
    }

    public init() {}
}
