import Foundation
import XCTest
@testable import AOMCore

final class ReceiptPatternTests: XCTestCase {
    func testRepeatedLinesKeepTheirBoxesAndCurrencies() {
        let total = ReceiptLine("총 결제금액 31,200원", box: CGRect(x: 0.5, y: 0.3, width: 0.2, height: 0.06))
        let lines = [ReceiptLine("상호명: 예시 상점"), ReceiptLine("2026년 12월 25일")] +
            Array(repeating: ReceiptLine("교통비 1000원"), count: 45) + [total]
        let id = UUID()
        let expected = ReceiptFields.read(lines, page: 0, id: id)
        XCTAssertEqual(expected.candidates[.amount], [ReceiptCandidate(value: "31200", line: total)])
        XCTAssertEqual(expected.values[.currency], "KRW")
        XCTAssertEqual(expected.values[.merchant], "예시 상점")
        XCTAssertEqual(expected.values[.date], "2026-12-25")
        for _ in 0..<3 {
            let other = ReceiptFields.read([ReceiptLine("STORE: Café ☕"), ReceiptLine("TOTAL $13.00")], page: 1)
            XCTAssertTrue(other.doubts.contains(.currency))
            XCTAssertEqual(ReceiptFields.read(lines, page: 0, id: id), expected)
        }
    }
}
