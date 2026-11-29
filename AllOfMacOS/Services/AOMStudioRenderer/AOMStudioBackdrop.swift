import Foundation
import CoreGraphics
import CoreImage
import AppKit
import AVFoundation
import ImageIO

// 7.27: split out of AOMStudioRenderer.swift (one type per file).

enum AOMStudioBackdrop: String, Codable, CaseIterable, Identifiable {
    case none, graphite, midnight, slate
    var id: String { rawValue }
    var color: CIColor {
        switch self {
        case .none: return CIColor(red: 0, green: 0, blue: 0)
        case .graphite: return CIColor(red: 0.12, green: 0.12, blue: 0.13)
        case .midnight: return CIColor(red: 0.035, green: 0.07, blue: 0.16)
        case .slate: return CIColor(red: 0.16, green: 0.22, blue: 0.29)
        }
    }
}
