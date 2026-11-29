import Foundation
import CoreGraphics
import CoreImage
import AppKit
import AVFoundation
import ImageIO

// 7.27: split out of AOMStudioRenderer.swift (one type per file).

/// Click marks drawn at export from the recorded click track: shape, a colour
/// for left and for right clicks, size and how long each mark lasts.
struct AOMClickStyle: Codable, Equatable {
    var shape: AOMClickRingStyle = .ring
    var leftColor = AOMClickStyle.defaultLeftColor
    /// Right clicks, and ⌃-clicks, which macOS treats as right clicks.
    var rightColor = AOMClickStyle.defaultRightColor
    /// A multiple of the original ring, which grows to 38 px.
    var size: Double = 1
    /// Seconds each mark stays on screen.
    var duration: Double = 0.65

    static let defaultLeftColor = AOMRGBAColor(red: 0.2, green: 0.65, blue: 1)
    static let defaultRightColor = AOMRGBAColor(red: 1, green: 0.62, blue: 0.04)
    static let sizeRange = 0.5...3.0
    static let durationRange = 0.2...2.0
    /// Before 3.3.3 every click, whatever the button, was this blue ring.
    static let legacy = AOMClickStyle(rightColor: defaultLeftColor)

    var clampedSize: Double { size.isFinite ? min(Self.sizeRange.upperBound, max(Self.sizeRange.lowerBound, size)) : 1 }
    var clampedDuration: Double {
        duration.isFinite ? min(Self.durationRange.upperBound, max(Self.durationRange.lowerBound, duration)) : 0.65
    }
    func color(button: Int) -> AOMRGBAColor { button == 1 ? rightColor : leftColor }
    var isValid: Bool { size.isFinite && duration.isFinite && leftColor.isValid && rightColor.isValid }
}

extension AOMClickStyle {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        shape = (try? c.decode(AOMClickRingStyle.self, forKey: .shape)) ?? .ring
        leftColor = (try? c.decode(AOMRGBAColor.self, forKey: .leftColor)) ?? Self.defaultLeftColor
        rightColor = (try? c.decode(AOMRGBAColor.self, forKey: .rightColor)) ?? Self.defaultRightColor
        size = (try? c.decode(Double.self, forKey: .size)) ?? 1
        duration = (try? c.decode(Double.self, forKey: .duration)) ?? 0.65
    }
}
