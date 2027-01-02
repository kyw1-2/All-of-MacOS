import AOMCore
import Foundation
import AppKit
import UniformTypeIdentifiers

/// What happens after pixels for Capture Text exist: recognition, barcode
/// reading, clipboard (replace or append), sound, result HUD and speech.
///
/// The selection and the pixel grab stay in `CaptureCoordinator`; every text
/// entry point (menu, All-In-One "Capture Text", shortcuts, clipboard image)
/// funnels into `deliver` so they all behave identically.
@MainActor
final class TextCaptureController {
    static let shared = TextCaptureController()

    var settings: TextCaptureSettings = .shared
    var pasteboard: NSPasteboard = .general

    struct Outcome: Equatable {
        var copiedText: String
        var appended: Bool
        var links: [URL]
        var barcodes: [String]
    }

    // MARK: - Pure helpers

    /// The recognised text plus barcode payloads that are not already part
    /// of it (a QR code next to its own printed URL is not duplicated).
    nonisolated static func composeOutput(text: String, barcodes: [String]) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !barcodes.isEmpty else { return trimmed }
        // A short code can be a substring of an unrelated order number or URL.
        // Only a complete printed value counts as the same payload.
        var seen = Set(trimmed.split(whereSeparator: \.isWhitespace).map(String.init))
        seen.formUnion(trimmed.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) })
        // An address printed at the end of a sentence or in brackets is the same one.
        seen.formUnion(trimmed.split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: .punctuationCharacters) })
        seen.insert(trimmed)
        let extra = barcodes.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && seen.insert($0).inserted }
        if trimmed.isEmpty { return extra.joined(separator: "\n") }
        return extra.isEmpty ? trimmed : trimmed + "\n" + extra.joined(separator: "\n")
    }

    /// 9.0-t (TextSniper): recognised text worth a copy. Spaces and line
    /// breaks are no result, and no result never takes the place of what was
    /// copied last.
    nonisolated static func worthCopying(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// What an empty result says, wherever text is read.
    nonisolated static let nothingFound = "Nothing was copied; your last copy is still there."

    /// Additive clipboard: append to the clipboard's current text on a new line.
    nonisolated static func clipboardText(for output: String, existing: String?, additive: Bool) -> (text: String, appended: Bool) {
        guard additive, let existing, !existing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return (output, false)
        }
        let separator = existing.hasSuffix("\n") ? "" : "\n"
        return (existing + separator + output, true)
    }

    // MARK: - Delivery

    /// Recognises `image` and delivers the result. Returns nil when nothing
    /// was found (after telling the user).
    @discardableResult
    func deliver(image: CGImage, keepsLineBreaks: Bool? = nil, anchor: CGRect? = nil,
                 clipboardRevision: Int? = nil) async throws -> Outcome? {
        let options = TextRecognitionOptions.fromSettings(settings, keepsLineBreaks: keepsLineBreaks)
        let started = Date()
        let clipboardBefore = clipboardRevision ?? pasteboard.changeCount
        let hud = TextCaptureHUDController.shared
        hud.beginRecognition()
        defer { hud.endRecognition() }
        let readsBarcodes = settings.readsBarcodes
        async let codes: [String] = readsBarcodes
            ? ((try? await TextRecognitionService.detectBarcodes(image)) ?? []).map(\.payload) : []
        let result = try await TextCaptureInstant.recognize(image, options: options)
        let barcodes = await codes
        guard !Task.isCancelled, !ScreenLock.isLocked else { return nil }
        guard clipboardRevision != nil || ScreenCaptureService.hasPermission else { throw CaptureError.permissionDenied }
        CaptureCoordinator.textLog.info("recognition=\(Int(Date().timeIntervalSince(started) * 1000), privacy: .public)ms passes=\(result.passCount, privacy: .public) live=\(result.usedLiveText, privacy: .public)")
        let output = Self.composeOutput(text: result.text, barcodes: barcodes)
        guard !output.isEmpty else {
            if settings.playsSound { AOMSystemSound.play("Funk") }
            GestureHUD.shared.show(title: "No Text Detected", detail: Self.nothingFound)
            return nil
        }
        guard clipboardUnchanged(since: clipboardBefore) else { return nil }
        let existing = pasteboard.string(forType: .string)
        let clip = Self.clipboardText(for: output, existing: existing,
                                      additive: clipboardRevision == nil && settings.additiveClipboard)
        guard clipboardUnchanged(since: clipboardBefore) else { return nil }
        pasteboard.clearContents()
        guard pasteboard.setString(clip.text, forType: .string) else {
            throw CaptureError.captureFailed("The recognized text could not be copied to the clipboard.")
        }

        let copied = Date()
        let links = settings.detectsLinks ? TextPostProcessor.links(in: output) : []
        if settings.playsSound { AOMSystemSound.play("Pop") }
        let outcome = Outcome(copiedText: output, appended: clip.appended, links: links, barcodes: barcodes)
        let linked = Date()
        present(outcome, result: result, anchor: anchor)
        CaptureCoordinator.textLog.info("deliver links+sound=\(Int(linked.timeIntervalSince(copied) * 1000), privacy: .public)ms hud=\(Int(Date().timeIntervalSince(linked) * 1000), privacy: .public)ms")
        if settings.speaksResult { TextCaptureSpeech.shared.speak(output, languageCode: result.detectedLanguage) }
        return outcome
    }

    /// Explicit review uses full local line geometry and never delivers,
    /// speaks, logs, or copies the result. The fast OCR command is unchanged.
    func recognizeForReview(image: CGImage) async throws -> TextRecognitionResult {
        var options = TextRecognitionOptions.fromSettings(settings)
        options.prefersSpeed = false
        let hud = TextCaptureHUDController.shared
        hud.beginRecognition()
        defer { hud.endRecognition() }
        return try await TextRecognitionService.recognize(image, options: options)
    }

    /// 7.61 (line audit W21): whether nothing was copied while the image was
    /// read. If something was, it stays on the clipboard — the result
    /// neither replaces it nor adds to it — and the HUD says so.
    private func clipboardUnchanged(since changeCount: Int) -> Bool {
        guard pasteboard.changeCount != changeCount else { return true }
        GestureHUD.shared.show(title: "Couldn't Copy", detail: "You copied something else while AOM was reading. Capture again to copy the text.")
        return false
    }

    private func present(_ outcome: Outcome, result: TextRecognitionResult, anchor: CGRect?) {
        let characters = TextCaptureHUDModel.characters(outcome.copiedText.count)
        let title = outcome.appended ? "Added to Clipboard" : "Text Copied"
        guard settings.showsResultHUD else {
            GestureHUD.shared.show(title: title, detail: characters)
            return
        }
        var details = [characters]
        if let code = result.detectedLanguage {
            details.append(Locale.current.localizedString(forLanguageCode: code) ?? code)
        }
        if result.usedLiveText { details.append("Live Text") }
        // Draw the recognized text and its links; leave out only payloads
        // that came from a QR or barcode alone (the copy still has them).
        let recognized = outcome.barcodes.isEmpty ? nil : Self.composeOutput(text: result.text, barcodes: [])
        let model = TextCaptureHUDModel(title: title, subtitle: details.joined(separator: " · "),
                                        text: outcome.copiedText, links: outcome.links,
                                        barcodes: outcome.barcodes, languageCode: result.detectedLanguage,
                                        symbol: outcome.appended ? "text.badge.plus" : "checkmark.circle.fill",
                                        hidesCodePreview: recognized?.isEmpty == true, visibleText: recognized)
        TextCaptureHUDController.shared.show(model, anchor: anchor, duration: settings.hudDuration)
    }

    // MARK: - QR / barcodes

    /// "Read QR / Barcode": copies every payload, one per line.
    @discardableResult
    func deliverBarcodes(image: CGImage, anchor: CGRect? = nil) async -> [String] {
        let clipboardBefore = pasteboard.changeCount
        let codes = ((try? await TextRecognitionService.detectBarcodes(image)) ?? []).map(\.payload).filter { Self.worthCopying($0) != nil }
        guard !Task.isCancelled, !ScreenLock.isLocked, ScreenCaptureService.hasPermission else { return [] }
        guard !codes.isEmpty else {
            if settings.playsSound { AOMSystemSound.play("Funk") }
            GestureHUD.shared.show(title: "No QR/Bar Code Detected", detail: Self.nothingFound)
            return []
        }
        guard clipboardUnchanged(since: clipboardBefore) else { return [] }
        let text = codes.joined(separator: "\n")
        let clip = Self.clipboardText(for: text, existing: pasteboard.string(forType: .string),
                                      additive: settings.additiveClipboard)
        pasteboard.clearContents()
        guard pasteboard.setString(clip.text, forType: .string) else {
            GestureHUD.shared.show(title: "Couldn't Copy", detail: "The recognized codes could not be copied to the clipboard.")
            return []
        }
        if settings.playsSound { AOMSystemSound.play("Pop") }
        let links = settings.detectsLinks ? TextPostProcessor.links(in: text) : []
        if settings.showsResultHUD {
            let model = TextCaptureHUDModel(title: codes.count == 1 ? "Code Copied" : "\(codes.count) Codes Copied",
                                            subtitle: "QR / barcode", text: text, links: links, barcodes: [],
                                            languageCode: nil, symbol: "qrcode", hidesCodePreview: true)
            TextCaptureHUDController.shared.show(model, anchor: anchor, duration: settings.hudDuration)
        } else {
            GestureHUD.shared.show(title: "Code Copied", detail: "Recognized code on the clipboard")
        }
        return codes
    }

    // MARK: - Clipboard image

    /// The first image on `pasteboard`: image data, or an image file URL. The
    /// pasteboard is read here, a file and its picture off the main thread
    /// (9.2: up to 100 megapixels were unpacked on it).
    static func clipboardImage(from pasteboard: NSPasteboard) async -> CGImage? {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !urls.isEmpty, let image = await Task.detached(priority: .userInitiated, operation: { urls.lazy.compactMap(fileImage).first }).value {
            return image
        }
        if let images = pasteboard.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage],
           let image = images.first {
            var rect = CGRect(origin: .zero, size: image.size)
            if let best = image.representations.compactMap({ $0 as? NSBitmapImageRep }).max(by: { $0.pixelsWide < $1.pixelsWide }),
               let cg = best.cgImage {
                return cg
            }
            return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        }
        return nil
    }

    private nonisolated static func fileImage(_ url: URL) -> CGImage? {
        // 7.27: at most 200 MB and 100 MP, and decoded no larger than OCR
        // needs (8192 px), so a huge file cannot exhaust memory.
        let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image),
              values?.isRegularFile == true, (values?.fileSize ?? .max) <= 200_000_000,
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, Int64(width) * Int64(height) <= 100_000_000 else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(8192, max(width, height)),
            kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    /// "Capture Text from Clipboard Image".
    func captureFromClipboardImage(revision: Int) async {
        guard !ScreenLock.isLocked, clipboardUnchanged(since: revision) else { return }
        guard let image = await Self.clipboardImage(from: pasteboard) else {
            GestureHUD.shared.show(title: "No Image on Clipboard", detail: "Copy an image or an image file first.")
            return
        }
        guard clipboardUnchanged(since: revision) else { return }
        do {
            try await deliver(image: image, clipboardRevision: revision)
        } catch {
            GestureHUD.shared.show(title: "Text Recognition Failed", detail: error.localizedDescription)
        }
    }
}
