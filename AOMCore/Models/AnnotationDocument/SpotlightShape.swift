import Foundation
import AppKit
import CoreGraphics
import CoreImage

/// Spotlight tool cutout shapes.
public enum SpotlightShape: String, CaseIterable, Identifiable, Codable {
    case rectangle, ellipse
    public var id: Self { self }
    public var displayName: String { rawValue.capitalized }
}
