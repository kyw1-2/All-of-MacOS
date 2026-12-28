import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.11: where the five new utilities are reached, and what they say.
@MainActor
final class AOM911ScreensTests: XCTestCase {
    private func files(_ names: [String]) -> [AOMBarAction] {
        let urls = names.map { URL(fileURLWithPath: "/tmp/aom-fixture/\($0)") }
        let page = FileActionList.Page(open: { _ in }, quickLook: { _ in }, share: { _ in }, opensTools: true, say: { _, _ in })
        return FileActionList(urls: urls, page: page, live: { urls }).actions
    }

    func testFilesOfferStepsForPicturesAndACopyForCSV() {
        XCTAssertTrue(files(["1.png", "2.heic"]).contains { $0.verb == .copyAsSteps })
        XCTAssertFalse(files(["1.png"]).contains { $0.verb == .copyAsSteps }, "one picture has no order")
        XCTAssertFalse(files(["1.png", "a.txt"]).contains { $0.verb == .copyAsSteps })
        XCTAssertTrue(files(["거래내역.CSV"]).contains { $0.verb == .forExcel })
        XCTAssertFalse(files(["a.csv", "a.tsv"]).contains { $0.verb == .forExcel }, "only what the copy can be made of")
    }

    func testAmountsShowTheirTotalWhereASumShowsItsResult() throws {
        let items = TextActionsStage.items(settings: TextActionsSettings(), sample: .amounts, installed: false)
        let total = try XCTUnwrap(items.first { $0.id == .calculate })
        XCTAssertEqual(total.title, "Total 23,500원")
        XCTAssertTrue(total.help.hasPrefix("3 numbers, "), total.help)
        let sum = TextActionsStage.items(settings: TextActionsSettings(), sample: .sum, installed: false)
        XCTAssertEqual(sum.first { $0.id == .calculate }?.title, "= 3,904")
    }

    func testAMarkdownTableIsPastedAsCells() throws {
        let table = "| 이름 | 금액 |\n| --- | ---: |\n| 커피 | 4500 |"
        XCTAssertEqual(try ClipboardRecipeEngine.apply(.spreadsheetCells, to: table), "이름\t금액\n커피\t4500")
        XCTAssertThrowsError(try ClipboardRecipeEngine.apply(.spreadsheetCells, to: "ls | wc -l")) {
            XCTAssertEqual($0 as? ClipboardRecipeError, .notATable)
        }
        XCTAssertTrue(ClipboardConvertMenu.fitting([table], own: []).contains(.builtIn(.spreadsheetCells)))
        XCTAssertFalse(ClipboardConvertMenu.fitting(["hello"], own: []).contains(.builtIn(.spreadsheetCells)), "only where it fits")
    }

    func testWeekdaysDoNotTakeOtherQuestions() {
        XCTAssertNotNil(AOMWeekdayAnswer.answer("평일 5일 후"))
        for other in ["100일 후", "in 3 weeks", "크리스마스까지", "friday", "days until 12/25"] {
            XCTAssertNil(AOMWeekdayAnswer.answer(other), other)
        }
    }

    func testTheEndsSayWhatHappened() {
        XCTAssertEqual(PictureSteps.end(steps: 4, skipped: 0), AOMJobEnd(.done, "Copied 4 steps"))
        XCTAssertEqual(PictureSteps.end(steps: 3, skipped: 1).summary, "Copied 3 steps; 1 could not be read")
        XCTAssertEqual(ExcelCSV.end(made: 1, fine: 0, failures: []).summary, "Made 1 copy")
        XCTAssertEqual(ExcelCSV.end(made: 0, fine: 1, failures: []).summary, "Excel opens it as it is")
        XCTAssertEqual(ExcelCSV.end(made: 2, fine: 1, failures: []).summary, "Made 2 copies; 1 opens as it is")
        let failed = AOMJobFailure("a.csv", "Its encoding can’t be told.")
        XCTAssertEqual(ExcelCSV.end(made: 0, fine: 0, failures: [failed]).kind, .failed)
        XCTAssertEqual(ExcelCSV.end(made: 0, fine: 0, failures: [failed]).summary, "Its encoding can’t be told.")
    }

    func testStepsAreDrawnAndWrittenForARetinaScreen() async throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        let picture = try XCTUnwrap(context.makeImage())
        let sheet = try await CaptureStepSheet.render([.image(picture), .image(picture)])
        XCTAssertGreaterThan(sheet.image.height, 60)
        let image = try XCTUnwrap(NSBitmapImageRep(data: try PictureSteps.png(sheet.image)))
        XCTAssertEqual(image.size.width * 2, CGFloat(image.pixelsWide), accuracy: 1)
    }
}
