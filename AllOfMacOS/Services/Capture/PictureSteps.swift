import AOMCore
import AppKit
import ImageIO
import UniformTypeIdentifiers

/// 9.11: "Copy as Steps". Several captures or pictures under each other in one,
/// each with its number, ready to paste into a message or a document. The
/// pictures themselves stay as they are.
@MainActor
enum PictureSteps {
    /// One to send, not an album.
    static let limit = 30
    /// What captures without a file may take while they are drawn.
    nonisolated static let memory = 256 * 1_024 * 1_024

    static func isOne(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
    }

    static func pick() {
        let panel = AOMFilePicker.open(multiple: true, types: [.image])
        panel.message = "Choose the pictures of each step. They are numbered by name."
        panel.prompt = "Copy as Steps"
        guard AOMOverlayActivation.runModal(panel) == .OK else { return }
        copy(files: panel.urls)
    }

    /// In the order of their names, as "Step 2" comes before "Step 10".
    static func copy(files: [URL]) {
        let files = files.filter(isOne).sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        copy(files.count) { files.map(CaptureStepSheet.Source.file) }
    }

    /// Oldest first: that is the order they were done in.
    static func copy(captures: [CaptureHistoryEntry]) {
        let captures = captures.filter { $0.kind != .videoRecording }.sorted { $0.capturedAt < $1.capturedAt }
        copy(captures.count) { try await sources(for: captures) }
    }

    static func sources(for captures: [CaptureHistoryEntry]) async throws -> [CaptureStepSheet.Source] {
        var sources: [CaptureStepSheet.Source] = [], left = memory
        for capture in captures {
            try Task.checkCancellation()
            if let file = capture.currentCaptureURL { sources.append(.file(file)); continue }
            guard capture.pixelHeight > 0, capture.pixelWidth > 0, capture.pixelWidth <= left / 4 / capture.pixelHeight else {
                throw CaptureError.captureFailed("Copy fewer captures at a time, or save them first.")
            }
            left -= capture.pixelWidth * capture.pixelHeight * 4
            sources.append(.image(try await capture.readImage()))
        }
        return sources
    }

    private static func copy(_ count: Int, _ sources: @escaping @MainActor () async throws -> [CaptureStepSheet.Source]) {
        guard count > 1 else {
            return AOMExtraNotice.say("Nothing Copied", "Choose two or more pictures", symbol: "list.number", key: "pictureSteps")
        }
        guard count <= limit else {
            return AOMExtraNotice.say("Nothing Copied", "Choose \(limit) pictures at most", symbol: "list.number", key: "pictureSteps")
        }
        let revision = CaptureClipboardRevision()
        let job = AOMJobs.shared.start(.convert, "Copy \(count) Pictures as Steps", AOMJobProgress("Drawing"), isOnItsOwn: true)
        let work = Task { @MainActor in
            do {
                let sheet = try await CaptureStepSheet.render(try await sources())
                let data = try await Task.detached(priority: .userInitiated) { try png(sheet.image) }.value
                try Task.checkCancellation()
                let item = NSPasteboardItem(), board = NSPasteboard.general
                guard item.setData(data, forType: .png) else { throw CaptureError.encodeFailed }
                try revision.check()
                board.clearContents()
                guard board.writeObjects([item]) else { throw CaptureError.captureFailed("The clipboard didn't take the picture.") }
                job.end(end(steps: count - sheet.skipped, skipped: sheet.skipped))
                AOMExtraNotice.say("Ready to Paste", "\(count - sheet.skipped) steps in one picture" + (sheet.wasReduced ? ", made smaller to fit" : ""), symbol: "list.number", key: "pictureSteps")
            } catch is CancellationError {
                job.end(AOMJobEnd(.stopped, "Stopped; the clipboard is as it was"))
            } catch {
                job.end(AOMJobEnd(.failed, error.localizedDescription))
            }
        }
        job.onStop = { work.cancel() }
    }

    /// Pure: "Copied 4 steps", and how many could not be read.
    nonisolated static func end(steps: Int, skipped: Int) -> AOMJobEnd {
        let left = skipped == 0 ? "" : "; \(skipped) could not be read"
        return AOMJobEnd(skipped == 0 ? .done : .failed, "Copied \(steps) step\(steps == 1 ? "" : "s")\(left)")
    }

    /// 144 dots to the inch, so that it is as large as on a Retina screen where it is pasted.
    nonisolated static func png(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let to = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw CaptureError.encodeFailed }
        CGImageDestinationAddImage(to, image, [kCGImagePropertyDPIWidth: 144, kCGImagePropertyDPIHeight: 144] as CFDictionary)
        guard CGImageDestinationFinalize(to) else { throw CaptureError.encodeFailed }
        return data as Data
    }
}
