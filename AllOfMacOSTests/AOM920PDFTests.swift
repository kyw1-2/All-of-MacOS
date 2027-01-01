import XCTest
import PDFKit
@testable import AOMCore

final class AOM920PDFTests: XCTestCase {
    func testOversizedAndUnrepresentablePDFBoxesAreRefused() {
        for side: CGFloat in [4_000_000_000, .greatestFiniteMagnitude, .infinity, .nan] {
            XCTAssertNil(PDFTools.rasterSize(CGSize(width: side, height: side), scale: 2))
        }
        XCTAssertEqual(PDFTools.rasterSize(CGSize(width: 5000, height: 5000), scale: 2)?.0, 10000)
        XCTAssertNil(PDFTools.rasterSize(CGSize(width: 5001, height: 5000), scale: 2))
    }

    func testTruncatedPDFIsRefused() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("%PDF-1.7\n1 0 obj\n<< /Length 99999999999999999999 >>\nstream\n".utf8).write(to: url)
        XCTAssertThrowsError(try PDFTools.open(url))
    }
}

extension AOM920PDFTests {
    func testSplitAndMergeDoNotReplaceALateArrival() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let slot = AOMFileSlot(url)
        let document = PDFDocument()
        document.insert(PDFPage(), at: 0)
        let existing = Data([4, 2])
        try existing.write(to: url)
        XCTAssertThrowsError(try PDFTools.writeNew(document, to: url))
        XCTAssertThrowsError(try PDFTools.write(document, over: slot))
        XCTAssertEqual(try Data(contentsOf: url), existing)
    }
}
