import AppKit
import Combine

public enum WindowGeometry {
    /// AX/CG use a top-left origin; AppKit uses bottom-left of the primary display.
    public static func accessibilityFrame(_ frame: CGRect, primaryTop: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: primaryTop - frame.maxY, width: frame.width, height: frame.height)
    }
    public static func screenIndex(for window: CGRect, screens: [CGRect]) -> Int? {
        guard !screens.isEmpty else { return nil }
        let areas = screens.map { rect -> CGFloat in
            let overlap = rect.intersection(window)
            return overlap.isNull ? 0 : overlap.width * overlap.height
        }
        if let best = areas.indices.max(by: { areas[$0] < areas[$1] }), areas[best] > 0 { return best }
        return screens.indices.min {
            hypot(screens[$0].midX - window.midX, screens[$0].midY - window.midY) <
            hypot(screens[$1].midX - window.midX, screens[$1].midY - window.midY)
        }
    }
    public static func moved(_ window: CGRect, into visible: CGRect, maximize: Bool) -> CGRect {
        if maximize { return visible }
        let size = CGSize(width: min(window.width, visible.width), height: min(window.height, visible.height))
        return CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                      width: size.width, height: size.height)
    }
    /// Fractions of a display's visible area, in Accessibility top-left coordinates.
    public static func normalizedRect(x: Double, y: Double, width: Double, height: Double) -> CGRect? {
        let numbers = [x, y, width, height]
        guard numbers.allSatisfy({ $0.isFinite }), x >= 0, y >= 0,
              width >= 0.05, height >= 0.05, x + width <= 1.000001,
              y + height <= 1.000001 else { return nil }
        return CGRect(x: x, y: y, width: width, height: height)
    }
    public static func snapFrame(normalized: CGRect, visible: CGRect) -> CGRect {
        CGRect(x: visible.minX + visible.width * normalized.minX,
               y: visible.minY + visible.height * normalized.minY,
               width: visible.width * normalized.width,
               height: visible.height * normalized.height)
    }

    /// A tiled window with the Margin of Window Tiling kept round it.
    public static func inset(_ cell: CGRect, margin: CGFloat) -> CGRect {
        guard margin > 0, cell.width > 2 * margin, cell.height > 2 * margin else { return cell }
        return cell.insetBy(dx: margin, dy: margin)
    }

    public static func windowActuallyMoved(from before: CGRect, to after: CGRect) -> Bool {
        abs(before.width - after.width) <= 4 && abs(before.height - after.height) <= 4 &&
        abs(before.minX - after.minX) + abs(before.minY - after.minY) >= 6
    }
    public static func screenEdgeDropPoint(_ point: CGPoint, screen: CGRect, visible: CGRect) -> CGPoint? {
        guard screen.contains(point), visible.width > 0, visible.height > 0 else { return nil }
        // Menu bar / Dock strips still activate the nearest usable edge.
        return CGPoint(x: min(1, max(0, (point.x-visible.minX)/visible.width)),
                       y: min(1, max(0, (visible.maxY-point.y)/visible.height)))
    }
    public static func close(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX-b.minX) <= 3 && abs(a.minY-b.minY) <= 3 &&
        abs(a.width-b.width) <= 3 && abs(a.height-b.height) <= 3
    }

    /// Where a window that kept its own size belongs inside a snap cell, the
    /// way Swish 1.13.3 places it (`FUN_1000329c8`, recovered by the DeepSeek
    /// Harness Ghidra pass on 2026-10-27): after writing size → position → size
    /// it reads the size back and, when the app refused the cell's size (a
    /// minimum or fixed size), keeps the snapped edge. A first column stays
    /// flush left, a last column flush right, and a full-span or middle cell
    /// centres the window; rows work the same way. The result stays on the
    /// display, and a window larger than the display keeps its leading edge
    /// visible. Accessibility (top-left) coordinates.
    public static func anchoredFrame(desired: CGRect, actualSize: CGSize, visible: CGRect,
                              tolerance: CGFloat = 24) -> CGRect {
        func place(_ lower: CGFloat, _ upper: CGFloat, _ areaLower: CGFloat, _ areaUpper: CGFloat,
                   _ length: CGFloat) -> CGFloat {
            let leading = abs(lower - areaLower) <= tolerance
            let trailing = abs(upper - areaUpper) <= tolerance
            let origin: CGFloat
            if leading && !trailing { origin = lower }
            else if trailing && !leading { origin = upper - length }
            else { origin = (lower + upper - length) / 2 }
            let highest = areaUpper - length
            return highest < areaLower ? areaLower : min(max(origin, areaLower), highest)
        }
        return CGRect(x: place(desired.minX, desired.maxX, visible.minX, visible.maxX, actualSize.width),
                      y: place(desired.minY, desired.maxY, visible.minY, visible.maxY, actualSize.height),
                      width: actualSize.width, height: actualSize.height)
    }
}
