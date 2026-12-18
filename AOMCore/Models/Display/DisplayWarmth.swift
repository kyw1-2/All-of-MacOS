import Foundation

// 8.11 (spec U-02): Display Warmth — less blue at night, through the same
// public gamma table AOM's software dim already owns (DisplayControlService).
// CoreBrightness's private Night Shift client is not used.

/// Per-channel gain for a transfer table. 6500 K is exactly (1, 1, 1).
public struct WarmthGain: Codable, Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red; self.green = green; self.blue = blue
    }

    public static let neutral = WarmthGain(red: 1, green: 1, blue: 1)
}

public enum DisplayWarmth {
    public static let neutralKelvin = 6500
    public static let range: ClosedRange<Int> = 1000...6500
    /// The menu's three choices.
    public static let warmKelvin = 4500
    public static let nightKelvin = 2700

    public static func clampedKelvin(_ kelvin: Int) -> Int {
        min(range.upperBound, max(range.lowerBound, kelvin))
    }

    public static func isNeutral(_ kelvin: Int) -> Bool { clampedKelvin(kelvin) >= neutralKelvin }

    /// A smooth blackbody weighting (Tanner Helland's published fit), used
    /// only as a curve and normalised to 6500 K so no channel is brightened.
    private static func rawRGB(_ kelvin: Double) -> (red: Double, green: Double, blue: Double) {
        let t = kelvin / 100
        let red: Double
        let green: Double
        let blue: Double
        if t <= 66 {
            red = 255
            green = 99.4708025861 * log(t) - 161.1195681661
        } else {
            red = 329.698727446 * pow(t - 60, -0.1332047592)
            green = 288.1221695283 * pow(t - 60, -0.0755148492)
        }
        if t >= 66 {
            blue = 255
        } else if t <= 19 {
            blue = 0
        } else {
            blue = 138.5177312231 * log(t - 10) - 305.0447927307
        }
        func unit(_ v: Double) -> Double { min(1, max(0, v / 255)) }
        return (unit(red), unit(green), unit(blue))
    }

    /// Pure: 6500 K → (1, 1, 1); lower → less green and much less blue.
    public static func gain(kelvin: Int) -> WarmthGain {
        let k = clampedKelvin(kelvin)
        guard k < neutralKelvin else { return .neutral }
        let target = rawRGB(Double(k))
        let reference = rawRGB(Double(neutralKelvin))
        func ratio(_ a: Double, _ b: Double) -> Double { b > 0 ? min(1, max(0, a / b)) : 1 }
        return WarmthGain(red: ratio(target.red, reference.red), green: ratio(target.green, reference.green),
                          blue: ratio(target.blue, reference.blue))
    }

    /// Pure: the base table times the dim and the warmth, clamped to 0…1.
    /// AOM's dim and warmth share one original table and are written once.
    public static func compose(_ table: [Float], dim: Float, channel: Double) -> [Float] {
        let d = min(1, max(0, dim))
        let c = Float(min(1, max(0, channel)))
        return table.map { min(1, max(0, $0 * d * c)) }
    }

    /// "2700 K".
    public static func label(_ kelvin: Int) -> String { "\(clampedKelvin(kelvin)) K" }
}

/// The night window. Start after end wraps past midnight (20:00 → 07:00);
/// start equal to end is no window at all, so a typo never tints all day.
public struct WarmthSchedule: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var nightKelvin: Int
    public var nightStartMinute: Int
    public var nightEndMinute: Int

    public init(enabled: Bool = false, nightKelvin: Int = DisplayWarmth.nightKelvin,
                nightStartMinute: Int = 20 * 60, nightEndMinute: Int = 7 * 60) {
        self.enabled = enabled
        self.nightKelvin = DisplayWarmth.clampedKelvin(nightKelvin)
        self.nightStartMinute = Self.wrap(nightStartMinute)
        self.nightEndMinute = Self.wrap(nightEndMinute)
    }

    public static func wrap(_ minute: Int) -> Int { ((minute % 1440) + 1440) % 1440 }

    public func isNight(atMinute minute: Int) -> Bool {
        let m = Self.wrap(minute)
        if nightStartMinute == nightEndMinute { return false }
        if nightStartMinute < nightEndMinute { return m >= nightStartMinute && m < nightEndMinute }
        return m >= nightStartMinute || m < nightEndMinute
    }

    /// The scheduled warmth at a minute; nil while the schedule is off or
    /// it is daytime (the manual choice applies then).
    public func kelvin(atMinute minute: Int) -> Int? {
        guard enabled, isNight(atMinute: minute) else { return nil }
        return nightKelvin
    }

    /// Minutes until the schedule next changes its answer (≥ 1), or nil.
    public func minutesToNextChange(from minute: Int) -> Int? {
        guard enabled, nightStartMinute != nightEndMinute else { return nil }
        let m = Self.wrap(minute)
        func distance(to target: Int) -> Int { let d = (target - m + 1440) % 1440; return d == 0 ? 1440 : d }
        return min(distance(to: nightStartMinute), distance(to: nightEndMinute))
    }

    public static func minute(of date: Date, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// "20:00".
    public static func clock(_ minute: Int) -> String {
        let m = wrap(minute)
        return String(format: "%02d:%02d", m / 60, m % 60)
    }
}
