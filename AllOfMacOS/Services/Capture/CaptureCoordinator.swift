import AOMCore
import Combine
import Foundation
import OSLog
import AppKit
import ScreenCaptureKit
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// Runs a capture from start to finish: permission, self-timer, the selection
/// UI, the pixel grab, and whatever the user asked to happen afterwards.
///
/// Every entry point is `@MainActor` because the whole path ends in AppKit UI.
/// The ScreenCaptureKit work is async and hops off the main actor on its own.
@MainActor
final class CaptureCoordinator {
    static let shared = CaptureCoordinator()
    private init() {
        // The capture cache already survives app restarts. Persist only UUIDs
        // here: never duplicate media or store absolute file paths in defaults.
        let records = CaptureHistory.shared.entries
        let valid = Set(records.map(\.id))
        let stored = UserDefaults.standard.stringArray(forKey: Self.closedIDsKey) ?? []
        let restored = QuickAccessPolicy.restoredIDs(stored, present: valid)
        let byID = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        recentlyClosed = restored.compactMap { byID[$0] }
        closedFromHistory = Set(recentlyClosed.map(\.id))
        // A moment later: the list can be put together again in steps.
        historyChanges = CaptureHistory.shared.$entries.dropFirst()
            .debounce(for: .milliseconds(200), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.forgetRemoved() } }
    }

    private static let closedIDsKey = "AOMQuickAccessRecentlyClosedIDs"

    private func persistRecentlyClosed() {
        UserDefaults.standard.set(recentlyClosed.map { $0.id.uuidString }, forKey: Self.closedIDsKey)
    }

    /// Guards against a second capture starting while the first is still up —
    /// two selection overlays fighting over the same click is unrecoverable.
    private var gate = CaptureRequestGate()
    // Pin a follow-up to this request. History may be disabled, or another
    // import may become most recent while we wait for the file to be saved.
    private var waiting: [@MainActor (CaptureHistoryEntry?) -> Void]?
    private var produced: CaptureHistoryEntry?

    func beginResult() { waiting = [] }

    /// A rejected request must not subscribe to somebody else's capture.
    /// All capture entry points reserve their slot before starting async work.
    func startForSequence(_ start: () -> Void, receive: @escaping @MainActor (CaptureHistoryEntry) -> Void) {
        let occupied = waiting != nil
        start()
        if !occupied { waiting?.append { entry in if let entry { receive(entry) } } }
    }

    // Stopping a recording does not reserve the screenshot selector. Wait
    // only through the MP4 commit, not the optional GIF made afterwards.
    private var waitingForMovie: [@MainActor (CaptureHistoryEntry?) -> Void]?

    func beginMovieSave() { waitingForMovie = [] }

    func endMovieSave(_ entry: CaptureHistoryEntry?) {
        let callbacks = waitingForMovie ?? []
        waitingForMovie = nil
        for callback in callbacks { callback(entry) }
    }

    func whenLatestReady(_ use: @escaping @MainActor (CaptureHistoryEntry?) -> Void) {
        if waiting != nil { waiting?.append(use) }
        else if waitingForMovie != nil { waitingForMovie?.append(use) }
        else { use(CaptureHistory.shared.mostRecent) }
    }

    func endResult(_ entry: CaptureHistoryEntry?) {
        let callbacks = waiting ?? []
        waiting = nil
        produced = nil
        for callback in callbacks { callback(entry) }
    }

    private var selectionOverlay: SelectionOverlayController?
    private var overlayControllers: [QuickAccessOverlayController] = []
    private var recentlyClosed: [CaptureHistoryEntry] = []
    /// Those of them that were in the history when their card closed. With the
    /// history off none is.
    private var closedFromHistory: Set<UUID> = []
    private var historyChanges: AnyCancellable?

    var canRestoreQuickAccess: Bool { recentlyClosed.contains(where: Self.canRestore) }

    // With history disabled a card was never listed. Only a retired card
    // was explicitly removed or expired while the overlay was open.
    nonisolated static func canRestore(_ entry: CaptureHistoryEntry) -> Bool { !entry.isRetired }

    /// 9.3.1: what is removed from the history is gone from here too. It could
    /// be brought back as a card, and its picture stayed in memory and in its
    /// file for as long as it was in this list.
    private func forgetRemoved() {
        let present = Set(CaptureHistory.shared.entries.map(\.id))
        guard recentlyClosed.contains(where: { closedFromHistory.contains($0.id) && !present.contains($0.id) }) else { return }
        recentlyClosed.removeAll { closedFromHistory.contains($0.id) && !present.contains($0.id) }
        persistRecentlyClosed()
    }

    private func noteClosed(_ entry: CaptureHistoryEntry) {
        guard Self.canRestore(entry) else { return }
        let present = Set(CaptureHistory.shared.entries.map(\.id))
        if present.contains(entry.id) { closedFromHistory.insert(entry.id) }
        recentlyClosed.append(entry)
        let kept = Self.closedToKeep(recentlyClosed.map { present.contains($0.id) ? 0 : $0.residentByteCost })
        recentlyClosed.removeFirst(recentlyClosed.count - kept)
        closedFromHistory.formIntersection(recentlyClosed.map(\.id))
        persistRecentlyClosed()
    }

    /// Pure: how many of the last closed captures are kept. `bytes`: what each
    /// takes that is nowhere but in memory, the last closed at the end. 9.3.1:
    /// with the history off, 20 full pictures were kept until AOM quit; they
    /// have the room the history has for its own. The last one always stays.
    nonisolated static func closedToKeep(_ bytes: [Int], within budget: Int = 64 * 1_024 * 1_024) -> Int {
        var count = 0, total = 0
        for size in bytes.reversed().prefix(QuickAccessPolicy.maximumRestoreHistory) {
            total += size
            if count > 0, size > 0, total > budget { break }
            count += 1
        }
        return count
    }

    func restoreRecentlyClosedOverlay() {
        forgetRemoved()
        guard let restored = recentlyClosed.popLast() else {
            GestureHUD.shared.show(title: "Nothing to Restore", detail: "No recently closed captures.")
            return
        }
        persistRecentlyClosed()
        showOverlay(for: restored, explicit: true)
    }

    var hasVisibleQuickAccess: Bool { !overlayControllers.isEmpty }

    /// Capture History "Restore": reopen any history entry as an overlay.
    /// Works even when "Show Overlay" after capture is off, since it is explicit.
    func restoreToQuickAccess(_ entry: CaptureHistoryEntry) {
        recentlyClosed.removeAll { $0.id == entry.id }
        persistRecentlyClosed()
        showOverlay(for: entry, explicit: true)
    }

    private func reflowOverlaysByDisplay() {
        // Index separately on every physical display: one capture on an
        // external screen must not push a card down on the laptop display.
        let groups = Dictionary(grouping: overlayControllers) {
            $0.placementDisplayID ?? 0
        }
        for overlays in groups.values {
            for (index, controller) in overlays.enumerated() {
                controller.setStackIndex(index, total: overlays.count)
            }
        }
    }
    private(set) var areQuickAccessHidden = false

    func toggleQuickAccessVisibility() {
        guard !overlayControllers.isEmpty else { return }
        areQuickAccessHidden.toggle()
        for overlay in overlayControllers {
            overlay.setTemporarilyHidden(areQuickAccessHidden)
        }
    }


    func closeAllQuickAccess() {
        for overlay in Array(overlayControllers.reversed()) {
            overlay.dismiss(deleteFile: false)
        }
    }

    /// CleanShot's "Close All…" asks first, because unsaved cards disappear
    /// from the screen (they remain restorable from Capture History).
    func confirmCloseAllQuickAccess() {
        guard !overlayControllers.isEmpty else { return }
        let waiting = overlayControllers.filter(\.hasUnsavedMedia), unsaved = waiting.count
        if unsaved > 0 {
            let alert = NSAlert()
            alert.messageText = "Do you want to close all overlays?"
            // 9.6.2: with the history off, or past what it keeps, they don't.
            let kept = Set(CaptureHistory.shared.entries.map(\.id)), lost = waiting.filter { !kept.contains($0.entry.id) }.count
            alert.informativeText = (unsaved == 1 ? "One capture has not been saved. " : "\(unsaved) captures have not been saved. ")
                + (lost == 0 ? (unsaved == 1 ? "It stays available in Capture History." : "They stay available in Capture History.")
                    : "\(lost == unsaved ? (lost == 1 ? "It isn’t" : "They aren’t") : lost == 1 ? "One isn’t" : "\(lost) aren’t") in Capture History and can be gone when AOM quits.")
            alert.addButton(withTitle: "Close All")
            alert.addButton(withTitle: "Cancel")
            guard AOMOverlayActivation.runModal(alert) == .alertFirstButtonReturn else { return }
        }
        closeAllQuickAccess()
    }

    /// Save only the cards whose files can be written. Keep failed cards on
    /// screen so the user can retry, with no loss of captured pixels.
    func saveAllQuickAccess() {
        let overlays = overlayControllers
        Task { @MainActor in
            var success = 0
            var failure = 0
            for overlay in overlays {
                if await overlay.saveWithoutPrompt() { success += 1 }
                else { failure += 1 }
            }
            GestureHUD.shared.show(title: "Quick Access — Save All",
                detail: "\(success) saved" + (failure > 0 ? ", \(failure) could not be saved" : ""))
        }
    }

    /// Import an existing screenshot or MP4 into the Quick Access stack without
    /// moving, rewriting or claiming ownership of the source file.
    func importQuickAccessFiles(_ urls: [URL]) {
        // 7.27: decoded off the main thread, with the same limits as an
        // opened document (a regular file of at most 200 MB, 32,768 px per
        // side, 100 MP); only MP4 among movies, as the picker offers.
        let candidates = Array(urls.prefix(Self.importLimit))
        Task { @MainActor [weak self] in
            let decoded = await Task.detached(priority: .userInitiated) { () -> [(URL, CGImage, CaptureKind)] in
                candidates.compactMap { url in Self.decodeQuickAccessFile(url).map { (url, $0.0, $0.1) } }
            }.value
            guard let self else { return }
            for (url, image, kind) in decoded {
                let size = CGRect(x: 0, y: 0, width: image.width, height: image.height)
                let result = CaptureResult(image: image, globalRect: size, scale: 1,
                    kind: kind, windowTitle: url.deletingPathExtension().lastPathComponent)
                let entry = CaptureHistory.shared.add(result, url: url)
                self.showOverlay(for: entry, explicit: true)
            }
            if decoded.isEmpty {
                GestureHUD.shared.show(title: "Couldn't Import", detail: "Select readable PNG, JPEG, HEIC, TIFF, WebP or MP4 files.")
            } else if decoded.count < urls.count {
                // 9.3.1: those that can't be read, and those past the twelfth.
                GestureHUD.shared.show(title: "Added \(decoded.count) of \(urls.count) Files",
                                       detail: "Up to \(Self.importLimit) readable pictures or MP4 files at a time.")
            }
        }
    }

    private static let importLimit = 12

    nonisolated static func decodeQuickAccessFile(_ url: URL) -> (CGImage, CaptureKind)? {
        guard url.isFileURL,
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, (values.fileSize ?? .max) <= 200_000_000 else { return nil }
        let ext = url.pathExtension.lowercased()
        if ext == "mp4" {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            return (try? generator.copyCGImage(at: .zero, actualTime: nil)).map { ($0, .videoRecording) }
        }
        guard ["png", "jpg", "jpeg", "heic", "tiff", "tif", "webp"].contains(ext),
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...32_768).contains(width), (1...32_768).contains(height), Int64(width) * Int64(height) <= 100_000_000,
              let image = AnnotationImageFile.upright(source, properties: properties, side: max(width, height)) else { return nil }
        return (image, .area)
    }

    func chooseQuickAccessFiles() {
        let picker = AOMFilePicker.open(folders: false, multiple: true, types: [.png, .jpeg, .heic, .tiff, .webP, .mpeg4Movie],
                                        prompt: "Add to Quick Access")
        AOMOverlayActivation.begin(picker) { [weak self] result in
            guard result == .OK else { return }
            Task { @MainActor [weak self] in
                self?.importQuickAccessFiles(picker.urls)
            }
        }
    }

    // MARK: - Entry points

    /// One selection surface switches between capture tools before committing.
    func captureAllInOne(completion: ((Bool) -> Void)? = nil) {
        var deliveredWithoutImage = false
        var chosen: CaptureOverlaySelection?
        run(kind: .area, completion: completion, succeededWithoutImage: { deliveredWithoutImage }, chosen: { chosen }) { [weak self] in
            guard let self else { return nil }
            guard let choice = await self.presentSelection(integrated: true) else { return nil }
            chosen = choice
            let rect = choice.rect, mode = choice.mode
            switch mode {
            case .recording:
                try await ScreenRecordingService.shared.startRecording(globalRect: rect)
                deliveredWithoutImage = ScreenRecordingService.shared.isRecording
                return nil
            case .scrolling:
                return (try await ScrollingCaptureService.shared.capture(area: rect), .scrolling)
            case .window:
                return (try await choice.capture(), .window)
            case .timer:
                try await Self.countDown(CaptureSettings.selfTimerInterval)
                let result = try await ScreenCaptureService.shared.captureArea(rect)
                Self.rememberArea(rect)
                return (result, .area)
            case .text:
                let result = try await choice.readSelectedArea()
                deliveredWithoutImage = try await self.deliverRecognizedText(result, keepsLineBreaks: TextCaptureSettings.shared.keepsLineBreaks)
                return nil
            case .area, .fullscreen:
                let result = try await choice.readSelectedArea()
                if mode == .area {
                    Self.rememberArea(rect)
                }
                if mode == .fullscreen {
                    return (CaptureResult(image: result.image, globalRect: result.globalRect,
                        scale: result.scale, kind: .fullscreen), .fullscreen)
                }
                return (result, .area)
            }
        }
    }

    func captureArea(afterCaptureOverride: AfterCaptureAction? = nil, completion: ((Bool) -> Void)? = nil) {
        run(kind: .area, afterCaptureOverride: afterCaptureOverride, completion: completion) { [weak self] in
            guard let self else { return nil }
            guard let choice = await self.presentSelection() else { return nil }
            let result = try await choice.capture()
            if choice.mode == .area { Self.rememberArea(choice.rect) }
            return (result, result.kind)
        }
    }

    private static func rememberArea(_ rect: CGRect) {
        let saved = areaRelativeToDisplay(rect)
        CaptureSettings.lastArea = saved.localRect
        CaptureSettings.lastAreaDisplayID = saved.displayID
    }

    /// Stores the selection relative to its display's origin, so "Capture
    /// Previous Area" still replays the same region after a display is moved.
    private static func areaRelativeToDisplay(_ global: CGRect) -> (localRect: CGRect, displayID: CGDirectDisplayID?) {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let screens = NSScreen.screens.map { screen -> (NSScreen, CGRect) in
            let screenTop = primaryHeight - screen.frame.maxY
            return (screen, CGRect(x: screen.frame.minX, y: screenTop,
                                   width: screen.frame.width, height: screen.frame.height))
        }
        // Match the largest overlap, not the first intersecting monitor.
        // This agrees with ScreenCaptureService.captureArea's display choice.
        guard let chosen = screens.max(by: {
            Self.overlapArea($0.1, global) < Self.overlapArea($1.1, global)
        }), chosen.1.intersects(global) else { return (global, nil) }
        return (global.offsetBy(dx: -chosen.1.minX, dy: -chosen.1.minY), chosen.0.displayID)
    }

    private static func overlapArea(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let intersect = a.intersection(b)
        return intersect.isNull ? 0 : intersect.width * intersect.height
    }

    func captureFullscreen(completion: ((Bool) -> Void)? = nil) {
        run(kind: .fullscreen, completion: completion) {
            let displays = try await ScreenCaptureService.shared.displays()
            guard let target = ScreenCaptureService.displayUnderPointer(in: displays) ?? displays.first else {
                throw CaptureError.noDisplays
            }
            let result = try await ScreenCaptureService.shared.captureFullscreen(display: target)
            return (result, CaptureKind.fullscreen)
        }
    }

    /// Replays the last dragged area. Captures the same rectangle even if the
    /// content beneath it has changed — that is the point of the feature.
    func capturePreviousArea(completion: ((Bool) -> Void)? = nil) {
        guard let rect = CaptureSettings.lastArea else {
            GestureHUD.shared.show(title: "No Previous Area", detail: "Drag an area capture first.")
            completion?(false)
            return
        }
        run(kind: .previousArea, completion: completion) {
            let result = try await ScreenCaptureService.shared.captureArea(try await Self.previousAreaOnScreen(rect))
            return (result, CaptureKind.previousArea)
        }
    }

    /// The stored rectangle is display-local: placed on its display again (or
    /// the one under the pointer). Never pass it to bestDisplay() directly: a
    /// secondary display can have the same local coordinates.
    private static func previousAreaOnScreen(_ rect: CGRect) async throws -> CGRect {
        let displays = try await ScreenCaptureService.shared.displays()
        guard let display = displays.first(where: { $0.displayID == CaptureSettings.lastAreaDisplayID })
                ?? ScreenCaptureService.displayUnderPointer(in: displays) ?? displays.first else {
            throw CaptureError.noDisplays
        }
        return rect.offsetBy(dx: display.frame.origin.x, dy: display.frame.origin.y)
    }

    /// 7.63 (Ghidra report §2 #5, CleanShot's repeat): Capture Text on the
    /// last dragged area without asking for it again, for reading the same
    /// place over and over (a counter, a subtitle line, a game's dialogue).
    func captureTextFromPreviousArea(completion: ((Bool) -> Void)? = nil) {
        guard let rect = CaptureSettings.lastArea else {
            GestureHUD.shared.show(title: "No Previous Area", detail: "Drag an area capture first.")
            completion?(false)
            return
        }
        let keepBreaks = TextCaptureSettings.shared.keepsLineBreaks
        run(kind: .area, appliesSelfTimer: false, appliesDesktopSettings: false,
            afterCaptureOverride: .doNothing, completion: completion) {
            let result = try await ScreenCaptureService.shared.captureArea(try await Self.previousAreaOnScreen(rect))
            guard try await TextCaptureController.shared.deliver(image: result.image, keepsLineBreaks: keepBreaks,
                                                                 anchor: result.globalRect) != nil else { return nil }
            return (result, CaptureKind.area)
        }
    }

    /// CleanShot "Capture Window": hover to highlight a window, click to capture
    /// (Space switches to area selection). Esc cancels.
    func captureWindowInteractive() {
        run(kind: .window) { [weak self] in
            guard let self else { return nil }
            guard let choice = await self.presentSelection(startInWindowMode: true) else { return nil }
            let result = try await choice.capture()
            return (result, result.kind)
        }
    }

    func captureActiveWindow(completion: ((Bool) -> Void)? = nil) {
        run(kind: .window, completion: completion) {
            let window = try await ScreenCaptureService.shared.frontmostCapturableWindow()
            let result = try await ScreenCaptureService.shared.captureWindow(window)
            return (result, CaptureKind.window)
        }
    }

    func captureWindowUnderCursor(completion: ((Bool) -> Void)? = nil) {
        run(kind: .windowUnderCursor, completion: completion) {
            let window = try await ScreenCaptureService.shared.windowUnderCursor()
            let result = try await ScreenCaptureService.shared.captureWindow(window)
            return (result, CaptureKind.windowUnderCursor)
        }
    }

    /// Captures every attached display as one entry per screen.
    ///
    /// Each display produces its own history entry rather than being composited
    /// into one image, because the displays may have different scales and a
    /// composite would have to resample at least one of them.
    func captureAllDisplays(completion: ((Bool) -> Void)? = nil) {
        run(kind: .fullscreen, completion: completion) { [weak self] in
            guard let self else { return nil }
            let results = try await ScreenCaptureService.shared.captureAllDisplays()
            guard let first = results.first else { throw CaptureError.noDisplays }
            for extra in results.dropFirst().reversed() {
                guard await self.finish(extra, kind: .fullscreen) else {
                    throw CaptureError.captureFailed("A display was captured but its output could not be delivered.")
                }
            }
            return (first, CaptureKind.fullscreen)
        }
    }

    /// Captures with the configured self-timer, regardless of the stored setting.
    ///
    /// The stored self-timer applies to every capture; this action forces one for
    /// a single binding without changing the global preference.
    func captureWithSelfTimer(seconds: Int? = nil, completion: ((Bool) -> Void)? = nil) {
        let requested = seconds ?? CaptureSettings.selfTimerInterval
        run(kind: .area, appliesSelfTimer: false, completion: completion) { [weak self] in
            guard let self else { return nil }
            // CleanShot order: choose the area first, then count down so menus
            // or hover states can be arranged before the pixels are read.
            guard let choice = await self.presentSelection() else { return nil }
            let result = try await choice.capture(after: { try await Self.countDown(requested) })
            if choice.mode == .area { Self.rememberArea(choice.rect) }
            return (result, result.kind)
        }
    }

    /// Captures a window chosen from a list rather than by pointing at it.
    func captureWindowFromPicker(completion: ((Bool) -> Void)? = nil) {        run(kind: .window, completion: completion) { [weak self] in
            guard let self else { return nil }
            guard let window = await self.presentWindowPicker() else { return nil }
            let result = try await ScreenCaptureService.shared.captureWindow(window)
            return (result, CaptureKind.window)
        }
    }

    /// Area capture followed immediately by OCR, ending in text on the pasteboard
    /// rather than an image. CleanShot's "Capture Text"; the recognition and
    /// delivery (clipboard, HUD, sound, speech) are TextSniper-style and live
    /// in `TextCaptureController`.
    func captureText(keepsLineBreaks: Bool? = nil, completion: ((Bool) -> Void)? = nil) {
        let keepBreaks = keepsLineBreaks ?? TextCaptureSettings.shared.keepsLineBreaks
        Self.textLog.info("capture-text requested (native selector)")
        let settings = TextCaptureSettings.shared
        if !settings.prefersFastRecognition || settings.engine == .vision ||
            (settings.engine == .automatic && (!settings.usesLanguageCorrection || !settings.customWords.isEmpty)) {
            TextRecognitionEngine.prewarm()
        }
        // The result's window too, once the selection is up. 9.2: it was made
        // after every launch, for a capture that may never come.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { TextCaptureHUDController.shared.prewarm() }
        run(kind: .area, appliesSelfTimer: false, appliesDesktopSettings: false,
            afterCaptureOverride: .doNothing, completion: completion) {
            let image = try await ScreenCaptureService.withoutPassiveHUD { _ in
                try await TextCaptureSelection.capture(regionOnly: true)
            }
            let captured = Date()
            guard try await TextCaptureController.shared.deliver(image: image, keepsLineBreaks: keepBreaks) != nil else { return nil }
            Self.textLog.info("capture-text selected-to-copy=\(Int(Date().timeIntervalSince(captured) * 1000), privacy: .public)ms")
            let scale = max(1, NSScreen.main?.backingScaleFactor ?? 1)
            let rect = CGRect(x: 0, y: 0, width: CGFloat(image.width) / scale,
                              height: CGFloat(image.height) / scale)
            return (CaptureResult(image: image, globalRect: rect, scale: scale, kind: .area), .area)
        }
    }

    /// An explicit, separate text review. Returning no CaptureResult avoids
    /// the ordinary finish/history/automatic-output path entirely.
    func reviewTextBeforeCopying() {
        TextRecognitionEngine.prewarm()
        run(kind: .area, appliesSelfTimer: false, appliesDesktopSettings: false, afterCaptureOverride: .doNothing) {
            let viewer = OCRReviewWindow.shared
            guard let request = viewer.begin() else {
                GestureHUD.shared.show(title: "Text Review Unavailable", detail: "Stop AOM screen recording or unlock the screen before reviewing text.")
                return nil
            }
            var presented = false
            defer { if !presented { viewer.close(request) } }
            let image = try await ScreenCaptureService.withoutPassiveHUD { _ in try await TextCaptureSelection.capture() }
            guard viewer.permits(request), !Task.isCancelled else { return nil }
            let result = try await TextCaptureController.shared.recognizeForReview(image: image)
            guard viewer.permits(request), !Task.isCancelled else { return nil }
            guard TextCaptureController.worthCopying(result.text) != nil else {
                GestureHUD.shared.show(title: "No Text Detected", detail: TextCaptureController.nothingFound)
                return nil
            }
            presented = viewer.show(request, image: image, result: result)
            return nil
        }
    }

    /// 9.4 (Copy Table): an area whose table opens as cells, to look over and
    /// copy into a spreadsheet.
    func captureTable(completion: ((Bool) -> Void)? = nil) {
        TextRecognitionEngine.prewarm()
        run(kind: .area, appliesSelfTimer: false, appliesDesktopSettings: false,
            afterCaptureOverride: .doNothing, completion: completion) {
            let image = try await ScreenCaptureService.withoutPassiveHUD { _ in
                try await TextCaptureSelection.capture()
            }
            guard !ScreenLock.isLocked else { return nil }
            AOMFileToolsLauncher.copyTable(image)
            let scale = max(1, NSScreen.main?.backingScaleFactor ?? 1)
            let rect = CGRect(x: 0, y: 0, width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
            return (CaptureResult(image: image, globalRect: rect, scale: scale, kind: .area), .area)
        }
    }

    /// The same for a picture that was copied.
    func copyTableFromClipboardImage() {
        Task { @MainActor in
            guard let image = await TextCaptureController.clipboardImage(from: .general) else {
                GestureHUD.shared.show(title: "No Image on Clipboard", detail: "Copy an image or an image file first.")
                return
            }
            AOMFileToolsLauncher.copyTable(image)
        }
    }

    static let textLog = AOMApp.log("capture-text")

    /// Shared tail of every screen text capture (menu, shortcut, All-In-One).
    private func deliverRecognizedText(_ result: CaptureResult, keepsLineBreaks: Bool) async throws -> Bool {
        guard try await TextCaptureController.shared.deliver(image: result.image, keepsLineBreaks: keepsLineBreaks,
                                                             anchor: result.globalRect) != nil else { return false }
        let added = Date()
        produced = CaptureHistory.shared.add(result, url: nil)
        Self.textLog.info("history add=\(Int(Date().timeIntervalSince(added) * 1000), privacy: .public)ms")
        return true
    }

    /// No screen permission is needed for a clipboard image, but this entry
    /// point must reserve the same slot as screen OCR before its first await.
    func captureTextFromClipboardImage() {
        guard beginCaptureRequest() else { return }
        let controller = TextCaptureController.shared
        let revision = controller.pasteboard.changeCount
        Task { @MainActor in
            defer { gate.end() }
            await controller.captureFromClipboardImage(revision: revision)
        }
    }

    private func beginCaptureRequest() -> Bool {
        guard gate.begin() else {
            GestureHUD.shared.show(title: "Capture In Progress", detail: "Finish or cancel the current capture first.")
            return false
        }
        return true
    }

    /// "Read QR / Barcode": select an area, copy every code payload in it.
    func captureQRCode() {
        run(kind: .area) { [weak self] in
            guard let self else { return nil }
            guard let choice = await self.presentSelection() else { return nil }
            let result = try await choice.capture()
            await TextCaptureController.shared.deliverBarcodes(image: result.image, anchor: result.globalRect)
            return nil
        }
    }

    /// Scrolling capture: stitches a tall region by repeatedly scrolling and
    /// grabbing, then trims the overlap.
    func captureScrolling(completion: ((Bool) -> Void)? = nil) { captureScrolling(direction: .vertical, completion: completion) }

    func captureScrollingHorizontal(completion: ((Bool) -> Void)? = nil) { captureScrolling(direction: .horizontal, completion: completion) }

    private func captureScrolling(direction: ScrollingCaptureService.Direction, completion: ((Bool) -> Void)? = nil) {
        run(kind: .scrolling, completion: completion) { [weak self] in
            guard let self else { return nil }
            guard let choice = await self.presentSelection(scope: .scrollingArea),
                  let rect = choice.fixedRegion else { return nil }
            let result = try await ScrollingCaptureService.shared.capture(area: rect,
                                                                           direction: direction)
            return (result, CaptureKind.scrolling)
        }
    }

    // MARK: - Pipeline

    /// Shared prologue and epilogue for every capture kind.
    ///
    /// `body` returns the capture plus its kind, or `nil` when the user cancelled
    /// — a cancel is not an error and must not surface as one.
    private func run(kind: CaptureKind, appliesSelfTimer: Bool = true, appliesDesktopSettings: Bool = true,
                     afterCaptureOverride: AfterCaptureAction? = nil, completion: ((Bool) -> Void)? = nil,
                     succeededWithoutImage: @escaping () -> Bool = { false },
                     chosen: @escaping () -> CaptureOverlaySelection? = { nil },
                     _ body: @escaping () async throws -> (CaptureResult, CaptureKind)?) {
        guard beginCaptureRequest() else { completion?(false); return }
        guard ScreenCaptureService.hasPermission else {
            ScreenCaptureService.requestPermission()
            gate.end()
            GestureHUD.shared.show(title: "Screen Recording Needed",
                                   detail: "Allow All of MacOS in System Settings › Privacy & Security › \(AOMPermission.screenRecording.title).",
                                   kind: .permission)
            completion?(false)
            return
        }

        beginResult()
        AOMOverlayActivation.beginCapture()
        Task { @MainActor in
            var succeeded = false
            defer {
                gate.end()
                endResult(succeeded ? produced : nil)
                completion?(succeeded)
            }
            do {
                if appliesSelfTimer { try await runSelfTimerIfNeeded() }
                let hiddenIcons = appliesDesktopSettings ? try hideDesktopIconsIfNeeded() : nil
                defer { restoreDesktopIconsIfNeeded(hiddenIcons) }
                // 7.27: Finder is back (with icons off) before the capture, or
                // 400 ms have passed; the icons were captured while it restarted.
                if hiddenIcons != nil { await Self.waitForFinder(timeout: 0.4) }

                guard let (result, resolvedKind) = try await body() else { succeeded = succeededWithoutImage(); return }
                let choice = chosen()
                succeeded = await finish(result, kind: resolvedKind, actionOverride: afterCaptureOverride ?? choice?.finish?.action,
                                         pins: choice?.finish == .pin, marks: choice?.marks ?? [])
            } catch CaptureError.cancelled {
                // A cancelled capture is a normal outcome, not a failure to report.
            } catch {
                GestureHUD.shared.show(title: "Capture Failed", detail: error.localizedDescription, kind: .failure)
            }
        }
    }

    /// A self-timer gives the user time to arrange a menu or hover state, so it
    /// counts down on screen rather than silently waiting.
    private func runSelfTimerIfNeeded() async throws {
        try await Self.countDown(CaptureSettings.selfTimerSeconds)
    }

    /// On-screen countdown; Escape cancels (the HUD is not key, so a global
    /// monitor is used and removed again).
    private static func countDown(_ seconds: Int) async throws {
        guard seconds > 0 else { return }
        var cancelled = false
        let monitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { cancelled = true }
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { cancelled = true; return nil }
            return event
        }
        defer {
            if let monitor { NSEvent.removeMonitor(monitor) }
            if let local { NSEvent.removeMonitor(local) }
        }
        try await runCountdown(seconds, cancelled: { cancelled }, show: { remaining in
            GestureHUD.shared.show(title: "\(remaining)", detail: "Capturing… · Esc to cancel", kind: .progress)
        }, dismiss: { GestureHUD.shared.dismiss() })
    }

    /// Escape is still monitored while the HUD fades, right up to the read.
    static func runCountdown(
        _ seconds: Int, cancelled: () -> Bool, show: (Int) -> Void, dismiss: () -> Void,
        sleep: @MainActor (UInt64) async throws -> Void = { try await Task.sleep(nanoseconds: $0) }
    ) async throws {
        guard seconds > 0 else { return }
        do {
            defer { dismiss() }
            for remaining in stride(from: seconds, through: 1, by: -1) {
                show(remaining)
                for _ in 0..<10 {
                    try await sleep(100_000_000)
                    if cancelled() { throw CaptureError.cancelled }
                }
            }
        }
        try await sleep(150_000_000)
        if cancelled() { throw CaptureError.cancelled }
    }

    /// `marks`: drawn on the selection. The editor gets them as its own
    /// objects; every other way has them in the picture.
    private func finish(_ clean: CaptureResult, kind: CaptureKind, actionOverride: AfterCaptureAction? = nil,
                        pins: Bool = false, marks: [CaptureMark] = []) async -> Bool {
        if CaptureSettings.playsSound { playCaptureSound() }

        let action = pins ? .doNothing : actionOverride ?? CaptureSettings.afterCapture
        var captured = clean
        // 9.6.2: the editor gets the marks as its own objects, but what was
        // blacked out isn't in the picture the history and the file keep.
        let drawn = action == .openAnnotate ? marks.filter { $0.kind == .cover } : marks
        if !drawn.isEmpty {
            guard let marked = await CaptureMark.drawn(drawn, on: clean) else {
                // Without them a cover would be missing: nothing goes out as if it were there.
                GestureHUD.shared.show(title: "Marks Not Drawn", detail: "The capture opens in the editor with them; it isn't saved yet", kind: .failure)
                let unsaved = CaptureHistoryEntry(image: clean.image, kind: clean.kind, capturedAt: clean.capturedAt,
                                                  windowTitle: clean.windowTitle, fileURL: nil, scale: clean.scale)
                AnnotationEditorController.shared.open(capture: unsaved, url: nil, marks: marks.map { $0.object(on: clean.globalRect) })
                return false
            }
            captured = marked
        }
        // 9.3.1: not for Capture Text, whose picture is only read: it was drawn on
        // the preset's canvas, shadow and wallpaper included, for the history.
        let result: CaptureResult
        if actionOverride == .doNothing {
            result = captured
        } else {
            result = await Self.applyingAutomaticBackground(captured, action: action)
        }
        let stored = CaptureHistory.shared.add(result, url: nil)
        produced = stored
        // 9.3.1: its file is noted with the history off as well. The card said
        // that a saved capture wasn't, and saving it there wrote it twice.
        let target = CaptureHistory.shared.exportTarget(for: stored)

        if pins { PinnedScreenshotController.shared.pin(entry: stored, url: nil) }
        switch action {
        case .doNothing:
            break
        case .copyToClipboard:
            do {
                try await ScreenCaptureService.shared.copyToClipboardAsync(result)
                GestureHUD.shared.show(title: "Copied", detail: "Capture on the clipboard")
                if QuickAccessPolicy.showsOverlayAfterCapture(action: action, overlayEnabled: CaptureSettings.overlayEnabled,
                        alsoAfterCopyOrSave: CaptureSettings.overlayAfterCopyOrSave, actionSucceeded: true) {
                    showOverlay(for: stored)
                }
            } catch {
                GestureHUD.shared.show(title: "Couldn't Copy", detail: error.localizedDescription)
                showOverlay(for: stored, explicit: true)
                return false
            }
        case .saveToDisk:
            do {
                let url = try await ScreenCaptureService.shared.writeToDiskAsync(result)
                CaptureHistory.shared.attachFile(url, ifCurrent: target)
                GestureHUD.shared.show(title: "Saved", detail: url.lastPathComponent)
                if QuickAccessPolicy.showsOverlayAfterCapture(action: action, overlayEnabled: CaptureSettings.overlayEnabled,
                        alsoAfterCopyOrSave: CaptureSettings.overlayAfterCopyOrSave, actionSucceeded: true) {
                    showOverlay(for: stored)
                }
            } catch {
                GestureHUD.shared.show(title: "Couldn't Save", detail: error.localizedDescription)
                showOverlay(for: stored, explicit: true)
                return false
            }
        case .openAnnotate:
            // Annotation is still useful even if persisting the original fails;
            // never silently disguise that failure as a successful save. 9.2:
            // the editor has the pixels and doesn't wait for the file.
            AnnotationEditorController.shared.open(capture: stored, url: nil, marks: marks.map { $0.object(on: clean.globalRect) },
                                                   base: drawn.isEmpty ? nil : clean.image)
            do {
                CaptureHistory.shared.attachFile(try await ScreenCaptureService.shared.writeToDiskAsync(result), ifCurrent: target)
            } catch {
                GestureHUD.shared.show(title: "Original Save Failed", detail: error.localizedDescription)
                return false
            }
        case .showOverlay:
            showOverlay(for: stored)
        }
        // OCR is a text-only command. Never send its raw pixels or replace
        // the result with a link. Unedited annotation inputs are local too.
        if Self.allowsAutomaticUpload(action: action, override: actionOverride) {
            ShareUpload.afterCapture(result)
        }
        return true
    }

    nonisolated static func allowsAutomaticUpload(action: AfterCaptureAction, override: AfterCaptureAction?) -> Bool {
        // An ordinary screenshot may have a separately configured upload
        // even when the user's default local action is Do Nothing.
        action != .openAnnotate && override != .doNothing
    }

    /// CleanShot's "Automatically apply preset to all screenshots": the
    /// chosen Background Tool preset is rendered into every new screenshot.
    /// Holding ⇧ while capturing skips it; the editor applies it itself, so
    /// screenshots opened straight into Annotate are left untouched here.
    static func applyingAutomaticBackground(_ result: CaptureResult, action: AfterCaptureAction,
                                            shiftHeld: Bool = NSEvent.modifierFlags.contains(.shift)) async -> CaptureResult {
        guard action != .openAnnotate, result.kind != .videoRecording, !shiftHeld,
              let background = AnnotationBackgroundPresetStore.automaticBackground() else { return result }
        var document = AnnotationDocument(baseImage: result.image)
        document.background = background
        // 9.2: a shadow around a whole display takes a while; not on main.
        let ready = document, scale = result.scale
        let drawn = await Task.detached(priority: .userInitiated, operation: { ready.render(scale: scale) }).value
        AnnotationEditorController.shared.letGoSoon()
        guard let rendered = drawn else { return result }
        return CaptureResult(image: rendered, globalRect: result.globalRect, scale: result.scale, kind: result.kind,
                             windowTitle: result.windowTitle, capturedAt: result.capturedAt)
    }

    func showRecordingOverlay(for entry: CaptureHistoryEntry) {
        // Respect the same Quick Access close preference for screenshots and
        // recordings; a recording must not mysteriously vanish after 10 sec.
        showOverlay(for: entry)
    }

    private func showOverlay(for entry: CaptureHistoryEntry, forcedAutoCloseSeconds: TimeInterval? = nil,
                             explicit: Bool = false) {
        guard explicit || CaptureSettings.overlayEnabled else { return }
        if let existing = overlayControllers.first(where: { $0.captureID == entry.id }) {
            if areQuickAccessHidden {
                areQuickAccessHidden = false
                overlayControllers.forEach { $0.setTemporarilyHidden(false) }
            } else { existing.setTemporarilyHidden(false) }
            return
        }
        let controller = QuickAccessOverlayController(
            entry: entry, stackIndex: overlayControllers.count,
            forcedAutoCloseSeconds: forcedAutoCloseSeconds)
        controller.onDismiss = { [weak self, weak controller] deleted in
            guard let self, let controller else { return }
            self.overlayControllers.removeAll { $0 === controller }
            if !deleted { self.noteClosed(entry) }
            self.reflowOverlaysByDisplay()
        }
        controller.onDisplayTopologyChange = { [weak self] in
            self?.reflowOverlaysByDisplay()
        }
        overlayControllers.append(controller)
        if areQuickAccessHidden {
            areQuickAccessHidden = false
            for visible in overlayControllers.dropLast() {
                visible.setTemporarilyHidden(false)
            }
        }
        if overlayControllers.count > QuickAccessPolicy.maximumVisible,
           let oldest = overlayControllers.first {
            oldest.dismiss(deleteFile: false)
        }
        reflowOverlaysByDisplay()
        controller.present()
    }

    /// The system's own screenshot sound, so the capture sounds like a macOS one.
    private func playCaptureSound() {
        AOMSystemSound.play("Grab")
    }

    // MARK: - Desktop icons

    /// Whether Finder currently draws desktop icons (`CreateDesktop`, default true).
    var desktopIconsVisible: Bool {
        (CFPreferencesCopyAppValue("CreateDesktop" as CFString, "com.apple.finder" as CFString) as? Bool) ?? true
    }

    /// CleanShot's menu-bar "Hide Desktop Icons / Show Desktop Icons" toggle.
    /// Same Finder mechanism as the capture-time option; restarts Finder.
    func toggleDesktopIcons() {
        let domain = "com.apple.finder" as CFString
        let hide = desktopIconsVisible
        CFPreferencesSetAppValue("CreateDesktop" as CFString, (!hide) as CFBoolean, domain)
        CFPreferencesAppSynchronize(domain)
        Self.restartFinder()
        GestureHUD.shared.show(title: "Desktop Icons", detail: hide ? "Hidden" : "Visible")
    }

    /// Hides the desktop icons for the duration of the capture.
    ///
    /// This writes a Finder preference and restarts Finder, which is why it is
    /// opt-in: it is visible to the user and briefly interrupts any Finder window
    /// they have open. The previous value is returned so it can be put back.
    private func hideDesktopIconsIfNeeded() throws -> Bool? {
        guard CaptureSettings.hidesDesktopIcons else { return nil }
        let domain = "com.apple.finder" as CFString
        let previous = (CFPreferencesCopyAppValue("CreateDesktop" as CFString, domain) as? Bool) ?? true
        // Remember what to put back: if AOM quits or crashes mid-capture, the next launch or
        // quit restores it (restoreInterruptedDesktopIcons) instead of leaving the icons hidden.
        UserDefaults.standard.set(previous, forKey: Self.desktopIconsRestoreKey)
        CFPreferencesSetAppValue("CreateDesktop" as CFString, false as CFBoolean, domain)
        CFPreferencesAppSynchronize(domain)
        Self.restartFinder()
        return previous
    }

    private func restoreDesktopIconsIfNeeded(_ previous: Bool?) {
        guard let previous else { return }
        Self.writeDesktopIcons(previous)
        UserDefaults.standard.removeObject(forKey: Self.desktopIconsRestoreKey)
    }

    private static let desktopIconsRestoreKey = "AOMCaptureDesktopIconsRestore"

    private static func writeDesktopIcons(_ visible: Bool) {
        let domain = "com.apple.finder" as CFString
        CFPreferencesSetAppValue("CreateDesktop" as CFString, visible as CFBoolean, domain)
        CFPreferencesAppSynchronize(domain)
        restartFinder()
    }

    /// Launch and quit: a capture that was still hiding the desktop icons when AOM ended
    /// (quit, crash, force quit) puts the icons back. Does nothing when no capture was interrupted.
    static func restoreInterruptedDesktopIcons() {
        guard let previous = UserDefaults.standard.object(forKey: desktopIconsRestoreKey) as? Bool else { return }
        UserDefaults.standard.removeObject(forKey: desktopIconsRestoreKey)
        writeDesktopIcons(previous)
    }

    private static func waitForFinder(timeout: TimeInterval) async {
        let deadline = Date().addingTimeInterval(timeout)
        try? await Task.sleep(nanoseconds: 60_000_000) // killall has to land first
        while Date() < deadline {
            if NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder")
                .contains(where: { $0.isFinishedLaunching }) { return }
            try? await Task.sleep(nanoseconds: 40_000_000)
        }
    }

    private static func restartFinder() {
        // A failure here means Finder was not running, which is not a problem.
        AOMSystemRestarter.restartSoon(["Finder"])
    }

    // MARK: - Selection UI

    /// Presents the area-selection overlay and returns the chosen global rect, or
    /// `nil` when the user pressed Escape.
    /// 7.23: the area picker alone, for a trigger's screen region (global,
    /// top-left coordinates); nothing is captured.
    func pickRegion() async -> CGRect? {
        guard beginCaptureRequest() else { return nil }
        defer { gate.end() }
        return await presentSelection(scope: .textTriggerRegion)?.fixedRegion
    }

    private func presentSelection(integrated: Bool = false, startInWindowMode: Bool = false,
                                  scope: SelectionOverlayScope = .areaOrWindow) async -> CaptureOverlaySelection? {
        // A separate Pin Window operation can already own this overlay.
        guard !SelectionOverlayController.isActive else { return nil }
        return await withCheckedContinuation { continuation in
            let controller = SelectionOverlayController(integrated: integrated, startInWindowMode: startInWindowMode,
                                                        scope: scope) { [weak self] rect in
                // Return the choice as one immutable value. Never keep the
                // overlay or its full-resolution backdrops during a timer.
                let overlay = self?.selectionOverlay
                self?.selectionOverlay = nil
                guard let rect, let overlay else { continuation.resume(returning: nil); return }
                continuation.resume(returning: CaptureOverlaySelection(
                    rect: rect, mode: overlay.selectedMode, window: overlay.selectedWindow, frozen: overlay.frozen?.cut(to: rect),
                    finish: overlay.finish, marks: overlay.marks))
            }
            selectionOverlay = controller
            controller.present()
        }
    }

    private func presentWindowPicker() async -> SCWindow? {
        do {
            let windows = try await ScreenCaptureService.shared.capturableWindows()
            guard !windows.isEmpty else { throw CaptureError.noWindowFound }
            return await WindowPickerController.present(windows: windows)
        } catch {
            GestureHUD.shared.show(title: "No Windows", detail: error.localizedDescription)
            return nil
        }
    }
}

/// A window's highlighted frame is presentation geometry, not permission
/// to read that part of the desktop. Resolve its identity after any delay.
struct CaptureOverlaySelection {
    let rect: CGRect
    let mode: IntegratedCaptureMode
    let window: WindowHitSnapshot.Identity?
    /// 9.2: what the selection was drawn on, with Freeze Screen on: the
    /// capture itself. The screen as it is by then was taken instead, without
    /// the tooltip or the moment of a video it was frozen for.
    var frozen: CaptureResult?
    /// 9.4: Copy, Save, Annotate or Pin, chosen on the selection itself.
    var finish: CaptureFinish?
    var marks: [CaptureMark] = []

    /// Neither scrolling nor a persistent screen-text trigger can track a window.
    var fixedRegion: CGRect? { mode == .area && window == nil ? rect : nil }

    /// The chosen area as it was frozen, or as it is now.
    @MainActor
    func readSelectedArea() async throws -> CaptureResult {
        if let frozen { return frozen }
        return try await ScreenCaptureService.shared.captureArea(rect)
    }

    /// `after`: a countdown, after which the screen as it is then is wanted.
    @MainActor
    func capture(after wait: (@MainActor () async throws -> Void)? = nil,
                 readArea: @MainActor (CGRect) async throws -> CaptureResult = {
                     try await ScreenCaptureService.shared.captureArea($0)
                 },
                 readWindow: @MainActor (WindowHitSnapshot.Identity) async throws -> CaptureResult = {
                     let service = ScreenCaptureService.shared
                     let target = try await service.capturableWindow(matching: $0)
                     return try await service.captureWindow(target)
                 }) async throws -> CaptureResult {
        switch mode {
        case .window:
            guard let window else { throw CaptureError.noWindowFound }
            try await wait?()
            return try await readWindow(window)
        case .area:
            if wait == nil, let frozen { return frozen }
            try await wait?()
            return try await readArea(rect)
        default:
            // All-In-One handles its other explicit tool modes separately.
            throw CaptureError.cancelled
        }
    }
}

/// Shared by the menu and shortcut entry points, including clipboard OCR.
/// Reserve on the main actor before scheduling any asynchronous work.
struct CaptureRequestGate {
    private var busy = false
    mutating func begin() -> Bool {
        guard !busy else { return false }
        busy = true
        return true
    }
    mutating func end() { busy = false }
}
