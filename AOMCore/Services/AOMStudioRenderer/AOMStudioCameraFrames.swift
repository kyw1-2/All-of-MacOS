import Foundation
import CoreGraphics
import CoreImage
import AppKit
import AVFoundation
import ImageIO

// 7.27: split out of AOMStudioRenderer.swift (one type per file).

/// Camera remains a separate movie so disabling/moving it never damages screen pixels.
public final class AOMStudioCameraFrames: @unchecked Sendable {
    public static func url(for source: URL) -> URL { source.appendingPathExtension("aom-camera.mp4") }
    private let generator: AVAssetImageGenerator
    private let lock = NSLock()
    public init?(source: URL) {
        let url = Self.url(for: source)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.1, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.1, preferredTimescale: 600)
    }
    public func frame(at time: Double) -> CIImage? {
        lock.lock(); defer { lock.unlock() }
        guard let image = try? generator.copyCGImage(at: CMTime(seconds: time, preferredTimescale: 600), actualTime: nil) else { return nil }
        return CIImage(cgImage: image)
    }
}
