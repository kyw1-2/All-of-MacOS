import Foundation
import AppKit
import CoreGraphics
import CoreImage

// 7.27: split out of AnnotationDocument.swift (one type per file).

/// The annotate tools, matching CleanShot's toolbar.
///
/// The set is the same because these are the tools a screenshot annotation
/// actually needs; nothing here is present only to mirror a competitor.
public enum AnnotationKind: String, CaseIterable, Identifiable, Codable {
    case move
    case crop
    case arrow
    case line
    case rectangle
    case filledRectangle
    case ellipse
    case text
    case highlighter
    case draw
    case drawHighlight
    case pixelate
    case blur
    /// Pixelate, then blur and add noise: an irreversible, opaque redaction.
    case secureBlur
    case redact
    case spotlight
    case counter
    case cursor
    /// The eraser tool (3.3.3). Never stored as an object.
    case eraser
    /// A free-placed image layer (3.3.3).
    case image

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .move: return "Move"
        case .crop: return "Crop & Resize"
        case .arrow: return "Arrow"
        case .line: return "Line"
        case .rectangle: return "Rectangle"
        case .filledRectangle: return "Filled Rectangle"
        case .ellipse: return "Ellipse"
        case .text: return "Text"
        case .highlighter: return "Highlighter"
        case .draw: return "Draw"
        case .drawHighlight: return "Highlight Draw"
        case .pixelate: return "Pixelate"
        case .blur: return "Blur"
        case .secureBlur: return "Secure Blur"
        case .redact: return "Redact (Solid)"
        case .spotlight: return "Spotlight"
        case .counter: return "Counter"
        case .cursor: return "Cursor"
        case .eraser: return "Eraser"
        case .image: return "Image"
        }
    }

    public var iconName: String {
        switch self {
        case .move: return "hand.point.up.left"
        case .crop: return "crop"
        case .arrow: return "arrow.up.right"
        case .line: return "line.diagonal"
        case .rectangle: return "rectangle"
        case .filledRectangle: return "rectangle.fill"
        case .ellipse: return "circle"
        case .text: return "textformat"
        case .highlighter: return "highlighter"
        case .draw: return "scribble"
        case .drawHighlight: return "scribble.variable"
        case .pixelate: return "squareshape.dotted.split.2x2"
        case .blur: return "drop.halffull"
        case .secureBlur: return "lock.rectangle"
        case .redact: return "rectangle.fill"
        case .spotlight: return "flashlight.on.fill"
        case .counter: return "1.circle"
        case .cursor: return "cursorarrow"
        case .eraser: return "eraser"
        case .image: return "photo"
        }
    }

    /// Whether the tool is drawn by dragging a rectangle.
    public var isShape: Bool {
        switch self {
        case .arrow, .line, .rectangle, .filledRectangle, .ellipse,
             .pixelate, .blur, .secureBlur, .redact, .spotlight, .draw, .drawHighlight, .highlighter:
            return true
        case .move, .crop, .text, .counter, .cursor, .eraser, .image:
            return false
        }
    }

    /// Freehand tools collect a point path instead of a rect.
    public var isFreehand: Bool { self == .draw || self == .drawHighlight }

    /// Privacy kinds (the Redact tool's styles).
    public var isRedaction: Bool { self == .pixelate || self == .blur || self == .secureBlur || self == .redact }

    /// Redactions that sample the pixels under them (Black Out only fills).
    public var samplesPixelsBelow: Bool { self == .pixelate || self == .blur || self == .secureBlur }

    /// 7.27: layers whose pixels a redaction drawn above must sample (the
    /// image layers, filled boxes and every redaction).
    public var coversPixels: Bool { self == .image || self == .filledRectangle || isRedaction }

    /// Kinds whose exported pixels are opaque replacements that cannot be
    /// reversed (Black Out, Secure Blur). Plain Blur / Pixelate are visual only.
    public var isSecureRedaction: Bool { self == .secureBlur || self == .redact }
}
