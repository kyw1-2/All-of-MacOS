import Foundation
import XCTest
@testable import AllOfMacOS

final class CaptureHUDPrivacyTests: XCTestCase {
    func testOverlappingScreenshotsRetainVisibleHUDWindowUntilLastRelease() {
        let first = UUID(), second = UUID(), stale = UUID()
        var holds = ScreenshotHUDHolds()
        XCTAssertTrue(holds.begin(first, windows: [12]))
        // The first screenshot already ordered out the visible HUD.
        XCTAssertFalse(holds.begin(second, windows: []))
        XCTAssertFalse(holds.end(first))
        XCTAssertFalse(holds.end(stale))
        XCTAssertFalse(holds.end(first))
        XCTAssertEqual(holds.windowIDs, [12])
        XCTAssertTrue(holds.end(second))
        XCTAssertTrue(holds.windowIDs.isEmpty)
        XCTAssertFalse(holds.end(second))
    }

    func testHUDWindowExclusionRequiresExactIDAndProcess() {
        XCTAssertTrue(ScreenshotHUDHolds.excludes(12, owner: 100, ownPID: 100, passive: [12]))
        XCTAssertFalse(ScreenshotHUDHolds.excludes(12, owner: 101, ownPID: 100, passive: [12]))
        XCTAssertFalse(ScreenshotHUDHolds.excludes(12, owner: nil, ownPID: 100, passive: [12]))
        XCTAssertFalse(ScreenshotHUDHolds.excludes(13, owner: 100, ownPID: 100, passive: [12]))
        XCTAssertTrue(ScreenshotHUDHolds.excludes(13, owner: 101, ownPID: 100, passive: [12], explicitlyExcluded: [13]))
    }

    func testCodePreviewDoesNotExposePayloadOrReplaceExplicitActionsValue() {
        let payload = "https://example.invalid/fixture"
        var model = TextCaptureHUDModel(title: "Code Copied", subtitle: "QR / barcode", text: payload,
                                        links: [], barcodes: [payload], languageCode: nil, symbol: "qrcode",
                                        hidesCodePreview: true)
        XCTAssertFalse(model.previewText.contains(payload))
        XCTAssertEqual(model.text, payload)
        model.hidesCodePreview = false
        XCTAssertEqual(model.previewText, payload)
    }

    func testBarcodeIsNotLostInsideALongerNumber() {
        let text = "주문 912345\nSee https://example.org/a"
        let output = TextCaptureController.composeOutput(text: text, barcodes: ["1234", "https://example.org/a", "1234"])
        XCTAssertEqual(output, text + "\n1234")
        XCTAssertEqual(TextCaptureController.composeOutput(text: "", barcodes: ["  ", "\n"]), "")
        XCTAssertEqual(TextCaptureController.composeOutput(text: "매장\nA B", barcodes: ["A B"]), "매장\nA B")
    }

    func testTextCaptureWithCodeHidesOnlyThePayload() throws {
        let payload = "https://example.invalid/share?token=fixture"
        let ocr = "Meeting notes\nSee docs.example.com/agenda"
        let output = TextCaptureController.composeOutput(text: ocr, barcodes: [payload])
        let printed = try XCTUnwrap(URL(string: "https://docs.example.com/agenda"))
        let coded = try XCTUnwrap(URL(string: payload))
        let model = TextCaptureHUDModel(title: "Text Copied", subtitle: "", text: output, links: [printed, coded],
                                        barcodes: [payload], languageCode: nil, symbol: "checkmark.circle.fill",
                                        visibleText: TextCaptureController.composeOutput(text: ocr, barcodes: []))
        XCTAssertTrue(model.text.contains(payload))
        XCTAssertEqual(model.previewText, ocr)
        XCTAssertFalse(model.previewText.contains("token"))
        XCTAssertEqual(model.linkLabel(printed), "docs.example.com")
        XCTAssertEqual(model.linkLabel(coded), "Open detected link")
        XCTAssertFalse(model.linkHelp(coded).contains("token"))
    }
}
