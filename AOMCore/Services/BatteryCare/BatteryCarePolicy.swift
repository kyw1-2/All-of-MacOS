import Foundation

public enum BatteryCareMode: String, Codable, CaseIterable {
    case off, limit80, bypass
    /// 6.10: the adapter is cut (`CHIE`) so the Mac runs on its battery
    /// down to a target, as AlDente's Discharge does on macOS 26+ firmware.
    case discharge

    /// The helper protocol carries the target in the mode string: "discharge-70".
    public static func parse(_ text: String) -> (mode: BatteryCareMode, target: Int?)? {
        if text.hasPrefix("discharge-") {
            guard let target = Int(text.dropFirst("discharge-".count)), (10...95).contains(target) else { return nil }
            return (.discharge, target)
        }
        return BatteryCareMode(rawValue: text).map { ($0, nil) }
    }
}

/// Pure: whether the adapter stays cut. Discharge starts only on AC and runs
/// until the battery reaches the target (the adapter reads as gone while it
/// is cut, so AC is not asked again); it never runs below 10 %.
public struct DischargePolicy {
    public private(set) var active = false
    /// 7.1: the target was reached. Without this latch the restored adapter
    /// read as on-AC at target + 1 % and the cut started again: a 70 ↔ 71 %
    /// micro-cycle for as long as the helper kept ticking (the app's own
    /// stop only ran while a battery view was open). A new discharge makes
    /// a new policy.
    public private(set) var completed = false

    public mutating func cutsAdapter(percent: Int, target: Int, onAC: Bool) -> Bool {
        if completed { return false }
        if percent <= max(10, target) { active = false; completed = true; return false }
        if !active, onAC { active = true }
        return active
    }
}

public struct BatteryCarePolicy {
    public private(set) var holding = false
    public private(set) var overheated = false

    public mutating func inhibit(mode: BatteryCareMode, percent: Int, onAC: Bool, temperature: Double?) -> Bool {
        guard mode != .off, onAC, (0...100).contains(percent), percent > 20 else {
            holding = false
            overheated = false
            return false
        }
        let temperature = temperature.flatMap { $0.isFinite && (0...80).contains($0) ? $0 : nil }
        if let temperature {
            if temperature > 35 { overheated = true }
            if temperature < 33 { overheated = false }
        }
        if percent >= 80 { holding = true }
        if percent <= 75 { holding = false }
        // An unknown temperature pauses charging while this optional policy is active.
        return mode == .bypass || holding || overheated || temperature == nil
    }
}

public enum FanPreset: String, Codable, CaseIterable {
    case auto, quiet, max, curve

    public var title: String { rawValue.capitalized }

    /// 9.3 (U5): where the fans go back to if nobody says to keep this, or nil
    /// when that isn't asked. `waiting`: where a question without an answer yet
    /// would have gone back to.
    public func goesBack(from previous: FanPreset, waiting: FanPreset?) -> FanPreset? {
        let back = waiting ?? previous
        return self == .auto || self == back ? nil : back
    }
}

/// A fixed-size, increasing temperature-to-RPM curve. The daemon validates
/// the same limits before it can acquire fans or touch an SMC key.
public struct FanCurve: Codable, Equatable {
    public struct Point: Codable, Equatable {
        public var temperature: Int
        public var rpm: Int

        public init(temperature: Int, rpm: Int) {
            self.temperature = temperature
            self.rpm = rpm
        }
    }
    public var points: [Point]

    public static let standard = FanCurve(points: [
        Point(temperature: 40, rpm: 2000), Point(temperature: 55, rpm: 2500),
        Point(temperature: 65, rpm: 3200), Point(temperature: 75, rpm: 4200),
        Point(temperature: 85, rpm: 6000)
    ])

    public var isValid: Bool {
        points.count == 5 && points.allSatisfy { (25...90).contains($0.temperature) && (500...20_000).contains($0.rpm) }
            && zip(points, points.dropFirst()).allSatisfy { $0.temperature < $1.temperature && $0.rpm <= $1.rpm }
    }

    public var wireValue: String {
        "curve:" + points.map { "\($0.temperature)=\($0.rpm)" }.joined(separator: ",")
    }

    public init(points: [Point]) { self.points = points }

    public init?(wireValue: String) {
        guard wireValue.hasPrefix("curve:"), wireValue.count <= 80 else { return nil }
        points = wireValue.dropFirst(6).split(separator: ",").compactMap { pair in
            let values = pair.split(separator: "=")
            guard values.count == 2, let temperature = Int(values[0]), let rpm = Int(values[1]) else { return nil }
            return Point(temperature: temperature, rpm: rpm)
        }
        guard isValid, self.wireValue == wireValue else { return nil }
    }

    public func rpm(at temperature: Double) -> Double {
        guard let first = points.first, let last = points.last else { return 0 }
        if temperature <= Double(first.temperature) { return Double(first.rpm) }
        for (low, high) in zip(points, points.dropFirst()) where temperature <= Double(high.temperature) {
            let fraction = (temperature - Double(low.temperature)) / Double(high.temperature - low.temperature)
            return Double(low.rpm) + fraction * Double(high.rpm - low.rpm)
        }
        return Double(last.rpm)
    }
}

public struct HardwareSample: Codable, Equatable {
    public struct Sensor: Codable, Equatable, Identifiable {
        public let id: String
        public let name: String
        public let value: Double
        public let unit: String
    }
    public struct Fan: Codable, Equatable, Identifiable {
        public let id: Int
        public let rpm: Double
        public let minimum: Double?
        public let maximum: Double?
    }
    public var sensors: [Sensor] = []
    public var fans: [Fan] = []
    public var fanCount: Int?
    public var batteryPercent: Int?
    public var batteryTemperature: Double?
    public var batteryWatts: Double?
    public var onAC = false
    public var charging = false
    public var message = ""

    public var allowsQuietFan: Bool {
        let temperatures = sensors.filter { $0.unit == "°C" && $0.id != "TB0T" }
        return temperatures.contains { $0.id == "Tp09" } && temperatures.contains { $0.id == "Tg05" } && temperatures.allSatisfy { $0.value < 75 }
    }

    public init(sensors: [Sensor] = [], fans: [Fan] = [], fanCount: Int? = nil, batteryPercent: Int? = nil,
                batteryTemperature: Double? = nil, batteryWatts: Double? = nil, onAC: Bool = false,
                charging: Bool = false, message: String = "") {
        self.sensors = sensors; self.fans = fans; self.fanCount = fanCount; self.batteryPercent = batteryPercent
        self.batteryTemperature = batteryTemperature; self.batteryWatts = batteryWatts; self.onAC = onAC
        self.charging = charging; self.message = message
    }
}
