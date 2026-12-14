import Foundation
import CoreGraphics
import CoreImage
import AppKit
import AVFoundation
import ImageIO

public enum AOMVideoBackgroundKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case none, solid, gradient, image, wallpaper
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .none: return "None"
        case .solid: return "Color"
        case .gradient: return "Gradient"
        case .image: return "Image"
        case .wallpaper: return "Desktop Picture"
        }
    }
}
