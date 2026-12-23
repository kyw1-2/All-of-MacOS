import AppKit

/// 9.2 (re-review 09-8, 09-9): one display darkened except for a rounded hole,
/// for the spotlight and for dimming behind the front window. Four plain parts
/// lie around the hole and four small ones round its corners; a hole that goes
/// along with something only moves them. Drawn as one picture it took 33 MB for
/// a 3840 × 2160 display and was filled anew at every move.
@MainActor
final class DarkScreen {
    private struct Shown: Equatable {
        let hole: CGRect?
        let radius: CGFloat
        let bounds: CGRect
    }

    let root = CALayer()
    var alpha: CGFloat {
        didSet { if alpha != oldValue { Self.atOnce { paint() } } }
    }
    private let sides = (0..<4).map { _ in CALayer() }
    private let corners = (0..<4).map { _ in CAShapeLayer() }
    private var shown: Shown?

    init(alpha: CGFloat, scale: CGFloat) {
        self.alpha = alpha
        sides.forEach(root.addSublayer)
        for corner in corners {
            corner.contentsScale = scale
            root.addSublayer(corner)
        }
        paint()
    }

    private func paint() {
        let dark = CGColor(gray: 0, alpha: alpha)
        sides.forEach { $0.backgroundColor = dark }
        corners.forEach { $0.fillColor = dark }
    }

    /// Without the animation Core Animation adds to a change.
    static func atOnce(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    /// `hole`: nil leaves the whole display dark.
    func show(hole: CGRect?, radius: CGFloat, in bounds: CGRect) {
        let next = Shown(hole: hole, radius: radius, bounds: bounds)
        guard next != shown else { return }
        let rounds = shown?.radius != radius
        shown = next
        Self.atOnce {
            root.frame = bounds
            for (side, frame) in zip(sides, Self.around(hole ?? .null, in: bounds)) { side.frame = frame }
            for (index, corner) in corners.enumerated() {
                corner.isHidden = hole == nil
                let right = index % 2 == 1, top = index >= 2
                if rounds { corner.path = Self.corner(radius, right: right, top: top) }
                guard let hole else { continue }
                corner.frame = CGRect(x: right ? hole.maxX - radius : hole.minX, y: top ? hole.maxY - radius : hole.minY,
                                      width: radius, height: radius)
            }
        }
    }

    /// Pure: what is left of `bounds` around `hole`: left, right, below, above.
    nonisolated static func around(_ hole: CGRect, in bounds: CGRect) -> [CGRect] {
        let hole = hole.intersection(bounds)
        guard !hole.isNull else { return [bounds, .zero, .zero, .zero] }
        return [CGRect(x: bounds.minX, y: bounds.minY, width: hole.minX - bounds.minX, height: bounds.height),
                CGRect(x: hole.maxX, y: bounds.minY, width: bounds.maxX - hole.maxX, height: bounds.height),
                CGRect(x: hole.minX, y: bounds.minY, width: hole.width, height: hole.minY - bounds.minY),
                CGRect(x: hole.minX, y: hole.maxY, width: hole.width, height: bounds.maxY - hole.maxY)]
    }

    /// Pure: the dark that rounds one corner of the hole, in a square of `radius`.
    nonisolated static func corner(_ radius: CGFloat, right: Bool, top: Bool) -> CGPath {
        let path = CGMutablePath()
        // The lower left one: its outer corner, along the bottom, back on the arc.
        path.move(to: .zero)
        path.addLine(to: CGPoint(x: radius, y: 0))
        path.addArc(center: CGPoint(x: radius, y: radius), radius: radius, startAngle: -.pi / 2, endAngle: .pi, clockwise: true)
        path.closeSubpath()
        var place = CGAffineTransform(a: right ? -1 : 1, b: 0, c: 0, d: top ? -1 : 1, tx: right ? radius : 0, ty: top ? radius : 0)
        return path.copy(using: &place) ?? path
    }
}
