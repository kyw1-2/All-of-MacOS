import Accelerate
import AppKit
import XCTest
@testable import AOMCore

/// 9.1 (survey 08-1): the editor draws its document when it changes, and only
/// what lies on the dragged object while one is dragged.
final class AOM91AnnotationRenderTests: XCTestCase {
    private let scale: CGFloat = 2

    /// An opaque picture with something different everywhere.
    private func base(_ width: Int = 480, _ height: Int = 320) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue))
        for x in stride(from: 0, to: width, by: 20) {
            for y in stride(from: 0, to: height, by: 20) {
                context.setFillColor(CGColor(red: CGFloat(x) / CGFloat(width), green: CGFloat(y) / CGFloat(height),
                                             blue: CGFloat((x + y) % 60) / 60, alpha: 1))
                context.fill(CGRect(x: x, y: y, width: 20, height: 20))
            }
        }
        return try XCTUnwrap(context.makeImage())
    }

    private func object(_ kind: AnnotationKind, _ rect: CGRect) -> AnnotationObject {
        var object = AnnotationObject(kind: kind, rect: rect)
        if kind == .arrow || kind == .line {
            object.points = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY)]
        }
        return object
    }

    private func document() throws -> AnnotationDocument {
        var document = AnnotationDocument(baseImage: try base())
        document.objects = [
            object(.rectangle, CGRect(x: 10, y: 10, width: 60, height: 40)),
            object(.arrow, CGRect(x: 40, y: 30, width: 80, height: 50)),
            object(.filledRectangle, CGRect(x: 90, y: 20, width: 50, height: 50)),
            object(.blur, CGRect(x: 80, y: 60, width: 90, height: 60)),
            object(.highlighter, CGRect(x: 20, y: 100, width: 120, height: 20))
        ]
        return document
    }

    private func pixels(_ image: CGImage) throws -> [UInt8] {
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try XCTUnwrap(CGContext(data: &data, width: image.width, height: image.height, bitsPerComponent: 8,
                                              bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return data
    }

    /// The share of bytes that differ by more than what rounding explains.
    private func difference(_ a: CGImage?, _ b: CGImage?) throws -> Double {
        let a = try pixels(try XCTUnwrap(a)), b = try pixels(try XCTUnwrap(b))
        XCTAssertEqual(a.count, b.count)
        guard a.count == b.count else { return 1 }
        let left = vDSP.integerToFloatingPoint(a, floatingPointType: Float.self)
        let right = vDSP.integerToFloatingPoint(b, floatingPointType: Float.self)
        // 1 for each byte that is more than 6 apart, 0 for the rest.
        let apart = vDSP.clip(vDSP.add(-6, vDSP.absolute(vDSP.subtract(left, right))), to: 0...1)
        return Double(vDSP.sum(apart)) / Double(a.count)
    }

    func testAStateIsDrawnOnce() throws {
        let cache = AnnotationRenderCache()
        var document = try document()
        let first = try XCTUnwrap(cache.picture(of: document, scale: scale))
        XCTAssertTrue(cache.picture(of: document, scale: scale) === first)
        document.add(object(.ellipse, CGRect(x: 150, y: 90, width: 30, height: 30)))
        let second = try XCTUnwrap(cache.picture(of: document, scale: scale))
        XCTAssertFalse(second === first)
        document.undo()
        XCTAssertEqual(try difference(cache.picture(of: document, scale: scale), first), 0)
        XCTAssertFalse(cache.picture(of: document, scale: 1) === first, "another scale is another picture")
    }

    func testEveryChangeHasANumberOfItsOwn() throws {
        var document = try document()
        var seen: Set<UInt64> = [document.revision]
        let copy = document
        XCTAssertEqual(copy.revision, document.revision)
        document.objects[0].rect.origin.x += 1
        XCTAssertTrue(seen.insert(document.revision).inserted)
        document.background.kind = .solid
        XCTAssertTrue(seen.insert(document.revision).inserted)
        document.setCrop(CGRect(x: 0, y: 0, width: 200, height: 200))
        XCTAssertTrue(seen.insert(document.revision).inserted)
        document.undo()
        XCTAssertTrue(seen.insert(document.revision).inserted)
        var other = copy
        other.objects.removeLast()
        XCTAssertTrue(seen.insert(other.revision).inserted, "two copies never share a number for different states")
    }

    func testACropIsCutOnce() throws {
        var document = try document()
        XCTAssertTrue(document.croppedImage === document.baseImage)
        document.setCrop(CGRect(x: 20, y: 10, width: 200, height: 100))
        XCTAssertTrue(document.croppedImage === document.croppedImage)
        XCTAssertEqual(document.croppedImage.width, 200)
        XCTAssertEqual(document.croppedImage.height, 100)
        document.setCrop(CGRect(x: 9_000, y: 9_000, width: 10, height: 10))
        XCTAssertTrue(document.croppedImage === document.baseImage, "a crop outside the picture is none")
    }

    /// Each object dragged in turn, with the screenshot alone and on a canvas.
    func testAStepOfADragLooksLikeTheWholePicture() throws {
        for expanded in [false, true] {
            var document = try document()
            if expanded {
                document.background.padding = 24
                document.background.kind = .solid
            }
            for index in document.objects.indices {
                let cache = AnnotationRenderCache()
                _ = cache.picture(of: document, scale: scale)
                let id = document.objects[index].id
                var moved = document
                for step in 1...3 {
                    moved.update(document.objects[index].offsetBy(dx: CGFloat(step) * 7, dy: CGFloat(step) * 4))
                    let live = cache.picture(of: moved, scale: scale, moving: [id])
                    XCTAssertLessThan(try difference(live, moved.render(scale: scale)), 0.002,
                                      "\(document.objects[index].kind) step \(step), expanded \(expanded)")
                }
                // The drag ended: the exact picture, not the last step.
                XCTAssertEqual(try difference(cache.picture(of: moved, scale: scale), moved.render(scale: scale)), 0)
            }
        }
    }

    func testARedactionBeingDrawnLiesOnTheFinishedPicture() throws {
        let document = try document()
        let cache = AnnotationRenderCache()
        let before = cache.picture(of: document, scale: scale)
        for kind in [AnnotationKind.blur, .pixelate] {
            let draft = object(kind, CGRect(x: 30, y: 20, width: 100, height: 60))
            let live = cache.picture(of: document, scale: scale, draft: draft)
            XCTAssertLessThan(try difference(live, document.render(scale: scale, draft: draft)), 0.02, "\(kind)")
        }
        XCTAssertEqual(try difference(cache.picture(of: document, scale: scale), before), 0, "a draft leaves nothing behind")
    }

    /// Two spotlights dim as one, so they can't be drawn apart: the whole
    /// picture is drawn instead, and stays right.
    func testWhatCannotBeDrawnApartIsDrawnWhole() throws {
        var document = try document()
        document.objects += [object(.spotlight, CGRect(x: 10, y: 10, width: 80, height: 60)),
                             object(.spotlight, CGRect(x: 120, y: 60, width: 80, height: 60))]
        let cache = AnnotationRenderCache()
        let last = try XCTUnwrap(document.objects.last)
        document.update(last.offsetBy(dx: 5, dy: 5))
        let live = cache.picture(of: document, scale: scale, moving: [last.id])
        XCTAssertEqual(try difference(live, document.render(scale: scale)), 0)
    }

    /// The blur behind an expanded canvas is made again for another picture or
    /// other redactions, and never kept for a canvas that has none.
    func testTheBlurredBackdropFollowsThePicture() throws {
        var document = try document()
        document.background.padding = 24
        document.background.kind = .blurred
        let cache = AnnotationRenderCache()
        XCTAssertEqual(try difference(cache.picture(of: document, scale: scale), document.render(scale: scale)), 0)
        document.background.padding += 12
        XCTAssertEqual(try difference(cache.picture(of: document, scale: scale), document.render(scale: scale)), 0)
        document.add(object(.redact, CGRect(x: 0, y: 0, width: 120, height: 80)))
        XCTAssertEqual(try difference(cache.picture(of: document, scale: scale), document.render(scale: scale)), 0)

        let store = AnnotationBackdropStore()
        let image = document.croppedImage
        var made = 0
        for _ in 0..<3 { _ = store.blurred(image, scale: 2, masks: []) { made += 1; return image } }
        XCTAssertEqual(made, 1)
        _ = store.blurred(image, scale: 2, masks: [CGRect(x: 0, y: 0, width: 4, height: 4)]) { made += 1; return image }
        XCTAssertEqual(made, 2)
    }

    /// 9.2 (re-review 01-10): Copy Object drew a canvas as large as the
    /// screenshot and cut the object out of it.
    func testAnObjectIsDrawnAloneAsItLooksOnTheWholeCanvas() throws {
        let document = try document()
        for picked in [[0], [1], [2, 3], [4], [0, 1, 2, 3, 4]] {
            let chosen = picked.map { document.objects[$0] }
            let alone = try XCTUnwrap(document.renderObjectsImage(ids: Set(chosen.map(\.id)), scale: scale))
            let whole = try XCTUnwrap(document.renderFlat(objects: chosen, scale: scale, drawsBase: false))
            let bounds = chosen.map(\.visualBounds).reduce(CGRect.null) { $0.union($1) }
            let part = CGRect(x: bounds.minX * scale, y: bounds.minY * scale, width: bounds.width * scale, height: bounds.height * scale)
                .integral.intersection(CGRect(x: 0, y: 0, width: whole.width, height: whole.height))
            XCTAssertEqual(CGSize(width: alone.width, height: alone.height), part.size)
            XCTAssertLessThan(try difference(alone, whole.cropping(to: part)), 0.01, "objects \(picked)")
        }
        XCTAssertNil(document.renderObjectsImage(ids: [], scale: scale))
    }

    // MARK: 9.2, the steps of Undo

    func testOneDragOfASliderIsOneStep() throws {
        var document = AnnotationDocument(baseImage: try base())
        var arrow = object(.arrow, CGRect(x: 20, y: 20, width: 60, height: 40))
        document.add(arrow)
        for thickness in 1...80 {
            document.beginChange(joining: "slider")
            arrow.style.thickness = CGFloat(thickness)
            document.update(arrow)
        }
        document.undo()
        XCTAssertEqual(document.objects.first?.style.thickness, object(.arrow, .zero).style.thickness)
        document.undo()
        XCTAssertTrue(document.objects.isEmpty, "what came before the drag can still be undone")
        document.redo(); document.redo()
        XCTAssertEqual(document.objects.first?.style.thickness, 80)
    }

    func testAnotherChangeEndsTheStep() throws {
        var document = AnnotationDocument(baseImage: try base())
        var text = object(.text, CGRect(x: 20, y: 20, width: 100, height: 30))
        document.add(text)
        func type(_ letters: String) {
            for letter in letters {
                document.beginChange(joining: "text")
                text.text.append(letter)
                document.update(text)
            }
        }
        text.text = ""
        type("one")
        document.add(object(.rectangle, CGRect(x: 5, y: 5, width: 9, height: 9)))
        type(" two")
        document.endJoining()
        type(" three")
        XCTAssertEqual(document.objects.first?.text, "one two three")
        document.undo()
        XCTAssertEqual(document.objects.first?.text, "one two")
        document.undo()
        XCTAssertEqual(document.objects.first?.text, "one")
        XCTAssertEqual(document.objects.count, 2)
        // A step that was undone is not added to.
        text = try XCTUnwrap(document.objects.first)
        type("!")
        document.undo()
        XCTAssertEqual(document.objects.first?.text, "one")
    }

    func testTheStepsOfUndoKeepSoMuchOfThePictures() throws {
        // 12 MB each: 21 of them are what the steps may keep.
        var document = AnnotationDocument(baseImage: try base(2_000, 1_572))
        let bytes = document.baseImage.bytesPerRow * document.baseImage.height
        for _ in 0..<40 { XCTAssertTrue(document.replaceBaseImage(try base(2_000, 1_572))) }
        var steps = 0
        while document.canUndo { document.undo(); steps += 1 }
        XCTAssertLessThanOrEqual(steps * bytes, AnnotationDocument.undoBytes + bytes)
        XCTAssertGreaterThan(steps, 10)
        // Steps that share one picture cost nothing.
        var drawn = AnnotationDocument(baseImage: try base(2_000, 1_572))
        for x in 0..<40 { drawn.add(object(.arrow, CGRect(x: x, y: 0, width: 9, height: 9))) }
        steps = 0
        while drawn.canUndo { drawn.undo(); steps += 1 }
        XCTAssertEqual(steps, 40)
    }

    /// 9.2: what is worked out from the cropped picture is kept by that object.
    func testTheCroppedPictureIsOneObjectWhileTheCropStands() throws {
        var document = AnnotationDocument(baseImage: try base())
        document.setCrop(CGRect(x: 10, y: 10, width: 200, height: 100))
        let cropped = document.croppedImage
        document.add(object(.arrow, CGRect(x: 1, y: 1, width: 9, height: 9)))
        document.undo()
        XCTAssertTrue(document.croppedImage === cropped)
        document.undo()
        XCTAssertFalse(document.croppedImage === cropped)
        XCTAssertEqual(document.croppedImage.width, 480)
    }

    func testAPlainCaptureIsDrawnAsItsFlatPicture() throws {
        var document = try document()
        document.background = AnnotationBackground()
        XCTAssertFalse(document.background.isExpanded)
        XCTAssertEqual(try difference(document.render(scale: scale), document.renderFlat(objects: document.objects, scale: scale)), 0)
    }

    /// 9.2: while a slider of the background moves, the canvas is drawn as
    /// large as it is shown, on one picture of the screenshot.
    func testABackgroundSliderDrawsTheCanvasAsLargeAsItIsShown() throws {
        let cache = AnnotationRenderCache()
        var document = try document()
        document.background.padding = 40
        document.background.shadow = 0.6
        document.background.cornerRadius = 12
        let canvas = document.backgroundLayout(scale: scale).canvasSize
        let whole = try XCTUnwrap(document.render(scale: scale))
        let step = cache.picture(of: document, scale: scale, backgroundWithin: canvas)
        XCTAssertLessThan(try difference(step, whole), 0.01)
        document.background.padding = 48
        let small = try XCTUnwrap(cache.picture(of: document, scale: scale, backgroundWithin: CGSize(width: canvas.width / 2, height: canvas.height / 2)))
        XCTAssertLessThan(small.width, whole.width * 2 / 3)
        let exact = try XCTUnwrap(cache.picture(of: document, scale: scale))
        XCTAssertEqual(CGFloat(exact.width), document.backgroundLayout(scale: scale).canvasSize.width)
        XCTAssertEqual(try difference(exact, document.render(scale: scale)), 0)
    }

    func testTheSwatchIsMadeOnceForAPicture() throws {
        let cache = AnnotationRenderCache(), image = try base()
        let swatch = try XCTUnwrap(cache.thumbnail(of: image))
        XCTAssertEqual(max(swatch.width, swatch.height), 96)
        XCTAssertTrue(cache.thumbnail(of: image) === swatch)
        XCTAssertFalse(cache.thumbnail(of: try base()) === swatch)
    }
}
