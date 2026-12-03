import Foundation
import CoreGraphics
import CoreImage
import AppKit
import AVFoundation
import ImageIO

// 7.27: split out of AOMStudioRenderer.swift (one type per file).

/// How a recorded click is drawn (3.3.3, audit CS-39 / C06).
public enum AOMClickRingStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case ring, filled, double
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .ring: return "Ring"
        case .filled: return "Filled Circle"
        case .double: return "Double Ring"
        }
    }
}
