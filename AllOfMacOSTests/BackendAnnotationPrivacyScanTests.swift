import AOMCore
import CoreGraphics
@testable import AllOfMacOS
import XCTest

final class BackendAnnotationPrivacyScanTests: XCTestCase {
    private func blank() throws -> AnnotationDocument {
        let context = try XCTUnwrap(CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue))
        return AnnotationDocument(baseImage: try XCTUnwrap(context.makeImage()))
    }

    @MainActor
    func testPrivacyScanNeverCommitsAfterACoverWasRemovedOrMoved() throws {
        var document = try blank()
        let cover = AnnotationObject(kind: .redact, rect: CGRect(x: 0, y: 0, width: 8, height: 8), style: AnnotationStyle())
        document.objects = [cover]
        let scan = AnnotationPrivacyScan(document, scale: 1)
        XCTAssertTrue(scan.isCurrent(document, scale: 1))
        document.objects = []
        XCTAssertFalse(scan.isCurrent(document, scale: 1))
        document.objects = [cover]
        XCTAssertFalse(scan.isCurrent(document, scale: 1), "undo or restoring old layers is still a new reviewed revision")
        document.objects[0].rect = CGRect(x: 8, y: 0, width: 8, height: 8)
        XCTAssertFalse(scan.isCurrent(document, scale: 1))
    }

    @MainActor
    func testScanSnapshotContainsOnlySecureCoversAndOriginalRevision() throws {
        var document = try blank()
        let rect = CGRect(x: 1, y: 2, width: 4, height: 5)
        let weak = AnnotationObject(kind: .blur, rect: rect, style: AnnotationStyle())
        let strong = AnnotationObject(kind: .secureBlur, rect: rect, style: AnnotationStyle())
        let shape = AnnotationObject(kind: .filledRectangle, rect: rect, style: AnnotationStyle())
        document.objects = [weak, strong, shape]
        let scan = AnnotationPrivacyScan(document, scale: 1)
        XCTAssertEqual(scan.readableLayers, [strong, shape])
        XCTAssertFalse(scan.isCurrent(document, scale: 2))
        document.objects.removeLast()
        XCTAssertEqual(scan.readableLayers, [strong, shape])
        XCTAssertFalse(scan.isCurrent(document, scale: 1))
    }
}
