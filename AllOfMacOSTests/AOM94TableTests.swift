import AOMCore
import AppKit
import Vision
import XCTest
@testable import AllOfMacOS

/// 9.4 (Copy Table): a table on screen comes over cell by cell.
final class AOM94TableTests: XCTestCase {
    // MARK: Pictures of tables

    struct Drawn {
        var name: String
        var widths: [CGFloat]
        var heights: [CGFloat]
        /// row, column, columns, rows, text
        var cells: [(Int, Int, Int, Int, String)]
        var expected: [[String]]
        var lines = true
        var dark = false
        var centred = false
        var size: CGFloat = 13

        func image(scale: CGFloat = 2) -> CGImage {
            let margin: CGFloat = 16
            let width = widths.reduce(0, +) + margin * 2, height = heights.reduce(0, +) + margin * 2
            let context = CGContext(data: nil, width: Int(width * scale), height: Int(height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.translateBy(x: 0, y: height * scale)
            context.scaleBy(x: scale, y: -scale)
            context.setFillColor(CGColor(gray: dark ? 0.12 : 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            let ink = NSColor(white: dark ? 0.92 : 0.1, alpha: 1)
            for (row, column, columns, rows, text) in cells {
                let box = CGRect(x: margin + widths[..<column].reduce(0, +), y: margin + heights[..<row].reduce(0, +),
                                 width: widths[column..<(column + columns)].reduce(0, +), height: heights[row..<(row + rows)].reduce(0, +))
                if lines {
                    context.setStrokeColor(CGColor(gray: dark ? 0.4 : 0.65, alpha: 1))
                    context.stroke(box, width: 1)
                }
                let style = NSMutableParagraphStyle()
                style.alignment = centred || columns > 1 ? .center : text.first?.isNumber == true ? .right : .left
                let string = NSAttributedString(string: text, attributes: [
                    .font: NSFont.systemFont(ofSize: size, weight: row == 0 ? .semibold : .regular), .foregroundColor: ink, .paragraphStyle: style])
                let inner = box.insetBy(dx: 8, dy: 0)
                let wanted = string.boundingRect(with: inner.size, options: .usesLineFragmentOrigin).height
                string.draw(with: CGRect(x: inner.minX, y: box.midY - wanted / 2, width: inner.width, height: wanted), options: .usesLineFragmentOrigin)
            }
            NSGraphicsContext.restoreGraphicsState()
            return context.makeImage()!
        }
    }

    static func plain(_ name: String, _ rows: [[String]], widths: [CGFloat], heights: [CGFloat]? = nil) -> Drawn {
        Drawn(name: name, widths: widths, heights: heights ?? rows.map { _ in 30 },
              cells: rows.enumerated().flatMap { r, row in row.enumerated().map { (r, $0.offset, 1, 1, $0.element) } }, expected: rows)
    }

    /// Five Korean tables, each with blank cells: ruled, without lines,
    /// merged, with cells of two lines, and dark.
    static let korean: [Drawn] = {
        let sales = plain("ruled", [["품목", "1월", "2월", "3월", "비고"],
                                    ["노트북", "1,200", "", "1,350", "행사"],
                                    ["모니터", "", "840", "910", ""],
                                    ["키보드", "310", "295", "", "재고 부족"],
                                    ["마우스", "150", "160", "175", ""]], widths: [110, 80, 80, 80, 110])
        var plainWeb = plain("no lines", [["이름", "학과", "학번", "점수"],
                                          ["김민수", "컴퓨터과학부", "2021920001", "92"],
                                          ["이서연", "", "2022920014", "88"],
                                          ["박지훈", "통계학과", "", "95"],
                                          ["최유진", "경영학부", "2020910033", ""],
                                          ["정하늘", "국어국문학과", "2023920101", "79"]], widths: [90, 130, 120, 70])
        plainWeb.lines = false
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
        var timetable = plain("dark", [["교시", "월", "화", "수", "목", "금"],
                                       ["1교시", "", "자료구조", "", "자료구조", ""],
                                       ["2교시", "운영체제", "", "확률통계", "", "영어회화"],
                                       ["3교시", "운영체제", "", "", "세미나", ""],
                                       ["4교시", "", "데이터베이스", "", "", "캡스톤"]], widths: [70, 110, 110, 110, 110, 110])
        timetable.dark = true
        timetable.centred = true
        return [sales, plainWeb, merged, long, timetable]
    }()

    static func shown(_ rows: [[String]]) -> String {
        rows.map { $0.map { $0.isEmpty ? "·" : $0.replacingOccurrences(of: "\n", with: "⏎") }.joined(separator: " | ") }.joined(separator: "\n")
    }

    func testProbe() async throws {
        if #available(macOS 26.0, *) {
            let image = Self.korean[0].image()
            let request = RecognizeDocumentsRequest()
            print("PROBE languages", request.supportedRecognitionLanguages.map(\.minimalIdentifier), "devices", request.supportedComputeStageDevices)
            func attempt(_ name: String, _ change: (inout RecognizeDocumentsRequest) -> Void) async {
                var request = RecognizeDocumentsRequest()
                change(&request)
                do {
                    let found = try await request.perform(on: image)
                    print("PROBE", name, found.count, found.map { "\($0.document.tables.count) tables, text \($0.document.text.transcript.prefix(80))" })
                } catch { print("PROBE", name, "failed:", error, (error as NSError).domain, (error as NSError).code, (error as NSError).userInfo) }
            }
            await attempt("plain") { _ in }
            await attempt("korean") { $0.textRecognitionOptions.recognitionLanguages = [Locale.Language(identifier: "ko-KR")] }
            await attempt("english") { $0.textRecognitionOptions.recognitionLanguages = [Locale.Language(identifier: "en-US")] }
            await attempt("auto off") { $0.textRecognitionOptions.automaticallyDetectLanguage = false }
            await attempt("no barcodes") { $0.barcodeDetectionOptions.enabled = false }
            for (stage, devices) in request.supportedComputeStageDevices {
                for device in devices {
                    await attempt("\(stage) on \(device)") { $0.setComputeDevice(device, for: stage) }
                }
            }
        }
        for table in Self.korean {
            for scale in [CGFloat(1), 2] {
                let image = table.image(scale: scale)
                if #available(macOS 26.0, *) {
                    do {
                        let found = try await TableRecognizer.documentTables(image, languages: ["ko-KR", "en-US"])
                        print("PROBE cells \(table.name) ×\(Int(scale)) \(found.count) right=\(found.first?.rows == table.expected)")
                        for one in found where one.rows != table.expected { print(Self.shown(one.rows)) }
                    } catch { print("PROBE cells \(table.name) failed \(error)") }
                }
                var options = TextRecognitionOptions()
                options.languages = ["ko-KR", "en-US"]
                do {
                    let result = try await TextRecognitionEngine.recognize(image, options: options)
                    let rows = RecognizedTable(TableLayout.rows(result.lines)).rows
                    print("PROBE layout \(table.name) ×\(Int(scale)) right=\(rows == table.expected) passes=\(result.passCount)")
                    if rows != table.expected {
                        print(Self.shown(rows))
                        for line in result.lines { print("   ", line.text, line.box.integral) }
                    }
                } catch { print("PROBE layout \(table.name) failed \(error)") }
            }
        }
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
