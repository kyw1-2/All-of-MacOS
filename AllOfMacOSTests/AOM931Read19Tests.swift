import AppKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1, reader 19: the annotation editor, its document and the recording
/// studio's pictures. Drawn pictures only; no window, no screen, no history.
@MainActor
final class AOM931Read19Tests: XCTestCase {
    private func picture(_ width: Int = 60, _ height: Int = 40, _ color: CGColor = CGColor(red: 1, green: 1, blue: 1, alpha: 1)) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue))
        context.setFillColor(color)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }

    // MARK: What is kept in memory

    func testAClosedEditorsSessionHoldsNothing() {
        final class Editor { var session: AnnotationEditorSession? }
        weak var gone: Editor?
        let session = AnnotationEditorSession()
        do {
            // As the view does: it holds the session, and the session asks it.
            let editor = Editor()
            editor.session = session
            session.isDirty = { editor.session != nil }
            session.isBusy = { editor.session != nil }
            session.commit = { editor.session != nil }
            session.close = { editor.session = nil }
            gone = editor
        }
        XCTAssertNotNil(gone)
        XCTAssertTrue(session.isDirty())
        session.letGo()
        XCTAssertNil(gone)
        XCTAssertFalse(session.isDirty())
        XCTAssertFalse(session.isBusy())
    }

    func testTheScaleComesFromTheRecordNotThePicture() throws {
        let retina = CaptureHistoryEntry(image: try picture(120, 80), kind: .area, capturedAt: Date(timeIntervalSince1970: 1_780_000_000),
                                         windowTitle: nil, fileURL: nil, scale: 2)
        XCTAssertEqual(AnnotationEditorView.scale(of: retina), 2)
        XCTAssertEqual(retina.pointSize, CGSize(width: 60, height: 40))
        let odd = CaptureHistoryEntry(image: try picture(150, 80), kind: .area, capturedAt: Date(timeIntervalSince1970: 1_780_000_000),
                                      windowTitle: nil, fileURL: nil, pointSize: CGSize(width: 100, height: 53), scale: 2)
        XCTAssertEqual(AnnotationEditorView.scale(of: odd), 1.5)
    }

    // MARK: What was saved, and where

    func testAPictureIsOnlyTakenForAFileThatShowsIt() throws {
        var document = AnnotationDocument(baseImage: try picture())
        let original = URL(fileURLWithPath: "/tmp/original.png"), edited = URL(fileURLWithPath: "/tmp/edited.png")
        var saves = AnnotationSaves(opened: AnnotationSavedState(document))
        func now() -> AnnotationSavedState { AnnotationSavedState(document) }
        XCTAssertFalse(saves.loses(now()))
        XCTAssertEqual(saves.file(showing: now(), opened: original), original)
        // Something is covered: the original must not pass for it.
        document.add(AnnotationObject(kind: .redact, rect: CGRect(x: 0, y: 0, width: 20, height: 20)))
        XCTAssertTrue(saves.loses(now()))
        XCTAssertNil(saves.file(showing: now(), opened: original))
        saves.wrotePicture(now(), to: edited)
        XCTAssertFalse(saves.loses(now()))
        XCTAssertEqual(saves.file(showing: now(), opened: original), edited)
        document.undo()
        XCTAssertNil(saves.file(showing: now(), opened: original), "the file on record shows the covered one")
    }

    func testASavedProjectHasItsChanges() throws {
        var document = AnnotationDocument(baseImage: try picture())
        var saves = AnnotationSaves(opened: AnnotationSavedState(document))
        func now() -> AnnotationSavedState { AnnotationSavedState(document) }
        document.add(AnnotationObject(kind: .arrow, rect: CGRect(x: 0, y: 0, width: 20, height: 20)))
        saves.wroteProject(now())
        XCTAssertFalse(saves.loses(now()), "closing doesn't ask about what the project has")
        XCTAssertNotEqual(saves.picture, now(), "Done still writes the picture")
        XCTAssertNil(saves.file(showing: now(), opened: nil))
        // A picture has no layers: the project is behind, whatever was exported.
        document.add(AnnotationObject(kind: .arrow, rect: CGRect(x: 5, y: 5, width: 20, height: 20)))
        saves.wrotePicture(now(), to: nil)
        XCTAssertTrue(saves.loses(now()))
        saves.wroteProject(now())
        XCTAssertFalse(saves.loses(now()))
    }

    func testAnOpenedProjectIsAskedAboutUntilItIsWritten() throws {
        var document = AnnotationDocument(baseImage: try picture())
        var saves = AnnotationSaves(opened: AnnotationSavedState(document), isProject: true)
        XCTAssertFalse(saves.loses(AnnotationSavedState(document)))
        document.add(AnnotationObject(kind: .ellipse, rect: CGRect(x: 0, y: 0, width: 20, height: 20)))
        saves.wrotePicture(AnnotationSavedState(document), to: nil)
        XCTAssertTrue(saves.loses(AnnotationSavedState(document)))
        saves.wroteProject(AnnotationSavedState(document))
        XCTAssertFalse(saves.loses(AnnotationSavedState(document)))
    }

    // MARK: Drawing

    func testAClickDrawsNothing() {
        func object(_ kind: AnnotationKind, _ points: [CGPoint]) -> AnnotationObject {
            AnnotationObject(kind: kind, rect: AnnotationEraser.boundingRect(of: points), points: points)
        }
        let here = CGPoint(x: 10, y: 10), down = CGPoint(x: 10, y: 30)
        for kind in [AnnotationKind.arrow, .line] {
            XCTAssertFalse(AnnotationEditorView.isDrawn(object(kind, [here, here])))
            XCTAssertTrue(AnnotationEditorView.isDrawn(object(kind, [here, down])), "straight down has no width")
        }
        for kind in [AnnotationKind.draw, .drawHighlight] {
            XCTAssertFalse(AnnotationEditorView.isDrawn(object(kind, [here])))
            XCTAssertTrue(AnnotationEditorView.isDrawn(object(kind, [here, down])))
        }
        XCTAssertFalse(AnnotationEditorView.isDrawn(AnnotationObject(kind: .rectangle, rect: CGRect(origin: here, size: .zero))))
        XCTAssertTrue(AnnotationEditorView.isDrawn(AnnotationObject(kind: .rectangle, rect: CGRect(x: 0, y: 0, width: 2, height: 9))))
    }

    func testZoomGoesOnFromWhatIsOnShow() {
        XCTAssertEqual(AnnotationEditorView.zoomStep(from: 0.4, closer: true), 0.5)
        XCTAssertEqual(AnnotationEditorView.zoomStep(from: 0.4, closer: false), 0.25)
        XCTAssertEqual(AnnotationEditorView.zoomStep(from: 1, closer: true), 1.25)
        XCTAssertEqual(AnnotationEditorView.zoomStep(from: 1, closer: false), 0.75)
        XCTAssertEqual(AnnotationEditorView.zoomStep(from: 0.12, closer: false), 0.12, "never the other way")
        XCTAssertEqual(AnnotationEditorView.zoomStep(from: 6, closer: true), 6)
    }

    // MARK: Cropping in a ratio

    func testACropKeepsItsRatioWhereverItIsTaken() {
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 100), original = CGRect(x: 40, y: 20, width: 80, height: 40)
        for handle in SelectionHandle.allCases {
            for size in [CGSize(width: 30, height: 60), CGSize(width: 90, height: 10), CGSize(width: 900, height: 900)] {
                let fixed = handle.across(original)
                let rect = AnnotationCropPreset.rect(ratio: 2, covering: size, from: fixed,
                                                     toward: CGPoint(x: handle.xDirection, y: handle.yDirection), in: bounds)
                XCTAssertEqual(rect.width, rect.height * 2, accuracy: 0.001, "\(handle) \(size)")
                XCTAssertTrue(bounds.insetBy(dx: -0.001, dy: -0.001).contains(rect), "\(handle) \(size)")
                XCTAssertEqual(handle.across(rect).x, fixed.x, accuracy: 0.001)
                XCTAssertEqual(handle.across(rect).y, fixed.y, accuracy: 0.001)
            }
        }
        XCTAssertEqual(AnnotationCropPreset.rect(ratio: 2, covering: CGSize(width: 30, height: 60), from: .zero, toward: CGPoint(x: 1, y: 1), in: bounds),
                       CGRect(x: 0, y: 0, width: 120, height: 60))
    }

    func testARatioHasItsName() {
        let picture = CGSize(width: 1_600, height: 1_000)
        XCTAssertEqual(AnnotationCropPreset.matching(0, imageSize: picture), .freeform)
        XCTAssertEqual(AnnotationCropPreset.matching(1.6, imageSize: picture), .original)
        XCTAssertEqual(AnnotationCropPreset.matching(1.6, imageSize: CGSize(width: 900, height: 1_000)), .freeform)
        XCTAssertEqual(AnnotationCropPreset.matching(1, imageSize: CGSize(width: 500, height: 500)), .square, "a fixed one wins over Original")
    }

    // MARK: What is drawn

    func testARectangleHasTheCornersThatWereSet() throws {
        func red(_ radius: CGFloat, at x: Int, _ y: Int) throws -> Bool {
            var box = AnnotationObject(kind: .rectangle, rect: CGRect(x: 4, y: 4, width: 40, height: 24))
            box.style.thickness = 2
            box.style.cornerRadius = radius
            var document = AnnotationDocument(baseImage: try picture())
            document.add(box)
            let pixels = try XCTUnwrap(AnnotationSecureRedaction.rgba(try XCTUnwrap(document.render(scale: 1)))), i = (y * pixels.width + x) * 4
            return pixels.pixels[i + 2] < 128
        }
        XCTAssertTrue(try red(0, at: 4, 4))
        XCTAssertFalse(try red(10, at: 4, 4), "rounded off")
        XCTAssertTrue(try red(10, at: 24, 4), "the side is there")
        XCTAssertFalse(try red(500, at: 4, 4), "more than there is room for is half the shorter side")
    }

    func testACounterGoesFromAnyStyleToAnyOther() {
        for style in CounterStyle.allCases {
            for number in [1, 4, 9, 26, 27, 100, 702] {
                XCTAssertEqual(style.value(of: style.format(number)), number, "\(style) \(number)")
            }
            XCTAssertNil(style.value(of: "Step?"))
        }
        // "I" is the ninth letter and the first Roman numeral.
        XCTAssertEqual(CounterStyle.upperAlpha.value(of: "I"), 9)
        XCTAssertEqual(CounterStyle.roman.value(of: "I"), 1)
        XCTAssertEqual(CounterStyle.numbers.value(of: "5000"), 5000)
    }

    // MARK: Secure Blur

    /// As it was before 9.3.1, a column at a time.
    private func blurredBefore(_ buffer: AnnotationSecureRedaction.Buffer, radius: Int) -> [UInt8] {
        let w = buffer.width, h = buffer.height, span = 2 * radius + 1
        func at(_ value: Int, _ count: Int) -> Int { min(max(value, 0), count - 1) }
        var across = buffer.pixels, out = buffer.pixels
        for y in 0..<h {
            for x in 0..<w {
                for c in 0..<3 {
                    let sum = (-radius...radius).reduce(0) { $0 + Int(buffer.pixels[(y * w + at(x + $1, w)) * 4 + c]) }
                    across[(y * w + x) * 4 + c] = UInt8(sum / span)
                }
            }
        }
        for x in 0..<w {
            for y in 0..<h {
                for c in 0..<3 {
                    let sum = (-radius...radius).reduce(0) { $0 + Int(across[(at(y + $1, h) * w + x) * 4 + c]) }
                    out[(y * w + x) * 4 + c] = UInt8(sum / span)
                }
            }
        }
        for i in stride(from: 3, to: out.count, by: 4) { out[i] = 255 }
        return out
    }

    func testTheBlurIsTheSameWhicheverWayItIsRead() {
        var number: UInt32 = 7
        for (width, height, radius) in [(23, 17, 1), (17, 23, 6), (9, 31, 12), (30, 1, 4), (1, 30, 4), (12, 12, 40)] {
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            for i in pixels.indices { number = number &* 1_664_525 &+ 1_013_904_223; pixels[i] = UInt8(number >> 24) }
            let before = AnnotationSecureRedaction.Buffer(width: width, height: height, pixels: pixels)
            var after = before
            AnnotationSecureRedaction.boxBlur(&after, radius: radius)
            XCTAssertEqual(after.pixels, blurredBefore(before, radius: radius), "\(width) × \(height), \(radius)")
        }
    }

    func testSecureBlurLeavesNoPixelAsItWas() throws {
        let source = try picture(64, 48, CGColor(red: 0.2, green: 0.5, blue: 0.7, alpha: 1))
        let seed = try XCTUnwrap(UUID(uuidString: "6F1B2C3D-0000-4000-8000-0123456789AB"))
        let output = try XCTUnwrap(AnnotationSecureRedaction.secureBlur(region: source, blockSize: 16, seed: seed))
        let before = try XCTUnwrap(AnnotationSecureRedaction.rgba(source)).pixels, after = try XCTUnwrap(AnnotationSecureRedaction.rgba(output)).pixels
        XCTAssertEqual(before.count, after.count)
        for i in stride(from: 0, to: before.count, by: 4) {
            XCTAssertFalse(before[i..<(i + 3)].elementsEqual(after[i..<(i + 3)]))
            XCTAssertEqual(after[i + 3], 255)
        }
    }

    // MARK: The recording studio

    private func file(_ image: CGImage, orientation: Int = 1, type: UTType = .png) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("AOM931-19-\(UUID().uuidString).\(type.preferredFilenameExtension ?? "png")")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testTheStudioLetsGoOfItsBackgrounds() throws {
        let path = try file(try picture(64, 64)).path
        AOMStudioRenderer.forgetPlates()
        let first = try XCTUnwrap(AOMStudioBackgroundImages.image(atPath: path))
        XCTAssertTrue(try XCTUnwrap(AOMStudioBackgroundImages.image(atPath: path)) === first)
        AOMStudioRenderer.forgetPlates()
        let again = try XCTUnwrap(AOMStudioBackgroundImages.image(atPath: path))
        XCTAssertFalse(again === first)
        XCTAssertEqual(again.extent, first.extent)
        AOMStudioRenderer.forgetPlates()
    }

    // MARK: Files and cards

    /// Red on the left half, blue on the right one, lying on its side.
    func testAPhotoIsOpenedTheRightWayUp() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 80, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 40, y: 0, width: 40, height: 40))
        let lying = try XCTUnwrap(context.makeImage())
        // 6: to be turned a quarter clockwise, so the left goes to the top.
        let turned = try XCTUnwrap(AnnotationImageFile.read(try file(lying, orientation: 6, type: .jpeg))).image
        XCTAssertEqual([turned.width, turned.height], [40, 80])
        let pixels = try XCTUnwrap(AnnotationSecureRedaction.rgba(turned)).pixels
        let top = (10 * 40 + 20) * 4, foot = (70 * 40 + 20) * 4
        XCTAssertGreaterThan(pixels[top], pixels[top + 2], "red at the top")
        XCTAssertGreaterThan(pixels[foot + 2], pixels[foot], "blue at the foot")
        let plain = try XCTUnwrap(AnnotationImageFile.read(try file(lying, type: .jpeg))).image
        XCTAssertEqual([plain.width, plain.height], [80, 40])
        let imported = try XCTUnwrap(CaptureCoordinator.decodeQuickAccessFile(try file(lying, orientation: 6, type: .jpeg))).0
        XCTAssertEqual([imported.width, imported.height], [40, 80])
    }

    func testClosedCapturesThatAreOnlyInMemoryHaveABudget() {
        XCTAssertEqual(CaptureCoordinator.closedToKeep([]), 0)
        XCTAssertEqual(CaptureCoordinator.closedToKeep(Array(repeating: 0, count: 25)), QuickAccessPolicy.maximumRestoreHistory)
        XCTAssertEqual(CaptureCoordinator.closedToKeep([30, 30, 30, 30], within: 64), 2)
        XCTAssertEqual(CaptureCoordinator.closedToKeep([30, 0, 200], within: 64), 2, "the last one stays whatever it takes, and so do those that cost nothing")
        XCTAssertEqual(CaptureCoordinator.closedToKeep([500, 0, 30, 0], within: 64), 3)
    }
}
