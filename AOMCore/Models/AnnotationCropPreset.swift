import CoreGraphics

/// Aspect ratios offered by the crop toolbar (3.3.3 adds the portrait,
/// photo and ultrawide ratios and "Original").
///
/// Compiled into the Quick Look extensions too (Models/Annotation*.swift).
public enum AnnotationCropPreset: String, CaseIterable, Identifiable {
    case freeform, original, square, r16x9, r4x3, r3x2, r21x9, r9x16, r3x4, r2x3, r4x5

    public var title: String {
        switch self {
        case .freeform: return "Freeform"
        case .original: return "Original"
        case .square: return "Square"
        case .r16x9: return "16:9"
        case .r4x3: return "4:3"
        case .r3x2: return "3:2"
        case .r21x9: return "21:9"
        case .r9x16: return "9:16"
        case .r3x4: return "3:4"
        case .r2x3: return "2:3"
        case .r4x5: return "4:5"
        }
    }

    /// Width ÷ height; 0 means freeform. "Original" uses `imageSize`.
    public func ratio(imageSize: CGSize) -> CGFloat {
        switch self {
        case .freeform: return 0
        case .original:
            guard imageSize.width > 0, imageSize.height > 0 else { return 0 }
            return imageSize.width / imageSize.height
        case .square: return 1
        case .r16x9: return 16.0 / 9.0
        case .r4x3: return 4.0 / 3.0
        case .r3x2: return 3.0 / 2.0
        case .r21x9: return 21.0 / 9.0
        case .r9x16: return 9.0 / 16.0
        case .r3x4: return 3.0 / 4.0
        case .r2x3: return 2.0 / 3.0
        case .r4x5: return 4.0 / 5.0
        }
    }

    /// The preset that `ratio` is. A fixed ratio wins over "Original" when both match.
    public static func matching(_ ratio: CGFloat, imageSize: CGSize) -> AnnotationCropPreset {
        func has(_ preset: AnnotationCropPreset) -> Bool { abs(preset.ratio(imageSize: imageSize) - ratio) < 0.0001 }
        return allCases.first { $0 != .original && has($0) } ?? (has(.original) ? .original : .freeform)
    }

    /// The largest rect of `ratio` inside `bounds`, centred on `bounds` (what
    /// picking a preset selects before the user adjusts it).
    public static func centredRect(ratio: CGFloat, in bounds: CGRect) -> CGRect {
        guard ratio > 0, ratio.isFinite, bounds.width > 0, bounds.height > 0 else { return bounds }
        var size = CGSize(width: bounds.width, height: bounds.width / ratio)
        if size.height > bounds.height { size = CGSize(width: bounds.height * ratio, height: bounds.height) }
        return CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                      width: size.width, height: size.height)
    }

    /// 9.3.1: the rect of `ratio` that takes in `size`, drawn from `fixed`
    /// `toward` a side or a corner (x and y each -1, 0 or 1; 0 grows evenly to
    /// both sides), and no larger than `bounds` lets it be.
    public static func rect(ratio: CGFloat, covering size: CGSize, from fixed: CGPoint, toward: CGPoint, in bounds: CGRect) -> CGRect {
        guard ratio > 0, ratio.isFinite, bounds.width > 0, bounds.height > 0 else { return CGRect(origin: fixed, size: size) }
        let x = min(max(fixed.x, bounds.minX), bounds.maxX), y = min(max(fixed.y, bounds.minY), bounds.maxY)
        func room(_ low: CGFloat, _ high: CGFloat, _ direction: CGFloat) -> CGFloat {
            direction < 0 ? low : direction > 0 ? high : 2 * min(low, high)
        }
        // A side only says its own length; a corner the longer of the two.
        let wanted = toward.y == 0 ? size.width : toward.x == 0 ? size.height * ratio : max(size.width, size.height * ratio)
        let width = max(0, min(wanted, room(x - bounds.minX, bounds.maxX - x, toward.x),
                               room(y - bounds.minY, bounds.maxY - y, toward.y) * ratio))
        let height = width / ratio
        return CGRect(x: toward.x < 0 ? x - width : toward.x > 0 ? x : x - width / 2,
                      y: toward.y < 0 ? y - height : toward.y > 0 ? y : y - height / 2,
                      width: width, height: height)
    }
}
