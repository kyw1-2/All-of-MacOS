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

    // MARK: Search by meaning

    func testUnitVectorsCompareAsTheirCosines() {
        let a = [3.0, 4, 0], b = [0.0, 2, 1]
        XCTAssertEqual(ClipboardMeaningIndex.unit(a), [0.6, 0.8, 0])
        XCTAssertEqual(ClipboardMeaningIndex.similarity(ClipboardMeaningIndex.unit(a), ClipboardMeaningIndex.unit(b)),
                       ClipboardMeaningIndex.cosine(a, b), accuracy: 1e-6)
        XCTAssertEqual(ClipboardMeaningIndex.similarity(ClipboardMeaningIndex.unit([0, 0]), [1, 0]), 0)
    }

    func testTheVectorsGoWhenTheyArentNeeded() {
        let index = ClipboardMeaningIndex()
        let clips = ["The train leaves at nine", "Dinner with Mina on Friday"].map {
            ClipboardEntry.captured(items: [[NSPasteboard.PasteboardType.string.rawValue: Data($0.utf8)]],
                                    sourceName: "Notes", sourceBundleID: "com.apple.Notes", at: Date())
        }
        _ = index.rank("travel plans", in: clips)
        index.forget()
        XCTAssertEqual(index.kept, 0)
        XCTAssertNotNil(index.rank("travel plans", in: clips), "and are made again")
    }
}
