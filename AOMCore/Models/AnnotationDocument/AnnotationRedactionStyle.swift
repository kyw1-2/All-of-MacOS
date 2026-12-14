import Foundation
import AppKit
import CoreGraphics
import CoreImage

// 7.27: split out of AnnotationDocument.swift (one type per file).

/// CleanShot "Redaction style" names for AOM's privacy kinds.
public enum AnnotationRedactionStyle: CaseIterable, Identifiable {
    case pixelate, blur, secureBlur, blackOut
    public var id: Self { self }

    public var title: String { aomTitleMetadata.title }

    private var aomTitleMetadata: (title: String, symbol: String, help: String) {
        switch self {
        case .pixelate: return ("Pixelate", "squareshape.split.3x3", "Pixelate — visual only; large blocks can still hint at the content")
        case .blur: return ("Blur", "drop.halffull", "Blur — visual only; not safe for passwords or IDs")
        case .secureBlur:
            return (
                "Secure Blur",
                "lock.rectangle",
                "Secure Blur — pixelated, blurred and noised so the original cannot be recovered"
            )
        case .blackOut: return ("Black Out", "rectangle.fill", "Black Out — opaque fill that replaces the pixels")
        }
    }

    public var symbol: String { aomTitleMetadata.symbol }

    /// Tooltip text that is honest about what can be recovered.
    public var help: String { aomTitleMetadata.help }

    public var kind: AnnotationKind {
        switch self {
        case .pixelate: return .pixelate
        case .blur: return .blur
        case .secureBlur: return .secureBlur
        case .blackOut: return .redact
        }
    }

    public init?(kind: AnnotationKind) {
        switch kind {
        case .pixelate: self = .pixelate
        case .blur: self = .blur
        case .secureBlur: self = .secureBlur
        case .redact: self = .blackOut
        default: return nil
        }
    }
}
