import CoreGraphics
import Foundation
import os

/// Numbers for the states of annotation documents, each given out once.
enum AnnotationRevision {
    private static let last = OSAllocatedUnfairLock(initialState: UInt64(0))
    static func next() -> UInt64 { last.withLock { $0 += 1; return $0 } }
}

/// The blurred copy of a screenshot that fills the canvas behind it. Blurring a
/// whole picture is the slowest thing the editor draws, and it only changes
/// with the picture and what is redacted in it.
final class AnnotationBackdropStore {
    private var made: (image: CGImage, scale: CGFloat, masks: [CGRect], blurred: CGImage?)?

    func blurred(_ image: CGImage, scale: CGFloat, masks: [CGRect], make: () -> CGImage?) -> CGImage? {
        if let made, made.image === image, made.scale == scale, made.masks == masks { return made.blurred }
        let blurred = make()
        made = (image, scale, masks, blurred)
        return blurred
    }

    func clear() { made = nil }
}

/// 9.1 (survey 08-1): the editor's picture of its document.
///
/// The editor drew the whole document at full size each time its window
/// updated: with every step of an arrow being drawn over it, a hover, a zoom.
/// The picture is kept until the document changes, and while something is
/// dragged only that and what lies above it are drawn, on one picture of what
/// lies below. The exact picture follows when the drag ends.
public final class AnnotationRenderCache {
    private struct Key: Equatable {
        var revision: UInt64
        var scale: CGFloat
        var draft: AnnotationObject?
    }

    /// What the picture below a drag shows.
    private struct Below: Equatable {
        var image: CGImage
        var background: AnnotationBackground
        var scale: CGFloat
        var objects: [AnnotationObject]

        static func == (a: Self, b: Self) -> Bool {
            a.image === b.image && a.scale == b.scale && a.background == b.background && a.objects == b.objects
        }
    }

    /// The screenshot with every object on it, while the background changes.
    private struct Flat {
        var image: CGImage
        var objects: [AnnotationObject]
        var scale: CGFloat
        var picture: CGImage
    }

    private var flat: Flat?
    private var small: (image: CGImage, picture: CGImage?)?
    private var shown: (key: Key, picture: CGImage?, exact: Bool)?
    private var below: (what: Below, picture: CGImage)?
    private let backdrop = AnnotationBackdropStore()

    public init() {}

    /// `draft` is a redaction being drawn, `moving` the objects a drag, a
    /// slider or a key changes with every event, and `backgroundWithin` the
    /// pixels there are for the canvas while a slider of the background moves.
    public func picture(of document: AnnotationDocument, scale: CGFloat, draft: AnnotationObject? = nil,
                        moving: Set<UUID> = [], backgroundWithin pixels: CGSize? = nil) -> CGImage? {
        let key = Key(revision: document.revision, scale: scale, draft: draft)
        let live = draft != nil || !moving.isEmpty || pixels != nil
        if let shown, shown.key == key, shown.exact || live { return shown.picture }
        let quick = !live ? nil : pixels.map { backgroundStep(of: document, scale: scale, within: $0) }
            ?? step(of: document, scale: scale, draft: draft, moving: moving)
        if !live { below = nil; flat = nil }
        let picture = quick ?? document.render(scale: scale, draft: draft, backdrop: backdrop)
        shown = (key, picture, quick == nil)
        return picture
    }

    /// 9.2: one step of a background slider. What it changes lies around the
    /// screenshot, so that is drawn once, and the canvas no larger than it is
    /// shown: with every step the whole document was drawn at full size, its
    /// shadow included.
    private func backgroundStep(of document: AnnotationDocument, scale: CGFloat, within pixels: CGSize) -> CGImage? {
        guard document.background.isExpanded else { return nil }
        if flat.map({ $0.image !== document.croppedImage || $0.scale != scale || $0.objects != document.objects }) ?? true {
            flat = document.renderFlat(objects: document.objects, scale: scale).map {
                Flat(image: document.croppedImage, objects: document.objects, scale: scale, picture: $0)
            }
        }
        guard let flat else { return nil }
        let canvas = document.backgroundLayout(scale: scale).canvasSize
        let factor = min(1, max(pixels.width / max(1, canvas.width), pixels.height / max(1, canvas.height)))
        return document.render(scale: scale, draft: nil, backdrop: backdrop, flat: flat.picture, factor: factor)
    }

    /// A small copy of the screenshot for a swatch, made once for each.
    public func thumbnail(of image: CGImage, side: Int = 96) -> CGImage? {
        if let small, small.image === image { return small.picture }
        let factor = CGFloat(side) / CGFloat(max(image.width, image.height, 1))
        let width = max(1, Int(CGFloat(image.width) * factor)), height = max(1, Int(CGFloat(image.height) * factor))
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)
        context?.interpolationQuality = .medium
        context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        small = (image, context?.makeImage())
        return small?.picture
    }

    /// One step of a drag, or nil when it takes the whole picture.
    private func step(of document: AnnotationDocument, scale: CGFloat, draft: AnnotationObject?,
                      moving: Set<UUID>) -> CGImage? {
        let first = document.objects.firstIndex { moving.contains($0.id) } ?? document.objects.count
        let under = Array(document.objects[..<first])
        var list = Array(document.objects[first...])
        if let draft { list.append(draft) }
        let what = Below(image: document.croppedImage, background: document.background, scale: scale, objects: under)
        if below?.what != what {
            // A redaction drawn over everything starts from the picture on show.
            if first == document.objects.count, let shown, shown.exact,
               shown.key == Key(revision: document.revision, scale: scale, draft: nil), let picture = shown.picture {
                below = (what, picture)
            } else {
                var rest = document
                rest.objects = under
                guard let picture = rest.render(scale: scale, draft: nil, backdrop: backdrop) else { return nil }
                below = (what, picture)
            }
        }
        guard let below else { return nil }
        return document.draw(list, over: below.picture, under: under, scale: scale)
    }
}
