import Foundation
import CoreGraphics
import CoreImage
import AppKit
import AVFoundation
import ImageIO

// 7.27: split out of AOMStudioRenderer.swift (one type per file).

/// A soft halo under the pointer, drawn from the recorded cursor track, also
/// when the pointer itself is hidden or already in the video (C06).
public struct AOMCursorHighlight: Codable, Equatable, Sendable {
    public var color = AOMCursorHighlight.defaultColor
    /// A multiple of a 32 px radius.
    public var size: Double = 1

    public static let defaultColor = AOMRGBAColor(red: 1, green: 0.84, blue: 0.04, alpha: 0.4)
    public static let sizeRange = 0.5...3.0
    public var clampedSize: Double { size.isFinite ? min(Self.sizeRange.upperBound, max(Self.sizeRange.lowerBound, size)) : 1 }
    public var isValid: Bool { size.isFinite && color.isValid }

    public init(color: AOMRGBAColor = AOMCursorHighlight.defaultColor, size: Double = 1) {
        self.color = color; self.size = size
    }
}

extension AOMCursorHighlight {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        color = (try? c.decode(AOMRGBAColor.self, forKey: .color)) ?? Self.defaultColor
        size = (try? c.decode(Double.self, forKey: .size)) ?? 1
    }
}
