import Foundation
import CoreGraphics
import CoreImage
import AppKit
import AVFoundation
import ImageIO

// 7.27: split out of AOMStudioRenderer.swift (one type per file).

enum AOMVideoBackgroundKind: String, Codable, CaseIterable, Identifiable {
    case none, solid, gradient, image, wallpaper
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .none: return "None"
        case .solid: return "Color"
        case .gradient: return "Gradient"
        case .image: return "Image"
        case .wallpaper: return "Desktop Picture"
        }
    }
}
