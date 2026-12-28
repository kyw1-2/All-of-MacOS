import Foundation
import CoreGraphics

public enum CaptureStepSheet {
    public static let maximumPixels = 24_000_000
    public enum Source {
        case image(CGImage)
        case file(URL)
    }

    public struct Style {
        public var maxWidth: Int
        public var margin: CGFloat
        public var gap: CGFloat
        public var diameter: CGFloat
        public var background: CGColor
        public var badge: CGColor
        public var ink: CGColor

        public init(maxWidth: Int = 1600, margin: CGFloat = 24, gap: CGFloat = 24, diameter: CGFloat = 44,
                    background: CGColor = CGColor(gray: 1, alpha: 1),
                    badge: CGColor = CGColor(gray: 0.12, alpha: 1), ink: CGColor = CGColor(gray: 1, alpha: 1)) {
            self.maxWidth = maxWidth
            self.margin = margin
            self.gap = gap
            self.diameter = diameter
            self.background = background
            self.badge = badge
            self.ink = ink
        }

        public static var light: Style { Style() }
        public static var dark: Style { Style(background: CGColor(gray: 0.1, alpha: 1), badge: CGColor(gray: 1, alpha: 1), ink: CGColor(gray: 0, alpha: 1)) }
    }

    public struct Layout {
        public let size: CGSize
        public let frames: [CGRect]
        public let badges: [CGRect]
        public let wasReduced: Bool

        public init(size: CGSize, frames: [CGRect], badges: [CGRect], wasReduced: Bool) {
            self.size = size
            self.frames = frames
            self.badges = badges
            self.wasReduced = wasReduced
        }
    }

    public struct Output {
        public let image: CGImage
        public let skipped: Int
        public let wasReduced: Bool

        public init(image: CGImage, skipped: Int, wasReduced: Bool) {
            self.image = image
            self.skipped = skipped
            self.wasReduced = wasReduced
        }
    }

    public static func layout(sizes: [CGSize], style: Style = .light, pixelLimit: Int = maximumPixels) throws -> Layout { fatalError() }
    /// Supply sources in step order. Cancelling the task stops rendering.
    public static func render(_ sources: [Source], style: Style = .light, pixelLimit: Int = maximumPixels) async throws -> Output { fatalError() }
}
