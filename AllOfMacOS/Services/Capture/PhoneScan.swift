import AOMCore
import AppKit
import PDFKit

/// 9.4 (Scan with iPhone): paper photographed with the iPhone through
/// Continuity Camera, kept with the captures so its text and tables can be
/// copied.
@MainActor
final class PhoneScanModel: ObservableObject {
    @Published private(set) var pages: [CGImage] = []
    @Published private(set) var isReading = false
    @Published private(set) var problem: String?
    /// The page Copy Table reads.
    @Published private(set) var selected = 0
    private let history: CaptureHistory

    init(history: CaptureHistory = .shared, pages: [CGImage] = []) {
        self.history = history
        self.pages = pages
    }

    /// What macOS hands over: a PDF of scanned pages, or one photo.
    /// `adding`: after the pages that are here (9.5.9: "Scan More…" took their place).
    func take(_ pasteboard: NSPasteboard, adding: Bool = false) -> Bool {
        let images = Self.images(from: pasteboard)
        guard !images.isEmpty else {
            problem = "macOS handed over nothing AOM can read. Try once more."
            return false
        }
        problem = nil
        selected = adding ? pages.count : 0
        pages = (adding ? pages : []) + images
        // The last page first, so that the first is on top of the history.
        for image in images.reversed() {
            let size = CGRect(x: 0, y: 0, width: CGFloat(image.width) / 2, height: CGFloat(image.height) / 2)
            _ = history.add(CaptureResult(image: image, globalRect: size, scale: 2, kind: .area, windowTitle: "iPhone Scan"), url: nil)
        }
        return true
    }

    func forgetProblem() { problem = nil }

    func select(_ page: Int) { if pages.indices.contains(page) { selected = page } }

    nonisolated static func source(_ read: Int, of all: Int) -> String {
        all == 1 ? "From 1 page" : read == all ? "From \(all) pages" : "From \(read) of \(all) pages; no text on the others"
    }

    /// The text of every page, a blank line between two.
    func copyText() {
        guard !isReading, !pages.isEmpty else { return }
        isReading = true
        let revision = CaptureClipboardRevision()
        let pages = pages, options = TextRecognitionOptions.fromSettings(keepsLineBreaks: nil)
        Task { [weak self] in
            var texts: [String] = []
            do {
                for page in pages {
                    let text = try await TextRecognitionService.recognize(page, options: options).text
                    if let text = TextCaptureController.worthCopying(text) { texts.append(text) }
                }
                if texts.isEmpty {
                    GestureHUD.shared.show(title: "No Text Detected", detail: TextCaptureController.nothingFound)
                } else {
                    try revision.check()
                    try ActionExecutor.copyRecognizedText(texts.joined(separator: "\n\n")) { AOMPlainText.write($0) }
                    GestureHUD.shared.show(title: "Text Copied", detail: Self.source(texts.count, of: pages.count))
                }
            } catch let error as ClipboardStore.StoreError {
                GestureHUD.shared.show(title: "Couldn't Copy", detail: error.localizedDescription, kind: .failure)
            } catch {
                GestureHUD.shared.show(title: "Text Recognition Failed", detail: error.localizedDescription, kind: .failure)
            }
            self?.isReading = false
        }
    }

    // MARK: Pictures

    /// At most this many pixels on the longer side: an A4 page at 300 dpi.
    nonisolated static let longestSide = 3_508

    static func images(from pasteboard: NSPasteboard) -> [CGImage] {
        if let data = pasteboard.data(forType: .pdf), let document = PDFDocument(data: data), document.pageCount > 0 {
            let made = (0..<min(document.pageCount, 100)).compactMap { document.page(at: $0).flatMap(image) }
            // 9.6.2: the rest went without a word.
            if made.count < document.pageCount, !made.isEmpty {
                GestureHUD.shared.show(title: "Some Pages Are Missing", detail: "\(made.count) of \(document.pageCount) pages were taken.", kind: .failure)
            }
            return made
        }
        let types = NSImage.imageTypes.map(NSPasteboard.PasteboardType.init(rawValue:))
        guard let type = pasteboard.availableType(from: types), let data = pasteboard.data(forType: type),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              // The way up it was taken, no larger than needed.
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: 6_000] as CFDictionary) else { return [] }
        return [image]
    }

    private static func image(_ page: PDFPage) -> CGImage? {
        let bounds = page.bounds(for: .cropBox)
        let turned = page.rotation % 180 != 0
        let size = turned ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = CGFloat(longestSide) / max(size.width, size.height)
        guard let context = AOMBitmap.context(width: Int((size.width * scale).rounded()), height: Int((size.height * scale).rounded())) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        context.scaleBy(x: scale, y: scale)
        page.draw(with: .cropBox, to: context)
        return context.makeImage()
    }
}
