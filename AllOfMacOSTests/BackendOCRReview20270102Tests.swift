import AOMCore
import CoreGraphics
@testable import AllOfMacOS
import XCTest

final class BackendOCRReview20270102Tests: XCTestCase {
    func testReviewHintsNeverInventConfidenceForLiveTranscript() {
        let box = CGRect(x: 4, y: 9, width: 80, height: 16)
        var result = TextRecognitionResult(text: "총액 12,300원", lines: [.init(text: "총액 12,300원", box: box, confidence: 0.6)],
                                           imageSize: CGSize(width: 120, height: 40), passCount: 2, usedLiveText: false,
                                           upscale: 1, inverted: false, liveTextTranscript: "총액 12,800원")
        let line = OCRReviewPolicy.lines(result)[0]
        XCTAssertEqual(line.box, box)
        XCTAssertTrue(line.lowConfidence)
        XCTAssertTrue(line.checkNumbers)
        XCTAssertEqual(OCRReviewPolicy.alternative(result), "총액 12,800원")
        result.usedLiveText = true
        XCTAssertNil(OCRReviewPolicy.lines(result)[0].score)
        XCTAssertNil(OCRReviewPolicy.alternative(result))
        result.usedLiveText = false
        result.liveTextTranscript = "총액\n12,300원"
        XCTAssertNil(OCRReviewPolicy.alternative(result))
    }

    func testOnlyCurrentClipboardRevisionCanBeConfirmed() {
        let text = "수정한 금액 12,300원"
        XCTAssertEqual(OCRReviewPolicy.copyDecision(text: text, allowed: true, original: 1, current: 1, confirmed: nil), .copy)
        XCTAssertEqual(OCRReviewPolicy.copyDecision(text: text, allowed: true, original: 1, current: 2, confirmed: nil), .confirmRevision(2))
        XCTAssertEqual(OCRReviewPolicy.copyDecision(text: text, allowed: true, original: 1, current: 3, confirmed: 2), .confirmRevision(3))
        XCTAssertEqual(OCRReviewPolicy.copyDecision(text: text, allowed: true, original: 1, current: 3, confirmed: 3), .copy)
        XCTAssertEqual(OCRReviewPolicy.copyDecision(text: text, allowed: false, original: 1, current: 1, confirmed: nil), .unavailable)
        XCTAssertEqual(OCRReviewPolicy.copyDecision(text: " \n", allowed: true, original: 1, current: 1, confirmed: nil), .blank)
    }
}
