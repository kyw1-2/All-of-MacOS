import Foundation
import XCTest
import AOMTextProcessing
@testable import AllOfMacOS

final class AOMTextProcessingBoundaryTests: XCTestCase {
    func testRecognitionGetsASnapshotRatherThanLiveAppSettings() throws {
        let suite = "AOMTextBoundary-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = TextCaptureSettings(defaults: defaults)
        settings.keepsLineBreaks = false
        settings.engine = .vision
        settings.customWordsText = "AOM, 서울\n東京"
        settings.prefersFastRecognition = false
        settings.joinsHyphenatedWords = false
        settings.usesLanguageCorrection = false
        let snapshot = TextRecognitionOptions.fromSettings(settings, keepsLineBreaks: true)
        settings.engine = .automatic
        settings.customWordsText = ""
        XCTAssertEqual(snapshot.engine, .vision)
        XCTAssertEqual(snapshot.customWords, ["AOM", "서울", "東京"])
        XCTAssertEqual(snapshot.languages, settings.recognitionLanguages)
        XCTAssertTrue(snapshot.keepsLineBreaks)
        XCTAssertFalse(settings.keepsLineBreaks)
        XCTAssertFalse(snapshot.prefersSpeed)
        XCTAssertFalse(snapshot.joinsHyphenatedWords)
        XCTAssertFalse(snapshot.usesLanguageCorrection)
        XCTAssertEqual(snapshot.maximumScriptPasses, 4)
    }

    func testTextAlgorithmsAreUsableWithoutAnAppController() {
        XCTAssertEqual(TextSpacing.lineJoinSeparator("지금", "시작"), " ")
        XCTAssertEqual(TextSpacing.lineJoinSeparator("東", "京"), "")
        XCTAssertEqual(ScratchpadMath.answers(in: "6 * 7 =").first?.answer, "42")
        XCTAssertEqual(PaletteTextDiff.changes("서울", "도쿄").count, 1)
    }
}
