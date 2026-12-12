import CoreGraphics

/// Pure helpers for the All-In-One selection, kept AppKit-free for tests.
package enum AllInOneSelection {
    /// Arrow-key nudge (1 pt, 10 pt with Shift), clamped inside `bounds`.
    /// Returns nil for keys that are not arrows.
    package static func nudged(_ rect: CGRect, keyCode: UInt16, large: Bool, within bounds: CGRect) -> CGRect? {
        let step: CGFloat = large ? 10 : 1
        var moved = rect
        switch keyCode {
        case 123: moved.origin.x -= step   // ←
        case 124: moved.origin.x += step   // →
        case 125: moved.origin.y += step   // ↓ (top-left origin)
        case 126: moved.origin.y -= step   // ↑
        default: return nil
        }
        return clamped(moved, within: bounds)
    }

    /// Keeps the rectangle's size where possible and its origin inside `bounds`.
    package static func clamped(_ rect: CGRect, within bounds: CGRect) -> CGRect {
        guard bounds.width > 0, bounds.height > 0 else { return rect }
        let width = min(max(1, rect.width), bounds.width)
        let height = min(max(1, rect.height), bounds.height)
        let x = min(max(bounds.minX, rect.minX), bounds.maxX - width)
        let y = min(max(bounds.minY, rect.minY), bounds.maxY - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// Applies W × H pixel values typed into the toolbar, anchored at the origin.
    package static func resized(_ rect: CGRect, pixelWidth: Int?, pixelHeight: Int?,
                                scale: CGFloat, within bounds: CGRect) -> CGRect {
        let s = max(1, scale)
        var result = rect
        if let pixelWidth, pixelWidth > 0 { result.size.width = CGFloat(pixelWidth) / s }
        if let pixelHeight, pixelHeight > 0 { result.size.height = CGFloat(pixelHeight) / s }
        return clamped(result, within: bounds)
    }
}
