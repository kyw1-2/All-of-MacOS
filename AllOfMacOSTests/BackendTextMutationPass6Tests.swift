import ApplicationServices
@testable import AllOfMacOS
import XCTest

final class BackendTextMutationPass6Tests: XCTestCase {
    func testMutationRequiresSameFieldAndKnownRangeAndVerifiedNonprivateSelection() {
        let range = TextSelectionRange(location: 4, length: 4)
        var observed = TextSelectionAttributes(role: "AXTextArea", selectedText: "same", isSettable: true,
                                               range: range, isVerifiedContext: true)
        XCTAssertTrue(TextSelectionReader.matchesMutation(text: "same", range: range, sameElement: true, attributes: observed))
        XCTAssertFalse(TextSelectionReader.matchesMutation(text: "same", range: range, sameElement: false, attributes: observed))
        XCTAssertFalse(TextSelectionReader.matchesMutation(text: "same", range: range, sameElement: true, attributes: observed,
                                                           cancelled: true))
        // Identical text at a different occurrence is a different selection.
        observed.range = TextSelectionRange(location: 12, length: 4)
        XCTAssertFalse(TextSelectionReader.matchesMutation(text: "same", range: range, sameElement: true, attributes: observed))
        observed.range = nil
        XCTAssertFalse(TextSelectionReader.matchesMutation(text: "same", range: range, sameElement: true, attributes: observed))
        XCTAssertTrue(TextSelectionReader.matchesMutation(text: "same", range: nil, sameElement: true, attributes: observed))
        observed.isVerifiedContext = false
        XCTAssertFalse(TextSelectionReader.matchesMutation(text: "same", range: nil, sameElement: true, attributes: observed))
        observed.isVerifiedContext = true
        observed.subrole = "AXSecureTextField"
        XCTAssertFalse(TextSelectionReader.matchesMutation(text: "same", range: nil, sameElement: true, attributes: observed))
        observed.subrole = nil
        observed.selectedText = nil
        XCTAssertFalse(TextSelectionReader.matchesMutation(text: "same", range: nil, sameElement: true, attributes: observed))
    }

    func testOnlyExplicitUnsupportedAXWriteAllowsFallback() {
        for error in [AXError.attributeUnsupported, .notImplemented] {
            XCTAssertEqual(TextSelectionReader.writeDisposition(error, original: "x", replacement: "y", readback: nil), .rejected)
        }
        for error in [AXError.cannotComplete, .failure, .invalidUIElement] {
            XCTAssertEqual(TextSelectionReader.writeDisposition(error, original: "x", replacement: "y", readback: nil), .unconfirmed)
        }
        XCTAssertEqual(TextSelectionReader.writeDisposition(.success, original: "x", replacement: "y", readback: nil), .unconfirmed)
        XCTAssertEqual(TextSelectionReader.writeDisposition(.success, original: "x", replacement: "y", readback: "x"), .unconfirmed)
        XCTAssertEqual(TextSelectionReader.writeDisposition(.success, original: "x", replacement: "y", readback: ""), .replaced)
    }

    func testCutReceiptRejectsUnrelatedOrUnstableClipboardUpdate() {
        XCTAssertTrue(TextActionPerformer.cutReceipt(expected: "selected", actual: "selected", stable: true))
        XCTAssertFalse(TextActionPerformer.cutReceipt(expected: "selected", actual: "other", stable: true))
        XCTAssertFalse(TextActionPerformer.cutReceipt(expected: "selected", actual: nil, stable: true))
        XCTAssertFalse(TextActionPerformer.cutReceipt(expected: "selected", actual: "selected", stable: false))
    }
}
