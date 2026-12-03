import Foundation
import AppKit
import CoreGraphics
import CoreImage

// 7.27: split out of AnnotationDocument.swift (one type per file).

/// The preset colours, matching the swatch row CleanShot shows.
///
/// Stored as a fixed enum rather than a free colour so a preset saved on one
/// machine reads back identically on another, and so the palette stays a
/// deliberate set rather than drifting into arbitrary values.
public enum AnnotationColor: String, CaseIterable, Identifiable, Codable {
    // Declaration order is the swatch order: CleanShot's palette, then gray.
    // Raw values are what is persisted, so reordering is format-compatible.
    case black, red, orange, yellow, green, turquoise, blue, purple, pink, white, gray

    public var id: String { rawValue }

    public var displayName: String { rawValue.capitalized }

    /// CleanShot X's default palette, in its order.
    public static let palette: [AnnotationColor] = [.black, .red, .orange, .yellow, .green,
                                             .turquoise, .blue, .purple, .pink, .white]

    public var nsColor: NSColor {
        switch self {
        case .red: return NSColor(srgbRed: 1.00, green: 0.23, blue: 0.19, alpha: 1)
        case .orange: return NSColor(srgbRed: 1.00, green: 0.58, blue: 0.00, alpha: 1)
        case .yellow: return NSColor(srgbRed: 1.00, green: 0.80, blue: 0.00, alpha: 1)
        case .green: return NSColor(srgbRed: 0.20, green: 0.78, blue: 0.35, alpha: 1)
        case .turquoise: return NSColor(srgbRed: 0.19, green: 0.78, blue: 0.80, alpha: 1)
        case .blue: return NSColor(srgbRed: 0.00, green: 0.48, blue: 1.00, alpha: 1)
        case .purple: return NSColor(srgbRed: 0.69, green: 0.32, blue: 0.87, alpha: 1)
        case .pink: return NSColor(srgbRed: 1.00, green: 0.18, blue: 0.33, alpha: 1)
        case .black: return NSColor(srgbRed: 0.00, green: 0.00, blue: 0.00, alpha: 1)
        case .white: return NSColor(srgbRed: 1.00, green: 1.00, blue: 1.00, alpha: 1)
        case .gray: return NSColor(srgbRed: 0.56, green: 0.56, blue: 0.58, alpha: 1)
        }
    }
}
