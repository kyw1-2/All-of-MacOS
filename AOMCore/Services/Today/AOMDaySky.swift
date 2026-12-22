import Foundation

/// 9.0 (second pass): the sky on Today's first card. It follows the clock as
/// Weather's backgrounds do, and as Tide Guide's palette follows the day
/// (Apple Design Award 2026, Visuals and Graphics): night, dawn, day, golden
/// hour, dusk. With a forecast the day is as long as it really is and cloud
/// takes the colour out of it. Pure, so the colours and their contrast with
/// white type are tested rather than eyeballed.
public struct AOMDaySky: Equatable, Sendable {
    public enum Phase: String, CaseIterable, Sendable { case night, dawn, day, golden, dusk }

    public let phase: Phase
    /// Behind the greeting, and behind the day's ribbon.
    public let top: AOMRGB
    public let bottom: AOMRGB
    public let isSun: Bool
    /// 0 for a clear sky, 1 for a covered one.
    public let cover: Double

    /// Sunrise and sunset where no forecast says otherwise, in hours. The
    /// colours below are for a day of this length.
    public static let daylight: ClosedRange<Double> = 6...19

    private struct Stop {
        let hour: Double
        let top: UInt32
        let bottom: UInt32
        let phase: Phase
    }

    /// The colours at a few hours; the ones between are mixed. White reaches
    /// 4.5:1 on every `top`, where the greeting is; the ribbon at the bottom
    /// has a dark well of its own.
    private static let stops: [Stop] = [
        Stop(hour: 0, top: 0x0B1330, bottom: 0x27336E, phase: .night),
        Stop(hour: 5, top: 0x121C46, bottom: 0x42437F, phase: .night),
        Stop(hour: 6.5, top: 0x34498A, bottom: 0xD08A78, phase: .dawn),
        Stop(hour: 9, top: 0x1B5CB4, bottom: 0x5AA3E2, phase: .day),
        Stop(hour: 15.5, top: 0x1C5DB2, bottom: 0x62A8DF, phase: .day),
        Stop(hour: 17.5, top: 0x3A4B94, bottom: 0xDB8558, phase: .golden),
        Stop(hour: 19, top: 0x2A2A68, bottom: 0x9C527B, phase: .dusk),
        Stop(hour: 21, top: 0x0F1738, bottom: 0x2B3674, phase: .night),
        Stop(hour: 24, top: 0x0B1330, bottom: 0x27336E, phase: .night),
    ]

    public static func at(hour raw: Double, daylight sun: ClosedRange<Double> = daylight, cover: Double = 0) -> AOMDaySky {
        let clock = min(24, max(0, raw.isFinite ? raw : 12))
        let hour = canonical(clock, daylight: sun)
        let next = stops.firstIndex { $0.hour >= hour } ?? stops.count - 1
        let to = stops[next], from = stops[max(0, next - 1)]
        let share = to.hour > from.hour ? (hour - from.hour) / (to.hour - from.hour) : 0
        let covered = min(1, max(0, cover.isFinite ? cover : 0))
        return AOMDaySky(phase: share < 0.5 ? from.phase : to.phase,
                         top: clouded(mix(from.top, to.top, share), covered), bottom: clouded(mix(from.bottom, to.bottom, share), covered),
                         isSun: sun.contains(clock), cover: covered)
    }

    /// The hour of the drawn day (6 to 19) that a real day's hour stands for,
    /// so dusk falls at sunset in December as in June.
    static func canonical(_ hour: Double, daylight sun: ClosedRange<Double>) -> Double {
        guard sun.lowerBound > 0, sun.upperBound < 24, sun.upperBound - sun.lowerBound >= 1 else { return hour }
        if hour <= sun.lowerBound { return hour / sun.lowerBound * daylight.lowerBound }
        if hour >= sun.upperBound { return 24 - (24 - hour) / (24 - sun.upperBound) * (24 - daylight.upperBound) }
        return daylight.lowerBound + (hour - sun.lowerBound) / (sun.upperBound - sun.lowerBound) * (daylight.upperBound - daylight.lowerBound)
    }

    /// Cloud drains the colour toward a slate as bright as it was, never
    /// brighter, so white type reads as well as on a clear sky.
    private static func clouded(_ color: AOMRGB, _ cover: Double) -> AOMRGB {
        guard cover > 0 else { return color }
        let grey = 0.2126 * color.r + 0.7152 * color.g + 0.0722 * color.b
        let share = 0.72 * cover
        func toward(_ value: Double, _ target: Double) -> Double { value + (min(1, target) - value) * share }
        return AOMRGB(toward(color.r, grey * 0.90), toward(color.g, grey * 0.97), toward(color.b, grey * 1.18))
    }

    /// What the card shows at `share` of the way down: the top's colour holds
    /// behind the greeting and the weather, then opens toward the bottom's.
    public func color(at share: Double) -> AOMRGB {
        let mixed = min(1, max(0, share <= 0.42 ? share / 0.42 * 0.26 : 0.26 + (share - 0.42) / 0.58 * 0.74))
        func part(_ a: Double, _ b: Double) -> Double { a + (b - a) * mixed }
        return AOMRGB(part(top.r, bottom.r), part(top.g, bottom.g), part(top.b, bottom.b))
    }

    /// 9.0-n (N001, N419): the sky as it is drawn, under a black veil that is
    /// deepest across the middle, where the weather and the next thing stand.
    /// White type keeps 5:1 down to seven tenths of the card; below that is
    /// the day's bar, in a well of its own.
    public func ground(at share: Double) -> AOMRGB {
        let color = color(at: share), light = 1 - Self.veil(at: share)
        return AOMRGB(color.r * light, color.g * light, color.b * light)
    }

    /// As far down as white type reads with nothing behind it.
    public static let wordsReach = 0.7

    /// Where `ground` bends: the stops of its gradient.
    public static let bends: [Double] = [0, 0.15, 0.42, 0.75, 1]

    private static func veil(at share: Double) -> Double {
        let black = [0, 0, 0.20, 0.20, 0.10]
        let spot = min(1, max(0, share))
        let next = max(1, bends.firstIndex { $0 >= spot } ?? bends.count - 1)
        return black[next - 1] + (black[next] - black[next - 1]) * (spot - bends[next - 1]) / (bends[next] - bends[next - 1])
    }

    /// With Increase Contrast there is no sky, but a card in one colour: the
    /// top's, as deep as it takes for white type to reach 7:1.
    public var plain: AOMRGB {
        var depth = 1.0
        func shade() -> AOMRGB { AOMRGB(top.r * depth, top.g * depth, top.b * depth) }
        while depth > 0.1, AOMColorMath.contrast(AOMRGB(1, 1, 1), shade()) < 7 { depth -= 0.02 }
        return shade()
    }

    /// The black behind the day's bar, deeper by day: 4.5:1 for white type on
    /// it, and on the light column that marks the hour it is.
    public var wellOpacity: Double {
        switch phase {
        case .night: return 0.34
        case .dawn, .golden, .dusk: return 0.36
        case .day: return 0.38
        }
    }

    private static func mix(_ a: UInt32, _ b: UInt32, _ share: Double) -> AOMRGB {
        func part(_ value: UInt32, _ shift: UInt32) -> Double { Double(value >> shift & 0xFF) / 255 }
        func blend(_ shift: UInt32) -> Double { part(a, shift) + (part(b, shift) - part(a, shift)) * share }
        return AOMRGB(blend(16), blend(8), blend(0))
    }

    /// Fixed places for the night's stars (0…1 each, and a size), so they
    /// never jump when the card redraws.
    public static let stars: [(x: Double, y: Double, size: Double)] = {
        var seed: UInt64 = 0x9E3779B97F4A7C15
        func next() -> Double {
            seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17
            return Double(seed % 10_000) / 10_000
        }
        return (0..<56).map { _ in (next(), next() * 0.72, 0.6 + next() * 1.2) }
    }()

    /// How strongly the stars show: none by day or behind cloud, all of them
    /// deep at night.
    public var starlight: Double {
        let clear = max(0, 1 - cover * 1.2)
        switch phase {
        case .night: return clear
        case .dusk: return 0.45 * clear
        case .dawn: return 0.25 * clear
        case .day, .golden: return 0
        }
    }
}
