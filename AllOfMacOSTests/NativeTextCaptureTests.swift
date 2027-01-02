import AOMCore
import CoreGraphics
import CoreText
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
        let ctx = try XCTUnwrap(AOMBitmap.context(width: 720, height: 130))
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 720, height: 130))
        let font = CTFontCreateWithName("Helvetica" as CFString, 48, nil)
        let line = NSAttributedString(string: "Native capture 2048", attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)
        ])
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: 24, y: 48)
        CTLineDraw(CTLineCreateWithAttributedString(line), ctx)
        let image = try XCTUnwrap(ctx.makeImage())
        var options = TextRecognitionOptions()
        options.languages = ["en-US"]
        let result = try await TextCaptureInstant.recognize(image, options: options)
        XCTAssertTrue(result.text.localizedCaseInsensitiveContains("Native capture"))
        XCTAssertTrue(result.text.contains("2048"))
    }
}
