import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.2 (re-review 03-4, 03-12): the clipboard's pictures and its search by
/// meaning did more than they had to.
final class AOM92ClipboardPictureTests: XCTestCase {
    private func pass(_ texts: [String]) -> OCRPass {
        OCRPass(label: "fast", observations: texts.map {
            OCRPassObservation(text: $0, box: CGRect(x: 0, y: 0, width: 80, height: 24), confidence: 0.9, tokens: [])
        })
    }

    func testAPictureWithoutTextIsDoneAfterThePassThatSaysSo() {
        XCTAssertTrue(TextRecognitionEngine.seesNothing(pass([]), imageHeight: 800))
        XCTAssertFalse(TextRecognitionEngine.seesNothing(pass([]), imageHeight: 60), "a small one is looked at again, enlarged")
        XCTAssertFalse(TextRecognitionEngine.seesNothing(pass(["??"]), imageHeight: 800), "something is there: every pass has a word")
        XCTAssertFalse(TextRecognitionOptions().trustsNothingFound)
        XCTAssertFalse(ClipboardImageText.indexingOptions.trustsNothingFound, "Copy Text from a region keeps trying")
    }
}
