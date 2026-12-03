import Foundation
import CoreGraphics
import CoreImage
import AppKit
import AVFoundation
import ImageIO

// 7.27: split out of AOMStudioRenderer.swift (one type per file).

public enum AOMKeystrokeStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case dark, light
    public var id: String { rawValue }
    public var displayName: String { rawValue.capitalized }
}
