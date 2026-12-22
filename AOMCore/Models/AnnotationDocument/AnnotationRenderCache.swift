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

    private var shown: (key: Key, picture: CGImage?, exact: Bool)?
    private var below: (what: Below, picture: CGImage)?
    private let backdrop = AnnotationBackdropStore()

    public init() {}

    /// `draft` is a redaction being drawn, `moving` the objects a drag changes
    /// with every event.
    public func picture(of document: AnnotationDocument, scale: CGFloat, draft: AnnotationObject? = nil,
                        moving: Set<UUID> = []) -> CGImage? {
        let key = Key(revision: document.revision, scale: scale, draft: draft)
        let live = draft != nil || !moving.isEmpty
        if let shown, shown.key == key, shown.exact || live { return shown.picture }
        let quick = live ? step(of: document, scale: scale, draft: draft, moving: moving) : nil
        if !live { below = nil }
        let picture = quick ?? document.render(scale: scale, draft: draft, backdrop: backdrop)
        shown = (key, picture, quick == nil)
        return picture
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
