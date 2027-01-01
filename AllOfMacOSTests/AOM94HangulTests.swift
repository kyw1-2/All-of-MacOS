@testable import AllOfMacOS
@testable import AOMCore
import XCTest

/// 9.4: HWP to Text. The documents are made here, byte by byte, as Hangul's
/// published format has them; the same one as .hwp and as .hwpx.
final class AOM94HangulTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("aom-hangul-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    // MARK: A .hwp

    private static func number<T: FixedWidthInteger>(_ value: T) -> [UInt8] { withUnsafeBytes(of: value.littleEndian) { Array($0) } }
    private static func wide(_ text: String) -> [UInt8] { text.utf16.flatMap { number($0) } }

    private static func record(_ tag: Int, _ level: Int, _ data: [UInt8] = []) -> [UInt8] {
        let isLong = data.count >= 0xFFF
        return number(UInt32(tag) | UInt32(level) << 10 | UInt32(isLong ? 0xFFF : data.count) << 20) + (isLong ? number(UInt32(data.count)) : []) + data
    }

    /// A letter that a control stands behind takes the room of eight.
    private static func mark(_ code: UInt16) -> [UInt8] { number(code) + [UInt8](repeating: 0, count: 12) + number(code) }

    private static func paragraph(_ level: Int, _ text: [UInt8], _ controls: [UInt8] = []) -> [UInt8] {
        record(66, level, [UInt8](repeating: 0, count: 22)) + record(67, level + 1, text + number(UInt16(13))) + controls
    }

    private static func control(_ name: String, _ level: Int, _ data: [UInt8] = []) -> [UInt8] {
        record(71, level, Array(name.utf8.reversed()) + data)
    }

    private static func cell(_ level: Int, _ row: Int, _ column: Int, _ rows: Int = 1, _ columns: Int = 1, _ inside: [UInt8]) -> [UInt8] {
        record(72, level, number(UInt16(1)) + [UInt8](repeating: 0, count: 6) + [column, row, columns, rows].flatMap { number(UInt16($0)) }
            + [UInt8](repeating: 0, count: 31)) + inside
    }

    private static func table(_ level: Int, _ rows: Int, _ columns: Int, _ cells: [UInt8], caption: [UInt8] = []) -> [UInt8] {
        control("tbl ", level) + caption
            + record(77, level + 1, [UInt8](repeating: 0, count: 4) + number(UInt16(rows)) + number(UInt16(columns)) + [UInt8](repeating: 0, count: 10)) + cells
    }

    /// A sentence with a note, a plain table, one with merged cells, a frame,
    /// an equation and a picture.
    private static var section: [UInt8] {
        let note = control("fn  ", 1) + record(72, 2, [UInt8](repeating: 0, count: 16))
            + paragraph(2, mark(18) + wide(" 각주예요."), control("atno", 3, number(UInt32(1)) + number(UInt16(1))))
        let plain = table(1, 2, 2, cell(2, 0, 0, inside: "과목") + cell(2, 0, 1, inside: "점수") + cell(2, 1, 0, inside: "수학 | 가")
                            + cell(2, 1, 1, 1, 1, paragraph(2, wide("90")) + paragraph(2, wide("만점 100"))),
                          caption: record(72, 2, [UInt8](repeating: 0, count: 30))
                            + paragraph(2, wide("표 ") + mark(18), control("atno", 3, number(UInt32(4)) + number(UInt16(1)))))
        let merged = table(1, 2, 2, cell(2, 0, 0, 1, 2, paragraph(2, wide("합계 <모두>"))) + cell(2, 1, 0, inside: "1") + cell(2, 1, 1, inside: "2"))
        let frame = table(1, 1, 1, cell(2, 0, 0, inside: "틀 안의 말"))
        let picture = control("gso ", 1) + record(76, 2, [0, 0, 0, 0]) + record(85, 3, [0, 0, 0, 0])
        let box = control("gso ", 1) + record(76, 2, [0, 0, 0, 0]) + record(72, 3, [UInt8](repeating: 0, count: 20)) + paragraph(3, wide("상자 글"))
        return paragraph(0, mark(2) + wide("첫 문장") + mark(17) + wide("이에요.") + number(UInt16(10)) + wide("다음 줄") + mark(9) + wide("탭"),
                         control("secd", 1, [0, 0]) + note)
            + paragraph(0, mark(11), plain) + paragraph(0, wide("앞") + mark(11) + wide("뒤"), merged) + paragraph(0, mark(11), frame)
            + paragraph(0, wide("식 ") + mark(11) + wide("이다"), control("eqed", 1) + record(88, 2, wide("a over b")))
            + paragraph(0, mark(11) + wide("그림 옆"), picture) + paragraph(0, mark(11), box) + paragraph(0, [])
    }

    private static func cell(_ level: Int, _ row: Int, _ column: Int, inside text: String) -> [UInt8] {
        cell(level, row, column, 1, 1, paragraph(level, wide(text)))
    }

    private static let expected = """
    첫 문장[^1]이에요.  
    다음 줄\t탭

    표 1

    | 과목 | 점수 |
    | --- | --- |
    | 수학 \\| 가 | 90<br>만점 100 |

    앞

    <table>
    <tr><td colspan="2">합계 &lt;모두&gt;</td></tr>
    <tr><td>1</td><td>2</td></tr>
    </table>

    뒤

    틀 안의 말

    식 [equation]이다

    그림 옆

    상자 글

    [^1]: 각주예요.

    *Left out: 1 equation, 1 picture*

    """

    /// A compound file: small files in the small sectors, large ones in sectors.
    private static func compound(_ files: [(String, [UInt8])]) -> [UInt8] {
        var sectors: [[UInt8]] = [], fat: [UInt32] = [], small: [UInt8] = [], smallFat: [UInt32] = []
        func put(_ data: [UInt8]) -> UInt32 {
            guard !data.isEmpty else { return 0xFFFF_FFFE }
            let first = UInt32(sectors.count), count = (data.count + 511) / 512
            for index in 0..<count {
                let part = Array(data[(index * 512)..<min(data.count, (index + 1) * 512)])
                sectors.append(part + [UInt8](repeating: 0, count: 512 - part.count))
                fat.append(index == count - 1 ? 0xFFFF_FFFE : UInt32(sectors.count))
            }
            return first
        }
        func entry(_ name: String, _ kind: UInt8, left: UInt32 = .max, right: UInt32 = .max, child: UInt32 = .max, start: UInt32 = 0, size: Int = 0) -> [UInt8] {
            let letters = wide(name)
            return letters + [UInt8](repeating: 0, count: 64 - letters.count) + number(UInt16(letters.count + 2)) + [kind, 1]
                + number(left) + number(right) + number(child) + [UInt8](repeating: 0, count: 36) + number(start) + number(UInt64(size))
        }
        var places: [(UInt32, Int)] = []
        for (_, data) in files {
            if data.count >= 4096 { places.append((put(data), data.count)); continue }
            let first = UInt32(small.count / 64), count = (data.count + 63) / 64
            small += data + [UInt8](repeating: 0, count: count * 64 - data.count)
            for index in 0..<count { smallFat.append(index == count - 1 ? 0xFFFF_FFFE : first + UInt32(index) + 1) }
            places.append((first, data.count))
        }
        let smallStart = put(small)
        while smallFat.count % 128 != 0 { smallFat.append(.max) }
        let smallFatStart = put(smallFat.flatMap { number($0) })
        // The root, its files in a chain to the right, then the folder and its files.
        let outer = files.indices.filter { !files[$0].0.contains("/") }, inner = files.indices.filter { files[$0].0.contains("/") }
        var directory = entry("Root Entry", 5, child: 1, start: smallStart, size: small.count)
        for (index, file) in outer.enumerated() {
            directory += entry(files[file].0, 2, right: UInt32(index + 2), start: places[file].0, size: places[file].1)
        }
        directory += entry("BodyText", 1, child: UInt32(outer.count + 2))
        for (index, file) in inner.enumerated() {
            directory += entry(String(files[file].0.split(separator: "/")[1]), 2, right: index == inner.count - 1 ? .max : UInt32(outer.count + 3 + index),
                               start: places[file].0, size: places[file].1)
        }
        while directory.count % 512 != 0 { directory += entry("", 0) }
        let directoryStart = put(directory), fatStart = UInt32(sectors.count)
        let tables = (sectors.count + 127 + 1) / 128 + 1
        for index in 0..<tables { sectors.append([]); fat.append(0xFFFF_FFFD); _ = index }
        while fat.count < tables * 128 { fat.append(.max) }
        var head: [UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1] + [UInt8](repeating: 0, count: 16)
        head += number(UInt16(0x3E)) + number(UInt16(3)) + number(UInt16(0xFFFE)) + number(UInt16(9)) + number(UInt16(6)) + [UInt8](repeating: 0, count: 10)
        head += number(UInt32(tables)) + number(directoryStart) + number(UInt32(0)) + number(UInt32(4096)) + number(smallFatStart) + number(UInt32(1))
        head += number(UInt32(0xFFFF_FFFE)) + number(UInt32(0))
        for index in 0..<109 { head += number(index < tables ? fatStart + UInt32(index) : .max) }
        return head + sectors.dropLast(tables).flatMap { $0 } + fat.flatMap { number($0) }
    }

    private func hwp(_ name: String = "a.hwp", section: [UInt8] = AOM94HangulTests.section, marks: UInt32 = 1, preview: String = "<과제><1주차>\r\n제출 기한") throws -> URL {
        let head = Array("HWP Document File".utf8) + [UInt8](repeating: 0, count: 15) + Self.number(UInt32(0x0500_0500)) + Self.number(marks) + [UInt8](repeating: 0, count: 216)
        let body = marks & 1 == 0 ? section : [UInt8](try (Data(section) as NSData).compressed(using: .zlib) as Data)
        let url = folder.appendingPathComponent(name)
        try Data(Self.compound([("FileHeader", head), ("PrvText", Self.wide(preview)), ("BodyText/Section0", body)])).write(to: url)
        return url
    }

    // MARK: A .hwpx

    private static func zip(_ files: [(String, String)]) -> [UInt8] {
        func crc(_ data: [UInt8]) -> UInt32 {
            ~data.reduce(UInt32.max) { sum, byte in (0..<8).reduce(sum ^ UInt32(byte)) { part, _ in part & 1 == 1 ? part >> 1 ^ 0xEDB8_8320 : part >> 1 } }
        }
        var bytes: [UInt8] = [], list: [UInt8] = []
        for (name, text) in files {
            let data = Array(text.utf8), title = Array(name.utf8), at = UInt32(bytes.count)
            let facts = number(UInt16(0x0800)) + number(UInt16(0)) + number(UInt32(0)) + number(crc(data)) + number(UInt32(data.count)) + number(UInt32(data.count)) + number(UInt16(title.count)) + number(UInt16(0))
            bytes += [0x50, 0x4B, 3, 4] + number(UInt16(20)) + facts + title + data
            list += [0x50, 0x4B, 1, 2] + number(UInt16(20)) + number(UInt16(20)) + facts + [UInt8](repeating: 0, count: 10) + number(at) + title
        }
        return bytes + list + [0x50, 0x4B, 5, 6] + number(UInt32(0)) + number(UInt16(files.count)) + number(UInt16(files.count))
            + number(UInt32(list.count)) + number(UInt32(bytes.count)) + number(UInt16(0))
    }

    private static let xml: String = {
        func p(_ inside: String) -> String { "<hp:p id=\"0\"><hp:run charPrIDRef=\"0\">\(inside)</hp:run><hp:linesegarray><hp:lineseg/></hp:linesegarray></hp:p>" }
        func t(_ text: String) -> String { "<hp:t>\(text)</hp:t>" }
        func list(_ inside: String) -> String { "<hp:subList>\(inside)</hp:subList>" }
        func tc(_ row: Int, _ column: Int, _ inside: String, span: Int = 1) -> String {
            "<hp:tc>\(list(inside))<hp:cellAddr colAddr=\"\(column)\" rowAddr=\"\(row)\"/><hp:cellSpan colSpan=\"\(span)\" rowSpan=\"1\"/></hp:tc>"
        }
        let note = "<hp:ctrl><hp:footNote number=\"1\">" + list(p("<hp:ctrl><hp:autoNum num=\"1\" numType=\"FOOTNOTE\"/></hp:ctrl>" + t(" 각주예요."))) + "</hp:footNote></hp:ctrl>"
        let head = "<hp:ctrl><hp:header>" + list(p(t("머리말"))) + "</hp:header></hp:ctrl>"
        let plain = "<hp:tbl rowCnt=\"2\" colCnt=\"2\"><hp:caption side=\"TOP\">" + list(p(t("표 ") + "<hp:ctrl><hp:autoNum num=\"1\" numType=\"TABLE\"/></hp:ctrl>")) + "</hp:caption><hp:tr>"
            + tc(0, 0, p(t("과목"))) + tc(0, 1, p(t("점수"))) + "</hp:tr><hp:tr>" + tc(1, 0, p(t("수학 | 가"))) + tc(1, 1, p(t("90")) + p(t("만점 100"))) + "</hp:tr></hp:tbl>"
        let merged = "<hp:tbl rowCnt=\"2\" colCnt=\"2\"><hp:tr>" + tc(0, 0, p(t("합계 &lt;모두&gt;")), span: 2) + "</hp:tr><hp:tr>" + tc(1, 0, p(t("1"))) + tc(1, 1, p(t("2"))) + "</hp:tr></hp:tbl>"
        let frame = "<hp:tbl rowCnt=\"1\" colCnt=\"1\"><hp:tr>" + tc(0, 0, p(t("틀 안의 말"))) + "</hp:tr></hp:tbl>"
        let box = "<hp:rect><hp:drawText>" + list(p(t("상자 글"))) + "</hp:drawText></hp:rect>"
        return "<?xml version=\"1.0\" encoding=\"UTF-8\"?><hs:sec xmlns:hs=\"http://www.hancom.co.kr/hwpml/2011/section\" xmlns:hp=\"http://www.hancom.co.kr/hwpml/2011/paragraph\">"
            + p("<hp:secPr><hp:pagePr/></hp:secPr>" + head + t("첫 문장") + note + t("이에요.<hp:lineBreak/>다음 줄<hp:tab width=\"1\"/>탭"))
            + p(plain) + p(t("앞") + merged + t("뒤")) + p(frame) + p(t("식 ") + "<hp:equation><hp:script>a over b</hp:script></hp:equation>" + t("이다"))
            + p("<hp:pic><hp:img/></hp:pic>" + t("그림 옆")) + p(box) + p("") + "</hs:sec>"
    }()

    private func hwpx(_ name: String = "a.hwpx", xml: String = AOM94HangulTests.xml, manifest: String = "<manifest/>") throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(Self.zip([("mimetype", "application/hwp+zip"), ("Preview/PrvText.txt", "<과제><1주차>\r\n제출 기한"), ("META-INF/manifest.xml", manifest),
                           ("Contents/section0.xml", xml)])).write(to: url)
        return url
    }

    // MARK: The tests

    func testBothKindsSayTheSame() throws {
        XCTAssertEqual(try HangulDocument.read(hwp()).markdown, Self.expected)
        XCTAssertEqual(try HangulDocument.read(hwpx()).markdown, Self.expected)
        XCTAssertEqual(try HangulDocument.read(hwp("plain.hwp", marks: 0)).markdown, Self.expected)
        XCTAssertEqual(try HangulDocument.read(hwp()).tables, 2)
    }

    /// Past 4 KB a file lies in the large sectors, and past 4,095 bytes a
    /// record tells its size apart.
    func testALongDocument() throws {
        let long = String(repeating: "가나다라마바사아자차 ", count: 900), last = Self.paragraph(0, Self.wide("끝이에요"))
        let url = try hwp(section: Self.paragraph(0, Self.wide(long)) + last, marks: 0)
        XCTAssertEqual(try HangulDocument.read(url).blocks, [.text(long.trimmingCharacters(in: .whitespaces)), .text("끝이에요")])
    }

    func testSectionsStandInTheirOrder() throws {
        let head = Array("HWP Document File".utf8) + [UInt8](repeating: 0, count: 239)
        let sections = [10, 2, 0].map { ("BodyText/Section\($0)", Self.paragraph(0, Self.wide("\($0)"))) }
        let url = folder.appendingPathComponent("order.hwp")
        try Data(Self.compound([("FileHeader", head)] + sections)).write(to: url)
        XCTAssertEqual(try HangulDocument.read(url).blocks, [.text("0"), .text("2"), .text("10")])
    }

    func testALockedDocumentSaysWhy() throws {
        func refusal(_ url: URL) -> HangulDocument.Failure? {
            do { _ = try HangulDocument.read(url); return nil } catch { return error as? HangulDocument.Failure }
        }
        XCTAssertEqual(refusal(try hwp(marks: 0b11)), .locked)
        XCTAssertEqual(refusal(try hwp(marks: 0b101)), .forReading)
        XCTAssertEqual(refusal(try hwpx(manifest: "<m><odf:encryption-data/></m>")), .locked)
        let old = folder.appendingPathComponent("old.hwp"), text = folder.appendingPathComponent("text.hwp")
        try Data("HWP Document File V3.00 \u{1a}\u{1}\u{2}\u{3}\u{4}\u{5}".utf8).write(to: old)
        try Data("just words".utf8).write(to: text)
        XCTAssertEqual(refusal(old), .old)
        XCTAssertEqual(refusal(text), .notHangul)
    }

    /// Cut off anywhere, or with bytes changed, a document ends in an error or
    /// in fewer words, never in a crash or a long wait.
    func testBrokenDocumentsEnd() throws {
        var random = SystemRandomNumberGenerator()
        for original in [try hwp(), try hwp("plain.hwp", marks: 0), try hwpx()] {
            let data = try Data(contentsOf: original), url = folder.appendingPathComponent("broken." + original.pathExtension)
            for step in 0..<220 {
                var broken = data
                if step < 60 {
                    broken = data.prefix(data.count * step / 60)
                } else {
                    for _ in 0..<(1 + step % 8) { broken[Int.random(in: 0..<broken.count, using: &random)] = UInt8.random(in: 0...255, using: &random) }
                }
                try broken.write(to: url)
                _ = try? HangulDocument.read(url)
                _ = try? HangulDocument.firstPage(of: url)
            }
        }
    }

    /// Tables in tables without an end are refused, not followed.
    func testADeepNestEnds() throws {
        var inside = Self.paragraph(400, Self.wide("x"))
        for level in stride(from: 398, through: 0, by: -2) {
            inside = Self.record(66, level, []) + Self.record(67, level + 1, Self.mark(11)) + Self.control("tbl ", level + 1)
                + Self.record(77, level + 2, [UInt8](repeating: 0, count: 8)) + Self.record(72, level + 2, [UInt8](repeating: 0, count: 16)) + inside
        }
        let url = try hwp(section: inside, marks: 0)
        XCTAssertThrowsError(try HangulDocument.read(url)) { XCTAssertEqual($0 as? HangulDocument.Failure, .damaged) }
    }

    // MARK: What uses it

    func testAFolderRuleReadsTheFirstPage() throws {
        for url in [try hwp(), try hwpx()] {
            XCTAssertEqual(try HangulDocument.firstPage(of: url), "과제\n1주차\n제출 기한")
            var info = FolderRuleFileInfo(url: url, size: 10)
            let rule = FolderRule(folderID: UUID(), name: "과제", conditions: [FolderRuleCondition(attribute: .pdfText, values: ["과제"])])
            FolderRulesRunner.attachPDF(&info, rules: [rule])
            XCTAssertEqual(info.pdf?.state, .read)
            XCTAssertTrue(FolderRuleMatcher.matches(rule, info, now: Date()))
        }
        var locked = FolderRuleFileInfo(url: try hwp("locked.hwp", marks: 0b11), size: 11)
        let rule = FolderRule(folderID: UUID(), name: "과제", conditions: [FolderRuleCondition(attribute: .pdfText, values: ["과제"])])
        FolderRulesRunner.attachPDF(&locked, rules: [rule])
        XCTAssertEqual(FolderRulesRunner.reviewReason(rule, locked, now: Date()), "the document is locked")
    }

    func testTheCommandPrintsMarkdown() throws {
        _ = try hwp("강의계획서.hwp")
        let one = HangulReadCommand.answer(["강의계획서.hwp"], in: folder.path)
        XCTAssertEqual(one.text, Self.expected)
        XCTAssertEqual(one.problems, [])
        let two = HangulReadCommand.answer(["강의계획서.hwp", "gone.hwp"], in: folder.path)
        XCTAssertTrue(two.text.hasPrefix("# 강의계획서.hwp\n\n첫 문장"))
        XCTAssertEqual(two.problems.count, 1)
        XCTAssertEqual(HangulReadCommand.answer([]).problems.count, 1)
        XCTAssertEqual(HangulReadCommand.alias(executable: "/Applications/All of MacOS.app/x"), "alias aom=''\\''/Applications/All of MacOS.app/x'\\'''")
    }

    func testWhatIsSaidAtTheEnd() throws {
        let document = try HangulDocument.read(hwp())
        XCTAssertEqual(HangulText.end([document], of: 1, isCopy: true, failures: []).summary, "Copied as Markdown, 2 tables. Left out: 1 equation, 1 picture")
        XCTAssertEqual(HangulText.end([HangulDocument(), HangulDocument()], of: 3, isCopy: false, failures: [AOMJobFailure("c.hwp", "x")]).summary,
                       "Saved 2 of 3 documents as Markdown")
        let failed = HangulText.end([], of: 1, isCopy: true, failures: [AOMJobFailure("a.hwp", "The document is damaged or cut off.")])
        XCTAssertEqual(failed.kind, .failed)
        XCTAssertEqual(failed.summary, "The document is damaged or cut off.")
    }
}

extension AOM94HangulTests {
    func testCompoundCyclesDoNotSupplyRepeatedBytes() throws {
        var directoryCycle = Self.compound([("FileHeader", [1])])
        let directory = directoryCycle.le32(48)
        let fat = (Int(directoryCycle.le32(76)) + 1) * 512 + Int(directory) * 4
        directoryCycle.replaceSubrange(fat..<(fat + 4), with: Self.number(directory))
        XCTAssertThrowsError(try HangulCompoundFile(Data(directoryCycle)))

        var miniCycle = Self.compound([("FileHeader", [UInt8](repeating: 1, count: 128))])
        let table = (Int(miniCycle.le32(60)) + 1) * 512
        miniCycle.replaceSubrange(table..<(table + 4), with: Self.number(UInt32(0)))
        let file = try HangulCompoundFile(Data(miniCycle))
        XCTAssertThrowsError(try file.file("FileHeader"))

        var extraCycle = Self.compound([("FileHeader", [1])])
        let extra = UInt32(extraCycle.count / 512 - 1)
        extraCycle.replaceSubrange(68..<72, with: Self.number(extra))
        extraCycle += [UInt8](repeating: 255, count: 508) + Self.number(extra)
        XCTAssertThrowsError(try HangulCompoundFile(Data(extraCycle)))
    }
}

extension AOM94HangulTests {
    func testHangulSectionLimitsAndFalseRecordLength() throws {
        for marks: UInt32 in [0, 1] {
            let url = try hwp(section: Self.paragraph(0, Self.wide(String(repeating: "가", count: 500))), marks: marks)
            let reader = try HangulHWP(Data(contentsOf: url))
            XCTAssertThrowsError(try reader.document(limit: 128)) {
                XCTAssertEqual($0 as? HangulDocument.Failure, .tooLarge)
            }
        }
        XCTAssertThrowsError(try HangulRecords([0x42, 0, 0xf0, 0xff, 255, 255, 255, 255], document: HangulDocument()))
    }

    func testDuplicateSectionNumbersCannotReplayTheFirstSection() throws {
        let url = folder.appendingPathComponent("duplicate.hwpx")
        try Data(Self.zip([("Contents/section0.xml", Self.xml), ("Contents/section00.xml", "<other/>")])).write(to: url)
        let xml = try HangulHWPX(url)
        XCTAssertThrowsError(try xml.document())
        let head = Array("HWP Document File".utf8) + [UInt8](repeating: 0, count: 239)
        let body = Self.paragraph(0, Self.wide("가"))
        let bytes = Self.compound([("FileHeader", head), ("BodyText/Section0", body), ("BodyText/Section00", body)])
        let binary = try HangulHWP(Data(bytes))
        XCTAssertThrowsError(try binary.document())
    }
}
