import Foundation
import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers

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

    private enum Failure: LocalizedError {
        case empty, invalid, changed, bitmap

        var errorDescription: String? {
            switch self {
            case .empty: return "No readable pictures were found."
            case .invalid: return "The pictures or spacing cannot fit on this sheet."
            case .changed: return "The pictures changed while making the sheet."
            case .bitmap: return "The picture could not be drawn."
            }
        }
    }

    /// Top-left pixel coordinates. The badge has its own column so even a
    /// small capture keeps its top-left corner. Width includes both margins.
    /// `wasReduced` distinguishes a budget reduction from normal width fitting.
    public static func layout(sizes: [CGSize], style: Style = .light, pixelLimit: Int = maximumPixels) throws -> Layout {
        guard !sizes.isEmpty else { throw Failure.empty }
        let limit = CGFloat(min(maximumPixels, pixelLimit))
        let margin = style.margin, gap = style.gap, diameter = style.diameter
        let left = margin + diameter + gap
        let available = CGFloat(style.maxWidth) - left - margin
        guard limit > 0, margin >= 0, gap >= 0, diameter > 0, available >= 1 else { throw Failure.invalid }

        var frames: [CGRect] = [], badges: [CGRect] = []
        var width: CGFloat = 0, y = margin
        for size in sizes {
            guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { throw Failure.invalid }
            let w = min(available, size.width), h = size.height * (w / size.width)
            guard h > 0 else { throw Failure.invalid }
            frames.append(CGRect(x: left, y: y, width: w, height: h))
            badges.append(CGRect(x: margin, y: y, width: diameter, height: diameter))
            width = max(width, left + w + margin)
            y += max(h, diameter) + gap
        }
        let height = y - gap + margin
        guard (width * height).isFinite, width >= 1, height >= 1 else { throw Failure.invalid }

        // Fit the actual integer bitmap, not its unrounded area. The latter
        // can overshoot by a full column on a very tall scrolling capture.
        func canvas(_ factor: CGFloat) -> CGSize {
            CGSize(width: ceil(width * factor), height: ceil(height * factor))
        }
        var scale: CGFloat = 1
        if ceil(width) * ceil(height) > limit {
            var low: CGFloat = 0, high = min(1, limit / max(width, height))
            for _ in 0..<48 {
                let mid = (low + high) / 2, size = canvas(mid)
                if size.width * size.height <= limit { low = mid } else { high = mid }
            }
            guard low > 0 else { throw Failure.invalid }
            scale = low
        }
        let transform = CGAffineTransform(scaleX: scale, y: scale)
        return Layout(size: canvas(scale), frames: frames.map { $0.applying(transform) },
                      badges: badges.map { $0.applying(transform) }, wasReduced: scale < 1)
    }

    private struct Picture {
        let source: Source
        let size: CGSize

        init?(_ source: Source) {
            self.source = source
            switch source {
            case .image(let image):
                guard !image.isMask else { return nil }
                size = CGSize(width: image.width, height: image.height)
            case .file(let url):
                guard let (_, dimensions) = Self.open(url) else { return nil }
                size = dimensions
            }
        }

        /// Probe metadata only. No retained file handles between the sizing
        /// pass and drawing; a sheet can contain many file-backed captures.
        static func open(_ url: URL) -> (CGImageSource, CGSize)? {
            guard url.isFileURL,
                  let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .ubiquitousItemDownloadingStatusKey]),
                  values.isRegularFile == true, values.ubiquitousItemDownloadingStatus != .notDownloaded,
                  let file = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let type = CGImageSourceGetType(file), UTType(type as String)?.conforms(to: .image) == true,
                  CGImageSourceGetCount(file) > 0,
                  let info = CGImageSourceCopyPropertiesAtIndex(file, 0, nil) as? [CFString: Any],
                  let width = info[kCGImagePropertyPixelWidth] as? Int, width > 0,
                  let height = info[kCGImagePropertyPixelHeight] as? Int, height > 0 else { return nil }
            let orientation = info[kCGImagePropertyOrientation] as? Int ?? 1
            let turned = (5...8).contains(orientation)
            return (file, CGSize(width: turned ? height : width, height: turned ? width : height))
        }

        func image(fitting frame: CGRect) -> CGImage? {
            switch source {
            case .image(let image): return image
            case .file(let url):
                guard let (file, dimensions) = Self.open(url), dimensions == size else { return nil }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: max(1, Int(ceil(max(frame.width, frame.height)))),
                    kCGImageSourceShouldCacheImmediately: true
                ]
                guard let image = CGImageSourceCreateThumbnailAtIndex(file, 0, options as CFDictionary),
                      CGImageSourceGetStatusAtIndex(file, 0) == .statusComplete else { return nil }
                return image
            }
        }
    }

    /// Supply sources in step order. Cancelling the task stops rendering.
    public static func render(_ sources: [Source], style: Style = .light, pixelLimit: Int = maximumPixels) async throws -> Output {
        try Task.checkCancellation()
        var pictures: [Picture] = []
        for source in sources {
            try Task.checkCancellation()
            if let picture = autoreleasepool(invoking: { Picture(source) }) { pictures.append(picture) }
        }
        // An intact header does not guarantee a decodable picture. If a late
        // failure occurs, reflow once without those rows or holes in numbering.
        for _ in 0..<2 {
            try Task.checkCancellation()
            let plan = try layout(sizes: pictures.map(\.size), style: style, pixelLimit: pixelLimit)
            var context: CGContext?
            var readable: [Picture] = []
            for (index, picture) in pictures.enumerated() {
                try Task.checkCancellation()
                try autoreleasepool {
                    let frame = plan.frames[index]
                    guard let image = picture.image(fitting: frame) else { return }
                    try Task.checkCancellation()
                    readable.append(picture)
                    guard readable.count == index + 1 else { return }
                    if context == nil { context = try canvas(for: image, size: plan.size, background: style.background) }
                    guard let context else { throw Failure.bitmap }
                    func upright(_ r: CGRect) -> CGRect {
                        CGRect(x: r.minX, y: plan.size.height - r.maxY, width: r.width, height: r.height)
                    }
                    context.draw(image, in: upright(frame))
                    drawBadge(index + 1, in: upright(plan.badges[index]), style: style, context: context)
                }
            }
            try Task.checkCancellation()
            guard !readable.isEmpty else { throw Failure.empty }
            if readable.count != pictures.count { pictures = readable; continue }
            guard let image = context?.makeImage() else { throw Failure.bitmap }
            try Task.checkCancellation()
            return Output(image: image, skipped: sources.count - pictures.count, wasReduced: plan.wasReduced)
        }
        throw Failure.changed
    }

    /// A bitmap holds one profile. Keep the first picture's RGB profile when
    /// usable and let Quartz colour-match all later sources into that space.
    private static func canvas(for first: CGImage, size: CGSize, background: CGColor) throws -> CGContext {
        func make(_ space: CGColorSpace) -> CGContext? {
            AOMBitmap.context(width: Int(size.width), height: Int(size.height), space: space)
        }
        let preferred = first.colorSpace.flatMap { $0.model == .rgb ? make($0) : nil }
        guard let context = preferred ?? CGColorSpace(name: CGColorSpace.sRGB).flatMap(make) else { throw Failure.bitmap }
        context.interpolationQuality = .high
        context.setFillColor(background)
        context.fill(CGRect(origin: .zero, size: size))
        return context
    }

    private static func drawBadge(_ number: Int, in rect: CGRect, style: Style, context: CGContext) {
        context.setFillColor(style.badge)
        context.fillEllipse(in: rect)
        let text = String(number)
        let pointSize = rect.width * min(0.6, 1.15 / CGFloat(text.count))
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, pointSize, nil)
        let string = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): style.ink
        ])
        let line = CTLineCreateWithAttributedString(string)
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: rect.midX - bounds.midX, y: rect.midY - bounds.midY)
        CTLineDraw(line, context)
    }
}
