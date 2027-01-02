import AOMCore
import Foundation
import CoreGraphics
import ImageIO
import Vision

/// Optical character recognition over a captured image, on device.
///
/// This is the single entry point every OCR consumer in AOM uses (Capture
/// Text, All-In-One "Capture Text", Quick Access and Pin "Extract Text",
/// Copy Text From Last Capture, Smart Highlighter, the clipboard image
/// index). The pipeline itself lives in `TextRecognitionEngine`
/// (TextCaptureEngine.swift): Vision multi-pass per script group fused with
/// VisionKit Live Text, adaptive upscaling, dark-capture inversion, and
/// layout-aware post-processing. Nothing leaves the Mac and no model is
/// bundled — both frameworks ship with macOS.
enum TextRecognitionService {
    enum OCRError: LocalizedError {
        case requestFailed(String)

        var errorDescription: String? {
            switch self {
            case .requestFailed(let reason): return "Text recognition failed: \(reason)"
            }
        }
    }

    /// Recognizes text in `image` using the user's Text Recognition settings.
    ///
    /// - Parameters:
    ///   - keepsLineBreaks: true keeps the visual lines; false re-flows them
    ///     into paragraphs (script-aware: no spaces inserted between
    ///     Chinese/Japanese lines).
    ///   - languages: optional explicit language priority (Vision codes),
    ///     overriding the settings.
    static func recognize(_ image: CGImage, keepsLineBreaks: Bool = true,
                          languages: [String] = []) async throws -> String {
        var options = TextRecognitionOptions.fromSettings(keepsLineBreaks: keepsLineBreaks)
        if !languages.isEmpty { options.languages = languages }
        return try await recognize(image, options: options).text
    }

    /// Detailed OCR requests share work only for the same immutable CGImage
    /// instance and exact options, while that request is in flight. Distinct
    /// crops may share a backing data provider, which is not image identity.
    /// No completed text or images are retained by this gate.
    static func recognize(_ image: CGImage, options: TextRecognitionOptions) async throws -> TextRecognitionResult {
        try Task.checkCancellation()
        let key = OCRRequestKey(image: image, options: options)
        let result = try await requests.value(for: key) { try await recognizeUncached(image, options: options) }
        try Task.checkCancellation()
        return result
    }

    /// Instant text uses a different pipeline (no per-token geometry), but
    /// must share the same admission budget as detailed OCR.
    static func recognizeInstant(_ image: CGImage, options: TextRecognitionOptions) async throws -> TextRecognitionResult {
        guard options.prefersSpeed else { return try await recognize(image, options: options) }
        try Task.checkCancellation()
        let key = OCRRequestKey(image: image, options: options, path: .instant)
        let result = try await requests.value(for: key) {
            try await TextCaptureInstant.recognizeUncached(image, options: options)
        }
        try Task.checkCancellation()
        return result
    }

    private static let requests = CoalescingRequests<OCRRequestKey, TextRecognitionResult>(maximumInFlight: 12)

    private static func recognizeUncached(_ image: CGImage, options: TextRecognitionOptions) async throws -> TextRecognitionResult {
        do {
            return try await TextRecognitionEngine.recognize(image, options: options)
        } catch let error as TextRecognitionEngine.EngineError {
            throw OCRError.requestFailed(error.errorDescription ?? "unknown error")
        }
    }

    /// Recognizes QR-code payloads without network access, using Vision.
    static func detectQRCodes(_ image: CGImage) async throws -> [String] {
        do {
            return try await TextRecognitionEngine.detectBarcodes(image, symbologies: [.qr]).map(\.payload)
        } catch is CancellationError { throw CancellationError() }
        catch {
            throw OCRError.requestFailed(error.localizedDescription)
        }
    }

    /// Every barcode symbology Vision reads (QR, Aztec, Data Matrix, PDF417,
    /// EAN/UPC, Code 39/93/128, ITF…), de-duplicated in detection order.
    static func detectBarcodes(_ image: CGImage) async throws -> [TextCaptureBarcode] {
        do {
            return try await TextRecognitionEngine.detectBarcodes(image)
        } catch is CancellationError { throw CancellationError() }
        catch {
            throw OCRError.requestFailed(error.localizedDescription)
        }
    }

    /// Recognizes text and returns per-line boxes, for callers that need to
    /// know where the text was as well as what it said. Boxes use Vision's
    /// normalised, bottom-left-origin convention, as before.
    static func recognizeWithLayout(_ image: CGImage) async throws -> [(text: String, box: CGRect)] {
        let result = try await recognize(image, options: .fromSettings())
        let width = max(1, result.imageSize.width), height = max(1, result.imageSize.height)
        return result.lines.map { line in
            (line.text, CGRect(x: line.box.minX / width, y: 1 - line.box.maxY / height,
                               width: line.box.width / width, height: line.box.height / height))
        }
    }

    /// Normalised (bottom-left origin) boxes of recognised lines containing
    /// `query`, case-insensitively — the Smart Highlighter's search.
    static func boxes(matching query: String, in image: CGImage, limit: Int = 100) async throws -> [CGRect] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        let compactNeedle = needle.filter { !$0.isWhitespace }
        return try await recognizeWithLayout(image).filter { item in
            item.text.localizedCaseInsensitiveContains(needle)
                || item.text.filter { !$0.isWhitespace }.localizedCaseInsensitiveContains(compactNeedle)
        }.prefix(limit).map(\.box)
    }

}

/// The table key retains CGImage until completion removes it, covering
/// even the actor turn between task completion and slot cleanup.
struct OCRRequestKey: Hashable {
    enum Path: Hashable { case detailed, instant }
    private let image: CGImage
    let options: TextRecognitionOptions
    let path: Path

    init(image: CGImage, options: TextRecognitionOptions, path: Path = .detailed) {
        self.image = image
        self.options = options
        self.path = path
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.image === rhs.image && lhs.options == rhs.options && lhs.path == rhs.path
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(image))
        hasher.combine(options)
        hasher.combine(path)
    }
}
