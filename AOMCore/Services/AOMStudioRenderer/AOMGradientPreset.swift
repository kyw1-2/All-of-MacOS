import Foundation
import CoreGraphics
import CoreImage
import AppKit
import AVFoundation
import ImageIO

// 7.27: split out of AOMStudioRenderer.swift (one type per file).

/// CleanShot-style gradient backdrops for exported recordings (C05).
public enum AOMGradientPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case ocean, sunset, aurora, candy, forest, dusk, graphite, sand
    public var id: String { rawValue }
    public var displayName: String { rawValue.capitalized }
    /// Drawn from the lower-left corner to the upper-right corner.
    public var colors: (start: AOMRGBAColor, end: AOMRGBAColor) {
        switch self {
        case .ocean: return (AOMRGBAColor(red: 0.04, green: 0.32, blue: 0.80), AOMRGBAColor(red: 0.30, green: 0.85, blue: 0.95))
        case .sunset: return (AOMRGBAColor(red: 0.98, green: 0.36, blue: 0.29), AOMRGBAColor(red: 1.00, green: 0.78, blue: 0.35))
        case .aurora: return (AOMRGBAColor(red: 0.15, green: 0.80, blue: 0.62), AOMRGBAColor(red: 0.45, green: 0.30, blue: 0.95))
        case .candy: return (AOMRGBAColor(red: 0.98, green: 0.40, blue: 0.70), AOMRGBAColor(red: 0.55, green: 0.45, blue: 1.00))
        case .forest: return (AOMRGBAColor(red: 0.07, green: 0.35, blue: 0.22), AOMRGBAColor(red: 0.55, green: 0.80, blue: 0.35))
        case .dusk: return (AOMRGBAColor(red: 0.13, green: 0.12, blue: 0.35), AOMRGBAColor(red: 0.85, green: 0.42, blue: 0.55))
        case .graphite: return (AOMRGBAColor(red: 0.10, green: 0.10, blue: 0.12), AOMRGBAColor(red: 0.36, green: 0.37, blue: 0.40))
        case .sand: return (AOMRGBAColor(red: 0.93, green: 0.85, blue: 0.72), AOMRGBAColor(red: 0.80, green: 0.62, blue: 0.48))
        }
    }
}
