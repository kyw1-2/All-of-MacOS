import AOMCore
import SwiftUI

// 8.16 (feature spec N11): smart guides while moving annotations. A moved
// object snaps, in this order, to (1) the edges of other objects and the
// image, (2) their centres, (3) equal spacing between two neighbours and
// (4) the baselines of text in the picture — Illustrator's, Sketch's and
// Figma's smart guides. Thin lines and a distance in pixels show only
// while dragging; ⌘ places freely, as before.

enum AnnotationSmartGuides {
    struct Guide: Equatable {
        enum Axis: Equatable { case vertical, horizontal }
        let axis: Axis
        /// x for a vertical line, y for a horizontal one (image points).
        let position: CGFloat
        let from: CGFloat
        let to: CGFloat
    }

    struct Distance: Equatable {
        enum Axis: Equatable { case horizontal, vertical }
        let axis: Axis
        let from: CGPoint
        let to: CGPoint
        /// "↔ 16 px"
        let label: String
    }

    struct Result: Equatable {
        var offset: CGSize = .zero
        var guides: [Guide] = []
        var distance: Distance?
    }

    /// Candidate kinds in the order they win.
    enum Kind: Int, Comparable {
        case edge = 0, centre, spacing, baseline
        static func < (a: Kind, b: Kind) -> Bool { a.rawValue < b.rawValue }
    }

    private struct Candidate {
        let kind: Kind
        let delta: CGFloat
        let guide: Guide
    }

    /// Where `moving` should go and what to draw. `tolerance` is in image
    /// points (a few screen points divided by the zoom); `scale` is pixels
    /// per point, so the result lands on whole pixels and the distance is
    /// said in pixels on 1x and 2x pictures alike.
    static func snap(moving: CGRect, others: [CGRect], canvas: CGSize, tolerance: CGFloat,
                     scale: CGFloat, baselines: [CGFloat] = []) -> Result {
        let bounds = CGRect(origin: .zero, size: canvas)
        let targets = others + [bounds]
        var vertical: [Candidate] = []
        var horizontal: [Candidate] = []

        for target in targets {
            let span = (min(moving.minY, target.minY), max(moving.maxY, target.maxY))
            for (mine, theirs) in [(moving.minX, target.minX), (moving.minX, target.maxX),
                                   (moving.maxX, target.minX), (moving.maxX, target.maxX)] {
                vertical.append(Candidate(kind: .edge, delta: theirs - mine,
                                          guide: Guide(axis: .vertical, position: theirs, from: span.0, to: span.1)))
            }
            vertical.append(Candidate(kind: .centre, delta: target.midX - moving.midX,
                                      guide: Guide(axis: .vertical, position: target.midX, from: span.0, to: span.1)))
            let hSpan = (min(moving.minX, target.minX), max(moving.maxX, target.maxX))
            for (mine, theirs) in [(moving.minY, target.minY), (moving.minY, target.maxY),
                                   (moving.maxY, target.minY), (moving.maxY, target.maxY)] {
                horizontal.append(Candidate(kind: .edge, delta: theirs - mine,
                                            guide: Guide(axis: .horizontal, position: theirs, from: hSpan.0, to: hSpan.1)))
            }
            horizontal.append(Candidate(kind: .centre, delta: target.midY - moving.midY,
                                        guide: Guide(axis: .horizontal, position: target.midY, from: hSpan.0, to: hSpan.1)))
        }

        // Equal spacing: the nearest neighbour on each side along an axis.
        if let left = others.filter({ $0.maxX <= moving.minX + tolerance && overlaps($0.minY...$0.maxY, moving.minY...moving.maxY) })
            .max(by: { $0.maxX < $1.maxX }),
           let right = others.filter({ $0.minX >= moving.maxX - tolerance && overlaps($0.minY...$0.maxY, moving.minY...moving.maxY) })
            .min(by: { $0.minX < $1.minX }) {
            let x = (left.maxX + right.minX - moving.width) / 2
            vertical.append(Candidate(kind: .spacing, delta: x - moving.minX,
                                      guide: Guide(axis: .vertical, position: x + moving.width / 2,
                                                   from: moving.minY, to: moving.maxY)))
        }
        if let above = others.filter({ $0.maxY <= moving.minY + tolerance && overlaps($0.minX...$0.maxX, moving.minX...moving.maxX) })
            .max(by: { $0.maxY < $1.maxY }),
           let below = others.filter({ $0.minY >= moving.maxY - tolerance && overlaps($0.minX...$0.maxX, moving.minX...moving.maxX) })
            .min(by: { $0.minY < $1.minY }) {
            let y = (above.maxY + below.minY - moving.height) / 2
            horizontal.append(Candidate(kind: .spacing, delta: y - moving.minY,
                                        guide: Guide(axis: .horizontal, position: y + moving.height / 2,
                                                     from: moving.minX, to: moving.maxX)))
        }

        for baseline in baselines {
            horizontal.append(Candidate(kind: .baseline, delta: baseline - moving.maxY,
                                        guide: Guide(axis: .horizontal, position: baseline, from: 0, to: canvas.width)))
        }

        var result = Result()
        if let best = pick(vertical, tolerance: tolerance) {
            result.offset.width = pixelAligned(best.delta, origin: moving.minX, scale: scale)
            result.guides.append(best.guide)
        }
        if let best = pick(horizontal, tolerance: tolerance) {
            result.offset.height = pixelAligned(best.delta, origin: moving.minY, scale: scale)
            result.guides.append(best.guide)
        }
        let placed = moving.offsetBy(dx: result.offset.width, dy: result.offset.height)
        result.distance = nearestGap(placed, others: others, scale: scale)
        return result
    }

    /// Within tolerance, the earliest kind wins; then the nearest.
    private static func pick(_ candidates: [Candidate], tolerance: CGFloat) -> Candidate? {
        candidates.filter { abs($0.delta) <= tolerance }
            .min { ($0.kind, abs($0.delta)) < ($1.kind, abs($1.delta)) }
    }

    /// The offset rounded so the moved edge lands on a whole pixel.
    static func pixelAligned(_ delta: CGFloat, origin: CGFloat, scale: CGFloat) -> CGFloat {
        let scale = max(1, scale)
        return ((origin + delta) * scale).rounded() / scale - origin
    }

    /// The gap to the nearest object beside or above/below, in pixels.
    static func nearestGap(_ rect: CGRect, others: [CGRect], scale: CGFloat) -> Distance? {
        let scale = max(1, scale)
        var best: Distance?
        var bestGap = CGFloat.infinity
        for other in others {
            if overlaps(other.minY...other.maxY, rect.minY...rect.maxY) {
                let gap = other.minX >= rect.maxX ? other.minX - rect.maxX : rect.minX >= other.maxX ? rect.minX - other.maxX : -1
                if gap >= 0, gap < bestGap {
                    bestGap = gap
                    let y = (max(rect.minY, other.minY) + min(rect.maxY, other.maxY)) / 2
                    let (a, b) = other.minX >= rect.maxX ? (rect.maxX, other.minX) : (other.maxX, rect.minX)
                    best = Distance(axis: .horizontal, from: CGPoint(x: a, y: y), to: CGPoint(x: b, y: y),
                                    label: "↔ \(Int((gap * scale).rounded())) px")
                }
            }
            if overlaps(other.minX...other.maxX, rect.minX...rect.maxX) {
                let gap = other.minY >= rect.maxY ? other.minY - rect.maxY : rect.minY >= other.maxY ? rect.minY - other.maxY : -1
                if gap >= 0, gap < bestGap {
                    bestGap = gap
                    let x = (max(rect.minX, other.minX) + min(rect.maxX, other.maxX)) / 2
                    let (a, b) = other.minY >= rect.maxY ? (rect.maxY, other.minY) : (other.maxY, rect.minY)
                    best = Distance(axis: .vertical, from: CGPoint(x: x, y: a), to: CGPoint(x: x, y: b),
                                    label: "↕ \(Int((gap * scale).rounded())) px")
                }
            }
        }
        return best
    }

    private static func overlaps(_ a: ClosedRange<CGFloat>, _ b: ClosedRange<CGFloat>) -> Bool {
        a.lowerBound < b.upperBound && b.lowerBound < a.upperBound
    }

    /// Text baselines (image points, top-left origin) from Vision's
    /// normalised, bottom-left boxes.
    static func baselines(fromNormalized boxes: [CGRect], imageHeight: CGFloat) -> [CGFloat] {
        boxes.map { (1 - $0.minY) * imageHeight }
    }
}

/// The guides and the distance, drawn over the canvas while dragging.
struct AnnotationSmartGuidesOverlay: View {
    let result: AnnotationSmartGuides.Result
    let fit: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            Path { path in
                for guide in result.guides {
                    switch guide.axis {
                    case .vertical:
                        path.move(to: CGPoint(x: guide.position * fit, y: guide.from * fit))
                        path.addLine(to: CGPoint(x: guide.position * fit, y: guide.to * fit))
                    case .horizontal:
                        path.move(to: CGPoint(x: guide.from * fit, y: guide.position * fit))
                        path.addLine(to: CGPoint(x: guide.to * fit, y: guide.position * fit))
                    }
                }
                if let distance = result.distance {
                    path.move(to: CGPoint(x: distance.from.x * fit, y: distance.from.y * fit))
                    path.addLine(to: CGPoint(x: distance.to.x * fit, y: distance.to.y * fit))
                }
            }
            .stroke(AOMColor.accent, lineWidth: 1)
            if let distance = result.distance {
                Text(distance.label)
                    .aomText(AOMFont.caption.monospacedDigit(), .white)
                    .padding(.horizontal, AOMSpace.x2).padding(.vertical, AOMSpace.x0_5)
                    .background(AOMColor.accent, in: Capsule())
                    .fixedSize()
                    .position(x: (distance.from.x + distance.to.x) / 2 * fit,
                              y: (distance.from.y + distance.to.y) / 2 * fit - AOMSpace.x4)
                    .accessibilityLabel("Distance \(distance.label.dropFirst(2))")
            }
        }
        .allowsHitTesting(false)
    }
}
