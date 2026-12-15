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
}
