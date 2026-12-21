import Foundation

/// 9.0: one colour written the ways people paste it (Sip, Pika): Hex, RGB,
/// HSL, OKLCH, SwiftUI and AppKit. Pure.
public enum AOMColorFormat: String, CaseIterable, Identifiable, Sendable {
    case hex, rgb, hsl, oklch, swiftUI, appKit

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .hex: "Hex"
        case .rgb: "RGB"
        case .hsl: "HSL"
        case .oklch: "OKLCH"
        case .swiftUI: "SwiftUI"
        case .appKit: "AppKit"
        }
    }

    public func text(_ color: AOMRGB) -> String {
        func byte(_ value: Double) -> Int { Int((min(1, max(0, value)) * 255).rounded()) }
        func three(_ value: Double) -> String { String(format: "%.3f", min(1, max(0, value))) }
        switch self {
        case .hex: return color.hex
        case .rgb: return "rgb(\(byte(color.r)), \(byte(color.g)), \(byte(color.b)))"
        case .hsl:
            let hsl = Self.hsl(color)
            return "hsl(\(Int(hsl.h.rounded())), \(Int((hsl.s * 100).rounded()))%, \(Int((hsl.l * 100).rounded()))%)"
        case .oklch:
            let lch = Self.oklch(color)
            return String(format: "oklch(%.3f %.3f %.0f)", lch.l, lch.c, lch.h)
        case .swiftUI: return "Color(red: \(three(color.r)), green: \(three(color.g)), blue: \(three(color.b)))"
        case .appKit: return "NSColor(srgbRed: \(three(color.r)), green: \(three(color.g)), blue: \(three(color.b)), alpha: 1)"
        }
    }

    static func hsl(_ color: AOMRGB) -> (h: Double, s: Double, l: Double) {
        let high = max(color.r, color.g, color.b), low = min(color.r, color.g, color.b)
        let l = (high + low) / 2, span = high - low
        guard span > 0.00001 else { return (0, 0, l) }
        let s = span / (1 - abs(2 * l - 1))
        let h: Double
        switch high {
        case color.r: h = ((color.g - color.b) / span).truncatingRemainder(dividingBy: 6)
        case color.g: h = (color.b - color.r) / span + 2
        default: h = (color.r - color.g) / span + 4
        }
        return ((h * 60 + 360).truncatingRemainder(dividingBy: 360), min(1, s), l)
    }

    public static func oklch(_ color: AOMRGB) -> AOMOKLCH {
        let r = AOMColorMath.linear(color.r), g = AOMColorMath.linear(color.g), b = AOMColorMath.linear(color.b)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let lightness = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let bb = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        let chroma = (a * a + bb * bb).squareRoot()
        let hue = chroma < 0.0005 ? 0 : (atan2(bb, a) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
        return AOMOKLCH(lightness, chroma, hue)
    }

    /// "#1E90FF", "1e90ff" or "#19f" as a colour; nil for anything else.
    public static func parse(_ text: String) -> AOMRGB? {
        var hex = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if hex.hasPrefix("#") { hex.removeFirst() }
        if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        return AOMRGB(Double(value >> 16 & 0xFF) / 255, Double(value >> 8 & 0xFF) / 255, Double(value & 0xFF) / 255)
    }

    /// What a contrast ratio is good for, in WCAG's words.
    public static func grade(_ ratio: Double) -> String {
        switch ratio {
        case 7...: "AAA"
        case 4.5..<7: "AA"
        case 3..<4.5: "Large text only"
        default: "Too low"
        }
    }
}
