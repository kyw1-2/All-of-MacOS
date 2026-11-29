import Foundation
import AppKit
import CoreGraphics
import CoreImage

// 7.27: split out of AnnotationDocument.swift (one type per file).

/// Spotlight tool cutout shapes.
enum SpotlightShape: String, CaseIterable, Identifiable, Codable {
    case rectangle, ellipse
    var id: Self { self }
    var displayName: String { rawValue.capitalized }
}
