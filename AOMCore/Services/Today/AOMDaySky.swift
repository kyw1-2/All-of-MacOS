import Foundation

/// 9.0 (second pass): the sky on Today's first card. It follows the clock as
/// Weather's backgrounds do, and as Tide Guide's palette follows the day
/// (Apple Design Award 2026, Visuals and Graphics): night, dawn, day, golden
/// hour, dusk. Pure, so the colours and their contrast with white type are
/// tested rather than eyeballed.
public struct AOMDaySky: Equatable, Sendable {
    public enum Phase: String, CaseIterable, Sendable { case night, dawn, day, golden, dusk }

    public let phase: Phase
    /// Behind the greeting, and behind the day's ribbon.
    public let top: AOMRGB
    public let bottom: AOMRGB
    /// Where the sun or moon stands: 0…1 across the card and up it.
    public let x: Double
    public let y: Double
    public let isSun: Bool

    /// Sunrise and sunset as the card draws them, in hours.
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

    public static func at(hour raw: Double) -> AOMDaySky {
        let hour = min(24, max(0, raw.isFinite ? raw : 12))
        let next = stops.firstIndex { $0.hour >= hour } ?? stops.count - 1
        let to = stops[next], from = stops[max(0, next - 1)]
        let share = to.hour > from.hour ? (hour - from.hour) / (to.hour - from.hour) : 0
        let isSun = daylight.contains(hour)
        // One arc by day and one by night, each rising and setting.
        let length = daylight.upperBound - daylight.lowerBound
        let along = isSun ? (hour - daylight.lowerBound) / length
            : ((hour > daylight.upperBound ? hour - daylight.upperBound : hour + 24 - daylight.upperBound) / (24 - length))
        return AOMDaySky(phase: share < 0.5 ? from.phase : to.phase,
                         top: mix(from.top, to.top, share), bottom: mix(from.bottom, to.bottom, share),
                         x: 0.06 + 0.88 * along, y: sin(along * .pi), isSun: isSun)
    }

    public static func at(_ date: Date, calendar: Calendar = .current) -> AOMDaySky {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return at(hour: Double(parts.hour ?? 12) + Double(parts.minute ?? 0) / 60)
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

    /// How strongly the stars show: none by day, all of them deep at night.
    public var starlight: Double {
        switch phase {
        case .night: return 1
        case .dusk: return 0.45
        case .dawn: return 0.25
        case .day, .golden: return 0
        }
    }
}
