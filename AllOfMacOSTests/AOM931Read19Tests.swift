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
}
