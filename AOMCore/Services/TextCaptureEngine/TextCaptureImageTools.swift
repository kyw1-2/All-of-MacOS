import Foundation
import CoreGraphics
import CoreImage
import Vision
import VisionKit
import NaturalLanguage

// 7.27: split out of TextCaptureEngine.swift (one type per file).

public enum TextCaptureImageTools {

    /// High-quality resample; capped at 40 MP so a huge capture cannot balloon.
    public static func upscale(_ image: CGImage, by factor: CGFloat) -> CGImage? {
        guard factor > 1 else { return image }
        let width = Int((CGFloat(image.width) * factor).rounded())
        let height = Int((CGFloat(image.height) * factor).rounded())
        guard width * height <= 40_000_000,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    /// Pads `region` (pixels, top-left origin) by part of its height, crops,
    /// and upscales small crops so a re-read has enough pixels.
    public static func crop(_ image: CGImage, to region: CGRect) -> CGImage? {
        let pad = region.height * 0.35
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let rect = region.insetBy(dx: -pad, dy: -pad).intersection(bounds).integral
        guard !rect.isNull, rect.width >= 4, rect.height >= 4, let cropped = image.cropping(to: rect) else { return nil }
        return cropped.height < 48 ? (upscale(cropped, by: 2) ?? cropped) : cropped
    }

    /// 7.27: inverted on the CPU in one pass; a GPU context was kept alive
    /// for the app's lifetime just for this.
    public static func invert(_ image: CGImage) -> CGImage? {
        let width = image.width, height = image.height
        guard width > 0, height > 0, Int64(width) * Int64(height) <= 40_000_000,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let data = context.data else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let words = data.bindMemory(to: UInt32.self, capacity: width * height)
        // RGBX: every colour byte becomes 255 − value (the padding byte too, harmlessly).
        for index in 0..<(width * height) { words[index] = ~words[index] }
        return context.makeImage()
    }

    /// Mean luminance (0 dark … 1 light) from a 32×32 grey thumbnail.
    public static func meanLuminance(_ image: CGImage) -> Double {
        let side = 32
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                                      space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return 1 }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let data = context.data else { return 1 }
        let pixels = data.bindMemory(to: UInt8.self, capacity: side * side)
        var sum = 0
        for i in 0..<(side * side) { sum += Int(pixels[i]) }
        return Double(sum) / Double(side * side * 255)
    }
}
