import Foundation
import CoreGraphics
import CoreImage
import AppKit
import AVFoundation
import ImageIO

// 7.27: split out of AOMStudioRenderer.swift (one type per file).

/// The canvas an exported recording sits on (3.3.3, audit CS-45 / C05): a
/// colour, a gradient, an image or the desktop picture, with uniform padding,
/// rounded corners and a drop shadow. Laid out on the output canvas, so the
/// aspect presets fill with the background instead of black bars.
public struct AOMVideoBackground: Codable, Equatable, Sendable {
    public var kind: AOMVideoBackgroundKind = .none
    public var color = AOMRGBAColor(red: 0.12, green: 0.12, blue: 0.13)
    public var gradient: AOMGradientPreset = .ocean
    /// A chosen image, or the desktop picture resolved on the main thread when
    /// it was picked. Unreadable files fall back to `gradient`.
    public var imagePath: String?
    /// Uniform inset on every side, as a fraction of the canvas's short side.
    public var padding: Double = 0.08
    /// Corner radius, as a fraction of the video's short side.
    public var cornerRadius: Double = 0.04
    /// Drop-shadow strength, 0…1.
    public var shadow: Double = 0.5

    public init(kind: AOMVideoBackgroundKind = .none, color: AOMRGBAColor = AOMRGBAColor(red: 0.12, green: 0.12, blue: 0.13),
                gradient: AOMGradientPreset = .ocean, imagePath: String? = nil, padding: Double = 0.08,
                cornerRadius: Double = 0.04, shadow: Double = 0.5) {
        self.kind = kind; self.color = color; self.gradient = gradient; self.imagePath = imagePath
        self.padding = padding; self.cornerRadius = cornerRadius; self.shadow = shadow
    }

    public static let paddingRange = 0.0...0.3
    public static let cornerRange = 0.0...0.25
    public static let shadowRange = 0.0...1.0

    public var isActive: Bool { kind != .none }
    public var isValid: Bool {
        padding.isFinite && cornerRadius.isFinite && shadow.isFinite && color.isValid
            && (imagePath?.utf8.count ?? 0) <= 4096
    }
}

extension AOMVideoBackground {
    /// Missing or unknown fields fall back to their defaults, so a project
    /// written by a later version never loses the whole edit.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = (try? c.decode(AOMVideoBackgroundKind.self, forKey: .kind)) ?? .none
        color = (try? c.decode(AOMRGBAColor.self, forKey: .color)) ?? AOMRGBAColor(red: 0.12, green: 0.12, blue: 0.13)
        gradient = (try? c.decode(AOMGradientPreset.self, forKey: .gradient)) ?? .ocean
        imagePath = try? c.decodeIfPresent(String.self, forKey: .imagePath)
        padding = (try? c.decode(Double.self, forKey: .padding)) ?? 0.08
        cornerRadius = (try? c.decode(Double.self, forKey: .cornerRadius)) ?? 0.04
        shadow = (try? c.decode(Double.self, forKey: .shadow)) ?? 0.5
    }

    /// The legacy single-colour backdrop as a background (old projects).
    public init(legacy backdrop: AOMStudioBackdrop, padding: Double) {
        let c = backdrop.color
        self.init(kind: backdrop == .none ? .none : .solid,
                  color: AOMRGBAColor(red: Double(c.red), green: Double(c.green), blue: Double(c.blue)),
                  padding: min(Self.paddingRange.upperBound, max(0, padding.isFinite ? padding : 0)),
                  cornerRadius: 0, shadow: 0)
    }

    /// The main screen's desktop picture, when it is a plain image file.
    @MainActor public static func currentWallpaperPath() -> String? {
        guard let screen = NSScreen.main ?? NSScreen.screens.first,
              let url = NSWorkspace.shared.desktopImageURL(for: screen), url.isFileURL else { return nil }
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &directory), !directory.boolValue else { return nil }
        return url.path
    }
}
