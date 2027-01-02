import AppKit
import Vision

/// Kept separate from FoundationModels because SDK 27's optional
/// Vision/FoundationModels cross-import overlay is not shipped by every SDK.
public enum ClipboardScreenContextOCR {
    public static func recognize(_ image: CGImage) async -> String {
        await recognizeIfAvailable(image) ?? ""
    }

    /// An unsuccessful OCR request is not proof that the image contains no text.
    public static func recognizeIfAvailable(_ image: CGImage) async -> String? {
        await Task.detached(priority: .utility) { () -> String? in
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .fast
            request.usesLanguageCorrection = false
            do { try VNImageRequestHandler(cgImage: image, options: [:]).perform([request]) }
            catch { return nil }
            return String((request.results ?? []).prefix(80).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n").prefix(4_000))
        }.value
    }
}
