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

    func testCancelledRankingsStillBoundTheVectorCache() {
        let index = ClipboardMeaningIndex()
        defer { index.forget() }
        for _ in 0..<2 {
            // Single letters take the no-vector path without loading a system model.
            let clips = (0..<3_201).map { _ in ClipboardEntry(title: "x", text: "x", items: []) }
            var checks = 0
            let result = index.rank("query", in: clips, queryVector: { _, _ in [1] }, cancelled: {
                checks += 1
                return checks == 51
            })
            XCTAssertNil(result)
            XCTAssertEqual(checks, 51)
            XCTAssertEqual(index.kept, 3_200)
        }
    }

    func testTheVectorsGoWhenTheyArentNeeded() {
        let index = ClipboardMeaningIndex()
        let clips = ["The train leaves at nine", "Dinner with Mina on Friday"].map {
            ClipboardEntry.captured(items: [[NSPasteboard.PasteboardType.string.rawValue: Data($0.utf8)]],
                                    sourceName: "Notes", sourceBundleID: "com.apple.Notes", at: Date())
        }
        _ = index.rank("travel plans", in: clips)
        // None on a Mac without the language's model, which goes by the words (9.3.1).
        let made = index.kept
        index.forget()
        XCTAssertEqual(index.kept, 0)
        XCTAssertNotNil(index.rank("travel plans", in: clips))
        XCTAssertEqual(index.kept, made, "and are made again")
    }

    /// 9.2: a card is drawn again when its own item looks different.
    func testACardComparesItsOwnItem() {
        let entry = ClipboardEntry(title: "A", text: "one", items: [["public.utf8-plain-text": Data("one".utf8)]])
        XCTAssertTrue(entry.looksLike(entry))
        func differs(_ change: (inout ClipboardEntry) -> Void, line: UInt = #line) {
            var other = entry
            change(&other)
            XCTAssertFalse(entry.looksLike(other), line: line)
        }
        differs { $0.title = "B" }
        differs { $0.pinboardIDs = [UUID()] }
        differs { $0.tags = ["work"] }
        differs { $0.note = "why" }
        differs { $0.lastCopiedAt = $0.lastCopiedAt.addingTimeInterval(1) }
        differs { $0.expiresAt = Date() }
        differs { $0.recognizedText = "seen" }
        differs { $0.contentRevision = UUID() }
    }

    /// 9.2: the slots are made once. What a re-read says is counted on top.
    func testAReReadDecidesBetweenTwoReadings() {
        func pass(_ label: String, _ group: TextScriptGroup?, _ text: String, y: CGFloat = 0, confidence: Float) -> OCRPass {
            let box = CGRect(x: 0, y: y, width: 80, height: 24)
            return OCRPass(label: label, group: group, observations: [
                OCRPassObservation(text: text, box: box, confidence: confidence, tokens: [OCRToken(text: text, box: box)])
            ])
        }
        let passes = [pass("ko", .hangul, "한국어", confidence: 0.6), pass("en", .latin, "Hangul", confidence: 0.7),
                      pass("en2", .latin, "Below", y: 40, confidence: 0.7)]
        let slots = TextRecognitionFusion.slots(passes)
        XCTAssertEqual(slots.count, 2, "a line below is a run of its own")
        let disputed = TextRecognitionFusion.disputedRegions(slots)
        XCTAssertEqual(disputed, [CGRect(x: 0, y: 0, width: 80, height: 24)])
        XCTAssertEqual(TextRecognitionFusion.fuse(passes, slots: slots).map(\.text), ["Hangul", "Below"])
        XCTAssertEqual(TextRecognitionFusion.fuse(passes).map(\.text), ["Hangul", "Below"], "made here when none are given")
        XCTAssertEqual(TextRecognitionFusion.fuse(passes, slots: slots, regionHints: [(disputed[0], "한국어")]).map(\.text),
                       ["한국어", "Below"])
    }

    /// 9.2: with a paste stack open only V with ⌘ waits for AOM.
    func testAPasteStackAsksAboutPastesOnly() {
        let plan = KeyTapPlan(bound: ClipboardStackPasteMonitor.chords)
        func key(_ code: UInt16, _ flags: CGEventFlags = []) -> KeyTapKey { KeyTapKey(kind: .down, keyCode: code, flags: flags, text: "v") }
        XCTAssertEqual(plan.route(key(9, .maskCommand)), .judge)
        XCTAssertEqual(plan.route(key(9, [.maskCommand, .maskShift])), .judge)
        XCTAssertEqual(plan.route(key(9)), .pass, "typing a v")
        XCTAssertEqual(plan.route(key(9, .maskControl)), .pass)
        XCTAssertEqual(plan.route(key(0, .maskCommand)), .pass)
        XCTAssertEqual(ClipboardStackPasteMonitor.chords.count, 8)
    }
}
