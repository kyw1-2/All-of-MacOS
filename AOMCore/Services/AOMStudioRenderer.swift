import Foundation
import CoreGraphics
import CoreImage
import AppKit
import AVFoundation
import ImageIO

/// Pure Core Image compositor for the captured video: background, frame,
/// cursor overlay from the recorded cursor track, and timeline zooms.
public enum AOMStudioRenderer {
    public typealias Focus = AOMStudioTimeline.Focus

    public static func sampledFocus(at time: Double,
                             keyframes: [AOMStudioZoomKeyframe]) -> Focus {
        AOMStudioTimeline.sampledFocus(at: time, keyframes: keyframes)
    }

    public static func frame(_ image: CIImage, time: Double,
                      settings: AOMStudioSettings, cameraImage: CIImage? = nil) -> CIImage {
        let extent = image.extent.integral
        guard extent.width > 0, extent.height > 0, !extent.isInfinite,
              extent.width <= 16384, extent.height <= 16384 else { return image }
        var f = sampledFocus(at: time, keyframes: settings.keyframes)
        if settings.followsCursor == true, f.magnification > 1.001, !settings.cursorPoints.isEmpty {
            f = AOMStudioTimeline.following(f, time: time, track: AOMCursorTrack(points: settings.cursorPoints))
        }
        let zoom = CGFloat(f.magnification)
        let center = AOMStudioTimeline.viewportCenter(for: f)
        let focusX = extent.minX + center.x * extent.width
        let focusY = extent.maxY - center.y * extent.height
        let offset = CGAffineTransform(translationX: extent.midX - focusX * zoom,
                                       y: extent.midY - focusY * zoom)
            .scaledBy(x: zoom, y: zoom)
        var result = image.transformed(by: offset).cropped(to: extent)

        let blur = min(8, max(0, settings.motionBlurRadius))
        if blur > 0, !settings.keyframes.isEmpty {
            let before = sampledFocus(at: max(0, time - 1 / 60), keyframes: settings.keyframes)
            let after = sampledFocus(at: time + 1 / 60, keyframes: settings.keyframes)
            let moving = abs(before.magnification - after.magnification) > 0.001 ||
                (f.magnification > 1 && (abs(before.x - after.x) + abs(before.y - after.y)) > 0.001)
            if moving {
                // 7.27: along the pan (it was always horizontal); a pure zoom
                // keeps the horizontal streak it had.
                let dx = Double(after.x - before.x) * Double(extent.width)
                let dy = -Double(after.y - before.y) * Double(extent.height)
                let angle = hypot(dx, dy) > 0.5 ? atan2(dy, dx) : 0
                result = result.clampedToExtent()
                    .applyingFilter("CIMotionBlur",
                                    parameters: [kCIInputRadiusKey: blur,
                                                 kCIInputAngleKey: angle])
                    .cropped(to: extent)
            }
        }

        // A 3.3.3 background is laid out on the output canvas at the end; the
        // legacy backdrop (old projects) shrinks the video in place here.
        let legacyInset = settings.background == nil && settings.backdrop != .none
            ? min(0.20, max(0, settings.paddingFraction)) : 0
        if legacyInset > 0 {
            let factor = CGFloat(1 - 2 * legacyInset)
            let t = CGAffineTransform(translationX: extent.midX * (1 - factor),
                                      y: extent.midY * (1 - factor))
                .scaledBy(x: factor, y: factor)
            let inner = result.transformed(by: t)
            let background = CIImage(color: settings.backdrop.color).cropped(to: extent)
            result = inner.composited(over: background).cropped(to: extent)
        }
        let pointer = settings.cursorPoints.isEmpty ? nil : AOMCursorTrack(points: settings.cursorPoints).smoothedPosition(at: time)
        let videoBounds = extent.insetBy(dx: extent.width * legacyInset, dy: extent.height * legacyInset)
        if let highlight = settings.cursorHighlight, let pointer {
            let projected = AOMStudioTimeline.projectedPoint(pointer, focus: f, padding: legacyInset)
            let center = CGPoint(x: extent.minX + projected.x * extent.width, y: extent.maxY - projected.y * extent.height)
            if let halo = highlightImage(at: center, highlight: highlight) {
                result = halo.cropped(to: videoBounds).composited(over: result).cropped(to: extent)
            }
        }
        if settings.cursorStyle != .hidden, let glyph = settings.cursorStyle == .arrow ? cursorGlyph : dotGlyph,
           let cursor = pointer {
            let pointerSize = CGFloat(min(3, max(0.5, settings.cursorOverlaySize)))
            let inset = legacyInset
            let projected = AOMStudioTimeline.projectedPoint(cursor, focus: f, padding: inset)
            let x = extent.minX + projected.x * extent.width
            let y = extent.maxY - projected.y * extent.height
            // The glyph's actual hotspot is (2, 30), not its bitmap corner.
            let transformed = glyph.transformed(by:
                    CGAffineTransform(scaleX: pointerSize, y: pointerSize))
                .transformed(by: CGAffineTransform(translationX: x - pointerSize * (settings.cursorStyle == .dot ? 6 : 2),
                                                   y: y - pointerSize * (settings.cursorStyle == .dot ? 6 : 30)))
            result = transformed.cropped(to: videoBounds)
                .composited(over: result).cropped(to: extent)
        }
        if settings.showClickRipples {
            let style = settings.clickStyle ?? .legacy
            let duration = style.clampedDuration
            for click in AOMStudioTimeline.activeClicks(at: time, clicks: settings.clicks, duration: duration) {
                let progress = (time - click.time) / duration
                let point = AOMStudioTimeline.projectedPoint(CGPoint(x: click.x, y: click.y), focus: f, padding: legacyInset)
                let center = CGPoint(x: extent.minX + point.x * extent.width, y: extent.maxY - point.y * extent.height)
                if let mark = clickMark(at: center, progress: progress, style: style, button: click.button) {
                    result = mark.composited(over: result).cropped(to: extent)
                }
            }
        }
        let cameraOpacity = AOMStudioTimeline.cameraOpacity(at: time, hidden: settings.cameraHiddenRanges ?? [])
        // 7.27: an empty camera frame would divide by zero below.
        if settings.showCamera, let cameraImage, cameraOpacity > 0.01,
           cameraImage.extent.width > 0, cameraImage.extent.height > 0, !cameraImage.extent.isInfinite {
            let side = min(extent.width, extent.height) * min(0.6, max(0.1, settings.cameraSize))
            let x = min(extent.maxX - side, max(extent.minX, extent.minX + settings.cameraX * extent.width - side / 2))
            let y = min(extent.maxY - side, max(extent.minY, extent.maxY - settings.cameraY * extent.height - side / 2))
            let target = CGRect(x: x, y: y, width: side, height: side)
            let scale = max(side / cameraImage.extent.width, side / cameraImage.extent.height)
            let scaled = cameraImage.transformed(by: CGAffineTransform(scaleX: -scale, y: scale))
            let placed = scaled.transformed(by: CGAffineTransform(translationX: target.midX - scaled.extent.midX, y: target.midY - scaled.extent.midY))
            if let mask = CIFilter(name: "CIRoundedRectangleGenerator", parameters: ["inputExtent": CIVector(cgRect: target), "inputRadius": side * min(0.5, max(0, settings.cameraRoundness)),
                                                                                    "inputColor": CIColor(red: cameraOpacity, green: cameraOpacity, blue: cameraOpacity)])?.outputImage {
                result = placed.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: result, kCIInputMaskImageKey: mask]).cropped(to: extent)
            }
        }
        if settings.showKeystrokes,
           let key = AOMStudioTimeline.activeKeystroke(at: time, events: settings.keystrokes),
           let glyph = keyGlyph(key.label, style: settings.keystrokeStyle ?? .dark) {
            let scale = min(2, max(0.5, settings.keystrokeScale))
            let scaled = glyph.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let y = extent.maxY - min(1, max(0, settings.keystrokeY)) * extent.height
            result = scaled.transformed(by: CGAffineTransform(translationX: extent.midX - scaled.extent.midX, y: y - scaled.extent.midY)).composited(over: result).cropped(to: extent)
        }
        let size = settings.outputSize(source: extent.size)
        if let background = settings.background, background.isActive {
            return onCanvas(result, size: size, background: background)
        }
        if size != extent.size {
            let target = CGRect(origin: .zero, size: size)
            let factor = min(size.width / extent.width, size.height / extent.height)
            let scaled = result.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY)).transformed(by: CGAffineTransform(scaleX: factor, y: factor))
            // A 3.3.3 background of kind None letterboxes in black, whatever an old backdrop said.
            let bars = settings.background == nil ? settings.backdrop.color : AOMStudioBackdrop.none.color
            result = scaled.transformed(by: CGAffineTransform(translationX: (size.width - scaled.extent.width) / 2, y: (size.height - scaled.extent.height) / 2)).composited(over: CIImage(color: bars).cropped(to: target)).cropped(to: target)
        }
        return result
    }

    /// Lays the finished video (zoom, pointer, clicks, camera and keys
    /// included) on the output canvas: background fill, uniform padding,
    /// rounded corners and a soft drop shadow. The canvas is the output size,
    /// so the 16:9, 4:3, 1:1 and 9:16 presets fill with the background.
    public static func onCanvas(_ video: CIImage, size: CGSize, background: AOMVideoBackground) -> CIImage {
        let canvas = CGRect(origin: .zero, size: size)
        let source = video.extent
        guard source.width >= 1, source.height >= 1, !source.isInfinite, size.width >= 2, size.height >= 2 else { return video }
        let padding = CGFloat(min(AOMVideoBackground.paddingRange.upperBound, max(0, background.padding.isFinite ? background.padding : 0)))
            * min(size.width, size.height)
        let available = canvas.insetBy(dx: padding, dy: padding)
        let factor = min(available.width / source.width, available.height / source.height)
        // Whole pixels, so the video's edges stay sharp.
        let width = max(1, (source.width * factor).rounded()), height = max(1, (source.height * factor).rounded())
        let card = CGRect(x: ((size.width - width) / 2).rounded(), y: ((size.height - height) / 2).rounded(),
                          width: width, height: height)
        let placed = video
            .transformed(by: CGAffineTransform(translationX: -source.minX, y: -source.minY))
            .transformed(by: CGAffineTransform(scaleX: card.width / source.width, y: card.height / source.height))
            .transformed(by: CGAffineTransform(translationX: card.minX, y: card.minY))
        let corner = CGFloat(min(AOMVideoBackground.cornerRange.upperBound, max(0, background.cornerRadius.isFinite ? background.cornerRadius : 0)))
            * min(card.width, card.height)
        var result = plate(background, canvas: canvas, card: card, corner: corner, padding: padding)
        if corner >= 0.5, let mask = CIFilter(name: "CIRoundedRectangleGenerator", parameters: [
            "inputExtent": CIVector(cgRect: card), "inputRadius": corner, "inputColor": CIColor.white])?.outputImage {
            result = placed.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: result,
                                                                          kCIInputMaskImageKey: mask])
        } else {
            result = placed.cropped(to: card).composited(over: result)
        }
        return result.cropped(to: canvas)
    }

    // MARK: The plate behind the video

    /// What lies behind the video on its canvas, the fill and the shadow. It
    /// doesn't move, so it is drawn once for a background and a size (9.2);
    /// every frame scaled the wallpaper and blurred the shadow over again.
    struct Plate {
        let background: AOMVideoBackground
        let picture: ObjectIdentifier?
        let canvas: CGRect
        let card: CGRect
        let image: CIImage
    }
    /// The preview's and an export's.
    static let plates = AOMLocked<[Plate]>([])
    private static let plateContext = CIContext(options: [.cacheIntermediates: false])

    /// The editor closed, or an export is done. 9.3.1: with the pictures they
    /// were made of, up to 96 MB, and the key badges, which stayed until AOM
    /// quit. An editor that is still open reads them once again.
    public static func forgetPlates() {
        plates.value = []
        AOMStudioBackgroundImages.forgetPictures()
        glyphLock.lock(); defer { glyphLock.unlock() }
        keyGlyphs = [:]
    }

    private static func plate(_ background: AOMVideoBackground, canvas: CGRect, card: CGRect, corner: CGFloat, padding: CGFloat) -> CIImage {
        let picture = [.image, .wallpaper].contains(background.kind)
            ? background.imagePath.flatMap(AOMStudioBackgroundImages.image(atPath:)).map(ObjectIdentifier.init) : nil
        if let known = plates.value.first(where: {
            $0.background == background && $0.picture == picture && $0.canvas == canvas && $0.card == card
        }) { return known.image }
        var drawn = backgroundFill(background, canvas: canvas)
        let strength = min(1, max(0, background.shadow.isFinite ? background.shadow : 0))
        let hasShadow = strength > 0 && padding > 0
        if hasShadow {
            let blur = max(2, min(card.width, card.height) * 0.035)
            if let shape = CIFilter(name: "CIRoundedRectangleGenerator", parameters: [
                "inputExtent": CIVector(cgRect: card.offsetBy(dx: 0, dy: -blur * 0.6)), "inputRadius": corner,
                "inputColor": CIColor(red: 0, green: 0, blue: 0, alpha: 0.6 * strength)])?.outputImage {
                drawn = shape.applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: blur])
                    .cropped(to: canvas).composited(over: drawn)
            }
        }
        // A plain colour or gradient costs less than a picture of it. The
        // picture has half floats, as compositing has: no bands in a gradient.
        guard hasShadow || picture != nil, let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB),
              let image = plateContext.createCGImage(drawn, from: canvas, format: .RGBAh, colorSpace: space) else { return drawn }
        let made = Plate(background: background, picture: picture, canvas: canvas, card: card, image: CIImage(cgImage: image))
        plates.withValue { $0 = [made] + $0.prefix(1) }
        return made.image
    }

    /// The fill behind the video. An image that cannot be read falls back
    /// to the gradient, so an export never fails over a moved wallpaper.
    public static func backgroundFill(_ background: AOMVideoBackground, canvas: CGRect) -> CIImage {
        func gradient(_ preset: AOMGradientPreset) -> CIImage {
            let colors = preset.colors
            let fill = CIFilter(name: "CILinearGradient", parameters: [
                "inputPoint0": CIVector(x: canvas.minX, y: canvas.minY), "inputPoint1": CIVector(x: canvas.maxX, y: canvas.maxY),
                "inputColor0": colors.start.ciColor(alpha: 1), "inputColor1": colors.end.ciColor(alpha: 1)])?.outputImage
            return (fill ?? CIImage(color: colors.start.ciColor(alpha: 1))).cropped(to: canvas)
        }
        switch background.kind {
        case .none: return CIImage(color: AOMStudioBackdrop.none.color).cropped(to: canvas)
        case .solid: return CIImage(color: background.color.ciColor(alpha: 1)).cropped(to: canvas)
        case .gradient: return gradient(background.gradient)
        case .image, .wallpaper:
            guard let path = background.imagePath, let image = AOMStudioBackgroundImages.image(atPath: path) else {
                return gradient(background.gradient)
            }
            // Aspect-fill, centred.
            let scale = max(canvas.width / image.extent.width, canvas.height / image.extent.height)
            let scaled = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
                .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            return scaled.transformed(by: CGAffineTransform(translationX: canvas.midX - scaled.extent.midX,
                                                            y: canvas.midY - scaled.extent.midY))
                .composited(over: CIImage(color: AOMStudioBackdrop.none.color)).cropped(to: canvas)
        }
    }

    /// One click mark `progress` (0…1) of the way through its animation.
    public static func clickMark(at center: CGPoint, progress: Double, style: AOMClickStyle, button: Int) -> CIImage? {
        let p = CGFloat(progress.isFinite ? min(1, max(0, progress)) : 1)
        let scale = CGFloat(style.clampedSize)
        let color = style.color(button: button)
        let fade = CGFloat(color.isValid ? min(1, max(0, color.alpha)) : 1) * (1 - p)
        let band = 2 * max(1, scale)
        let outer = (8 + p * 30) * scale
        switch style.shape {
        case .ring:
            return ring(center: center, radius: outer, band: band, color: color, opacity: 0.65 * fade)
        case .double:
            guard let first = ring(center: center, radius: outer, band: band, color: color, opacity: 0.65 * fade) else { return nil }
            let inner = ring(center: center, radius: (4 + p * 15) * scale, band: 1.5 * max(1, scale), color: color, opacity: 0.8 * fade)
            return inner.map { $0.composited(over: first) } ?? first
        case .filled:
            let radius = (6 + p * 22) * scale
            guard let disc = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": CIVector(x: center.x, y: center.y),
                "inputRadius0": max(0, radius - 1.5), "inputRadius1": radius + 1.5,
                "inputColor0": color.ciColor(alpha: Double(0.5 * fade)), "inputColor1": color.ciColor(alpha: 0)])?.outputImage else { return nil }
            return disc.cropped(to: CGRect(x: center.x - radius - 2, y: center.y - radius - 2,
                                           width: 2 * radius + 4, height: 2 * radius + 4))
        }
    }

    /// A ring that fades in from `radius - band` and out to `radius + band`.
    private static func ring(center: CGPoint, radius: CGFloat, band: CGFloat, color: AOMRGBAColor, opacity: CGFloat) -> CIImage? {
        let vector = CIVector(x: center.x, y: center.y)
        guard let ring = CIFilter(name: "CIRadialGradient", parameters: ["inputCenter": vector,
                "inputRadius0": max(0, radius - band), "inputRadius1": radius + band,
                "inputColor0": color.ciColor(alpha: 0), "inputColor1": color.ciColor(alpha: Double(opacity))])?.outputImage,
              // Crop the gradient to a circular outer boundary.
              let mask = CIFilter(name: "CIRadialGradient", parameters: ["inputCenter": vector,
                "inputRadius0": radius, "inputRadius1": radius + band,
                "inputColor0": CIColor.white, "inputColor1": CIColor.clear])?.outputImage else { return nil }
        let box = CGRect(x: center.x - radius - band, y: center.y - radius - band,
                         width: 2 * (radius + band), height: 2 * (radius + band))
        let transparent = CIImage(color: .clear).cropped(to: box)
        return ring.cropped(to: box).applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: transparent,
                                                                                     kCIInputMaskImageKey: mask])
    }

    public static func highlightImage(at center: CGPoint, highlight: AOMCursorHighlight) -> CIImage? {
        let radius = CGFloat(32 * highlight.clampedSize)
        guard let halo = CIFilter(name: "CIRadialGradient", parameters: [
            "inputCenter": CIVector(x: center.x, y: center.y), "inputRadius0": radius * 0.72, "inputRadius1": radius,
            "inputColor0": highlight.color.ciColor, "inputColor1": highlight.color.ciColor(alpha: 0)])?.outputImage else { return nil }
        return halo.cropped(to: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
    }

    private static let dotGlyph = CIFilter(name: "CIRoundedRectangleGenerator", parameters: ["inputExtent": CIVector(cgRect: CGRect(x: 0, y: 0, width: 12, height: 12)), "inputRadius": 6, "inputColor": CIColor.white])?.outputImage?.cropped(to: CGRect(x: 0, y: 0, width: 12, height: 12))

    private static let glyphLock = NSLock()
    private static var keyGlyphs: [String: CIImage] = [:]
    private static func keyGlyph(_ label: String, style: AOMKeystrokeStyle) -> CIImage? {
        glyphLock.lock(); defer { glyphLock.unlock() }
        let cacheKey = style.rawValue + "|" + label
        if let image = keyGlyphs[cacheKey] { return image }
        // 7.27: CoreGraphics and CoreText only. This runs on the export's
        // composition thread, where NSImage.lockFocus (an AppKit main-thread
        // drawing path) could crash or draw garbage.
        let font = NSFont.systemFont(ofSize: 28, weight: .semibold) as CTFont
        let foreground = style == .light ? CGColor(gray: 0, alpha: 1) : CGColor(gray: 1, alpha: 1)
        let attributed = NSAttributedString(string: label, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): foreground])
        let line = CTLineCreateWithAttributedString(attributed)
        let textWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let width = Int(ceil(max(70, textWidth + 36))), height = 58
        guard let context = AOMBitmap.context(width: width, height: height, space: CGColorSpace(name: CGColorSpace.sRGB)!) else { return nil }
        context.setFillColor(style == .light ? CGColor(gray: 1, alpha: 0.92) : CGColor(gray: 0, alpha: 0.75))
        context.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: width, height: height),
                               cornerWidth: 14, cornerHeight: 14, transform: nil))
        context.fillPath()
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: (CGFloat(width) - textWidth) / 2, y: 12 + 6)
        CTLineDraw(line, context)
        guard let cg = context.makeImage() else { return nil }
        let result = CIImage(cgImage: cg)
        if keyGlyphs.count > 256 { keyGlyphs.removeAll() }
        keyGlyphs[cacheKey] = result
        return result
    }

    private static let cursorGlyph: CIImage? = {
        guard let context = AOMBitmap.context(width: 24, height: 32) else {
            return nil
        }
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 2, y: 30))
        for point in [
            CGPoint(x: 2, y: 2), CGPoint(x: 9, y: 11),
            CGPoint(x: 14, y: 3), CGPoint(x: 19, y: 6),
            CGPoint(x: 14, y: 15), CGPoint(x: 22, y: 17)
        ] { path.addLine(to: point) }
        path.closeSubpath()
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.addPath(path); context.fillPath()
        context.addPath(path)
        context.setStrokeColor(CGColor(gray: 0, alpha: 1))
        context.setLineWidth(1.7)
        context.strokePath()
        guard let image = context.makeImage() else { return nil }
        return CIImage(cgImage: image)
    }()
}

public enum AOMStudioCursorStyle: String, Codable, CaseIterable, Sendable { case arrow, dot, hidden }
