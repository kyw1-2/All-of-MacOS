import Foundation
import AppKit
import CoreGraphics
import CoreImage

// 7.27: split out of AnnotationDocument.swift (one type per file).

/// The background behind an expanded canvas (CleanShot Background Tool).
///
/// Decoding tolerates every key being absent so projects written before a
/// field existed keep opening.
public struct AnnotationBackground: Equatable, Codable {
    public enum Kind: String, CaseIterable, Identifiable, Codable {
        case solid, gradient, blurred, wallpaper
        public var id: String { rawValue }
    }

    public enum GradientPreset: String, CaseIterable, Identifiable, Codable {
        case custom, sunset, ocean, sequoia, aurora, peach, mint, lavender, midnight, ember, citrus, slate
        public var id: String { rawValue }
        public var displayName: String { rawValue == "custom" ? "Custom" : rawValue.capitalized }

        /// The swatches shown in the Gradients section (Custom is edited separately).
        public static let gallery: [GradientPreset] = allCases.filter { $0 != .custom }

        /// Original AOM colour stops (sRGB), top-left → bottom-right.
        public var stops: [(CGFloat, CGFloat, CGFloat)] {
            switch self {
            case .custom: return []
            case .sunset: return [(0.28, 0.12, 0.54), (0.76, 0.23, 0.54), (1, 0.48, 0.32), (1, 0.78, 0.48)]
            case .ocean: return [(0.05, 0.12, 0.38), (0.08, 0.39, 0.75), (0.08, 0.70, 0.80), (0.55, 0.90, 0.85)]
            case .sequoia: return [(0.12, 0.23, 0.20), (0.26, 0.42, 0.31), (0.64, 0.63, 0.38), (0.91, 0.71, 0.45)]
            case .aurora: return [(0.10, 0.85, 0.65), (0.20, 0.45, 0.95), (0.55, 0.25, 0.85)]
            case .peach: return [(1.00, 0.85, 0.72), (0.98, 0.62, 0.60), (0.90, 0.45, 0.62)]
            case .mint: return [(0.80, 0.98, 0.88), (0.45, 0.88, 0.78), (0.20, 0.66, 0.70)]
            case .lavender: return [(0.93, 0.88, 1.00), (0.74, 0.66, 0.96), (0.52, 0.47, 0.88)]
            case .midnight: return [(0.04, 0.05, 0.14), (0.14, 0.12, 0.32), (0.30, 0.20, 0.48)]
            case .ember: return [(0.98, 0.78, 0.22), (0.96, 0.43, 0.20), (0.75, 0.13, 0.25)]
            case .citrus: return [(0.98, 0.98, 0.55), (0.70, 0.92, 0.35), (0.25, 0.75, 0.40)]
            case .slate: return [(0.82, 0.85, 0.89), (0.55, 0.60, 0.68), (0.28, 0.32, 0.40)]
            }
        }
    }

    /// CleanShot "Ratio": Auto + fixed canvas ratios.
    public enum Ratio: String, CaseIterable, Identifiable, Codable {
        case auto
        case square = "1:1", r3x4 = "3:4", r4x3 = "4:3", r3x2 = "3:2", r16x9 = "16:9", r4x5 = "4:5", r9x16 = "9:16"
        public var id: String { rawValue }
        public var title: String { self == .auto ? "Auto" : rawValue }
        /// Width ÷ height, nil for Auto.
        public var value: CGFloat? {
            switch self {
            case .auto: return nil
            case .square: return 1
            case .r3x4: return 3.0 / 4
            case .r4x3: return 4.0 / 3
            case .r3x2: return 3.0 / 2
            case .r16x9: return 16.0 / 9
            case .r4x5: return 4.0 / 5
            case .r9x16: return 9.0 / 16
            }
        }
    }

    public var kind: Kind = .gradient
    public var gradientPreset: GradientPreset = .custom
    public var cornerRadius: CGFloat = 16
    public var color: AnnotationColor = .gray
    public var gradientStart: AnnotationColor = .purple
    public var gradientEnd: AnnotationColor = .blue
    /// Padding around the image, in points. Zero means no expansion.
    public var padding: CGFloat = 0
    /// Extra margin inside the rounded frame, filled with the screenshot's edge colour (points).
    public var inset: CGFloat = 0
    /// Drop shadow strength, 0…1 (0.5 matches the original fixed shadow).
    public var shadow: CGFloat = 0.5
    /// 3 × 3 alignment cell, row-major: 0 = top-left, 4 = centre, 8 = bottom-right.
    public var alignment: Int = 4
    public var ratio: Ratio = .auto
    /// Shift the screenshot so its visual content (not its uniform border) is centred.
    public var autoBalance: Bool = false
    /// Plain colour as RRGGBB (overrides `color` when set).
    public var solidHex: String?
    /// A system desktop picture, for `.wallpaper`.
    public var wallpaperPath: String?

    public var isExpanded: Bool { padding > 0 || inset > 0 || ratio != .auto }

    public var resolvedSolidColor: NSColor {
        solidHex.flatMap(AnnotationColorLibrary.color(fromHex:)) ?? color.nsColor
    }

    public var gradientColors: [NSColor] {
        guard gradientPreset != .custom else { return [gradientStart.nsColor, gradientEnd.nsColor] }
        return gradientPreset.stops.map { NSColor(srgbRed: $0.0, green: $0.1, blue: $0.2, alpha: 1) }
    }

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case kind, gradientPreset, cornerRadius, color, gradientStart, gradientEnd, padding
        case inset, shadow, alignment, ratio, autoBalance, solidHex, wallpaperPath
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AnnotationBackground()
        kind = (try? c.decodeIfPresent(Kind.self, forKey: .kind)) ?? defaults.kind
        gradientPreset = (try? c.decodeIfPresent(GradientPreset.self, forKey: .gradientPreset)) ?? defaults.gradientPreset
        cornerRadius = try c.decodeIfPresent(CGFloat.self, forKey: .cornerRadius) ?? defaults.cornerRadius
        color = (try? c.decodeIfPresent(AnnotationColor.self, forKey: .color)) ?? defaults.color
        gradientStart = (try? c.decodeIfPresent(AnnotationColor.self, forKey: .gradientStart)) ?? defaults.gradientStart
        gradientEnd = (try? c.decodeIfPresent(AnnotationColor.self, forKey: .gradientEnd)) ?? defaults.gradientEnd
        padding = try c.decodeIfPresent(CGFloat.self, forKey: .padding) ?? defaults.padding
        inset = try c.decodeIfPresent(CGFloat.self, forKey: .inset) ?? defaults.inset
        shadow = try c.decodeIfPresent(CGFloat.self, forKey: .shadow) ?? defaults.shadow
        alignment = try c.decodeIfPresent(Int.self, forKey: .alignment) ?? defaults.alignment
        ratio = (try? c.decodeIfPresent(Ratio.self, forKey: .ratio)) ?? defaults.ratio
        autoBalance = try c.decodeIfPresent(Bool.self, forKey: .autoBalance) ?? defaults.autoBalance
        solidHex = try c.decodeIfPresent(String.self, forKey: .solidHex)
        wallpaperPath = try c.decodeIfPresent(String.self, forKey: .wallpaperPath)
    }

    /// Range checks shared by project and preset loading.
    public var isValid: Bool {
        [padding, cornerRadius, inset].allSatisfy { $0.isFinite && (0...2000).contains($0) }
            && shadow.isFinite && (0...1).contains(shadow) && (0...8).contains(alignment)
            && (solidHex.map { $0.count <= 8 } ?? true) && (wallpaperPath.map { $0.utf8.count <= 4096 } ?? true)
    }
}
