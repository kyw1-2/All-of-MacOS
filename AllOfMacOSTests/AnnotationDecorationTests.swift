import AOMCore
import CoreGraphics
import XCTest

/// Public rendering contracts, using only opaque synthetic colours and rectangles.
final class AnnotationDecorationTests: XCTestCase {
    private let size = CGSize(width: 160, height: 96)
    private let red = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
    private let blue = CGColor(red: 0, green: 0, blue: 1, alpha: 1)

    private func document(_ color: CGColor, patch: CGRect? = nil) throws -> AnnotationDocument {
        let context = try XCTUnwrap(CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                                             bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let bounds = CGRect(origin: .zero, size: size)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(bounds)
        let region = patch ?? bounds
        context.setFillColor(color)
        context.fill(CGRect(x: region.minX, y: size.height - region.maxY,
                            width: region.width, height: region.height))
        var result = AnnotationDocument(baseImage: try XCTUnwrap(context.makeImage()))
        result.background.kind = .blurred
        result.background.padding = 18
        result.background.inset = 5
        result.background.autoBalance = true
        result.background.shadow = 0
        result.background.cornerRadius = 0
        return result
    }

    private func pixels(_ doc: AnnotationDocument, scale: CGFloat = 1,
                        draft: AnnotationObject? = nil) throws -> AnnotationSecureRedaction.Buffer {
        let image = try XCTUnwrap(doc.render(scale: scale, draft: draft))
        return try XCTUnwrap(AnnotationSecureRedaction.rgba(image))
    }

    func testBlackOutHidesSourceFromBlurAndInsetAtBothScales() throws {
        for scale: CGFloat in [1, 2] {
            var a = try document(red), b = try document(blue)
            let mask = AnnotationObject(kind: .redact,
                rect: CGRect(x: 0, y: 0, width: size.width / scale, height: size.height / scale))
            a.add(mask)
            b.add(mask)
            let left = try pixels(a, scale: scale), right = try pixels(b, scale: scale)
            XCTAssertEqual(left.width, Int(size.width + 46 * scale))
            XCTAssertEqual(left.height, Int(size.height + 46 * scale))
            XCTAssertTrue(left.pixels == right.pixels, "The entire flattened export must match")
            let center = ((left.height / 2) * left.width + left.width / 2) * 4
            XCTAssertEqual(Array(left.pixels[center..<(center + 4)]), [0, 0, 0, 255])
        }
    }

    func testCroppedRetinaDraftAndCommittedBlackOutUseSamePixelGeometry() throws {
        let patch = CGRect(x: 12, y: 8, width: 72, height: 28)
        var a = try document(red, patch: patch), b = try document(CGColor(gray: 1, alpha: 1), patch: patch)
        let crop = CGRect(x: 12, y: 8, width: 136, height: 80)
        a.setCrop(crop)
        b.setCrop(crop)
        let mask = AnnotationObject(kind: .redact, rect: CGRect(x: -0.25, y: -0.5, width: 36.5, height: 14.75))
        let draft = try pixels(a, scale: 2, draft: mask)
        a.add(mask)
        b.add(mask)
        XCTAssertEqual(a.backgroundLayout(scale: 2), b.backgroundLayout(scale: 2))
        let committed = try pixels(a, scale: 2), reference = try pixels(b, scale: 2)
        XCTAssertTrue(draft.pixels == committed.pixels)
        XCTAssertTrue(committed.pixels == reference.pixels)
        XCTAssertEqual(committed.width, Int(a.canvasSize(scale: 2).width * 2))
        XCTAssertEqual(committed.height, Int(a.canvasSize(scale: 2).height * 2))
    }

    func testSecureBlurColourIsConfinedToForeground() throws {
        var a = try document(red), b = try document(blue)
        let mask = AnnotationObject(kind: .secureBlur, rect: CGRect(origin: .zero, size: size))
        a.add(mask)
        b.add(mask)
        let left = try pixels(a), right = try pixels(b)
        let layout = a.backgroundLayout(scale: 1)
        XCTAssertEqual(left.width, right.width)
        XCTAssertEqual(left.height, right.height)
        guard left.width == right.width, left.height == right.height else { return }
        for y in 0..<left.height {
            for x in 0..<left.width where !layout.imageRect.contains(CGPoint(x: x, y: y)) {
                let i = (left.width * y + x) * 4
                guard left.pixels[i..<(i + 4)] == right.pixels[i..<(i + 4)] else {
                    return XCTFail("A protected colour reached a decorative pixel")
                }
            }
        }
    }

    func testLargeMaskSetUsesOpaqueSolidInsteadOfUnprotectedBlur() throws {
        var a = try document(red), b = try document(blue)
        let layers = (0..<33).map { _ in
            AnnotationObject(kind: .redact, rect: CGRect(x: 8, y: 8, width: 32, height: 16))
        }
        a.addObjects(layers)
        b.addObjects(layers)
        let left = try pixels(a), right = try pixels(b)
        let corner = Array(left.pixels.prefix(4))
        XCTAssertEqual(corner, Array(right.pixels.prefix(4)))
        XCTAssertEqual(corner[3], 255)
        XCTAssertLessThanOrEqual(abs(Int(corner[0]) - Int(corner[1])), 1)
        XCTAssertLessThanOrEqual(abs(Int(corner[1]) - Int(corner[2])), 1)
    }

    func testOrdinaryBlurStillUsesImageAndExplicitFillStillWins() throws {
        var a = try document(red), b = try document(blue)
        let redEdge = try pixels(a).pixels.prefix(4)
        let blueEdge = try pixels(b).pixels.prefix(4)
        XCTAssertNotEqual(redEdge, blueEdge)
        let small = AnnotationObject(kind: .redact, rect: CGRect(x: 64, y: 36, width: 32, height: 24))
        a.add(small)
        b.add(small)
        XCTAssertNotEqual(try pixels(a).pixels.prefix(4), try pixels(b).pixels.prefix(4),
                          "Uncovered colours should still inform the blur")
        let mask = AnnotationObject(kind: .redact, rect: CGRect(origin: .zero, size: size))
        a.add(mask)
        b.add(mask)
        a.background.kind = .solid
        b.background.kind = .solid
        a.background.color = .red
        b.background.color = .blue
        XCTAssertNotEqual(try pixels(a).pixels.prefix(4), try pixels(b).pixels.prefix(4))
    }
}
