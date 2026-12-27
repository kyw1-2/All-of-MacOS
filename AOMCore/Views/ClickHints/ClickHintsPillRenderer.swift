import AppKit

/// How pills look: an opaque keycap-like capsule (design-340 b.17: 22 pt,
/// Callout semibold) that reads over any content, with the accent fill on
/// the typed prefix. Light and dark follow the appearance; Increase
/// Contrast swaps the halo for a full-strength 1.5 pt border.
public struct ClickHintsPillStyle {
    public var fill: CGColor
    public var text: CGColor
    public var border: CGColor
    public var borderWidth: CGFloat
    public var accent: CGColor
    public var onAccent: CGColor
    /// The halo behind the pill; nil with Increase Contrast (borders replace shadows, b.11).
    public var halo: CGColor?
    public var font: NSFont
    public var height: CGFloat
    public var padding: CGFloat

    public static func resolve(dark: Bool, increasedContrast: Bool, size: ClickHintsSize,
                        accent: NSColor = .controlAccentColor) -> ClickHintsPillStyle {
        // The system text style for the size, semibold (no fixed point size).
        let pointSize = NSFont.preferredFont(forTextStyle: size.textStyle).pointSize
        let font = NSFont.systemFont(ofSize: pointSize, weight: .semibold)
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        var accentColor = accent.cgColor
        appearance?.performAsCurrentDrawingAppearance {
            accentColor = (accent.usingColorSpace(.sRGB) ?? accent).cgColor
        }
        if let deep = NSColor(cgColor: accentColor) { accentColor = AOMContrast.fill(deep).cgColor }
        let onAccent = NSColor(cgColor: accentColor).map { AOMContrast.controlInk(on: $0).cgColor } ?? CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        let black = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        if increasedContrast {
            return ClickHintsPillStyle(fill: dark ? black : white, text: dark ? white : black, border: dark ? white : black,
                                       borderWidth: 1.5, accent: accentColor, onAccent: onAccent, halo: nil,
                                       font: font, height: size.height, padding: (size.height * 0.3).rounded())
        }
        return ClickHintsPillStyle(
            fill: dark ? CGColor(srgbRed: 0.17, green: 0.17, blue: 0.18, alpha: 0.98) : CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.98),
            text: dark ? CGColor(srgbRed: 0.96, green: 0.96, blue: 0.97, alpha: 1) : CGColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1),
            border: dark ? CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.38) : CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.32),
            borderWidth: 1, accent: accentColor, onAccent: onAccent,
            halo: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: dark ? 0.6 : 0.35),
            font: font, height: size.height, padding: (size.height * 0.3).rounded())
    }

    /// The style for the current system appearance and contrast setting.
    @MainActor
    public static func current(size: ClickHintsSize) -> ClickHintsPillStyle {
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return resolve(dark: dark, increasedContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast, size: size)
    }
}

/// Draws one pill into an image (a layer's contents), so the overlay is a
/// handful of small layers and never a full-screen backing store.
public enum ClickHintsPillRenderer {
    public static let kern: CGFloat = 0.4

    /// Labels read in capitals, like key caps; typing ignores case.
    public static func displayText(_ label: String) -> String { label.uppercased() }

    /// A letter as the font draws it, and how far the next one is from it.
    private struct Letter {
        let glyph: CGGlyph
        let advance: CGFloat
    }

    private struct LetterKey: Hashable {
        let letter: Unicode.Scalar
        let size: CGFloat
    }

    /// 9.2 (re-review 07-23): up to a thousand labels are made of some twenty
    /// letters, looked up once. Each label was typeset four times: for the
    /// room it needs, its picture's size, its place in it and the picture.
    private static let known = AOMLocked([LetterKey: Letter]())

    private static func letters(_ label: String, style: ClickHintsPillStyle) -> [Letter] {
        let font = style.font as CTFont, size = style.font.pointSize
        return known.withValue { known in
            displayText(label).unicodeScalars.map { scalar -> Letter in
                let key = LetterKey(letter: scalar, size: size)
                if let letter = known[key] { return letter }
                let units = Array(String(scalar).utf16)
                var glyphs = [CGGlyph](repeating: 0, count: units.count)
                CTFontGetGlyphsForCharacters(font, units, &glyphs, units.count)
                let advance = CTFontGetAdvancesForGlyphs(font, .horizontal, glyphs, nil, 1)
                let letter = Letter(glyph: glyphs[0], advance: CGFloat(advance) + kern)
                known[key] = letter
                return letter
            }
        }
    }

    private static func room(for letters: some Sequence<Letter>) -> CGFloat { letters.reduce(0) { $0 + $1.advance } }

    /// The pill's size in points, whole pixels wide at `scale`.
    public static func size(for label: String, style: ClickHintsPillStyle, scale: CGFloat = 2) -> CGSize {
        size(letters(label, style: style), style: style, scale: scale)
    }

    private static func size(_ letters: [Letter], style: ClickHintsPillStyle, scale: CGFloat) -> CGSize {
        let raw = max(style.height, room(for: letters) + style.padding * 2)
        return CGSize(width: (raw * scale).rounded(.up) / scale, height: style.height)
    }

    /// The pill image at `scale`. `typed` letters get the accent fill;
    /// `highlighted` fills the whole pill (the search match Return acts on).
    public static func image(label: String, typed: Int, highlighted: Bool, style: ClickHintsPillStyle, scale: CGFloat) -> CGImage? {
        let letters = letters(label, style: style)
        let size = size(letters, style: style, scale: scale)
        let width = Int((size.width * scale).rounded(.up)), height = Int((size.height * scale).rounded(.up))
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = AOMBitmap.context(width: width, height: height, space: space) else { return nil }
        context.scaleBy(x: scale, y: scale)
        let bounds = CGRect(origin: .zero, size: size)
        let inset = style.borderWidth / 2
        let capsuleRect = bounds.insetBy(dx: inset, dy: inset)
        let radius = capsuleRect.height / 2
        let capsule = CGPath(roundedRect: capsuleRect, cornerWidth: radius, cornerHeight: radius, transform: nil)

        context.addPath(capsule)
        context.setFillColor(highlighted ? style.accent : style.fill)
        context.fillPath()

        let typedCount = highlighted ? 0 : min(max(0, typed), letters.count)
        let left = max(style.padding, (size.width - room(for: letters)) / 2)
        // Capitals centred on the cap height.
        let baseline = (size.height - style.font.capHeight) / 2

        if typedCount > 0 {
            // The accent covers the typed letters, cut to the capsule's left end.
            let end = left + room(for: letters.prefix(typedCount)) + style.padding * 0.4
            context.saveGState()
            context.addPath(capsule)
            context.clip()
            context.setFillColor(style.accent)
            context.fill(CGRect(x: 0, y: 0, width: min(size.width, end), height: size.height))
            context.restoreGState()
        }

        context.addPath(capsule)
        context.setStrokeColor(highlighted ? style.onAccent : style.border)
        context.setLineWidth(style.borderWidth)
        context.strokePath()

        let font = style.font as CTFont
        var x = left
        context.textMatrix = .identity
        for (index, letter) in letters.enumerated() {
            context.setFillColor(highlighted || index < typedCount ? style.onAccent : style.text)
            CTFontDrawGlyphs(font, [letter.glyph], [CGPoint(x: x, y: baseline)], 1, context)
            x += letter.advance
        }
        return context.makeImage()
    }
}
