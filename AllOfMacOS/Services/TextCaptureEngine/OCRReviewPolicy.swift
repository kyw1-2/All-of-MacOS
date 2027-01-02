import AOMCore
import CoreGraphics
import Foundation

/// Opt-in review hints, not an accuracy guarantee. Geometry is the engine's
/// original-image pixels. A Live Text transcript has no corresponding Vision
/// confidence even when parallel Vision geometry exists.
enum OCRReviewPolicy {
    struct Line: Equatable, Identifiable {
        let id: Int
        let text: String
        let box: CGRect
        let score: Float?
        var checkNumbers: Bool { text.unicodeScalars.contains(where: CharacterSet.decimalDigits.contains) }
        var lowConfidence: Bool { score.map { $0 < 0.72 } ?? false }
    }

    static func lines(_ result: TextRecognitionResult) -> [Line] {
        result.lines.enumerated().map { index, line in
            let confidence: Float? = !result.usedLiveText && result.passCount > 0 && line.confidence.isFinite
                && (0...1).contains(line.confidence) ? line.confidence : nil
            return Line(id: index, text: line.text, box: line.box, score: confidence)
        }
    }

    /// The alternative transcript is a hint only. Formatting differences
    /// alone are not called recognizer disagreements.
    static func alternative(_ result: TextRecognitionResult) -> String? {
        guard !result.usedLiveText, let alternate = result.liveTextTranscript,
              normalized(alternate) != normalized(result.text), !normalized(alternate).isEmpty else { return nil }
        return alternate
    }

    private static func normalized(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    enum CopyDecision: Equatable {
        case unavailable, blank, confirmRevision(Int), copy
    }

    static func copyDecision(text: String, allowed: Bool, original: Int, current: Int, confirmed: Int?) -> CopyDecision {
        guard allowed else { return .unavailable }
        guard TextCaptureController.worthCopying(text) != nil else { return .blank }
        guard current == original || confirmed == current else { return .confirmRevision(current) }
        return .copy
    }
}
