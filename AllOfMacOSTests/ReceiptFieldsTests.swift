import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

final class ReceiptFieldsTests: XCTestCase {
    private func read(_ texts: [String], page: Int = 0) -> ReceiptRow {
        ReceiptFields.read(texts.map { ReceiptLine($0) }, page: page)
    }

    func testKoreanPaymentAndOriginalBox() {
        let box = CGRect(x: 0.4, y: 0.2, width: 0.5, height: 0.08)
        var lines = ["서울식당", "2026.12.28", "공급가 10,000원", "세액 1,000원", "소계 10,000원",
                     "카드번호 1234 **** **** 6789", "거스름돈 39,000원", "잔액 75,000원", "승인금액"].map { ReceiptLine($0) }
        lines.append(ReceiptLine("11,000원", box: box))
        let row = ReceiptFields.read(lines, page: 2)
        XCTAssertTrue(row.isReady)
        XCTAssertEqual(row.values, [.merchant:"서울식당", .date:"2026-12-28", .amount:"11000", .currency:"KRW"])
        XCTAssertEqual(row.candidates[.amount]?.first?.line.box, box)
    }

    func testDollarsDatesAndConflictingTotals() {
        let row = read(["Example", "02/03/2026", "Subtotal $40", "Tax $4", "Total $44.00", "TOTAL $45.00"])
        XCTAssertFalse(row.isReady)
        XCTAssertEqual(row.doubts, [.amount, .date, .currency])
        XCTAssertEqual(row.candidates[.amount]?.map(\.value), ["44","45"])
        XCTAssertNil(ReceiptFields.problem(.date, "2024-02-29"))
        XCTAssertNotNil(ReceiptFields.problem(.date, "2026-02-29"))
        for text in ["1,23", "=2+2", "4e3", "1.2.3", "1234 5678 9012 3456"] {
            XCTAssertNotNil(ReceiptFields.problem(.amount, text))
        }
        XCTAssertNil(read(["Example", "Subtotal 80", "Tax 10", "Balance USD 990"]).values[.amount])
    }

    func testRefundSeveralAndUnreadable() {
        let refund = read(["Merchant: Store", "2026-10-24", "Refund USD 23.25"])
        XCTAssertTrue(refund.notes.contains(.refund))
        XCTAssertFalse(refund.isReady)
        let confirmed = ReceiptFields.setting(.amount, to: "-23.25", in: refund)
        XCTAssertTrue(confirmed.isReady)
        XCTAssertEqual(ReceiptFields.table([confirmed], header: false).rows.first?[2], "-23.25")
        let many = read(["Shop", "2026-12-01", "Total USD 4", "Shop", "2026-12-01", "Total USD 4"])
        XCTAssertTrue(many.notes.contains(.several))
        XCTAssertFalse(many.isReady)
        XCTAssertTrue(read([]).notes.contains(.unreadable))
        XCTAssertTrue(read(["Shop", "2026-12-01", "Total USD 4", "Cash 2", "Credit 2"]).doubts.contains(.amount))
    }

    func testSafeCellsAndPageOrdering() {
        let row = read(["Market", "2026-12-28", "Total USD 12.50"], page: 1)
        XCTAssertTrue(row.isReady)
        for prefix in ["=", "+", "-", "@", "＝", "＋", "－", "＠"] {
            let unsafe = ReceiptFields.setting(.merchant, to: " \t\(prefix)1\n2", in: row)
            let cells = ReceiptFields.table([unsafe], header: false)
            XCTAssertEqual(cells.rows.first?[1], "'\(prefix)1 2")
            XCTAssertEqual(cells.tsv.filter { $0 == "\t" }.count, 3)
            XCTAssertFalse(cells.tsv.contains("\n"))
        }
        let other = read(["A, \"B\"", "2026-12-28", "Total USD 15"], page: 0)
        let result = ReceiptFields.table([row, other, read([])], header: true)
        XCTAssertEqual(result.rows.count, 3)
        XCTAssertEqual(result.rows[1][1], "A, \"B\"")
        XCTAssertTrue(result.csv.contains("\"A, \"\"B\"\"\""))
    }

    @MainActor func testReviewDoesNotTouchRealClipboard() async {
        let row = read(["Example", "2026-12-01", "Total $10"])
        let model = ReceiptReviewModel(pages: [], rows: [row])
        var written = ""
        model.write = { written = $0; return true }
        XCTAssertFalse(model.copy(header: false))
        model.set(.currency, of: row.id, to: "USD")
        XCTAssertTrue(model.copy(header: false))
        XCTAssertEqual(written, "2026-12-01\tExample\t10\tUSD")
        model.leaveOut(row.id, true)
        XCTAssertTrue(model.csv(header: true).isEmpty)
    }

    func testDoNotGuessBetweenNamesOrReadDistantNumbers() {
        let row = read(["Market", "Bakery", "2026-01-02", "Total USD (10.00)"])
        XCTAssertTrue(row.doubts.contains(.merchant))
        XCTAssertTrue(row.doubts.contains(.amount))
        let lines = [ReceiptLine("Total", box: CGRect(x: 0, y: 0.9, width: 0.3, height: 0.05)),
                     ReceiptLine("7500", box: CGRect(x: 0, y: 0.1, width: 0.3, height: 0.05))]
        XCTAssertNil(ReceiptFields.read(lines, page: 0).values[.amount])
    }

    @MainActor func testStopDiscardsLateOCR() async throws {
        let space = CGColorSpaceCreateDeviceGray()
        let context = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8,
                                              bytesPerRow: 2, space: space, bitmapInfo: 0))
        let image = try XCTUnwrap(context.makeImage())
        let model = ReceiptReviewModel(pages: [image, image])
        var calls = 0
        model.recognize = { [weak model] _ in
            calls += 1
            model?.stop()
            return [ReceiptLine("Too late")]
        }
        model.start()
        for _ in 0..<100 where model.reading != nil { await Task.yield() }
        XCTAssertEqual(calls, 1)
        XCTAssertNil(model.reading)
        XCTAssertTrue(model.rows.isEmpty)
    }
}
