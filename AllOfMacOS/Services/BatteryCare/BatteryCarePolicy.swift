import Foundation

enum BatteryCareMode: String, Codable, CaseIterable {
    case off, limit80, bypass
    /// 6.10: the adapter is cut (`CHIE`) so the Mac runs on its battery
    /// down to a target, as AlDente's Discharge does on macOS 26+ firmware.
    case discharge

    /// The helper protocol carries the target in the mode string: "discharge-70".
    static func parse(_ text: String) -> (mode: BatteryCareMode, target: Int?)? {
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
struct DischargePolicy {
    private(set) var active = false
    /// 7.1: the target was reached. Without this latch the restored adapter
    /// read as on-AC at target + 1 % and the cut started again: a 70 ↔ 71 %
    /// micro-cycle for as long as the helper kept ticking (the app's own
    /// stop only ran while a battery view was open). A new discharge makes
    /// a new policy.
    private(set) var completed = false

    mutating func cutsAdapter(percent: Int, target: Int, onAC: Bool) -> Bool {
        if completed { return false }
        if percent <= max(10, target) { active = false; completed = true; return false }
        if !active, onAC { active = true }
        return active
    }
}

struct BatteryCarePolicy {
    private(set) var holding = false
    private(set) var overheated = false

    mutating func inhibit(mode: BatteryCareMode, percent: Int, onAC: Bool, temperature: Double?) -> Bool {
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

enum FanPreset: String, Codable, CaseIterable {
    case auto, quiet, max, curve
}

/// A fixed-size, increasing temperature-to-RPM curve. The daemon validates
/// the same limits before it can acquire fans or touch an SMC key.
struct FanCurve: Codable, Equatable {
    struct Point: Codable, Equatable {
        var temperature: Int
        var rpm: Int
    }
    var points: [Point]

    static let standard = FanCurve(points: [
        Point(temperature: 40, rpm: 2000), Point(temperature: 55, rpm: 2500),
        Point(temperature: 65, rpm: 3200), Point(temperature: 75, rpm: 4200),
        Point(temperature: 85, rpm: 6000)
    ])

    var isValid: Bool {
        points.count == 5 && points.allSatisfy { (25...90).contains($0.temperature) && (500...20_000).contains($0.rpm) }
            && zip(points, points.dropFirst()).allSatisfy { $0.temperature < $1.temperature && $0.rpm <= $1.rpm }
    }

    var wireValue: String {
        "curve:" + points.map { "\($0.temperature)=\($0.rpm)" }.joined(separator: ",")
    }

    init(points: [Point]) { self.points = points }

    init?(wireValue: String) {
        guard wireValue.hasPrefix("curve:"), wireValue.count <= 80 else { return nil }
        points = wireValue.dropFirst(6).split(separator: ",").compactMap { pair in
            let values = pair.split(separator: "=")
            guard values.count == 2, let temperature = Int(values[0]), let rpm = Int(values[1]) else { return nil }
            return Point(temperature: temperature, rpm: rpm)
        }
        guard isValid, self.wireValue == wireValue else { return nil }
    }

    func rpm(at temperature: Double) -> Double {
        guard let first = points.first, let last = points.last else { return 0 }
        if temperature <= Double(first.temperature) { return Double(first.rpm) }
        for (low, high) in zip(points, points.dropFirst()) where temperature <= Double(high.temperature) {
            let fraction = (temperature - Double(low.temperature)) / Double(high.temperature - low.temperature)
            return Double(low.rpm) + fraction * Double(high.rpm - low.rpm)
        }
        return Double(last.rpm)
    }
}

struct HardwareSample: Codable, Equatable {
    struct Sensor: Codable, Equatable, Identifiable {
        let id: String
        let name: String
        let value: Double
        let unit: String
    }
    struct Fan: Codable, Equatable, Identifiable {
        let id: Int
        let rpm: Double
        let minimum: Double?
        let maximum: Double?
    }
    var sensors: [Sensor] = []
    var fans: [Fan] = []
    var fanCount: Int?
    var batteryPercent: Int?
    var batteryTemperature: Double?
    var batteryWatts: Double?
    var onAC = false
    var charging = false
    var message = ""

    var allowsQuietFan: Bool {
        let temperatures = sensors.filter { $0.unit == "°C" && $0.id != "TB0T" }
        return temperatures.contains { $0.id == "Tp09" } && temperatures.contains { $0.id == "Tg05" } && temperatures.allSatisfy { $0.value < 75 }
    }
}
