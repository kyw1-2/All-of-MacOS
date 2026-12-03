import Foundation

// 7.29 (audit §3.3): the hardware helper's code. The helper build passes
// -D AOM_HELPER; the app compiles it only in debug builds, for its tests.
#if AOM_HELPER || AOM_HELPER_TESTS

/// Runs exclusively on the helper's serial queue. There is no arbitrary-key RPC.
public final class HardwareController {
    private let smc: SMCWriting
    private let writes: SMCWriteSession
    private let readSample: () -> HardwareSample
    private let thermalPressure: () -> Bool
    private var policy = BatteryCarePolicy()
    private var battery: BatteryCareMode = .off
    private var fan: FanPreset = .auto
    private var batteryKeys: [String] = []
    private var quietSuspended = false
    private var curve: FanCurve?
    private var curveTemperature: Double?
    private var dischargeTarget = 80
    private var discharge = DischargePolicy()
    private static let batteryKeys: Set<String> = ["CH0B", "CH0C", "CHTE", "CHIE"]
    private static let fanKeys = SMCWriteSession.keys.subtracting(batteryKeys)

    public init(smc: SMCWriting, journal: URL, readSample: @escaping () -> HardwareSample, thermalPressure: @escaping () -> Bool) throws {
        self.smc = smc
        self.readSample = readSample
        self.thermalPressure = thermalPressure
        writes = try SMCWriteSession(smc: smc, journal: journal)
    }

    public func configure(battery: BatteryCareMode, fan: FanPreset, dischargeTarget: Int? = nil, curve: FanCurve? = nil) throws {
        guard fan != .curve || curve?.isValid == true else { throw HardwareControlError.unavailable("Invalid fan curve") }
        // Release the previous policy before taking ownership of another.
        try stop()
        self.battery = battery
        self.fan = fan
        self.curve = curve
        if battery == .discharge {
            // macOS 26+ firmware: the adapter key. Never taken from another utility.
            guard let target = dischargeTarget, (10...95).contains(target) else {
                throw HardwareControlError.unavailable("Choose a discharge target")
            }
            guard readSample().batteryPercent != nil else { throw HardwareControlError.unavailable("No readable battery") }
            guard let value = try? smc.read("CHIE"), value.bytes.count == 1 else {
                throw HardwareControlError.unavailable("This Mac's firmware has no adapter control (CHIE)")
            }
            guard value.bytes == [0] else {
                throw HardwareControlError.unavailable("The adapter is already controlled by another utility")
            }
            self.dischargeTarget = target
            discharge = DischargePolicy()
            batteryKeys = ["CHIE"]
        } else if battery != .off {
            let sample = readSample()
            guard sample.batteryPercent != nil else { throw HardwareControlError.unavailable("No readable battery") }
            let b = try? smc.read("CH0B")
            let c = try? smc.read("CH0C")
            if b != nil || c != nil {
                guard b?.bytes == [0], c?.bytes == [0] else {
                    throw HardwareControlError.unavailable("Charging keys are incomplete or owned by another utility")
                }
                batteryKeys = ["CH0B", "CH0C"]
            } else if let value = try? smc.read("CHTE"), value.bytes == [0, 0, 0, 0] {
                batteryKeys = ["CHTE"]
            } else {
                throw HardwareControlError.unavailable("Legacy charging control is unsupported or already owned by another utility")
            }
        }
        try tick()
    }

    public func tick() throws {
        let sample = readSample()
        if battery == .discharge {
            guard let percent = sample.batteryPercent else {
                throw HardwareControlError.unavailable("Battery telemetry was lost")
            }
            let cut = discharge.cutsAdapter(percent: percent, target: dischargeTarget, onAC: sample.onAC)
            let current = try smc.read("CHIE")
            try writes.write("CHIE", SMCValue(type: current.type, bytes: [cut ? 0x08 : 0x00]))
        } else if battery != .off {
            guard let percent = sample.batteryPercent else {
                throw HardwareControlError.unavailable("Battery telemetry was lost")
            }
            let inhibit = policy.inhibit(mode: battery, percent: percent, onAC: sample.onAC, temperature: sample.batteryTemperature)
            for key in batteryKeys {
                let current = try smc.read(key)
                let bytes: [UInt8] = key == "CHTE" ? [inhibit ? 1 : 0, 0, 0, 0] : [inhibit ? 2 : 0]
                try writes.write(key, SMCValue(type: current.type, bytes: bytes))
            }
        }
        guard fan != .auto else { return }
        guard let count = sample.fanCount, count > 0, sample.fans.count == count else {
            throw HardwareControlError.unavailable("No controllable fans on this Mac")
        }
        if fan == .quiet {
            if !sample.allowsQuietFan || thermalPressure() { quietSuspended = true }
            else if sample.sensors.filter({ $0.unit == "°C" && $0.id != "TB0T" }).allSatisfy({ $0.value < 65 }) { quietSuspended = false }
            if quietSuspended {
                try writes.restore(keys: Self.fanKeys)
                return
            }
        }
        var curveRPM: Double?
        if let curve, fan == .curve {
            let temperatures = sample.sensors.filter { $0.unit == "°C" && $0.id != "TB0T" }
            guard let cpu = temperatures.first(where: { $0.id == "Tp09" }),
                  let hottest = temperatures.map(\.value).max(), cpu.value.isFinite else {
                throw HardwareControlError.unavailable("CPU temperature telemetry was lost")
            }
            if thermalPressure() || hottest >= 90 {
                // 7.27: only the fans go back to Auto. Throwing here made the
                // helper stop everything, so a hot moment also ended the
                // battery's charge limit or discharge.
                curveTemperature = nil
                try writes.restore(keys: Self.fanKeys)
                self.fan = .auto
                NSLog("[HardwareController] Fan curve stopped and Auto restored under high thermal load; battery control continues")
                return
            }
            if let previous = curveTemperature, hottest < previous, previous - hottest < 3 {
                curveRPM = curve.rpm(at: previous)
            } else {
                curveTemperature = hottest
                curveRPM = curve.rpm(at: hottest)
            }
        }
        for item in sample.fans {
            guard let minimum = item.minimum, let maximum = item.maximum,
                  minimum >= 500, maximum > minimum, maximum <= 20000 else {
                throw HardwareControlError.unavailable("Fan limits could not be verified")
            }
            let targetKey = "F\(item.id)Tg"
            let current = try smc.read(targetKey)
            let requested = curveRPM.map { min(maximum, max(minimum, $0.rounded())) } ?? (fan == .max ? maximum : minimum)
            guard let target = current.encoding(requested) else {
                throw HardwareControlError.unavailable("Unsupported fan target format")
            }
            let modeKey = "F\(item.id)Md"
            if let mode = try? smc.read(modeKey), mode.type == "ui8 ", mode.bytes.count == 1 {
                // Existing manual fan control is never acquired.
                guard mode.bytes == [0] || writes.owns(modeKey) else {
                    throw HardwareControlError.unavailable("Another utility already controls the fans")
                }
                try writes.write(targetKey, target)
                try writes.write(modeKey, SMCValue(type: mode.type, bytes: [1]))
            } else {
                let mask = try smc.read("FS! ")
                guard mask.type == "ui16", mask.bytes.count == 2, let number = mask.number else {
                    throw HardwareControlError.unavailable("Unsupported fan mode")
                }
                let bits = UInt16(number)
                guard bits == 0 || writes.owns("FS! ") else {
                    throw HardwareControlError.unavailable("Another utility already controls the fans")
                }
                try writes.write(targetKey, target)
                let updated = bits | (1 << item.id)
                try writes.write("FS! ", SMCValue(type: "ui16", bytes: [UInt8(updated >> 8), UInt8(truncatingIfNeeded: updated)]))
            }
        }
    }

    public func stop() throws {
        battery = .off
        fan = .auto
        policy = BatteryCarePolicy()
        quietSuspended = false
        curve = nil
        curveTemperature = nil
        batteryKeys = []
        discharge = DischargePolicy()
        try writes.restore()
    }
}

#endif
