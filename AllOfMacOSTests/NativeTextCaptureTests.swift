import AOMCore
import CoreGraphics
import Vision
import VisionKit
@testable import AllOfMacOS
import XCTest

final class NativeTextCaptureTests: XCTestCase {
    func testLiveTextUsesThePrimaryLanguageAndAvailableLocaleSpellings() {
        let o = TextRecognitionOptions()
        XCTAssertEqual(TextCaptureInstant.nativeLocales(options: o, languages: ["en-GB", "de-DE", "en-US"],
                                                         supported: ["de", "en-US"]), ["en-US", "de"])
        XCTAssertEqual(TextCaptureInstant.nativeLocales(options: o, languages: ["ko-KR", "en-US"],
                                                         supported: ["en-US", "ko"]), ["ko", "en-US"])
        XCTAssertEqual(TextCaptureInstant.nativeLocales(options: o, languages: ["zh-TW"],
                                                         supported: ["zh-Hans", "zh-Hant"]), ["zh-Hant"])
        XCTAssertNil(TextCaptureInstant.nativeLocales(options: o, languages: ["zh-Hant"], supported: ["zh-Hans"]))
        XCTAssertNil(TextCaptureInstant.nativeLocales(options: o, languages: ["ko-KR", "en-US"], supported: ["en-US"]))
        XCTAssertNil(TextCaptureInstant.nativeLocales(options: o, languages: ["ko-KR"], supported: []))
    }

    func testAutomaticHonorsVisionOnlyRecognitionSettings() {
        var options = TextRecognitionOptions()
        func locales() -> [String]? {
            TextCaptureInstant.nativeLocales(options: options, languages: ["en-US"], supported: ["en-US"])
        }
        options.usesLanguageCorrection = false
        XCTAssertNil(locales())
        options.usesLanguageCorrection = true
        options.customWords = ["AOM"]
        XCTAssertNil(locales())
        options.engine = .liveText
        XCTAssertEqual(locales(), ["en-US"])
        options.customWords = []
        options.engine = .vision
        XCTAssertNil(locales())
    }

    func testNativeSuccessDoesNotStartVision() async throws {
        let result = try await TextCaptureInstant.read(locales: ["ko"]) { codes in
            XCTAssertEqual(codes, ["ko"])
            return "한글"
        } vision: {
            XCTFail("The first transcript was usable")
            return "fallback"
        }
        XCTAssertEqual(result, "한글")
    }

    func testMissingNativeResultFallsBackOnlyOnce() async throws {
        var calls: [String] = []
        let result = try await TextCaptureInstant.read(locales: ["en-US"]) { _ -> String? in
            calls.append("live")
            return nil
        } vision: {
            calls.append("vision")
            return "screen"
        }
        XCTAssertEqual(result, "screen")
        XCTAssertEqual(calls, ["live", "vision"])
    }

    func testNativeTranscriptBecomesCopyableTextWithoutInventedVisionGeometry() throws {
        let size = CGSize(width: 180, height: 70)
        var options = TextRecognitionOptions()
        options.keepsLineBreaks = true
        let result = try XCTUnwrap(TextCaptureInstant.transcriptResult("안녕하세요\nNative capture 2048", size: size, options: options))
        XCTAssertEqual(result.text, "안녕하세요\nNative capture 2048")
        XCTAssertTrue(result.usedLiveText)
        XCTAssertTrue(result.lines.isEmpty)
        XCTAssertEqual(result.imageSize, size)
        XCTAssertNil(TextCaptureInstant.transcriptResult(" \n ", size: size, options: options))
    }

    func testUnsupportedDeviceSkipsLiveText() async throws {
        let result = try await TextCaptureInstant.read(locales: nil) { _ -> String? in
            XCTFail("Unavailable Live Text was invoked")
            return nil
        } vision: { "vision" }
        XCTAssertEqual(result, "vision")
    }

    func testCancellationBetweenEnginesDoesNotRetry() async {
        let request = Task {
            try await TextCaptureInstant.read(locales: ["en-US"]) { _ -> String? in
                withUnsafeCurrentTask { $0?.cancel() }
                return nil
            } vision: {
                XCTFail("Cancelled native request started a new recognition")
                return "late"
            }
        }
        do { _ = try await request.value; XCTFail("Cancelled request returned a result") }
        catch { XCTAssertTrue(error is CancellationError) }
    }

    func testNativeTextShortcutUsesRegionSelectionWithoutClipboardDestination() {
        let target = URL(fileURLWithPath: "/tmp/region with spaces.png")
        XCTAssertEqual(TextCaptureSelection.arguments(for: target, regionOnly: true),
                       ["-i", "-s", "-x", "-t", "png", target.path])
        XCTAssertEqual(TextCaptureSelection.arguments(for: target, regionOnly: false),
                       ["-i", "-x", "-t", "png", target.path])
    }

    func testCancelledSelectorRemovesItsPrivateDirectory() async throws {
        var directory: URL?
        do {
            _ = try await TextCaptureSelection.capture(regionOnly: true) { output, regionOnly in
                XCTAssertTrue(regionOnly)
                let folder = output.deletingLastPathComponent()
                directory = folder
                let attrs = try FileManager.default.attributesOfItem(atPath: folder.path)
                XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o700)
                // Escape: the system selector left no file.
            }
            XCTFail("A cancelled selection returned an image")
        } catch CaptureError.cancelled {}
        let removed = try XCTUnwrap(directory)
        XCTAssertFalse(FileManager.default.fileExists(atPath: removed.path))
    }

    // Runs through the same service as the shortcut, using generated pixels.
    // No live screen, Screen Recording permission or real clipboard needed.
    func testInstantEntryPointRecognizesLocalText() async throws {
        let image = try XCTUnwrap(NativeTextCaptureCheck.image())
        do {
            let result = try await NativeTextCaptureCheck.recognize(image)
            XCTAssertTrue(NativeTextCaptureCheck.matches(result.text), "Unexpected generated-fixture transcript")
        } catch {
            // Some hosted macOS VMs advertise recognition but neither stock
            // Apple API can read even a generated black-on-white image. Don't
            // mask a product failure: check both stock APIs independently, on
            // the same pixels, and require the precise reference-engine error.
            guard ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true",
                  error.localizedDescription.contains("CRImageReaderError error 9") else { throw error }
            let original = error
            if ImageAnalyzer.isSupported {
                let stockLive = await TextAnalysisDeadline<String>.run(seconds: 10) {
                    let analyzer = ImageAnalyzer()
                    var config = ImageAnalyzer.Configuration(.text)
                    config.locales = ["en-US"]
                    return try? await analyzer.analyze(image, orientation: .up, configuration: config).transcript
                }
                if let stockLive, NativeTextCaptureCheck.matches(stockLive) { throw original }
            }
            let stockVision = VNRecognizeTextRequest()
            stockVision.recognitionLevel = .accurate
            stockVision.revision = VNRecognizeTextRequest.currentRevision
            stockVision.recognitionLanguages = ["en-US"]
            stockVision.automaticallyDetectsLanguage = true
            do {
                try VNImageRequestHandler(cgImage: image, options: [:]).perform([stockVision])
            } catch let reference as NSError where reference.domain == "TextRecognition.CRImageReaderError" && reference.code == 9 {
                print("Hosted fixture: stock Apple OCR unavailable (CRImageReaderError 9); the installed bundle's hardware self-test remains required.")
                return
            }
            throw original
        }
    }
}
