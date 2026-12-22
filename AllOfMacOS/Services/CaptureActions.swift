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
        var copyImage: (CaptureResult) async throws -> Void = { try await ScreenCaptureService.shared.copyToClipboardAsync($0) }
        var writeImage: (CaptureResult) async throws -> URL = { try await ScreenCaptureService.shared.writeToDiskAsync($0) }
        var recognize: (CGImage, Bool) async throws -> String = { try await TextRecognitionService.recognize($0, keepsLineBreaks: $1) }
        var copyText: (String) -> Bool = {
            return AOMPlainText.write($0)
        }
        var notify: (String, String?) -> Void = { GestureHUD.shared.show(title: $0, detail: $1) }
    }
    static var output = Output()

    private static func latest() -> CaptureHistoryEntry? {
        guard let entry = CaptureHistory.shared.mostRecent else {
            output.notify("No Capture", "Take a screenshot first.")
            return nil
        }
        return entry
    }

    private static func result(for entry: CaptureHistoryEntry) async -> CaptureResult {
        let image = await entry.loadImage()
        return CaptureResult(image: image, globalRect: .zero, scale: entry.scale, kind: entry.kind,
                      windowTitle: entry.windowTitle, capturedAt: entry.capturedAt)
    }

    private static func saveResult(for entry: CaptureHistoryEntry) async throws -> URL {
        let capture = await result(for: entry)
        let revision = entry.imageRevision
        let url = try await output.writeImage(capture)
        guard CaptureHistory.shared.attachFile(url, to: entry, ifRevision: revision) else {
            throw CaptureError.captureFailed("The previous version was saved, but the capture changed. Save the current edit again.")
        }
        return url
    }

    static func copyLastCapture(completion: ((Bool) -> Void)? = nil) {
        guard let entry = latest() else { completion?(false); return }
        if entry.kind == .videoRecording {
            guard let url = entry.playableVideoURL,
                  ScreenCaptureService.shared.copyFileToClipboard(url) else {
                output.notify("Copy Failed", "The MP4 file is unavailable.")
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
                try await output.copyImage(await result(for: entry))
                output.notify("Copied", "Image on the clipboard")
                completion?(true)
            } catch {
                output.notify("Copy Failed", error.localizedDescription)
                completion?(false)
            }
        }
    }

    static func saveLastCapture(completion: ((Bool) -> Void)? = nil) {
        guard let entry = latest() else { completion?(false); return }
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
                output.notify("Save Failed", error.localizedDescription)
                completion?(false)
            }
        }
    }

    static func pinLastCapture(completion: ((Bool) -> Void)? = nil) {
        guard let entry = latest() else { completion?(false); return }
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
                output.notify("Save Failed", error.localizedDescription)
                completion?(false); return
            }
            PinnedScreenshotController.shared.pin(entry: entry, url: pinURL)
            completion?(true)
        }
    }

    static func copyTextFromLastCapture(keepsLineBreaks override: Bool? = nil, completion: ((Bool) -> Void)? = nil) {
        guard let entry = latest() else { completion?(false); return }
        let keepsLineBreaks = override ?? CaptureSettings.ocrKeepsLineBreaks
        Task { @MainActor in
            do {
                let read = try await output.recognize(await entry.loadImage(), keepsLineBreaks)
                guard let text = TextCaptureController.worthCopying(read) else {
                    output.notify("No Text Found", TextCaptureController.nothingFound)
                    completion?(false)
                    return
                }
                guard output.copyText(text) else {
                    completion?(false)
                    output.notify("Copy Failed", "The clipboard could not be updated.")
                    return
                }
                completion?(true)
                output.notify("Text Copied", "\(text.count) characters")
            } catch {
                output.notify("Text Recognition Failed", error.localizedDescription)
                completion?(false)
            }
        }
    }
}

/// Capture History (⇧⌘6, the Capture menu, the action): the capture gallery,
/// where a closed overlay's capture is still reached. 7.65: it replaced the
/// floating shelf along the top of the screen. 7.65.1 (7.65 review): in a
/// window of its own, so the shortcut no longer brings the main window up
/// over the app at work or changes its page; pressed again while that window
/// is in front, it closes it and gives the keys back.
@MainActor
final class CaptureHistoryWindowController {
    static let shared = CaptureHistoryWindowController()
    private static let key = "capture-history"
    /// The app that was in front when the shortcut opened the window.
    private var returnTo: NSRunningApplication?
    private init() {}

    func present() {
        CaptureHistory.shared.applyRetention()
        let windows = AOMToolWindows.shared
        if NSApp.isActive, windows.isKey(Self.key) {
            windows.close(Self.key)
            _ = returnTo?.activate(options: [])
            returnTo = nil
            return
        }
        let front = NSWorkspace.shared.frontmostApplication
        returnTo = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
        windows.show(Self.key, title: "Capture History", size: NSSize(width: 960, height: 640),
                     minSize: NSSize(width: 640, height: 420), autosave: "AOMCaptureHistoryWindow",
                     bridgesToolbar: true) {
            CaptureStudioView()
        }
    }
}
