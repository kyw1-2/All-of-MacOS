import Foundation
import AppKit
import CoreGraphics
import CoreImage

// 7.27: split out of AnnotationDocument.swift (one type per file).

/// The four arrow head shapes CleanShot offers.
enum ArrowStyle: String, CaseIterable, Identifiable, Codable {
    case standard, curved, double, fancy

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .standard: return "Standard"
        case .curved: return "Curved"
        case .double: return "Double"
        case .fancy: return "Fancy"
        }
    }
}
