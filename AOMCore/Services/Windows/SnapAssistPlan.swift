import CoreGraphics

// 9.4: the other half, after a window was snapped to one. Pure, in the
// window server's coordinates (y grows downward).

public enum SnapAssistPlan {
    /// A window this near an edge is at it: the largest gap AOM leaves round snapped windows.
    static let edge: CGFloat = 26
    /// A remainder narrower than this share of the display is no place for a window.
    static let least: CGFloat = 0.24

    /// What a window along one whole side of the display leaves beside it,
    /// with the same gap round it; nil for a quarter, a middle third, a window
    /// that fills the display or one that stands free.
    public static func remainder(of visible: CGRect, beside window: CGRect) -> CGRect? {
        guard visible.width > 0, visible.height > 0 else { return nil }
        let left = window.minX - visible.minX, right = visible.maxX - window.maxX
        let top = window.minY - visible.minY, bottom = visible.maxY - window.maxY
        func at(_ gap: CGFloat) -> Bool { gap > -edge && gap <= edge }
        let gap = max(0, [left, right, top, bottom].filter(at).min() ?? 0)
        let area = visible.insetBy(dx: gap, dy: gap)
        let rest: CGRect
        switch (at(left), at(right), at(top), at(bottom)) {
        case (true, false, true, true):
            rest = CGRect(x: window.maxX + gap, y: area.minY, width: area.maxX - window.maxX - gap, height: area.height)
        case (false, true, true, true):
            rest = CGRect(x: area.minX, y: area.minY, width: window.minX - gap - area.minX, height: area.height)
        case (true, true, true, false):
            rest = CGRect(x: area.minX, y: window.maxY + gap, width: area.width, height: area.maxY - window.maxY - gap)
        case (true, true, false, true):
            rest = CGRect(x: area.minX, y: area.minY, width: area.width, height: window.minY - gap - area.minY)
        default: return nil
        }
        guard rest.width >= visible.width * least, rest.height >= visible.height * least else { return nil }
        return rest
    }

    /// The first window that shows in the remainder fills it already: the
    /// second half of two was snapped, or a pair is being swapped.
    public static func isFilled(_ rest: CGRect, windowsFrontToBack: [CGRect]) -> Bool {
        guard let first = windowsFrontToBack.first(where: { !$0.intersection(rest).isNull && $0.intersection(rest).area > rest.area * 0.1 })
        else { return false }
        let shared = first.intersection(rest).area
        return shared >= rest.area * 0.88 && shared >= first.area * 0.88
    }

    /// How the cards stand in the room there is: columns, and the rows that fit.
    public static func grid(count: Int, in size: CGSize, card: CGSize, gap: CGFloat) -> (columns: Int, rows: Int) {
        guard count > 0 else { return (0, 0) }
        let across = max(1, Int((size.width + gap) / (card.width + gap)))
        let down = max(1, Int((size.height + gap) / (card.height + gap)))
        // Near a square, and never wider than there are windows.
        let wanted = max(1, Int(Double(count).squareRoot().rounded(.up)))
        var columns = min(across, max(wanted, (count + down - 1) / down))
        columns = min(columns, count)
        return (columns, min(down, (count + columns - 1) / columns))
    }
}

private extension CGRect {
    var area: CGFloat { isNull || isEmpty ? 0 : width * height }
}
