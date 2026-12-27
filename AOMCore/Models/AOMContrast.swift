import AppKit

/// 9.6.2: which ink reads on a colour, by WCAG's contrast ratio. Three places
/// guessed it from three thresholds, and white on the blue, purple, pink and
/// red accents stayed under 4.5 to 1.
public enum AOMContrast {
    public static let dark = NSColor(srgbRed: 0.08, green: 0.08, blue: 0.09, alpha: 1)
    public static let light = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    /// Enough for text of any size.
    public static let enough = 4.5

    public static func luminance(_ color: NSColor) -> Double? {
        guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
        func linear(_ c: CGFloat) -> Double { let c = Double(c); return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent) + 0.0722 * linear(rgb.blueComponent)
    }

    public static func ratio(_ a: NSColor, _ b: NSColor) -> Double {
        guard let a = luminance(a), let b = luminance(b) else { return 1 }
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// Black or white, whichever reads better.
    public static func ink(on color: NSColor) -> NSColor {
        ratio(color, .black.usingColorSpace(.sRGB) ?? dark) >= ratio(color, light) ? NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1) : light
    }

    /// The ink of a control in an accent: white as macOS has it, dark on the light ones.
    public static func controlInk(on color: NSColor) -> NSColor { (luminance(color) ?? 0) > 0.35 ? dark : light }

    /// The same colour, as much deeper as white text on it needs.
    public static func fill(_ color: NSColor) -> NSColor {
        guard let rgb = color.usingColorSpace(.sRGB), controlInk(on: rgb) == light else { return color }
        var share: CGFloat = 1
        var now = rgb
        while ratio(now, light) < enough, share > 0.5 {
            share -= 0.02
            now = NSColor(srgbRed: rgb.redComponent * share, green: rgb.greenComponent * share, blue: rgb.blueComponent * share, alpha: rgb.alphaComponent)
        }
        return now
    }
}
