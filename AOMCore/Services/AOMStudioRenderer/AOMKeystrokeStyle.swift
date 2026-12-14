import Foundation
import CoreGraphics
import CoreImage
import AppKit
import AVFoundation
import ImageIO

public enum AOMKeystrokeStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case dark, light
    public var id: String { rawValue }
    public var displayName: String { rawValue.capitalized }
}
