import CoreGraphics
import Foundation

public enum CaptureColorProfile: String, CaseIterable, Identifiable, Sendable {
    case display, sRGB
    public var id: String { rawValue }
    public var title: String { self == .display ? "Preserve Display Profile" : "Convert to sRGB" }
    /// The packaged WebP encoder writes sRGB pixels without an ICC container.
    public func effective(for format: CaptureFormat) -> Self { format == .webp ? .sRGB : self }

    public func applying(to image: CGImage) -> CGImage? {
        guard self == .sRGB else { return image }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
    }
}

extension CaptureSettings {
    public static var colorProfile: CaptureColorProfile {
        get { CaptureColorProfile(rawValue: UserDefaults.standard.string(forKey: PreferenceKey.colorProfile) ?? "") ?? .display }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: PreferenceKey.colorProfile) }
    }
}
