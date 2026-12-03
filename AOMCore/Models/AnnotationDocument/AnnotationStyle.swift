import Foundation
import AppKit
import CoreGraphics
import CoreImage

// 7.27: split out of AnnotationDocument.swift (one type per file).

/// How an object is painted.
public struct AnnotationStyle: Equatable, Codable {
    public var color: AnnotationColor = .red
    public var thickness: CGFloat = 3
    public var fontSize: CGFloat = 24
    public var opacity: Double = 1
    /// Arrow head shape, for `.arrow`.
    public var arrowStyle: ArrowStyle = .standard
    /// Pixel block size for `.pixelate`, in output pixels.
    public var pixelBlockSize: CGFloat = 16
    /// Gaussian radius in output pixels.
    public var blurRadius: CGFloat = 8
    /// Corner radius for the rounded-rectangle tools.
    public var cornerRadius: CGFloat = 0
    /// Shape for `.spotlight`.
    public var spotlightShape: SpotlightShape?
    /// Outer dimming opacity for `.spotlight`.
    public var spotlightOpacity: Double?
    /// Sequence formatting for `.counter`.
    public var counterStyle: CounterStyle?

    public var customColorHex: String?
    public var fontName: String?
    public var bold: Bool?
    public var italic: Bool?
    public var textOutline: Bool?

    // C03 text styles (3.3.3). Defined with their rendering in
    // AnnotationTextStyle.swift; nil keeps the 3.3.2 look.
    /// Explicit weight; nil uses `bold` (semibold or regular), as before.
    public var fontWeight: AnnotationFontWeight?
    public var textAlignment: AnnotationTextAlignment?
    /// A box behind the text; nil or `.none` means no box.
    public var textBackground: AnnotationTextBackground?
    /// Box colour, RRGGBB(AA). nil: the box uses the main colour.
    public var textBackgroundHex: String?
    /// Glyph colour, RRGGBB(AA). nil: the main colour, or black/white over a
    /// box drawn in the main colour.
    public var textColorHex: String?
    /// Outline colour, RRGGBB(AA). nil: black at 55 %.
    public var textOutlineHex: String?
    /// Outline width in percent of the font size. nil: the thin 3.3.2 edge.
    public var textOutlineWidth: CGFloat?
    public var textShadow: Bool?

    /// 6.5: through the color library's parser, so an RRGGBBAA value (the
    /// library's own format) is honoured instead of falling back to the swatch.
    public var resolvedColor: NSColor {
        customColorHex.flatMap(AnnotationColorLibrary.color(fromHex:)) ?? color.nsColor
    }

    public func resolvedFont(size: CGFloat) -> NSFont {
        if let weight = fontWeight {
            // 3.3.3: an explicit weight. `fontName` holds a family name from
            // the font picker; `NSFont(name:)` alone misses most families.
            let wantsItalic = italic == true
            var font = fontName.flatMap { family in
                NSFontManager.shared.font(withFamily: family, traits: wantsItalic ? .italicFontMask : [],
                                          weight: weight.fontManagerWeight, size: size)
                    ?? NSFont(name: family, size: size)
            } ?? NSFont.systemFont(ofSize: size, weight: weight.nsWeight)
            if wantsItalic, !font.fontDescriptor.symbolicTraits.contains(.italic) {
                font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
            }
            return font
        }
        let base = fontName.flatMap { NSFont(name: $0, size: size) }
            ?? fontName.flatMap { family in
                NSFontManager.shared.font(withFamily: family, traits: [],
                                          weight: (bold ?? true) ? 8 : 5, size: size)
            }
            ?? NSFont.systemFont(ofSize: size, weight: (bold ?? true) ? .semibold : .regular)
        var traits: NSFontTraitMask = []
        if bold == true { traits.insert(.boldFontMask) }
        if italic == true { traits.insert(.italicFontMask) }
        return traits.isEmpty ? base : NSFontManager.shared.convert(base, toHaveTrait: traits)
    }

    public init() {}
}
