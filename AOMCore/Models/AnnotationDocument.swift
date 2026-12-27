import Foundation
import AppKit
import CoreGraphics
import CoreImage

/// The annotate document: the base image, the objects on it, and the crop.
///
/// Undo is a snapshot stack rather than per-object inverse operations. The
/// documents are small (a screenshot, not a video) and the operations are
/// structural, so snapshots are both simpler and impossible to get wrong.
public struct AnnotationDocument {
    /// The unmodified capture. Every render starts from this.
    public var baseImage: CGImage { didSet { if baseImage === oldValue { revision = AnnotationRevision.next() } else { updateCrop() } } }
    /// Crop applied to the base, in image pixel coordinates. Nil means uncropped.
    public var cropRect: CGRect? { didSet { if cropRect == oldValue { revision = AnnotationRevision.next() } else { updateCrop() } } }
    public var objects: [AnnotationObject] = [] { didSet { revision = AnnotationRevision.next() } }
    /// Background settings, applied behind the image when the canvas is expanded.
    public var background: AnnotationBackground = AnnotationBackground() { didSet { revision = AnnotationRevision.next() } }

    /// 9.1: a number no other state of any document has, so a picture drawn
    /// from this one can be kept until something changes.
    public private(set) var revision = AnnotationRevision.next()
    /// The image after cropping but before annotation. One object for as long
    /// as the crop stands: what is worked out from it is kept by that object.
    public private(set) var croppedImage: CGImage

    private typealias EditSnapshot = ([AnnotationObject], CGRect?, CGImage, AnnotationBackground)
    private var undoStack: [EditSnapshot] = []
    private var redoStack: [EditSnapshot] = []
    private var snapshot: EditSnapshot {
        get { (objects, cropRect, baseImage, background) }
        set { (objects, cropRect, baseImage, background) = newValue }
    }
    private let undoLimit = 50
    /// What the pictures of earlier steps may take beside the one on show.
    static let undoBytes = 256 * 1024 * 1024
    /// The change the last step belongs to, while more of it may follow.
    private var joined: String?

    public init(baseImage: CGImage) {
        self.baseImage = baseImage
        croppedImage = baseImage
    }

    private mutating func updateCrop() {
        revision = AnnotationRevision.next()
        let bounds = CGRect(x: 0, y: 0, width: baseImage.width, height: baseImage.height)
        guard let clamped = cropRect?.intersection(bounds).integral, clamped.width >= 1, clamped.height >= 1 else {
            croppedImage = baseImage
            return
        }
        croppedImage = baseImage.cropping(to: clamped) ?? baseImage
    }

    /// The canvas size in points, which is the cropped image's size unless the
    /// background has been expanded.
    public func canvasSize(scale: CGFloat) -> CGSize {
        let layout = backgroundLayout(scale: scale)
        return CGSize(width: layout.canvasSize.width / scale, height: layout.canvasSize.height / scale)
    }

    /// Where the (cropped) image's top-left lands on the canvas, in points.
    public func imageOrigin(scale: CGFloat) -> CGPoint {
        let layout = backgroundLayout(scale: scale)
        return CGPoint(x: layout.imageRect.minX / scale, y: layout.imageRect.minY / scale)
    }

    /// Pixel layout of the background canvas (padding, inset, ratio, alignment,
    /// auto-balance). Identity layout when the background is off.
    public func backgroundLayout(scale: CGFloat) -> AnnotationBackgroundLayout {
        decoration(for: croppedImage, scale: scale, layers: objects).layout
    }

    /// Keep the editor geometry and the exported decoration on the same policy.
    /// A protected image uses neutral inset colour and geometric alignment:
    /// neither the colour nor the placement may depend on hidden edge pixels.
    private func decoration(for image: CGImage, scale: CGFloat, layers: [AnnotationObject])
        -> (layout: AnnotationBackgroundLayout, edge: CGColor?, protected: Bool) {
        let size = CGSize(width: image.width, height: image.height)
        let needsAnalysis = background.autoBalance || background.inset > 0
        let protect = background.isExpanded && (needsAnalysis || background.kind == .blurred)
            && layers.contains { $0.kind.isSecureRedaction }
        let analysis = background.isExpanded && needsAnalysis && !protect
            ? AnnotationContentBounds.cached(for: image) : nil
        let layout = AnnotationBackgroundLayout.compute(imageSize: size, background: background,
                                                        scale: scale, content: analysis)
        return (layout, analysis?.edgeColor, protect)
    }

    // MARK: - Mutation

    /// One step back from here. What follows under the same `joining` name
    /// belongs to that step, until it ends or anything else is changed. 9.2:
    /// one drag of a slider was as many steps as it had values, which is all
    /// 50, and each letter of a text was one.
    public mutating func beginChange(joining name: String? = nil) {
        if let name, name == joined { return }
        joined = name
        undoStack.append(snapshot)
        if undoStack.count > undoLimit { undoStack.removeFirst() }
        forgetLargeSteps()
        // A new edit invalidates the redo branch.
        redoStack.removeAll()
    }

    /// 9.2: each resize, turn and combined picture leaves a full bitmap
    /// behind, and 50 of a large capture were gigabytes. The oldest go; the
    /// last step stays whatever it takes.
    private mutating func forgetLargeSteps() {
        var kept = Set([ObjectIdentifier(baseImage)]), bytes = 0
        // 9.6.2: the pictures laid on it, too, each once: one put on and
        // taken off again stayed in the steps and wasn't counted.
        var layers = Set(objects.compactMap(\.image?.assetID))
        for index in undoStack.indices.reversed() {
            let picture = undoStack[index].2, before = bytes
            if kept.insert(ObjectIdentifier(picture)).inserted { bytes += picture.bytesPerRow * picture.height }
            for layer in undoStack[index].0.compactMap(\.image) where layers.insert(layer.assetID).inserted { bytes += layer.pngData.count }
            guard bytes > before else { continue }
            if bytes > Self.undoBytes, index < undoStack.count - 1 {
                undoStack.removeFirst(index + 1)
                return
            }
        }
    }

    /// What comes next is a step of its own.
    public mutating func endJoining() { joined = nil }

    public mutating func add(_ object: AnnotationObject) {
        beginChange()
        objects.append(object)
    }

    /// One undoable operation for multiple OCR-matched text highlight boxes.
    public mutating func addObjects(_ additions: [AnnotationObject]) {
        guard !additions.isEmpty else { return }
        beginChange()
        objects.append(contentsOf: additions)
    }

    public mutating func update(_ object: AnnotationObject) {
        guard let index = objects.firstIndex(where: { $0.id == object.id }) else { return }
        objects[index] = object
    }

    public mutating func remove(_ id: UUID) {
        beginChange()
        objects.removeAll { $0.id == id }
    }

    public mutating func setCrop(_ rect: CGRect?) {
        beginChange()
        cropRect = rect
    }

    /// Changes the image's physical pixel dimensions. Unlike a crop, resize
    /// resamples the bitmap, preserving editable annotations unless flattening
    /// is explicitly requested. All source validation happens before beginChange,
    /// so an invalid or failed resize leaves the document and undo history intact.
    @discardableResult
    public mutating func resize(toPixelWidth width: Int, height: Int,
                         scale: CGFloat, flattenAnnotations: Bool = false) -> Bool {
        guard scale.isFinite, scale > 0,
              width > 0, height > 0, width <= 16384, height <= 16384,
              Int64(width) * Int64(height) <= 100_000_000 else { return false }

        let source: CGImage
        if flattenAnnotations {
            guard let rendered = render(scale: scale) else { return false }
            source = rendered
        } else {
            source = croppedImage
        }
        guard source.width > 0, source.height > 0,
              let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else {
            return false
        }
        context.interpolationQuality = .high
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let resampled = context.makeImage() else { return false }

        let horizontal = CGFloat(width) / CGFloat(source.width)
        let vertical = CGFloat(height) / CGFloat(source.height)
        beginChange()
        baseImage = resampled
        cropRect = nil
        if flattenAnnotations {
            objects.removeAll()
            background = AnnotationBackground()
        } else {
            objects = objects.map { original in
                var updated = original
                updated.rect = CGRect(x: original.rect.minX * horizontal,
                                      y: original.rect.minY * vertical,
                                      width: original.rect.width * horizontal,
                                      height: original.rect.height * vertical)
                // Freehand points are absolute canvas positions, not local
                // offsets. The bounding rect and stroke path must both move.
                updated.points = original.points.map {
                    CGPoint(x: $0.x * horizontal, y: $0.y * vertical)
                }
                let thicknessFactor = min(horizontal, vertical)
                updated.style.thickness *= thicknessFactor
                updated.style.fontSize *= thicknessFactor
                updated.style.pixelBlockSize *= thicknessFactor
                updated.style.blurRadius *= thicknessFactor
                updated.style.cornerRadius *= thicknessFactor
                return updated
            }
        }
        return true
    }

    public enum ImageTransform: CaseIterable {
        case rotateClockwise
        case rotateCounterclockwise
        case flipHorizontal
        case flipVertical
    }

    /// Pixel-accurate rotation and flipping. Rendering the editable layers
    /// first preserves existing arrows, glyphs and freehand geometry without
    /// silently rotating their selection handles incorrectly. Undo/redo saves
    /// the original *editable* layers and the background.
    @discardableResult
    public mutating func transformImage(_ operation: ImageTransform, scale: CGFloat) -> Bool {
        guard scale.isFinite, scale > 0 else { return false }
        let needsFlattening = !objects.isEmpty || background.isExpanded
        guard let source = needsFlattening ? render(scale: scale) : Optional(croppedImage) else {
            return false
        }
        let sourceWidth = source.width
        let sourceHeight = source.height
        guard sourceWidth > 0, sourceHeight > 0 else { return false }
        let rotating = operation == .rotateClockwise || operation == .rotateCounterclockwise
        let width = rotating ? sourceHeight : sourceWidth
        let height = rotating ? sourceWidth : sourceHeight
        guard width <= 16384, height <= 16384,
              Int64(width) * Int64(height) <= 100_000_000,
              let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else {
            return false
        }

        switch operation {
        case .rotateClockwise:
            context.translateBy(x: 0, y: CGFloat(sourceWidth))
            context.rotate(by: -.pi / 2)
        case .rotateCounterclockwise:
            context.translateBy(x: CGFloat(sourceHeight), y: 0)
            context.rotate(by: .pi / 2)
        case .flipHorizontal:
            context.translateBy(x: CGFloat(sourceWidth), y: 0)
            context.scaleBy(x: -1, y: 1)
        case .flipVertical:
            context.translateBy(x: 0, y: CGFloat(sourceHeight))
            context.scaleBy(x: 1, y: -1)
        }
        context.interpolationQuality = .none
        context.draw(source, in: CGRect(x: 0, y: 0,
                                        width: sourceWidth, height: sourceHeight))
        guard let transformed = context.makeImage() else { return false }
        beginChange()
        baseImage = transformed
        cropRect = nil
        if needsFlattening {
            objects.removeAll()
            background = AnnotationBackground()
        }
        return true
    }

    /// Swaps in same-size pixels (Remove Background) as one undoable step;
    /// annotations stay editable on top.
    public mutating func replaceBaseImage(_ image: CGImage) -> Bool {
        guard image.width == baseImage.width, image.height == baseImage.height else { return false }
        beginChange()
        baseImage = image
        return true
    }

    /// Moves an object up or down the z-order.
    /// Forward by `offset` layers, or back. One step to undo however far it goes.
    public mutating func reorder(_ id: UUID, offset: Int) {
        guard let index = objects.firstIndex(where: { $0.id == id }) else { return }
        let destination = index + offset
        guard offset != 0, objects.indices.contains(destination) else { return }
        beginChange()
        // The Quick Look extensions compile this file without `AOMReorderPlan`.
        objects.insert(objects.remove(at: index), at: destination)
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    public mutating func undo() {
        guard let previous = undoStack.popLast() else { return }
        joined = nil
        redoStack.append(snapshot)
        snapshot = previous
    }

    public mutating func redo() {
        guard let next = redoStack.popLast() else { return }
        joined = nil
        undoStack.append(snapshot)
        snapshot = next
    }

    // MARK: - Rendering

    /// Renders the document to a `CGImage` at `scale` (the capture's backing scale).
    ///
    /// Rendering is done in one pass into a bitmap context rather than by
    /// compositing `NSImage`s, so the output is exactly the pixel grid the editor
    /// previewed and no resampling creeps in at export time.
    public func render(scale: CGFloat, draft: AnnotationObject? = nil) -> CGImage? {
        render(scale: scale, draft: draft, backdrop: nil)
    }

    /// `backdrop` keeps the blurred copy behind an expanded canvas between two
    /// pictures of the same screenshot. `flat` is the screenshot with every
    /// object on it, when that is there already, and `factor` makes the
    /// picture smaller: what a slider of the background shows while it moves.
    func render(scale: CGFloat, draft: AnnotationObject?, backdrop: AnnotationBackdropStore?,
                flat: CGImage? = nil, factor: CGFloat = 1) -> CGImage? {
        guard scale.isFinite, scale > 0 else { return nil }
        let image = croppedImage
        var renderedObjects = objects
        if let draft { renderedObjects.append(draft) }
        let decoration = self.decoration(for: image, scale: scale, layers: renderedObjects)
        let layout = decoration.layout
        let width = Int(layout.canvasSize.width)
        let height = Int(layout.canvasSize.height)
        guard width > 0, height > 0, width <= 32768, height <= 32768,
              Int64(width) * Int64(height) <= 200_000_000 else { return nil }
        let pixels = (width: max(1, Int((CGFloat(width) * factor).rounded())), height: max(1, Int((CGFloat(height) * factor).rounded())))
        guard let context = CGContext(data: nil, width: pixels.width, height: pixels.height,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }

        context.interpolationQuality = factor < 1 ? .medium : .high
        if factor < 1 { context.scaleBy(x: CGFloat(pixels.width) / CGFloat(width), y: CGFloat(pixels.height) / CGFloat(height)) }
        let expanded = background.isExpanded
        let canvasRect = CGRect(x: 0, y: 0, width: width, height: height)

        // Background fill behind an expanded canvas.
        if expanded {
            drawBackgroundFill(in: context, rect: canvasRect, image: image, scale: scale,
                               masking: decoration.protected ? renderedObjects : [], store: backdrop)
        }
        if !expanded || background.kind != .blurred { backdrop?.clear() }

        // Layout rects are top-left origin; CoreGraphics is bottom-left.
        let imageRect = Self.flipped(layout.imageRect, in: height)
        let blockRect = Self.flipped(layout.blockRect, in: height)
        context.saveGState()
        if expanded, background.shadow > 0 {
            let amount = min(1, max(0, background.shadow))
            // A shadow doesn't follow the context's own scale.
            context.setShadow(offset: CGSize(width: 0, height: -20 * amount * scale * factor), blur: 40 * amount * scale * factor,
                              color: NSColor.black.withAlphaComponent(0.7 * amount).cgColor)
        }
        // 9.2: nothing to round off and nothing behind it: straight onto the
        // canvas. The usual capture went through a second bitmap of its size.
        guard expanded else {
            context.restoreGState()
            context.draw(image, in: imageRect)
            drawObjects(renderedObjects, in: context, imageRect: imageRect, scale: scale, base: image)
            return context.makeImage()
        }
        // Composite screenshot + annotations as one rounded floating layer so
        // both the preview and exported image share the same mask and shadow.
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.saveGState()
        clipToBlock(blockRect, in: context, scale: scale)
        if expanded, layout.imageRect != layout.blockRect {
            context.setFillColor(decoration.edge ?? NSColor.gray.cgColor)
            context.fill(blockRect)
        }
        context.draw(flat ?? image, in: imageRect)
        if flat == nil { drawObjects(renderedObjects, in: context, imageRect: imageRect, scale: scale, base: image) }
        context.restoreGState()
        context.endTransparencyLayer()
        context.restoreGState()
        return context.makeImage()
    }

    private static func flipped(_ rect: CGRect, in height: Int) -> CGRect {
        CGRect(x: rect.minX, y: CGFloat(height) - rect.maxY, width: rect.width, height: rect.height)
    }

    private func clipToBlock(_ rect: CGRect, in context: CGContext, scale: CGFloat) {
        let radius = background.isExpanded ? min(background.cornerRadius * scale, min(rect.width, rect.height) / 2) : 0
        context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.clip()
    }

    /// 9.1: `list` drawn on a picture that already shows `under`, everything
    /// below it: what one step of a drag costs. Nil when the two can't be
    /// drawn apart: spotlights dim as one, a secure redaction changes the
    /// canvas behind the screenshot, and the layout has to be the picture's.
    func draw(_ list: [AnnotationObject], over picture: CGImage, under: [AnnotationObject], scale: CGFloat) -> CGImage? {
        let image = croppedImage
        let layout = decoration(for: image, scale: scale, layers: under + list).layout
        guard layout == decoration(for: image, scale: scale, layers: under).layout,
              Int(layout.canvasSize.width) == picture.width, Int(layout.canvasSize.height) == picture.height,
              (under + list).filter({ $0.kind == .spotlight }).count < 2,
              !background.isExpanded || !list.contains(where: { $0.kind.isSecureRedaction }),
              let context = CGContext(data: nil, width: picture.width, height: picture.height,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        context.saveGState()
        context.setBlendMode(.copy)
        context.interpolationQuality = .none
        context.draw(picture, in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
        context.restoreGState()
        context.interpolationQuality = .high
        clipToBlock(Self.flipped(layout.blockRect, in: picture.height), in: context, scale: scale)
        // As in a whole picture: a redaction samples the screenshot until
        // something covers it, and from there on everything drawn below.
        guard let drawn = picture.cropping(to: layout.imageRect) else { return nil }
        drawObjects(list, in: context, imageRect: Self.flipped(layout.imageRect, in: picture.height), scale: scale,
                    base: under.contains { $0.kind.coversPixels } ? drawn : image, drawn: drawn)
        return context.makeImage()
    }

    /// Draws `list` in z-order. Blur, pixelate and secure blur sample the
    /// screenshot plus the image layers below them (3.3.3), so a redaction
    /// over an inserted image hides that image's pixels. `drawn` is the
    /// screenshot with what lies below `list` on it, when that is there already.
    private func drawObjects(_ list: [AnnotationObject], in context: CGContext, imageRect: CGRect,
                             scale: CGFloat, base: CGImage, drawn: CGImage? = nil) {
        var source = base
        var layerSinceSource = false
        // Several spotlights share one dimmed layer with every cutout,
        // instead of each dimming the others' bright areas.
        let spotlights = list.filter { $0.kind == .spotlight }
        var spotlightsDrawn = false
        // 7.27: a blur or pixelate over a Black Out (or another redaction,
        // or a filled box) sampled the original screenshot, so it showed a
        // blurred copy of what the box hid. From the first covering layer
        // on, everything is drawn into a base-sized mirror too, and a
        // redaction samples that mirror: the pixels really below it.
        let fullRect = CGRect(x: 0, y: 0, width: base.width, height: base.height)
        var mirror: CGContext?
        for (index, object) in list.enumerated() {
            if object.kind.samplesPixelsBelow, layerSinceSource {
                if mirror == nil, let made = Self.mirrorContext(for: drawn ?? base) {
                    // Everything below so far, drawn as it was (it sampled the base).
                    for earlier in list[..<index] where earlier.kind != .spotlight {
                        draw(earlier, in: made, imageRect: fullRect, scale: scale, baseImage: base)
                    }
                    mirror = made
                }
                source = mirror?.makeImage() ?? compositeForRedaction(layers: Array(list[..<index]), base: base, scale: scale)
                layerSinceSource = false
            }
            if object.kind.coversPixels { layerSinceSource = true }
            if spotlights.count > 1, object.kind == .spotlight {
                if !spotlightsDrawn {
                    drawMergedSpotlights(spotlights, in: context, imageRect: imageRect, scale: scale)
                    spotlightsDrawn = true
                }
                continue
            }
            draw(object, in: context, imageRect: imageRect, scale: scale, baseImage: source)
            if let mirror, object.kind != .spotlight {
                draw(object, in: mirror, imageRect: fullRect, scale: scale, baseImage: source)
            }
        }
    }

    private static func mirrorContext(for base: CGImage) -> CGContext? {
        guard base.width > 0, base.height > 0,
              let context = CGContext(data: nil, width: base.width, height: base.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(base, in: CGRect(x: 0, y: 0, width: base.width, height: base.height))
        return context
    }

    /// Every spotlight cutout punched out of one dim layer, drawn at the lowest
    /// spotlight's place in the z-order with the topmost spotlight's dimming.
    private func drawMergedSpotlights(_ spotlights: [AnnotationObject], in context: CGContext,
                                      imageRect: CGRect, scale: CGFloat) {
        guard let lowest = spotlights.first, let topmost = spotlights.last else { return }
        context.saveGState()
        context.setAlpha(CGFloat(lowest.style.opacity))
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.setFillColor(NSColor.black.withAlphaComponent(topmost.style.spotlightOpacity ?? 0.55).cgColor)
        context.fill(imageRect)
        context.setBlendMode(.clear)
        for spotlight in spotlights {
            let rect = CGRect(x: imageRect.minX + spotlight.rect.minX * scale,
                              y: imageRect.maxY - spotlight.rect.maxY * scale,
                              width: spotlight.rect.width * scale, height: spotlight.rect.height * scale)
            if spotlight.style.spotlightShape == .ellipse {
                context.fillEllipse(in: rect)
            } else {
                context.fill(rect)
            }
        }
        context.endTransparencyLayer()
        context.restoreGState()
    }

    /// The base image with `subset` drawn on it and no background (flattening).
    /// With `drawsBase == false` only the objects are drawn on transparency
    /// (privacy kinds still sample the base image, so they render correctly).
    public func renderFlat(objects subset: [AnnotationObject], scale: CGFloat, drawsBase: Bool = true) -> CGImage? {
        guard scale.isFinite, scale > 0 else { return nil }
        let image = croppedImage
        guard image.width > 0, image.height > 0,
              let context = CGContext(data: nil, width: image.width, height: image.height,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        context.interpolationQuality = .high
        let imageRect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        if drawsBase { context.draw(image, in: imageRect) }
        drawObjects(subset, in: context, imageRect: imageRect, scale: scale, base: image)
        return context.makeImage()
    }

    /// A PNG-ready rendering of just these objects, cropped to their bounds
    /// (for "Copy Object" to other apps). Nil when nothing visible remains.
    public func renderObjectsImage(ids: Set<UUID>, scale: CGFloat) -> CGImage? {
        let subset = objects.filter { ids.contains($0.id) }
        let image = croppedImage
        guard !subset.isEmpty, scale.isFinite, scale > 0 else { return nil }
        let bounds = subset.map { $0.visualBounds }.reduce(CGRect.null) { $0.union($1) }
        let pixels = CGRect(x: bounds.minX * scale, y: bounds.minY * scale,
                            width: bounds.width * scale, height: bounds.height * scale).integral
            .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        // 9.2: only that much is drawn. One arrow took a canvas as large as
        // the screenshot, to be cut out of it.
        guard !pixels.isNull, pixels.width >= 1, pixels.height >= 1,
              let context = CGContext(data: nil, width: Int(pixels.width), height: Int(pixels.height),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        context.interpolationQuality = .high
        // Objects count from the top left, a context from the bottom left.
        drawObjects(subset, in: context,
                    imageRect: CGRect(x: -pixels.minX, y: pixels.maxY - CGFloat(image.height),
                                      width: CGFloat(image.width), height: CGFloat(image.height)),
                    scale: scale, base: image)
        return context.makeImage()
    }

    /// Mask in source pixels *before* clamping, blurring and aspect fill. A
    /// CIImage recipe avoids a second full-resolution bitmap. Bound the graph
    /// as well: a large project can use the same solid fallback as a failed blur.
    private static func backdrop(_ image: CGImage, scale: CGFloat, masking layers: [AnnotationObject]) -> CIImage? {
        var source = CIImage(cgImage: image)
        guard !layers.isEmpty else { return source }
        let bounds = source.extent
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 1))
        var masks = 0
        for layer in layers where layer.kind.isSecureRedaction {
            let rect = pixelRect(layer, in: bounds, scale: scale)
            guard !rect.isInfinite, !rect.isNull, rect.minX.isFinite, rect.minY.isFinite,
                  rect.maxX.isFinite, rect.maxY.isFinite else { return nil }
            let target = rect.intersection(bounds).integral.intersection(bounds)
            guard !target.isEmpty else { continue }
            masks += 1
            guard masks <= 32 else { return nil }
            source = black.cropped(to: target).composited(over: source)
        }
        return source
    }

    private func drawBackgroundFill(in context: CGContext, rect: CGRect, image: CGImage, scale: CGFloat,
                                    masking layers: [AnnotationObject], store: AnnotationBackdropStore?) {
        switch background.kind {
        case .solid:
            context.setFillColor(background.resolvedSolidColor.cgColor)
            context.fill(rect)
        case .gradient:
            drawGradient(in: context, rect: rect)
        case .wallpaper:
            if let path = background.wallpaperPath,
               let wallpaper = AnnotationWallpaperLibrary.image(atPath: path,
                                                                maxPixelSize: Int(max(rect.width, rect.height))) {
                drawAspectFill(wallpaper, in: context, rect: rect)
            } else {
                drawGradient(in: context, rect: rect)
            }
        case .blurred:
            let blur = { () -> CGImage? in
                Self.backdrop(image, scale: scale, masking: layers).flatMap { source in
                    let blurred = source.clampedToExtent()
                        .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 24 * scale])
                        .cropped(to: source.extent)
                    return Self.blurCIContext.createCGImage(blurred, from: source.extent)
                }
            }
            let masks = layers.filter { $0.kind.isSecureRedaction }.map(\.rect)
            guard let wallpaper = store.map({ $0.blurred(image, scale: scale, masks: masks, make: blur) }) ?? blur() else {
                context.setFillColor(NSColor.gray.cgColor)
                context.fill(rect)
                return
            }
            drawAspectFill(wallpaper, in: context, rect: rect)
        }
    }

    private func drawAspectFill(_ picture: CGImage, in context: CGContext, rect: CGRect) {
        let fill = max(rect.width / CGFloat(max(1, picture.width)), rect.height / CGFloat(max(1, picture.height)))
        let size = CGSize(width: CGFloat(picture.width) * fill, height: CGFloat(picture.height) * fill)
        context.saveGState()
        context.clip(to: rect)
        context.draw(picture, in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                                         width: size.width, height: size.height))
        context.restoreGState()
    }

    private func drawGradient(in context: CGContext, rect: CGRect) {
        let stops = background.gradientColors
        let colors = stops.map(\.cgColor) as CFArray
        let locations = stops.indices.map { CGFloat($0) / CGFloat(max(1, stops.count - 1)) }
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: locations) else { return }
        context.drawLinearGradient(gradient, start: CGPoint(x: rect.minX, y: rect.maxY),
                                   end: CGPoint(x: rect.maxX, y: rect.minY), options: [])
    }

    /// Shared by the foreground and backdrop masks, including Retina scale.
    private static func pixelRect(_ object: AnnotationObject, in imageRect: CGRect, scale: CGFloat) -> CGRect {
        CGRect(x: imageRect.minX + object.rect.minX * scale,
               y: imageRect.maxY - object.rect.maxY * scale,
               width: object.rect.width * scale,
               height: object.rect.height * scale)
    }

    /// Draws one object.
    ///
    /// `imageRect` is where the base image landed in the context, so an object's
    /// canvas-space rect converts to context space by adding that origin and
    /// flipping Y — object space is top-left origin because that is what SwiftUI
    /// gestures produce.
    private func draw(_ object: AnnotationObject, in context: CGContext,
                      imageRect: CGRect, scale: CGFloat, baseImage: CGImage) {
        let color = object.style.resolvedColor
        context.saveGState()
        context.setAlpha(CGFloat(object.style.opacity))

        let rect = Self.pixelRect(object, in: imageRect, scale: scale)
        let corner = min(object.resolvedCornerRadius * scale, max(0, min(rect.width, rect.height) / 2))

        switch object.kind {
        case .rectangle:
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(object.style.thickness * scale)
            // 9.3.1: with its corners. The slider was there and did nothing.
            if corner > 0 {
                context.addPath(CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil))
                context.strokePath()
            } else {
                context.stroke(rect)
            }
        case .filledRectangle:
            context.setFillColor(color.cgColor)
            let path = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
            context.addPath(path); context.fillPath()
        case .ellipse:
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(object.style.thickness * scale)
            context.strokeEllipse(in: rect)
        case .line:
            let (start, end) = contextEndpoints(of: object, imageRect: imageRect, scale: scale)
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(object.style.thickness * scale)
            context.setLineCap(.round)
            context.move(to: start)
            context.addLine(to: end)
            context.strokePath()
        case .arrow:
            let (start, end) = contextEndpoints(of: object, imageRect: imageRect, scale: scale)
            drawArrow(object, in: context, from: start, to: end, color: color, scale: scale)
        case .text:
            AnnotationTextRenderer.draw(object, in: context, rect: rect, scale: scale)
        case .image:
            AnnotationObject.drawImageLayer(object, in: context, rect: rect)
        case .counter:
            drawCounter(object, in: context, rect: rect, scale: scale)
        case .highlighter:
            context.setBlendMode(.multiply)
            context.setFillColor(color.withAlphaComponent(0.35).cgColor)
            context.fill(rect)
        case .draw, .drawHighlight:
            drawFreehand(object, in: context, imageRect: imageRect, color: color, scale: scale)
        case .redact:
            // Flattened opaque replacement. Never depend on the annotation's
            // alpha or editable layer color for privacy-sensitive redaction.
            // Integral bounds: an anti-aliased edge would blend original pixels.
            let target = rect.intersection(imageRect).integral.intersection(imageRect)
            guard !target.isNull else { break }
            context.setBlendMode(.copy)
            context.setAlpha(1)
            context.setShouldAntialias(false)
            context.setFillColor(NSColor.black.cgColor)
            context.fill(target)
        case .secureBlur:
            drawSecureBlur(in: context, rect: rect, scale: scale, baseImage: baseImage, imageRect: imageRect,
                           blockSize: object.style.pixelBlockSize, seed: object.id)
        case .blur:
            drawGaussianBlur(in: context, rect: rect, scale: scale,
                             baseImage: baseImage, imageRect: imageRect, radius: object.style.blurRadius * scale) // 7.27: in pixels
        case .pixelate:
            drawPixelate(in: context, rect: rect, scale: scale, baseImage: baseImage, imageRect: imageRect,
                         blockSize: object.style.pixelBlockSize * scale) // 7.27: in pixels, as on a 1x screen
        case .spotlight:
            // Dim everything except the shape: an even-odd fill of the whole image
            // minus the selection.
            let outer = CGRect(x: imageRect.minX, y: imageRect.minY, width: imageRect.width, height: imageRect.height)
            let opacity = object.style.spotlightOpacity ?? 0.55
            context.setFillColor(NSColor.black.withAlphaComponent(opacity).cgColor)
            let path = CGMutablePath()
            path.addRect(outer)
            if object.style.spotlightShape == .ellipse {
                path.addEllipse(in: rect)
            } else {
                path.addRect(rect)
            }
            context.addPath(path)
            context.fillPath(using: .evenOdd)
        case .cursor:
            drawCursor(in: context, rect: rect, color: color, scale: scale)
        case .move, .crop, .eraser:
            break
        }
        context.restoreGState()
    }

    /// A line's or arrow's ends in context space (bottom-left origin, pixels).
    private func contextEndpoints(of object: AnnotationObject, imageRect: CGRect,
                                  scale: CGFloat) -> (CGPoint, CGPoint) {
        let (start, end) = object.lineEndpoints
        func convert(_ point: CGPoint) -> CGPoint {
            CGPoint(x: imageRect.minX + point.x * scale, y: imageRect.maxY - point.y * scale)
        }
        return (convert(start), convert(end))
    }

    private func drawArrow(_ object: AnnotationObject, in context: CGContext,
                           from start: CGPoint, to end: CGPoint, color: NSColor, scale: CGFloat) {
        let thickness = object.style.thickness * scale
        let headLength = max(thickness * 3.2, 10 * scale)
        let angle = atan2(end.y - start.y, end.x - start.x)

        context.setStrokeColor(color.cgColor)
        context.setFillColor(color.cgColor)
        context.setLineWidth(thickness)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        switch object.style.arrowStyle {
        case .standard:
            // Shaft stops short of the tip so the head is not doubled up.
            let shaftEnd = CGPoint(x: end.x - cos(angle) * headLength * 0.8,
                                   y: end.y - sin(angle) * headLength * 0.8)
            context.move(to: start); context.addLine(to: shaftEnd); context.strokePath()
            context.move(to: end)
            context.addLine(to: CGPoint(x: end.x - cos(angle - .pi / 7) * headLength,
                                        y: end.y - sin(angle - .pi / 7) * headLength))
            context.addLine(to: CGPoint(x: end.x - cos(angle + .pi / 7) * headLength,
                                        y: end.y - sin(angle + .pi / 7) * headLength))
            context.closePath(); context.fillPath()
        case .double:
            context.move(to: start); context.addLine(to: end); context.strokePath()
            for (point, direction) in [(end, angle), (start, angle + .pi)] {
                context.move(to: point)
                context.addLine(to: CGPoint(x: point.x - cos(direction - .pi / 7) * headLength,
                                            y: point.y - sin(direction - .pi / 7) * headLength))
                context.addLine(to: CGPoint(x: point.x - cos(direction + .pi / 7) * headLength,
                                            y: point.y - sin(direction + .pi / 7) * headLength))
                context.closePath(); context.fillPath()
            }
        case .curved:
            // A quadratic bow, so the arrow arcs instead of cutting straight across.
            let control = CGPoint(x: (start.x + end.x) / 2 - (end.y - start.y) * 0.28,
                                  y: (start.y + end.y) / 2 + (end.x - start.x) * 0.28)
            let tangent = atan2(end.y - control.y, end.x - control.x)
            context.move(to: start)
            context.addQuadCurve(to: CGPoint(x: end.x - cos(tangent) * headLength * 0.7,
                                             y: end.y - sin(tangent) * headLength * 0.7),
                                 control: control)
            context.strokePath()
            context.move(to: end)
            context.addLine(to: CGPoint(x: end.x - cos(tangent - .pi / 7) * headLength,
                                        y: end.y - sin(tangent - .pi / 7) * headLength))
            context.addLine(to: CGPoint(x: end.x - cos(tangent + .pi / 7) * headLength,
                                        y: end.y - sin(tangent + .pi / 7) * headLength))
            context.closePath(); context.fillPath()
        case .fancy:
            // A tapered tail: two edges that meet at the tip, giving a brush look.
            let perpendicular = angle + .pi / 2
            let halfWidth = max(thickness * 1.6, 4 * scale)
            context.move(to: end)
            context.addLine(to: CGPoint(x: start.x + cos(perpendicular) * halfWidth,
                                        y: start.y + sin(perpendicular) * halfWidth))
            context.addLine(to: CGPoint(x: start.x - cos(perpendicular) * halfWidth,
                                        y: start.y - sin(perpendicular) * halfWidth))
            context.closePath(); context.fillPath()
        }
    }

    private func drawCounter(_ object: AnnotationObject, in context: CGContext, rect: CGRect, scale: CGFloat) {
        let diameter = max(rect.width, 24 * scale)
        // 7.27: from the top (the context is Y-up, so rect.maxY is the
        // object's top), the way its bounds and the eraser measure it.
        let circle = CGRect(x: rect.minX, y: rect.maxY - diameter, width: diameter, height: diameter)
        context.setFillColor(object.style.resolvedColor.cgColor)
        context.fillEllipse(in: circle)
        context.setStrokeColor(NSColor.white.cgColor)
        context.setLineWidth(max(1.5, 2 * scale))
        context.strokeEllipse(in: circle)

        let size = min(diameter * 0.6, diameter * 0.75 / max(1, CGFloat(object.text.count) * 0.6))
        let font = NSFont.systemFont(ofSize: size, weight: .bold)
        let attributed = NSAttributedString(string: object.text, attributes: [
            .font: font, .foregroundColor: NSColor.white
        ])
        let line = CTLineCreateWithAttributedString(attributed)
        let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
        context.textPosition = CGPoint(x: circle.midX - bounds.width / 2 - bounds.minX,
                                       y: circle.midY - bounds.height / 2 - bounds.minY)
        CTLineDraw(line, context)
    }

    private func drawFreehand(_ object: AnnotationObject, in context: CGContext,
                              imageRect: CGRect, color: NSColor, scale: CGFloat) {
        guard object.points.count > 1 else { return }
        // Highlight draws translucent and under the content, like a marker.
        if object.kind == .drawHighlight {
            context.setBlendMode(.multiply)
            context.setAlpha(CGFloat(object.style.opacity) * 0.4)
        }
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(object.style.thickness * scale)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.move(to: CGPoint(x: imageRect.minX + object.points[0].x * scale,
                                 y: imageRect.maxY - object.points[0].y * scale))
        for point in object.points.dropFirst() {
            context.addLine(to: CGPoint(x: imageRect.minX + point.x * scale,
                                        y: imageRect.maxY - point.y * scale))
        }
        context.strokePath()
    }

    /// Non-destructive soft blur. Render a bounded slice of the underlying
    /// capture and composite it only inside the selected rectangle. Unlike
    /// .redact this is visual obfuscation, NOT irreversible privacy removal.
    private func drawGaussianBlur(in context: CGContext, rect: CGRect,
                                  scale: CGFloat, baseImage: CGImage,
                                  imageRect: CGRect, radius: CGFloat) {
        guard scale.isFinite, scale > 0, rect.width > 1, rect.height > 1 else { return }
        let clipped = rect.intersection(imageRect)
        guard !clipped.isNull, clipped.width > 1, clipped.height > 1 else { return }

        // Editor coordinates are top-left; CIImage uses a bottom-left extent.
        let inputX = clipped.minX - imageRect.minX
        let inputY = clipped.minY - imageRect.minY
        let inputRect = CGRect(x: inputX, y: inputY,
                               width: clipped.width,
                               height: clipped.height)
        let source = CIImage(cgImage: baseImage)
        guard let filter = CIFilter(name: "CIGaussianBlur") else { return }
        filter.setValue(source.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(max(1, radius), forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage else { return }
        let within = inputRect.intersection(source.extent)
        guard !within.isNull, within.width > 0, within.height > 0,
              let blurred = Self.blurCIContext.createCGImage(output, from: within) else { return }
        context.saveGState()
        context.setAlpha(1)
        context.setBlendMode(.normal)
        context.clip(to: clipped)
        context.draw(blurred, in: clipped)
        context.restoreGState()
    }

    private static let blurCIContext = CIContext(options: [.cacheIntermediates: false])

    /// Pixelates by drawing the source region scaled down and back up with no
    /// interpolation, which is both faster and blockier than a real mosaic filter.
    private func drawPixelate(in context: CGContext, rect: CGRect, scale: CGFloat,
                              baseImage: CGImage, imageRect: CGRect, blockSize: CGFloat) {
        let clipped = rect.intersection(imageRect).integral.intersection(imageRect)
        guard !clipped.isNull, clipped.width > 1, clipped.height > 1 else { return }
        let block = max(2, blockSize)
        // imageRect and clipped are already in output pixels. CGImage cropping
        // uses a top-left origin; dividing by Retina scale would sample elsewhere.
        let sourceRect = CGRect(x: clipped.minX - imageRect.minX,
                                y: imageRect.maxY - clipped.maxY,
                                width: clipped.width, height: clipped.height)
        guard let region = baseImage.cropping(to: sourceRect) else { return }
        let smallWidth = max(1, Int(ceil(clipped.width / block)))
        let smallHeight = max(1, Int(ceil(clipped.height / block)))
        guard let small = CGContext(data: nil, width: smallWidth, height: smallHeight,
                                    bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return }
        small.interpolationQuality = .medium
        small.draw(region, in: CGRect(x: 0, y: 0, width: smallWidth, height: smallHeight))
        guard let mosaic = small.makeImage() else { return }
        context.saveGState()
        context.setAlpha(1)
        context.setBlendMode(.normal)
        context.clip(to: clipped)
        context.interpolationQuality = .none
        context.draw(mosaic, in: clipped)
        context.restoreGState()
    }

    /// Irreversible redaction: the region is reduced to a coarse mosaic (the
    /// only data that survives), blurred, mixed with deterministic noise and
    /// written back as fully opaque pixels. Any output pixel that still equals
    /// its original value is nudged, so no source pixel survives verbatim.
    private func drawSecureBlur(in context: CGContext, rect: CGRect, scale: CGFloat, baseImage: CGImage,
                                imageRect: CGRect, blockSize: CGFloat, seed: UUID) {
        let clipped = rect.intersection(imageRect).integral.intersection(imageRect)
        guard !clipped.isNull, clipped.width >= 1, clipped.height >= 1 else { return }
        let sourceRect = CGRect(x: clipped.minX - imageRect.minX, y: imageRect.maxY - clipped.maxY,
                                width: clipped.width, height: clipped.height)
        guard let output = AnnotationSecureRedaction.secureBlur(baseImage: baseImage, sourceRect: sourceRect,
                                                                blockSize: max(12 * scale, blockSize),
                                                                seed: seed) else {
            // Fail closed: if the secure pipeline cannot run, black the region out.
            context.saveGState()
            context.setAlpha(1)
            context.setBlendMode(.copy)
            context.setFillColor(NSColor.black.cgColor)
            context.fill(clipped)
            context.restoreGState()
            return
        }
        context.saveGState()
        context.setAlpha(1)
        context.setBlendMode(.copy)
        context.setShouldAntialias(false)
        context.interpolationQuality = .none
        context.clip(to: clipped)
        context.draw(output, in: clipped)
        context.restoreGState()
    }

    /// Draws the system arrow cursor, so a screenshot can show where the click was.
    private func drawCursor(in context: CGContext, rect: CGRect, color: NSColor, scale: CGFloat) {
        let size = max(rect.width, 20 * scale)
        // The tip sits at the box's top-left. `rect` is in CoreGraphics'
        // bottom-left space, so that is maxY; the outline then runs down
        // (negative y) inside the box. 6.5: it started at minY and drew the
        // pointer below its own box in every export.
        let origin = CGPoint(x: rect.minX, y: rect.maxY)
        let path = CGMutablePath()
        // A classic pointer outline, drawn as a filled polygon rather than an
        // SF Symbol so it renders identically at any size.
        let points: [CGPoint] = [
            CGPoint(x: 0, y: 0), CGPoint(x: 0, y: -0.72), CGPoint(x: 0.18, y: -0.56),
            CGPoint(x: 0.30, y: -0.86), CGPoint(x: 0.44, y: -0.80), CGPoint(x: 0.32, y: -0.50),
            CGPoint(x: 0.55, y: -0.48), CGPoint(x: 0, y: 0)
        ]
        path.move(to: origin)
        for point in points.dropFirst() {
            path.addLine(to: CGPoint(x: origin.x + point.x * size, y: origin.y + point.y * size))
        }
        path.closeSubpath()
        context.addPath(path)
        context.setFillColor(color.cgColor)
        context.fillPath()
        context.addPath(path)
        context.setStrokeColor(NSColor.white.cgColor)
        context.setLineWidth(max(1, 1.5 * scale))
        context.strokePath()
    }
}

extension AnnotationDocument {
    public static let maximumCombinedSide = 16000

    /// Places `image` next to the current (cropped) image on `placement`,
    /// growing the canvas. Annotations keep their on-screen position over the
    /// original pixels. `imageScale` (the added image's own backing scale)
    /// resamples it to this document's point size when the two differ.
    @discardableResult
    public mutating func combine(_ image: CGImage, placement: AnnotationCombinePlacement, scale: CGFloat,
                          imageScale: CGFloat? = nil) -> Bool {
        guard scale.isFinite, scale > 0, image.width > 0, image.height > 0 else { return false }
        var added = image
        if let imageScale, imageScale.isFinite, imageScale > 0, abs(imageScale - scale) > 0.01 {
            let factor = scale / imageScale
            let w = max(1, Int((CGFloat(image.width) * factor).rounded()))
            let h = max(1, Int((CGFloat(image.height) * factor).rounded()))
            guard w <= Self.maximumCombinedSide, h <= Self.maximumCombinedSide,
                  let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let resampled = ctx.makeImage() else { return false }
            added = resampled
        }
        let old = croppedImage
        let vertical = placement == .top || placement == .bottom
        let width = vertical ? max(old.width, added.width) : old.width + added.width
        let height = vertical ? old.height + added.height : max(old.height, added.height)
        guard width > 0, height > 0, width <= Self.maximumCombinedSide, height <= Self.maximumCombinedSide,
              Int64(width) * Int64(height) <= 100_000_000,
              let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else {
            return false
        }
        // Top-left placement of each image, converted to CG's bottom-left below.
        let oldOrigin: CGPoint, newOrigin: CGPoint
        switch placement {
        case .bottom: oldOrigin = .zero; newOrigin = CGPoint(x: 0, y: old.height)
        case .top: newOrigin = .zero; oldOrigin = CGPoint(x: 0, y: added.height)
        case .right: oldOrigin = .zero; newOrigin = CGPoint(x: old.width, y: 0)
        case .left: newOrigin = .zero; oldOrigin = CGPoint(x: added.width, y: 0)
        }
        func cgRect(_ origin: CGPoint, _ picture: CGImage) -> CGRect {
            CGRect(x: origin.x, y: CGFloat(height) - origin.y - CGFloat(picture.height),
                   width: CGFloat(picture.width), height: CGFloat(picture.height))
        }
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(old, in: cgRect(oldOrigin, old))
        context.draw(added, in: cgRect(newOrigin, added))
        guard let combined = context.makeImage() else { return false }
        beginChange()
        baseImage = combined
        cropRect = nil
        let dx = oldOrigin.x / scale, dy = oldOrigin.y / scale
        if dx != 0 || dy != 0 {
            objects = objects.map { $0.offsetBy(dx: dx, dy: dy) }
        }
        return true
    }

    /// Burns every redaction (and everything beneath the top-most one, so the
    /// stacking order is unchanged) into the base image. Afterwards neither the
    /// editor nor a saved project contains the original pixels under them.
    @discardableResult
    public mutating func flattenRedactions(scale: CGFloat) -> Bool {
        guard let last = objects.lastIndex(where: { $0.kind.isRedaction }) else { return false }
        let flattened = Array(objects[...last])
        guard let image = renderFlat(objects: flattened, scale: scale) else { return false }
        // 7.27: the undo history and the analysis caches held the unredacted
        // screenshot; flattening is meant to remove it, so they go too (this
        // step cannot be undone).
        undoStack.removeAll()
        redoStack.removeAll()
        AnnotationContentBounds.clearCache()
        AnnotationSecureRedaction.clearCaches()
        baseImage = image
        cropRect = nil
        objects = Array(objects[(last + 1)...])
        return true
    }

    /// Inserts copies of `pasted` (fresh ids) and returns their ids, as one undo step.
    @discardableResult
    public mutating func insertCopies(of pasted: [AnnotationObject], offset: CGFloat) -> [UUID] {
        guard !pasted.isEmpty else { return [] }
        let copies = pasted.map { $0.duplicated(offsetBy: offset) }
        addObjects(copies)
        return copies.map(\.id)
    }

    /// Removes several objects as one undo step.
    public mutating func removeObjects(_ ids: Set<UUID>) {
        guard objects.contains(where: { ids.contains($0.id) }) else { return }
        beginChange()
        objects.removeAll { ids.contains($0.id) }
    }
}
