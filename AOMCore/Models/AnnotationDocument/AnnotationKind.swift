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

    public var displayName: String { aomDisplayNameMetadata.displayName }

    private var aomDisplayNameMetadata: (displayName: String, iconName: String) {
        switch self {
        case .move: return ("Move", "hand.point.up.left")
        case .crop: return ("Crop & Resize", "crop")
        case .arrow: return ("Arrow", "arrow.up.right")
        case .line: return ("Line", "line.diagonal")
        case .rectangle: return ("Rectangle", "rectangle")
        case .filledRectangle: return ("Filled Rectangle", "rectangle.fill")
        case .ellipse: return ("Ellipse", "circle")
        case .text: return ("Text", "textformat")
        case .highlighter: return ("Highlighter", "highlighter")
        case .draw: return ("Draw", "scribble")
        case .drawHighlight: return ("Highlight Draw", "scribble.variable")
        case .pixelate: return ("Pixelate", "squareshape.dotted.split.2x2")
        case .blur: return ("Blur", "drop.halffull")
        case .secureBlur: return ("Secure Blur", "lock.rectangle")
        case .redact: return ("Redact (Solid)", "rectangle.fill")
        case .spotlight: return ("Spotlight", "flashlight.on.fill")
        case .counter: return ("Counter", "1.circle")
        case .cursor: return ("Cursor", "cursorarrow")
        case .eraser: return ("Eraser", "eraser")
        case .image: return ("Image", "photo")
        }
    }

    public var iconName: String { aomDisplayNameMetadata.iconName }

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
