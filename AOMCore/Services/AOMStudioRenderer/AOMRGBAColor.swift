import Foundation
import CoreGraphics
import CoreImage
import AppKit
import AVFoundation
import ImageIO

// 7.27: split out of AOMStudioRenderer.swift (one type per file).

/// An sRGB colour kept as plain numbers, so Studio projects and settings stay
/// readable JSON (3.3.3: video backgrounds, click and highlight colours).
public struct AOMRGBAColor: Codable, Equatable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double = 1

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red; self.green = green; self.blue = blue; self.alpha = alpha
    }

    private static func unit(_ value: Double) -> Double { value.isFinite ? min(1, max(0, value)) : 0 }
    public var isValid: Bool { [red, green, blue, alpha].allSatisfy(\.isFinite) }
    public var ciColor: CIColor { ciColor(alpha: alpha) }
    public func ciColor(alpha: Double) -> CIColor {
        CIColor(red: CGFloat(Self.unit(red)), green: CGFloat(Self.unit(green)), blue: CGFloat(Self.unit(blue)),
                alpha: CGFloat(Self.unit(alpha)))
    }
    public var cgColor: CGColor {
        CGColor(srgbRed: CGFloat(Self.unit(red)), green: CGFloat(Self.unit(green)), blue: CGFloat(Self.unit(blue)),
                alpha: CGFloat(Self.unit(alpha)))
    }
    /// Converts any colour (a ColorPicker's, for example) to sRGB.
    public init?(cgColor: CGColor) {
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let converted = cgColor.converted(to: srgb, intent: .defaultIntent, options: nil),
              let parts = converted.components, parts.count >= 4 else { return nil }
        self.init(red: Double(parts[0]), green: Double(parts[1]), blue: Double(parts[2]), alpha: Double(parts[3]))
    }
    /// `#RRGGBB` or `#RRGGBBAA`.
    public init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6 || text.count == 8, let value = UInt32(text, radix: 16) else { return nil }
        let rgba = text.count == 6 ? (value << 8) | 0xFF : value
        self.init(red: Double((rgba >> 24) & 0xFF) / 255, green: Double((rgba >> 16) & 0xFF) / 255,
                  blue: Double((rgba >> 8) & 0xFF) / 255, alpha: Double(rgba & 0xFF) / 255)
    }
    public var hex: String {
        func byte(_ value: Double) -> Int { Int((Self.unit(value) * 255).rounded()) }
        return String(format: "#%02X%02X%02X%02X", byte(red), byte(green), byte(blue), byte(alpha))
    }
}
