import Foundation
import AppKit
import CoreGraphics
import CoreImage

/// One drawn object on the annotate canvas.
///
/// Objects are value types held in an ordered array rather than a node tree: the
/// editor only ever adds, moves, restyles and deletes, and z-order is exactly the
/// array order, so a tree would buy nothing.
public struct AnnotationObject: Identifiable, Equatable, Codable {
    public let id: UUID
    public var kind: AnnotationKind
    /// The object's geometry, in canvas coordinates (top-left origin, points).
    public var rect: CGRect
    public var style: AnnotationStyle
    /// Text content, for `.text` and `.counter`.
    public var text: String
    /// Freehand points, for `.draw` and `.drawHighlight` (absolute canvas
    /// positions), and the start and end of a `.line` or `.arrow` (3.3.3).
    public var points: [CGPoint]
    /// The pixels of an `.image` layer (3.3.3). Absent on every other kind.
    public var image: AnnotationImagePayload?
    /// Rotation in radians around the rect's centre, clockwise on screen.
    /// Only image layers rotate (3.3.3); nil means upright.
    public var rotation: CGFloat?

    public init(id: UUID = UUID(), kind: AnnotationKind, rect: CGRect,
         style: AnnotationStyle = AnnotationStyle(), text: String = "", points: [CGPoint] = [],
         image: AnnotationImagePayload? = nil, rotation: CGFloat? = nil) {
        self.id = id
        self.kind = kind
        self.rect = rect
        self.style = style
        self.text = text
        self.points = points
        self.image = image
        self.rotation = rotation
    }

    /// A human-readable summary for the layer list.
    public var displayName: String {
        switch kind {
        case .text: return text.isEmpty ? "Text" : String(text.prefix(24))
        case .counter: return "Counter \(text)"
        case .image: return image.map { "Image \($0.pixelWidth) × \($0.pixelHeight)" } ?? "Image"
        default: return kind.displayName
        }
    }
}

extension AnnotationObject {
    /// The painted extent (stroke, arrow heads, counter disc), in canvas points.
    public var visualBounds: CGRect {
        if kind == .image {
            return AnnotationTransformGeometry.boundingBox(of: rect, rotation: resolvedRotation).insetBy(dx: -1, dy: -1)
        }
        var bounds = rect
        if kind == .counter { bounds.size = CGSize(width: max(rect.width, 24), height: max(rect.width, 24)) }
        let outset: CGFloat
        switch kind {
        case .arrow: outset = max(style.thickness * 3.5, 12)
        case .rectangle, .ellipse, .line, .draw, .drawHighlight: outset = style.thickness + 2
        case .text:
            // Shadows and thick outlines (3.3.3) paint past the text box.
            let shadow = style.textShadow == true ? style.fontSize * 0.35 : 0
            let outline = (style.textOutlineWidth ?? 0) * style.fontSize / 200
            outset = max(4, shadow, outline + 2)
        default: outset = 1
        }
        return bounds.insetBy(dx: -outset, dy: -outset)
    }

    /// The corners of a rectangle, in points. 7.27: clamped; a radius over half
    /// the shorter side is a CoreGraphics assertion failure.
    public var resolvedCornerRadius: CGFloat {
        min(max(0, style.cornerRadius), max(0, min(rect.width, rect.height) / 2))
    }

    /// The same object moved by (dx, dy), freehand points included.
    public func offsetBy(dx: CGFloat, dy: CGFloat) -> AnnotationObject {
        var moved = self
        moved.rect = rect.offsetBy(dx: dx, dy: dy)
        moved.points = points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
        return moved
    }

    /// A copy with a fresh identity (paste / duplicate).
    public func duplicated(offsetBy delta: CGFloat) -> AnnotationObject {
        let moved = offsetBy(dx: delta, dy: delta)
        return AnnotationObject(kind: moved.kind, rect: moved.rect, style: moved.style,
                                text: moved.text, points: moved.points, image: moved.image, rotation: moved.rotation)
    }
}
