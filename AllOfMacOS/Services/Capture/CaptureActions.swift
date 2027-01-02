import AOMCore
import Foundation
import AppKit
import SwiftUI

/// Actions that operate on the most recent capture rather than taking a new one.
///
/// These exist because the common flow is "capture, then decide" — the user takes
/// a screenshot and only afterwards wants it copied, pinned or read. Splitting
/// them from the capture actions keeps a single capture from being taken twice.
@MainActor
enum CaptureActions {
    /// Output boundary shared by menus and automation; replaceable with private
    /// outputs in tests so no real clipboard, save folder or HUD is touched.
    struct Output {
        var clipboardRevision: @MainActor () -> CaptureClipboardRevision = { CaptureClipboardRevision() }
        var copyMovie: @MainActor (URL) -> Bool = { ScreenCaptureService.shared.copyFileToClipboard($0) }
        var copyImage: (CaptureResult) async throws -> Void = { try await ScreenCaptureService.shared.copyToClipboardAsync($0) }
        var writeImage: (CaptureResult) async throws -> URL = { try await ScreenCaptureService.shared.writeToDiskAsync($0) }
        var recognize: (CGImage, Bool) async throws -> String = { try await TextRecognitionService.recognize($0, keepsLineBreaks: $1) }
        var copyText: (String) -> Bool = {
            return AOMPlainText.write($0)
        }
        var notify: (String, String?) -> Void = { GestureHUD.shared.show(title: $0, detail: $1) }
    }
    static var output = Output()

    private static func withLatest(_ source: CaptureHistoryEntry?, _ isCancelled: @escaping () -> Bool, _ completion: ((Bool) -> Void)?,
                                   use: @escaping @MainActor (CaptureHistoryEntry) -> Void) {
        let accept: @MainActor (CaptureHistoryEntry?) -> Void = { entry in
            guard !isCancelled() else { completion?(false); return }
            guard let entry, !entry.isRetired else {
                output.notify("No Capture", "Take a screenshot first.")
                completion?(false); return
            }
            use(entry)
        }
        if let source { accept(source) }
        else { CaptureCoordinator.shared.whenLatestReady(accept) }
    }

    /// 9.3.1: a picture that can't be read is a failure; it was copied and
    /// saved as a single empty point.
    private static func result(for entry: CaptureHistoryEntry) async throws -> CaptureResult {
        try await CapturePreviewActions.result(entry)
    }

    private static func saveResult(for entry: CaptureHistoryEntry) async throws -> URL {
        let target = CaptureHistory.shared.exportTarget(for: entry)
        let capture = try await result(for: entry)
        let url = try await output.writeImage(capture)
        guard CaptureHistory.shared.attachFile(url, ifCurrent: target) else {
            throw CaptureError.captureFailed("A copy was saved, but the capture changed; check it in Capture.")
        }
        return url
    }

    static func copyLastCapture(completion: ((Bool) -> Void)? = nil) {
        copyLastCapture(isCancelled: { false }, completion: completion)
    }

    static func copyLastCapture(from source: CaptureHistoryEntry? = nil, isCancelled: @escaping () -> Bool, completion: ((Bool) -> Void)? = nil) {
        let revision = output.clipboardRevision()
        withLatest(source, isCancelled, completion) { entry in
            copy(entry, revision: revision, completion: completion)
        }
    }

    private static func copy(_ entry: CaptureHistoryEntry, revision: CaptureClipboardRevision, completion: ((Bool) -> Void)?) {
        if entry.kind == .videoRecording {
            do { try revision.check() }
            catch { output.notify("Couldn't Copy", error.localizedDescription); completion?(false); return }
            guard let url = entry.playableVideoURL,
                  output.copyMovie(url) else {
                output.notify("Couldn't Copy", "The MP4 file is unavailable.")
                completion?(false); return
            }
            output.notify("Copied", "MP4 file on the clipboard")
            completion?(true); return
        }
        // F-04A: encode off the main thread so copying a full-resolution
        // capture cannot block the UI; show the HUD only once the pasteboard
        // actually holds the pixels.
        Task { @MainActor in
            do {
                let image = try await result(for: entry)
                try revision.check()
                try await output.copyImage(image)
                output.notify("Copied", "Image on the clipboard")
                completion?(true)
            } catch {
                output.notify("Couldn't Copy", error.localizedDescription)
                completion?(false)
            }
        }
    }

    static func saveLastCapture(completion: ((Bool) -> Void)? = nil) {
        saveLastCapture(isCancelled: { false }, completion: completion)
    }

    static func saveLastCapture(from source: CaptureHistoryEntry? = nil, isCancelled: @escaping () -> Bool, completion: ((Bool) -> Void)? = nil) {
        withLatest(source, isCancelled, completion) { entry in
            save(entry, completion: completion)
        }
    }

    private static func save(_ entry: CaptureHistoryEntry, completion: ((Bool) -> Void)?) {
        if entry.kind == .videoRecording {
            guard let url = entry.playableVideoURL else {
                output.notify("Recording Unavailable", "The saved MP4 is missing or could not be verified.")
                completion?(false); return
            }
            NSWorkspace.shared.activateFileViewerSelecting([url])
            completion?(true); return
        }
        if let url = entry.currentCaptureURL {
            NSWorkspace.shared.activateFileViewerSelecting([url])
            completion?(true); return
        }
        // F-04A: encode/write off the main thread; the history entry can only be
        // given its file once the write has actually landed.
        Task { @MainActor in
            do {
                let url = try await saveResult(for: entry)
                output.notify("Saved", url.lastPathComponent)
                completion?(true)
            } catch {
                output.notify("Couldn't Save", error.localizedDescription)
                completion?(false)
            }
        }
    }

    static func pinLastCapture(completion: ((Bool) -> Void)? = nil) {
        pinLastCapture(isCancelled: { false }, completion: completion)
    }

    static func pinLastCapture(from source: CaptureHistoryEntry? = nil, isCancelled: @escaping () -> Bool, completion: ((Bool) -> Void)? = nil) {
        withLatest(source, isCancelled, completion) { entry in
            pin(entry, completion: completion)
        }
    }

    private static func pin(_ entry: CaptureHistoryEntry, completion: ((Bool) -> Void)?) {
        guard entry.kind != .videoRecording else {
            output.notify("Video Recording", "Only screenshots can be pinned.")
            completion?(false); return
        }
        // Write the file first so the pin has something to hand to another app
        // when it is dragged out. A never-saved capture has to be encoded off
        // the main thread, so the pin is created only once the write finishes.
        if let url = entry.currentCaptureURL {
            PinnedScreenshotController.shared.pin(entry: entry, url: url)
            completion?(true); return
        }
        Task { @MainActor in
            let pinURL: URL
            do {
                pinURL = try await saveResult(for: entry)
            } catch {
                output.notify("Couldn't Save", error.localizedDescription)
                completion?(false); return
            }
            PinnedScreenshotController.shared.pin(entry: entry, url: pinURL)
            completion?(true)
        }
    }

    /// 9.4 (Copy Table): the picture's table as cells, in a window of its own.
    static func copyTable(of entry: CaptureHistoryEntry) {
        Task { @MainActor in await openTable(entry) { AOMFileToolsLauncher.copyTable($0) } }
    }

    static func openTable(_ entry: CaptureHistoryEntry, show: (CGImage) -> Void) async {
        do { show(try await entry.readImage()) }
        catch { output.notify("Couldn’t Read Table", error.localizedDescription) }
    }

    static func copyTextFromLastCapture(keepsLineBreaks override: Bool? = nil, completion: ((Bool) -> Void)? = nil) {
        copyTextFromLastCapture(keepsLineBreaks: override, isCancelled: { false }, completion: completion)
    }

    static func copyTextFromLastCapture(keepsLineBreaks override: Bool? = nil, from source: CaptureHistoryEntry? = nil, isCancelled: @escaping () -> Bool, completion: ((Bool) -> Void)? = nil) {
        let revision = output.clipboardRevision()
        withLatest(source, isCancelled, completion) { entry in
            copyText(entry, revision: revision, keepsLineBreaks: override, isCancelled: isCancelled, completion: completion)
        }
    }

    private static func copyText(_ entry: CaptureHistoryEntry, revision: CaptureClipboardRevision, keepsLineBreaks override: Bool?,
                                 isCancelled: @escaping () -> Bool, completion: ((Bool) -> Void)?) {
        let keepsLineBreaks = override ?? CaptureSettings.ocrKeepsLineBreaks
        Task { @MainActor in
            do {
                let read = try await output.recognize(entry.readImage(), keepsLineBreaks)
                guard !isCancelled(), !entry.isRetired else { completion?(false); return }
                let text = try ActionExecutor.copyRecognizedText(read) { text in
                    try revision.check()
                    return output.copyText(text)
                }
                output.notify("Text Copied", "\(text.count) characters")
                completion?(true)
            } catch ClipboardStore.StoreError.noText {
                output.notify("No Text Found", TextCaptureController.nothingFound)
                completion?(false)
            } catch let error as ClipboardStore.StoreError {
                output.notify("Couldn't Copy", error.localizedDescription)
                completion?(false)
            } catch {
                output.notify("Text Recognition Failed", error.localizedDescription)
                completion?(false)
            }
        }
    }
}
