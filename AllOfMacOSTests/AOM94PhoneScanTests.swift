import AppKit
import PDFKit
import XCTest
@testable import AllOfMacOS

/// 9.4 (Scan with iPhone): what the phone sends arrives in the captures. The
/// phone itself can only be tried by hand.
@MainActor
final class AOM94PhoneScanTests: XCTestCase {
    private func pasteboard() -> NSPasteboard {
        let pasteboard = NSPasteboard(name: .init("aom-scan-\(UUID().uuidString)"))
        addTeardownBlock { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        return pasteboard
    }

    private func pdf(_ sizes: [CGSize]) throws -> Data {
        let data = NSMutableData()
        let context = try XCTUnwrap(CGDataConsumer(data: data).flatMap { CGContext(consumer: $0, mediaBox: nil, nil) })
        for size in sizes {
            var box = CGRect(origin: .zero, size: size)
            context.beginPage(mediaBox: &box)
            context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: size.height / 2, width: size.width, height: size.height / 2))
            context.endPage()
        }
        context.closePDF()
        return data as Data
    }

    func testEveryScannedPageBecomesAPicture() throws {
        let board = pasteboard()
        board.setData(try pdf([CGSize(width: 595, height: 842), CGSize(width: 842, height: 595)]), forType: .pdf)
        let images = PhoneScanModel.images(from: board)
        XCTAssertEqual(images.count, 2)
        XCTAssertEqual(images[0].height, PhoneScanModel.longestSide)
        XCTAssertEqual(images[1].width, PhoneScanModel.longestSide)
        // The top half is red: it is the right way up.
        let color = NSBitmapImageRep(cgImage: images[0]).colorAt(x: 10, y: 10)
        XCTAssertGreaterThan(color?.redComponent ?? 0, 0.8)
        XCTAssertLessThan(color?.greenComponent ?? 1, 0.3)
    }

    func testAPhotoComesAsItIs() throws {
        let board = pasteboard()
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 30, bitsPerSample: 8, samplesPerPixel: 4,
                                                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        board.setData(try XCTUnwrap(bitmap.representation(using: .png, properties: [:])), forType: .png)
        XCTAssertEqual(PhoneScanModel.images(from: board).map { [$0.width, $0.height] }, [[40, 30]])
        XCTAssertEqual(PhoneScanModel.images(from: pasteboard()).count, 0)
    }

    func testTheButtonTakesPicturesAndOffersTheDevices() {
        var taken = 0
        let button = PhoneScanButton.Face()
        button.take = { _ in taken += 1; return true }
        XCTAssertTrue(button.validRequestor(forSendType: nil, returnType: .pdf) as? NSObject === button)
        XCTAssertTrue(button.validRequestor(forSendType: nil, returnType: .tiff) as? NSObject === button)
        XCTAssertNil(button.validRequestor(forSendType: nil, returnType: .string))
        XCTAssertTrue(button.readSelection(from: pasteboard()))
        XCTAssertEqual(taken, 1)
        XCTAssertTrue(button.devices().items.contains { $0.identifier == NSMenuItem.importFromDeviceIdentifier })
    }
}
