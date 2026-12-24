import AOMCore
import XCTest
@testable import AllOfMacOS

/// 9.4 (Copy Table): a table on screen comes over cell by cell.
final class AOM94TableTests: XCTestCase {
    // MARK: Where the text of a table stands

    /// A table laid out as an app would, and what its cells are. Text
    /// recognition doesn't run on the test server, so the pieces of text are
    /// placed here, each a little off as the recognizer has them.
    struct Drawn {
        var name: String
        var widths: [CGFloat]
        var heights: [CGFloat]
        /// row, column, columns, rows, text
        var cells: [(Int, Int, Int, Int, String)]
        var expected: [[String]]
        var centred = false

        func pieces(seed: UInt64) -> [TextLayoutLine] {
            var random = Steady(state: seed &* 7_919 &+ 1)
            var pieces: [TextLayoutLine] = []
            for (row, column, columns, rows, text) in cells where !text.isEmpty {
                let box = CGRect(x: widths[..<column].reduce(0, +), y: heights[..<row].reduce(0, +),
                                 width: widths[column..<(column + columns)].reduce(0, +), height: heights[row..<(row + rows)].reduce(0, +))
                let lines = text.components(separatedBy: "\n")
                for (index, line) in lines.enumerated() {
                    let width = line.unicodeScalars.reduce(CGFloat(0)) { $0 + ($1.value > 0x2E80 ? 12.5 : " ,.".unicodeScalars.contains($1) ? 4 : 8) }
                    let x = centred || columns > 1 ? box.midX - width / 2 : line.first?.isNumber == true ? box.maxX - 8 - width : box.minX + 8
                    let y = box.midY - 8 * CGFloat(lines.count) + 16 * CGFloat(index)
                    let left = x + random.nudge(), top = y + 2 + random.nudge()
                    pieces.append(TextLayoutLine(text: line, box: CGRect(x: left, y: top, width: x + width + random.nudge() - left,
                                                                         height: y + 14 + random.nudge() - top)))
                }
            }
            return pieces
        }
    }

    struct Steady {
        var state: UInt64
        mutating func nudge() -> CGFloat {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return CGFloat(state >> 40) / CGFloat(1 << 24) * 1.2 - 0.6
        }
    }

    static func plain(_ name: String, _ rows: [[String]], widths: [CGFloat], heights: [CGFloat]? = nil) -> Drawn {
        Drawn(name: name, widths: widths, heights: heights ?? rows.map { _ in 30 },
              cells: rows.enumerated().flatMap { r, row in row.enumerated().map { (r, $0.offset, 1, 1, $0.element) } }, expected: rows)
    }

    /// Korean tables, each with blank cells: ruled, tight, from a web page,
    /// merged, with cells of two and three lines, without one full row, with a
    /// title over it, and with numbers far from their heads.
    static let korean: [Drawn] = {
        let sales = plain("ruled", [["품목", "1월", "2월", "3월", "비고"],
                                    ["노트북", "1,200", "", "1,350", "행사"],
                                    ["모니터", "", "840", "910", ""],
                                    ["키보드", "310", "295", "", "재고 부족"],
                                    ["마우스", "150", "160", "175", ""]], widths: [110, 80, 80, 80, 110])
        var tight = sales
        tight.name = "tight"
        tight.widths = [70, 60, 60, 60, 80]
        tight.heights = Array(repeating: 19, count: 5)
        let web = plain("web", [["이름", "학과", "학번", "점수"],
                                          ["김민수", "컴퓨터과학부", "2021920001", "92"],
                                          ["이서연", "", "2022920014", "88"],
                                          ["박지훈", "통계학과", "", "95"],
                                          ["최유진", "경영학부", "2020910033", ""],
                                          ["정하늘", "국어국문학과", "2023920101", "79"]], widths: [90, 130, 120, 70])
        var merged = Drawn(name: "merged", widths: [90, 90, 90, 90, 90], heights: [30, 30, 30, 30, 30, 30],
                           cells: [(0, 0, 1, 2, "구분"), (0, 1, 2, 1, "상반기"), (0, 3, 2, 1, "하반기"),
                                   (1, 1, 1, 1, "계획"), (1, 2, 1, 1, "실적"), (1, 3, 1, 1, "계획"), (1, 4, 1, 1, "실적"),
                                   (2, 0, 1, 1, "서울"), (2, 1, 1, 1, "120"), (2, 2, 1, 1, "118"), (2, 3, 1, 1, "130"), (2, 4, 1, 1, ""),
                                   (3, 0, 1, 1, "부산"), (3, 1, 1, 1, "80"), (3, 2, 1, 1, ""), (3, 3, 1, 1, "85"), (3, 4, 1, 1, "90"),
                                   (4, 0, 1, 1, "대구"), (4, 1, 1, 1, ""), (4, 2, 1, 1, "61"), (4, 3, 1, 1, "66"), (4, 4, 1, 1, "64"),
                                   (5, 0, 1, 1, "합계"), (5, 1, 1, 1, "200"), (5, 2, 1, 1, "179"), (5, 3, 1, 1, "281"), (5, 4, 1, 1, "154")],
                           expected: [["구분", "상반기", "", "하반기", ""], ["", "계획", "실적", "계획", "실적"],
                                      ["서울", "120", "118", "130", ""], ["부산", "80", "", "85", "90"],
                                      ["대구", "", "61", "66", "64"], ["합계", "200", "179", "281", "154"]])
        merged.centred = true
        let long = plain("two lines", [["항목", "내용", "담당", "기한"],
                                       ["회의 준비", "발표 자료 정리와\n회의실 예약", "김하나", "12월 28일"],
                                       ["예산안", "", "이두리", "1월 5일"],
                                       ["보고서", "초안을 작성하고\n검토를 요청", "", "1월 12일"],
                                       ["점검", "서버 상태 확인", "박세찬", ""]],
                         widths: [100, 170, 90, 100], heights: [30, 50, 30, 50, 30])
        var timetable = plain("timetable", [["교시", "월", "화", "수", "목", "금"],
                                       ["1교시", "", "자료구조", "", "자료구조", ""],
                                       ["2교시", "운영체제", "", "확률통계", "", "영어회화"],
                                       ["3교시", "운영체제", "", "", "세미나", ""],
                                       ["4교시", "", "데이터베이스", "", "", "캡스톤"]], widths: [70, 110, 110, 110, 110, 110])
        timetable.centred = true
        let gaps = plain("no full row", [["", "가", "나", ""], ["다", "", "라", "마"], ["", "바", "", "사"], ["아", "자", "", ""]],
                         widths: [60, 60, 60, 60], heights: [28, 28, 28, 28])
        let titled = Drawn(name: "title", widths: [90, 130, 120, 70], heights: [30, 30, 30, 30, 30],
                           cells: [(0, 0, 4, 1, "2026년 4분기 부서별 실적 정리표")] + web.cells.filter { $0.0 < 4 }.map { ($0.0 + 1, $0.1, $0.2, $0.3, $0.4) },
                           expected: [["2026년 4분기 부서별 실적 정리표", "", "", ""]] + web.expected.prefix(4))
        let numbers = plain("far numbers", [["항목", "수량", "금액"], ["사과", "3", "12,000"], ["배", "", "9,500"], ["감", "12", ""], ["귤", "150", "4,000"]],
                            widths: [160, 160, 160], heights: [28, 28, 28, 28, 28])
        let wrapped = plain("three lines", [["과목", "설명"], ["수학", "미적분과\n선형대수를\n다룹니다"], ["영어", "읽기"], ["국어", "쓰기와\n말하기"]],
                            widths: [90, 150], heights: [30, 62, 30, 46])
        return [sales, tight, web, merged, long, timetable, gaps, titled, numbers, wrapped]
    }()

    static func shown(_ rows: [[String]]) -> String {
        rows.map { $0.map { $0.isEmpty ? "·" : $0.replacingOccurrences(of: "\n", with: "⏎") }.joined(separator: " | ") }.joined(separator: "\n")
    }

    func testEveryCellIsInItsColumn() {
        XCTAssertEqual(Self.korean.count, 10)
        for table in Self.korean {
            for seed in 0..<40 {
                let rows = TableLayout.rows(table.pieces(seed: UInt64(seed)))
                guard rows != table.expected else { continue }
                XCTFail("\(table.name), \(seed):\n\(Self.shown(rows))")
                break
            }
        }
    }

    func testTextThatIsNoTableStaysText() {
        XCTAssertEqual(TableLayout.rows([]), [])
        let lines = ["안녕하세요", "표가 아닌 글이에요", "세 줄이에요"].enumerated().map {
            TextLayoutLine(text: $0.element, box: CGRect(x: 8, y: CGFloat($0.offset) * 20, width: 90, height: 12))
        }
        XCTAssertEqual(TableLayout.rows(lines), [["안녕하세요"], ["표가 아닌 글이에요"], ["세 줄이에요"]])
    }

    // MARK: Text of the table

    func testATableIsRectangularAndKeepsItsBlankCells() {
        let table = RecognizedTable([["", " a ", ""], ["", "b", "c\n\n d "], [], ["", "", "e"]])
        XCTAssertEqual(table.rows, [["a", ""], ["b", "c\nd"], ["", "e"]])
        XCTAssertEqual(table.tsv, "a\t\nb\tc d\n\te")
        XCTAssertEqual(table.csv, "a,\nb,\"c\nd\"\n,e")
        XCTAssertEqual(table.markdown, "| a |  |\n| --- | --- |\n| b | c<br>d |\n|  | e |")
    }

    func testWhatWouldEndACellIsWrittenSoItDoesnt() {
        let table = RecognizedTable([["a,b", "say \"hi\"", "x|y\\z"]])
        XCTAssertEqual(table.csv, "\"a,b\",\"say \"\"hi\"\"\",x|y\\z")
        XCTAssertEqual(table.markdown.components(separatedBy: "\n")[0], "| a,b | say \"hi\" | x\\|y\\\\z |")
        XCTAssertEqual(RecognizedTable([["a\tb", "c"]]).tsv, "a b\tc")
    }

    func testARowJoinsTheOneAbove() {
        var table = RecognizedTable([["h", "i"], ["a", "b"], ["", "c"]])
        table.joinRowAbove(2)
        XCTAssertEqual(table.rows, [["h", "i"], ["a", "b\nc"]])
        table.removeRow(0)
        table.removeColumn(0)
        table.removeColumn(0)
        table.removeRow(0)
        XCTAssertEqual(table.rows, [["b\nc"]])
        table[0, 0] = "z"
        table[4, 4] = "nowhere"
        XCTAssertEqual(table.tsv, "z")
    }
}
