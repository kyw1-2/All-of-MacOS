import XCTest
import AOMCore

final class SelectionTotalTests: XCTestCase {
    private let ko = Locale(identifier: "ko_KR")
    private let us = Locale(identifier: "en_US")
    private let de = Locale(identifier: "de_DE")

    func testNamedLinesKeepTheWonSuffixAndSkipBlankLines() throws {
        let result = try XCTUnwrap(SelectionTotal.parse("점심 12,000원\r\n  \r\n저녁: 8,500 원\n간식\t3,000원\n", locale: ko))
        XCTAssertEqual(result.total, 23_500)
        XCTAssertEqual(result.count, 3)
        XCTAssertEqual(result.average, Decimal(23_500) / Decimal(3))
        XCTAssertEqual(result.formattedTotal, "23,500원")
    }

    func testSignsAndParentheses() throws {
        let result = try XCTUnwrap(SelectionTotal.parse("커피 4,500원\n할인 (500원)\n취소 −₩1,000\n차감 (500)원", locale: ko))
        XCTAssertEqual(result.total, 2_500)
        XCTAssertEqual(result.formattedAverage, "625원")
        XCTAssertEqual(SelectionTotal.parse("-100\n+25", locale: ko)?.formattedTotal, "-75")
        XCTAssertEqual(SelectionTotal.parse("₩10\n￦20", locale: ko)?.formattedTotal, "₩30")
    }

    func testDollarCentsAndNegatives() throws {
        let result = try XCTUnwrap(SelectionTotal.parse("$50\n($8.80)", locale: us))
        XCTAssertEqual(result.formattedTotal, "$41.20")
        XCTAssertEqual(result.formattedAverage, "$20.60")
        XCTAssertEqual(SelectionTotal.parse("-$1.10\n$-2.90", locale: us)?.formattedTotal, "-$4.00")
    }

    func testColumnsHaveUnambiguousSeparators() throws {
        let result = try XCTUnwrap(SelectionTotal.parse("1\t2\t3\n4  5   6", locale: ko))
        XCTAssertEqual(result.total, 21)
        XCTAssertEqual(result.count, 6)
        XCTAssertEqual(result.formattedAverage, "3.5")
        XCTAssertEqual(SelectionTotal.parse("1,250원\t(500원)  250원", locale: ko)?.formattedTotal, "1,000원")
    }

    func testCommaIsNotAlwaysAThousandsSeparator() throws {
        XCTAssertEqual(SelectionTotal.parse("12,50\n1,250", locale: ko)?.formattedTotal, "1,262.5")
        XCTAssertEqual(SelectionTotal.parse("1,250\n2,750", locale: de)?.total, 4)
        XCTAssertEqual(SelectionTotal.parse("1.234,50 €\n12,50 €", locale: de)?.formattedTotal, "1.247,00€")
        XCTAssertEqual(SelectionTotal.parse("1,234,567.89\n0.11", locale: us)?.total, 1_234_568)
    }

    func testDecimalNeverPassesThroughDouble() throws {
        let small = try XCTUnwrap(SelectionTotal.parse("0.1\n0.2", locale: us))
        XCTAssertEqual(small.total, Decimal(3) / 10)
        XCTAssertEqual(small.average, Decimal(15) / 100)
        let large = try XCTUnwrap(SelectionTotal.parse("9007199254740993.01\n-9007199254740993", locale: us))
        XCTAssertEqual(large.total, Decimal(1) / 100)
        XCTAssertEqual(large.formattedTotal, "0.01")
        XCTAssertNil(SelectionTotal.parse(String(repeating: "9", count: 39) + "\n1", locale: us))
    }

    func testAnAmbiguousRowInvalidatesTheWholeSelection() {
        for row in ["커피 2 x 4,500원", "2×4500", "점심 2\t5000", "점심  2  5000", "12 30",
                    "2026-02-28", "2026.02.28", "3/10", "3월 10일", "010-1234-5678", "010 1234 5678", "01012345678",
                    "오전 10:30", "1. 커피 4,500원", "1.\t4500", "2) 900원", "1.", "1 + 2"] {
            XCTAssertNil(SelectionTotal.parse("100\n\(row)\n200", locale: ko), row)
        }
    }

    func testMixedCurrenciesAreNotConvertedOrDropped() {
        for text in ["$10\n20원", "₩5\t€10", "USD 2\nKRW 3", "eur 5\n$6", "10달러\n20엔", "$10원\n20원"] {
            XCTAssertNil(SelectionTotal.parse(text, locale: ko), text)
        }
    }

    func testInvalidNumbersAndInsufficientInput() {
        for text in ["", "  \n  ", "42", "커피 4,500원\n", "1\n1,23,456", "1\n1..2", "1\n1,",
                     "1\n3e2", "1\n(-2)", "1\n(3", "1\n2)", "1\n--4", "1\n3%"] {
            XCTAssertNil(SelectionTotal.parse(text, locale: us), text)
        }
    }

    func testBoundAppliesBeforeTrimmingOrReadingAPartialSelection() {
        let full = String(repeating: "가", count: SelectionTotal.maximumLength - 4) + " 1\n2"
        XCTAssertEqual(SelectionTotal.parse(full, locale: ko)?.total, 3)
        XCTAssertNil(SelectionTotal.parse(full + " ", locale: ko))
        XCTAssertNil(SelectionTotal.parse(String(repeating: "1\n", count: SelectionTotal.maximumLength), locale: ko))
    }
}
