import Foundation
import CoreGraphics
import CoreImage
import AppKit
import AVFoundation
import ImageIO

// 7.27: split out of AOMStudioRenderer.swift (one type per file).

public enum AOMStudioAspect: String, Codable, CaseIterable, Sendable {
    case source, landscape, standard, portrait, square
    public var displayName: String {
        switch self { case .source: "Original"; case .landscape: "16:9 Landscape"; case .standard: "4:3 Standard"; case .portrait: "9:16 Portrait"; case .square: "1:1 Square" }
    }
}
