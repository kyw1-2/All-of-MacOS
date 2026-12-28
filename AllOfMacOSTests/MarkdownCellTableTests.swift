import AOMCore
import XCTest

final class MarkdownCellTableTests: XCTestCase {
    func testFirstTableInProseWithCRLFAndAlignment() throws {
        let input = ["앞말", "cat a | sort", "", "이름 | 가격 | 설명", ":---|---:|:--:",
                     "**사과** | 1,200 | __오늘__", "끝", "A|B", "---|---", "1|2"].joined(separator: "\r\n")
        let table = try MarkdownCellTable.parse(input)
        XCTAssertEqual(table.rows, [["이름", "가격", "설명"], ["사과", "1,200", "오늘"]])
        XCTAssertEqual(table.tsv, "이름\t가격\t설명\n사과\t1,200\t오늘")
    }

    func testEmptyAndEscapedCellsStayInPlace() throws {
        let table = try MarkdownCellTable.parse(#"""
            | A | B | C | D |
            |---|---|---|---|
            || a\|b |||
            | x | end\\| `x|y` | z |
            | | | | |
            """#)
        XCTAssertEqual(table.rows, [["A", "B", "C", "D"], ["", "a|b", "", ""],
                                    ["x", "end\\", "x|y", "z"], ["", "", "", ""]])
        XCTAssertTrue(table.tsv.hasSuffix("\n\t\t\t"))
    }

    func testCodeIsLiteralAndLinksOnlyContributeTheirLabels() throws {
        let table = try MarkdownCellTable.parse(#"""
            a | b
            ---|---
            **[한글](https://example.invalid/a_(b))** | ``**a**|`b`<br>``
            [**안내**](relative) | `x\|y`
            **열림 | `미완성
            """#)
        XCTAssertEqual(table.rows, [["a", "b"], ["한글", "**a**|`b`<br>"], ["안내", "x|y"], ["**열림", "`미완성"]])
        XCTAssertFalse(table.html.contains("https:"))
    }

    func testBreaksQuotesAndTabsUseQuotedTSVFields() throws {
        let table = try MarkdownCellTable.parse("A|B\n---|---\na<br>b<BR/>c<br />d|x\t\"y\"")
        let both = table.representations()
        XCTAssertEqual(table.rows[1], ["a\nb\nc\nd", "x\t\"y\""])
        XCTAssertEqual(both.tsv, "A\tB\n\"a\nb\nc\nd\"\t\"x\t\"\"y\"\"\"")
        XCTAssertEqual(both.html, "<table><tr><th>A</th><th>B</th></tr><tr><td>a<br>b<br>c<br>d</td><td>x\t&quot;y&quot;</td></tr></table>")
        XCTAssertEqual(both.tsv, table.tsv)
        XCTAssertEqual(both.html, table.html)
    }

    func testRawHTMLNeverBecomesMarkup() throws {
        let table = try MarkdownCellTable.parse("<b>|&\n---|---\n<img src='x'>|</td><script>\"hi\"</script>")
        XCTAssertEqual(table.html, "<table><tr><th>&lt;b&gt;</th><th>&amp;</th></tr><tr><td>&lt;img src=&#39;x&#39;&gt;</td><td>&lt;/td&gt;&lt;script&gt;&quot;hi&quot;&lt;/script&gt;</td></tr></table>")
    }

    func testFormulaProtectionAfterRemovingMarkupIncludesHeaders() throws {
        let table = try MarkdownCellTable.parse("**=1+2**|`+A1`\n---|---\n[-B2](path)|@SUM(A1)\n-5|+3.2")
        XCTAssertEqual(table.rows.first, ["=1+2", "+A1"])
        XCTAssertEqual(table.tsv, "'=1+2\t'+A1\n'-B2\t'@SUM(A1)\n-5\t+3.2")
        XCTAssertTrue(table.html.contains("<th>&#39;=1+2</th><th>&#39;+A1</th>"))
        XCTAssertTrue(table.html.contains("<td>&#39;-B2</td><td>&#39;@SUM(A1)</td>"))
        XCTAssertTrue(table.html.contains("<td>-5</td><td>+3.2</td>"))
    }

    func testDirectConstructionAlsoProtectsBothRepresentations() {
        for cell in ["  =1", "\u{FEFF}@A1", "\u{200B}-5+1", "+3.2*9", "-", "+", "=1\"2", "\t=1", "\n=1"] {
            let table = MarkdownCellTable(rows: [[cell]])
            XCTAssertTrue(table.tsv.hasPrefix("'") || table.tsv.hasPrefix("\"'"), cell)
            XCTAssertTrue(table.html.contains("<th>&#39;"), cell)
        }
        for cell in ["-5", "+3.2", "-.5", "+2e-3", "100", "값=3"] {
            XCTAssertEqual(MarkdownCellTable(rows: [[cell]]).tsv, cell)
        }
    }

    func testNoTableAndInvalidWidths() {
        for text in ["", "|", "a | b", "ls | sort\n---", "a | b\nthen | that", "A|B\n---|:", "X|Y\n:--:--|---"] {
            XCTAssertThrowsError(try MarkdownCellTable.parse(text)) {
                XCTAssertEqual($0 as? MarkdownCellTable.Failure, .noTable)
            }
        }
        for text in ["A|B\n---|---|---", "A|B\n---|---\na|b|c", "|A|B|\n|---|---|\n|x|"] {
            XCTAssertThrowsError(try MarkdownCellTable.parse(text)) {
                XCTAssertEqual($0 as? MarkdownCellTable.Failure, .unevenColumns)
            }
        }
    }

    func testAdjacentTablesStopAtTheFirst() throws {
        let table = try MarkdownCellTable.parse("a|b\n---|---\n1|2\nC|D|E\n---|---|---\n3|4|5")
        XCTAssertEqual(table.rows, [["a", "b"], ["1", "2"]])
    }

    func testInputRowColumnAndWorkLimits() {
        let header = "a|b\n---|---\n"
        let wide = Array(repeating: "---", count: 129).joined(separator: "|")
        for text in [String(repeating: "가", count: 333_334), header + String(repeating: "x", count: 65_536) + "|b",
                     header + String(repeating: "x|y\n", count: 2_000), "a|b\n" + wide,
                     header + "x|" + String(repeating: "[x](", count: 200)] {
            XCTAssertThrowsError(try MarkdownCellTable.parse(text)) {
                XCTAssertEqual($0 as? MarkdownCellTable.Failure, .tooLarge)
                XCTAssertLessThanOrEqual($0.localizedDescription.count, 90)
            }
        }
    }
}
