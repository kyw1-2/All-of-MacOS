import Foundation
import CoreGraphics
import CoreImage
import AppKit
import AVFoundation
import ImageIO

// 7.27: split out of AOMStudioRenderer.swift (one type per file).

/// How a recorded click is drawn (3.3.3, audit CS-39 / C06).
enum AOMClickRingStyle: String, Codable, CaseIterable, Identifiable {
    case ring, filled, double
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .ring: return "Ring"
        case .filled: return "Filled Circle"
        case .double: return "Double Ring"
        }
    }
}
