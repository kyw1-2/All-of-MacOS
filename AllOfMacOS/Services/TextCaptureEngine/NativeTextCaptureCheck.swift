import AOMCore
import CoreGraphics
import CoreText
import Foundation

/// A fixed, local fixture for checking the shipped recognizer on a real Mac.
/// Does not read the screen, clipboard, settings, user files or network.
enum NativeTextCaptureCheck {
    static func image(korean: Bool = false) -> CGImage? {
        guard let ctx = AOMBitmap.context(width: 720, height: 130) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 720, height: 130))
        let font = CTFontCreateWithName((korean ? "AppleSDGothicNeo-Regular" : "Helvetica") as CFString, 48, nil)
        let line = NSAttributedString(string: korean ? "화면 캡처 2048" : "Native capture 2048", attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)
        ])
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: 24, y: 48)
        CTLineDraw(CTLineCreateWithAttributedString(line), ctx)
        return ctx.makeImage()
    }

    static func matches(_ text: String, korean: Bool = false) -> Bool {
        if korean { return text.filter { !$0.isWhitespace }.contains("화면캡처2048") }
        return text.localizedCaseInsensitiveContains("Native capture") && text.contains("2048")
    }

    static func recognize(_ sample: CGImage, korean: Bool = false) async throws -> TextRecognitionResult {
        var options = TextRecognitionOptions()
        options.languages = korean ? ["ko-KR", "en-US"] : ["en-US"]
        return try await TextCaptureInstant.recognize(sample, options: options)
    }

    /// The installed bundle's entry point, before the single-instance check.
    /// Only the fixed result and recognition route are printed, never a user's text.
    static func run(korean: Bool = false) -> Never {
        guard let sample = image(korean: korean) else { exit(1) }
        let receipt = AOMLocked<(ok: Bool, route: String)?>(nil)
        let task = Task {
            do {
                let result = try await recognize(sample, korean: korean)
                receipt.value = (matches(result.text, korean: korean), result.usedLiveText ? "Live Text" : "Vision")
            } catch { receipt.value = (false, "unavailable") }
        }
        let deadline = Date().addingTimeInterval(30)
        repeat {
            if let result = receipt.value {
                print("Native text fixture: \(result.ok ? "PASS" : "FAIL") (\(result.route))")
                exit(result.ok ? 0 : 1)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        } while Date() < deadline
        task.cancel()
        fputs("Native text fixture: timed out\n", stderr)
        exit(1)
    }
}
