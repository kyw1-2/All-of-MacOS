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
        document.add(AnnotationObject(kind: .arrow, rect: CGRect(x: 0, y: 0, width: 20, height: 20)))
        saves.wroteProject(AnnotationSavedState(document))
        XCTAssertFalse(saves.loses(AnnotationSavedState(document)), "closing doesn't ask about what the project has")
        XCTAssertNotEqual(saves.picture, AnnotationSavedState(document), "Done still writes the picture")
        XCTAssertNil(saves.file(showing: AnnotationSavedState(document), opened: nil))
        document.add(AnnotationObject(kind: .arrow, rect: CGRect(x: 5, y: 5, width: 20, height: 20)))
        XCTAssertTrue(saves.loses(AnnotationSavedState(document)))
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
}
