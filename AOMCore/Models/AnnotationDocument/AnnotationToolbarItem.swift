import Foundation
import AppKit
import CoreGraphics
import CoreImage

// 7.27: split out of AnnotationDocument.swift (one type per file).

/// The annotate toolbar, in CleanShot X order with its single-letter keys
/// (V R F E L A T P H C D M, plus K crop and B background).
///
/// "Redact" covers AOM's three privacy kinds (pixelate / blur / black out),
/// chosen from the properties bar as CleanShot's "Redaction style".
/// "Marker" is AOM's rectangular highlighter, kept as an extra after the
/// CleanShot segments.
public enum AnnotationToolbarItem: String, CaseIterable, Identifiable {
    case move, rectangle, filledRectangle, ellipse, line, arrow, text, redact,
         spotlight, counter, draw, highlighter
    case marker
    /// The eraser follows the marker; image layers are inserted from a button.
    case eraser
    case crop, background, imageLayer

    public var id: String { rawValue }

    /// The segmented tool group (CleanShot's 12 + AOM marker + eraser).
    public static let segments: [AnnotationToolbarItem] = [
        .move, .rectangle, .filledRectangle, .ellipse, .line, .arrow, .text,
        .redact, .spotlight, .counter, .draw, .highlighter, .marker, .eraser,
    ]

    public var title: String { aomTitleMetadata.title }

    private var aomTitleMetadata: (title: String, symbol: String) {
        switch self {
        case .move: return ("Move", "cursorarrow")
        case .rectangle: return ("Rectangle", "rectangle")
        case .filledRectangle: return ("Filled Rectangle", "rectangle.fill")
        case .ellipse: return ("Ellipse", "circle")
        case .line: return ("Line", "line.diagonal")
        case .arrow: return ("Arrow", "arrow.up.right")
        case .text: return ("Text", "textformat")
        case .redact: return ("Redact", "eye.slash")
        case .spotlight: return ("Spotlight", "flashlight.on.fill")
        case .counter: return ("Counter", "1.circle.fill")
        case .draw: return ("Draw", "pencil.tip")
        case .highlighter: return ("Highlighter", "highlighter")
        case .marker: return ("Marker", "rectangle.inset.filled")
        case .eraser: return ("Eraser", "eraser")
        case .crop: return ("Crop", "crop")
        case .background: return ("Background", "photo.artframe")
        case .imageLayer: return ("Insert Image Layer", "photo.on.rectangle")
        }
    }

    public var shortcut: Character? {
        switch self {
        case .move: return "v"
        case .rectangle: return "r"
        case .filledRectangle: return "f"
        case .ellipse: return "e"
        case .line: return "l"
        case .arrow: return "a"
        case .text: return "t"
        case .redact: return "p"
        case .spotlight: return "h"
        case .counter: return "c"
        case .draw: return "d"
        case .highlighter: return "m"
        case .marker: return nil
        case .eraser: return "x"
        case .crop: return "k"
        case .background: return "b"
        case .imageLayer: return nil
        }
    }

    public var help: String {
        guard let shortcut else { return title }
        return "\(title) (\(String(shortcut).uppercased()))"
    }

    public var symbol: String { aomTitleMetadata.symbol }

    /// Document kinds this item draws; the first is its default.
    public var kinds: [AnnotationKind] {
        switch self {
        case .move: return [.move]
        case .rectangle: return [.rectangle]
        case .filledRectangle: return [.filledRectangle]
        case .ellipse: return [.ellipse]
        case .line: return [.line]
        case .arrow: return [.arrow]
        case .text: return [.text]
        case .redact: return [.pixelate, .blur, .secureBlur, .redact]
        case .spotlight: return [.spotlight]
        case .counter: return [.counter]
        case .draw: return [.draw]
        case .highlighter: return [.drawHighlight]
        case .marker: return [.highlighter]
        case .eraser: return [.eraser]
        case .crop: return [.crop]
        case .background: return []
        case .imageLayer: return [.image]
        }
    }

    public static func forShortcut(_ character: Character) -> AnnotationToolbarItem? {
        let lowered = Character(character.lowercased())
        return allCases.first { $0.shortcut == lowered }
    }
}
