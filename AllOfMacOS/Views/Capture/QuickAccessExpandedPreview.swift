import AOMCore
import AppKit
import AVKit
import SwiftUI
import UniformTypeIdentifiers

/// One preview surface shared by Quick Access and Capture History.
@MainActor
final class QuickAccessExpandedPreview: NSObject, NSWindowDelegate {
    static let shared = QuickAccessExpandedPreview()
    private var windows: [UUID: NSWindow] = [:]

    func open(entry: CaptureHistoryEntry) {
        if let existing = windows[entry.id] {
            AOMOverlayActivation.present(existing)
            return
        }
        // 9.3.1: on the display the capture is looked at on. It opened on the one
        // with the menu bar, sized for the one with the keys.
        let visible = NSScreen.underPointer?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = CGSize(width: min(visible.width - 48, max(720, min(1100, entry.pointSize.width + 48))),
                          height: min(visible.height - 80, max(480, min(780, entry.pointSize.height + 100))))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = entry.displayName
        window.applyCaptureVisibilityPreference()
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.toolbarStyle = .unified
        window.contentMinSize = NSSize(width: 600, height: 380)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.setFrameOrigin(NSPoint(x: visible.midX - window.frame.width / 2, y: visible.midY - window.frame.height / 2))
        window.contentView = NSHostingView(rootView: CapturePreviewContent(entry: entry, fullSizeChrome: true,
            onClose: { [weak window] in window?.close() }))
        AOMOverlayActivation.present(window)
        windows[entry.id] = window
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }
        windows = windows.filter { $0.value !== closing }
        // 9.3.1: with its full picture or its player, whatever still holds the
        // window. After this event, so SwiftUI isn't torn down inside its own close.
        DispatchQueue.main.async { closing.contentView = nil }
    }
}

struct CapturePreviewContent: View {
    let entry: CaptureHistoryEntry
    var fullSizeChrome = false
    var onClose: () -> Void = {}
    /// Save goes from the bar once the picture has its file.
    @ObservedObject private var history = CaptureHistory.shared
    @State private var zoom: CGFloat? = nil
    @State private var player: AVPlayer?
    /// The full picture, held while the window is open (9.2). The view asked
    /// the history for it with every size and zoom, and an older one that had
    /// been let go was unpacked again on the main thread each time.
    @State private var picture: CGImage?
    private var isVideo: Bool { entry.kind == .videoRecording }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: AOMSpace.x2) {
                if fullSizeChrome {
                    Color.clear.frame(width: AOMFeatureSize.trafficLightsInset, height: AOMFeatureSize.barControlHeight)
                }
                Text(entry.displayName).font(AOMFont.callout.weight(.medium))
                    .foregroundStyle(AOMColor.textGuide).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: AOMSpace.x2)
                if !isVideo { zoomMenu }
            }
            // Beside the window's buttons and as high as their bar. It stood
            // under them, with an empty strip above it (9.9).
            .padding(.horizontal, AOMSpace.x3).frame(height: fullSizeChrome ? AOMFeatureSize.barControlHeight : AOMSize.rowDetail)
            .background(.bar)
            AOMDivider()
            canvas
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .underPageBackgroundColor))
                .contentShape(Rectangle())
                .aomActionMenu { actions.asCaptureMenu }
            AOMDivider()
            HStack(spacing: AOMSpace.x3) {
                CaptureDragHandle()
                    .onDrag { CaptureItemActions.dragProvider(entry) }
                Text((CaptureSelectionSnapshot([entry])?.details ?? []).aomMetaLine())
                    .aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide).lineLimit(1)
                Spacer(minLength: 0)
                AOMBarActions(target: "Capture", actions: actions, limit: 4)
            }
            .padding(.horizontal, AOMSpace.x3).frame(height: AOMSize.rowDetail)
            .background(.bar)
        }
        .background(AOMColor.canvas)
        .ignoresSafeArea(.container, edges: fullSizeChrome ? .top : [])
        .background(CaptureKeyEventHandler { handleKey($0) })
        .onAppear {
            if let url = entry.playableVideoURL { player = AVPlayer(url: url) }
        }
        .task(id: entry.thumbnailKey) {
            // One that can't be read keeps its small picture.
            if !isVideo { picture = try? await entry.readImage() }
        }
        .onDisappear { player?.pause(); player = nil }
    }

    private var zoomMenu: some View {
        Menu {
            Button("Fit to Window") { zoom = nil }.keyboardShortcut("0", modifiers: .command)
            ForEach([25, 50, 75, 100, 125, 150, 200, 300, 400], id: \.self) { percent in
                Button("\(percent)%") { zoom = CGFloat(percent) / 100 }
            }
        } label: {
            Text(zoom.map { "\(Int($0 * 100))%" } ?? "Fit").font(AOMFont.callout).monospacedDigit()
                .padding(.horizontal, AOMSpace.x3).frame(height: AOMSize.rowSingle)
        }
        .menuStyle(.borderlessButton).fixedSize()
        .background(AOMColor.track, in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
        .help("Zoom (⌘0 fits, ⌘1 is the actual size)")
    }

    // MARK: - Actions (9.3, U2)

    /// The ones the gallery has, in its order.
    private var actions: [AOMBarAction] {
        guard let captures = CaptureSelectionSnapshot([entry]) else { return [] }
        return CaptureActionList(captures: captures, page: CaptureActionList.Page(
            copy: { _ in CapturePreviewActions.copy(entry, completion: ending()) },
            save: { _ in CapturePreviewActions.save(entry, completion: ending()) },
            say: { text, _ in GestureHUD.shared.show(title: text) },
            ending: { ending() }
        ), live: { [entry] }).actions
    }

    /// The same rule as the Quick Access card: what is done closes the window,
    /// ⌥ keeps it, and what failed never closes it.
    private func ending() -> (Bool) -> Void {
        let keeps = NSEvent.modifierFlags.contains(.option)
        return { isDone in
            if QuickAccessPolicy.closesSurface(afterSucceeded: isDone, optionPressed: keeps) { onClose() }
        }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift]), key = AOMKeyLetter.of(event)
        // Space and ⌘Y close what they opened.
        if modifiers.isEmpty && (event.keyCode == 49 || event.keyCode == 53) || modifiers == .command && (key == "w" || key == "y") {
            if !event.isARepeat { onClose() }
            return true
        }
        if !isVideo, modifiers == .command, key == "0" || key == "1" {
            zoom = key == "0" ? nil : 1
            return true
        }
        guard let action = actions.meant(by: event, withOption: [.copy, .save, .annotate, .pinToScreen]) else { return false }
        if action.isEnabled, !event.isARepeat { action.run() }
        return true
    }

    @ViewBuilder private var canvas: some View {
        if isVideo {
            if let player {
                AOMPlayerView(player: player).padding(AOMSpace.x4)
            } else {
                ContentUnavailableView {
                    Label("Recording Unavailable", systemImage: "video.slash")
                } description: {
                    Text("The original MP4 is missing or can't be verified. No file was opened.")
                } actions: {
                    CaptureReviewFolderButton(entry: entry)
                }
            }
        } else {
            GeometryReader { geometry in
                let fit = min(max(1, geometry.size.width - AOMSpace.x8) / max(1, entry.pointSize.width),
                              max(1, geometry.size.height - AOMSpace.x8) / max(1, entry.pointSize.height))
                let factor = zoom ?? min(1, fit)
                ScrollView([.horizontal, .vertical]) {
                    captureImage
                        .frame(width: entry.pointSize.width * factor, height: entry.pointSize.height * factor)
                        .background(TransparencyGrid())
                        .padding(AOMSpace.x4)
                        .frame(minWidth: geometry.size.width, minHeight: geometry.size.height)
                        .background(NativeScrollChrome(.overlay))
                }.scrollIndicators(.aomQuiet)
            }
        }
    }

    private var captureImage: some View {
        Group {
            if let picture {
                Image(decorative: picture, scale: entry.scale).resizable().interpolation(.high)
            } else {
                CaptureThumbnailView(entry: entry, interpolation: .high)
            }
        }
        .aomElevation(.raised)
    }
}

/// An old path is a hint for a deliberate Finder review, never permission
/// to open the file. Finder receives the folder only.
struct CaptureReviewFolderButton: View {
    let entry: CaptureHistoryEntry
    var body: some View {
        if let url = entry.fileURL, url.isFileURL {
            Button("Review Folder in Finder") {
                guard entry.fileURL == url else { return }
                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: url.deletingLastPathComponent().path)
            }
            .buttonStyle(AOMSoftButtonStyle())
            .help("Check the original folder for \(url.lastPathComponent). No file will be opened.")
        }
    }
}

@MainActor
enum CapturePreviewActions {
    /// Unpacked off the main thread when the history let the picture go. 9.3: a
    /// picture that can't be read is a failure; it was copied and saved as an
    /// empty one.
    static func result(_ entry: CaptureHistoryEntry) async throws -> CaptureResult {
        CaptureResult(image: try await entry.readImage(), globalRect: CGRect(origin: .zero, size: entry.pointSize), scale: entry.scale,
                      kind: entry.kind, windowTitle: entry.windowTitle, capturedAt: entry.capturedAt)
    }

    @discardableResult
    static func edit(_ entry: CaptureHistoryEntry) -> Bool {
        if entry.kind == .videoRecording {
            guard let url = entry.playableVideoURL else {
                GestureHUD.shared.show(title: "Recording Unavailable", detail: "Check the original MP4 in Finder.")
                return false
            }
            RecordingExportEditorController.shared.open(source: url)
        } else {
            AnnotationEditorController.shared.open(capture: entry, url: entry.currentCaptureURL)
        }
        return true
    }

    static func shareItem(_ entry: CaptureHistoryEntry) -> Any? {
        if let url = entry.currentCaptureURL { return url }
        guard entry.kind != .videoRecording else { return nil }
        return NSImage(cgImage: entry.image, size: entry.pointSize)
    }

    /// 9.3.1: the same with a picture without a file unpacked off the main thread
    /// first, or why it can't be.
    private static func loadedItem(_ entry: CaptureHistoryEntry) async throws -> Any? {
        if entry.kind != .videoRecording, entry.currentCaptureURL == nil { _ = try await entry.readImage() }
        return shareItem(entry)
    }

    static func share(_ entry: CaptureHistoryEntry, from view: NSView) {
        Task { @MainActor in
            do {
                guard let item = try await loadedItem(entry) else {
                    GestureHUD.shared.show(title: "Recording Unavailable", detail: "No verified MP4 to share.")
                    return
                }
                guard view.window != nil else { return }
                NSSharingServicePicker(items: [item]).show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
            } catch {
                GestureHUD.shared.show(title: "Couldn't Share", detail: error.localizedDescription)
            }
        }
    }

    /// 9.3 (U2): one or several, from a menu, the bar or a key. Files as files,
    /// the rest as pictures.
    static func share(_ entries: [CaptureHistoryEntry]) {
        Task { @MainActor in
            do {
                var items: [Any] = []
                for entry in entries {
                    guard let item = try await loadedItem(entry) else { throw CaptureError.unreadable }
                    items.append(item)
                }
                AOMShare.show(items)
            } catch {
                GestureHUD.shared.show(title: "Couldn't Share", detail: entries.count == 1 ? error.localizedDescription : "One of the captures can't be read.")
            }
        }
    }

    static func copy(_ entry: CaptureHistoryEntry, completion: @escaping (Bool) -> Void = { _ in }) {
        copyReporting(entry, completion: { error in
            if let error {
                GestureHUD.shared.show(title: "Copy Failed", detail: error)
            } else {
                GestureHUD.shared.show(title: "Copied", detail: entry.kind == .videoRecording ? "MP4 file copied" : "Image copied")
            }
            completion(error == nil)
        })
    }

    /// Only the synchronous replacement may touch clipboard contents. Keep
    /// preparation, version lookup and commit injectable for isolated tests.
    struct ImageClipboard {
        var changeCount: @MainActor () -> Int = { NSPasteboard.general.changeCount }
        var prepare: @MainActor (CaptureResult) async throws -> NSPasteboardItem = {
            try await ScreenCaptureService.shared.clipboardImageItem($0)
        }
        var replace: @MainActor (NSPasteboardItem) throws -> Void = {
            try ScreenCaptureService.shared.replaceClipboardImage(with: $0)
        }
    }

    /// The copy without a HUD, for callers inside the main window that confirm
    /// with a toast (design-3.4.0 b.5): `completion(nil)` on success, else the
    /// reason. Runs exactly once.
    static func copyReporting(_ entry: CaptureHistoryEntry, clipboard: ImageClipboard = ImageClipboard(),
                              includeVerifiedFile: Bool = false,
                              isCurrent: @escaping @MainActor () -> Bool = { true },
                              completion: @escaping (String?) -> Void) {
        if entry.kind == .videoRecording {
            guard let url = entry.playableVideoURL,
                  ScreenCaptureService.shared.copyFileToClipboard(url) else {
                completion("The MP4 file could not be copied.")
                return
            }
            completion(nil)
            return
        }
        // Sample synchronously, not on the task's first turn: another copy
        // between the click and that turn must win too.
        let generation = clipboard.changeCount()
        let revision = entry.imageRevision
        let file = entry.fileURL
        let fileIdentity = entry.fileIdentity
        Task { @MainActor in
            do {
                let item = try await clipboard.prepare(try await result(entry))
                // The file may have been replaced while the PNG was encoding.
                // Keep only the history pixels in that case, never the new URL.
                if includeVerifiedFile, let url = entry.currentCaptureURL {
                    guard item.setString(url.absoluteString, forType: .fileURL) else {
                        throw CaptureError.encodeFailed
                    }
                }
                guard !Task.isCancelled, entry.imageRevision == revision, entry.fileURL == file,
                      entry.fileIdentity == fileIdentity, isCurrent(), clipboard.changeCount() == generation else {
                    completion("The capture, selection or clipboard changed. Nothing copied.")
                    return
                }
                // No suspension or additional encoding between this guard and clear.
                try clipboard.replace(item)
                completion(nil)
            } catch {
                completion(error.localizedDescription)
            }
        }
    }

    /// A stale export is still a real file. Leave the preview open and tell
    /// the user what happened instead of showing the newer edit as saved.
    private static func finishImageExport(_ url: URL, target: CaptureHistory.ExportTarget,
                                          completion: (Bool) -> Void) {
        guard CaptureHistory.shared.attachFile(url, ifCurrent: target) else {
            GestureHUD.shared.show(title: "Copy Saved", detail: "Saved \(url.lastPathComponent). The capture changed; history was left alone.")
            completion(false)
            return
        }
        GestureHUD.shared.show(title: "Saved", detail: url.lastPathComponent)
        completion(true)
    }

    /// Completion is true only for the current capture. Cancellation, a
    /// failed write or a stale export leaves the surface open. Runs once.
    static func save(_ entry: CaptureHistoryEntry, completion: @escaping (Bool) -> Void = { _ in }) {
        let prompt = QuickAccessPolicy.shouldPromptSave(
            asksForName: CaptureSettings.asksForNameAfterCapture,
            optionPressed: NSEvent.modifierFlags.contains(.option))
        if prompt {
            saveAs(entry, completion: completion)
            return
        }
        if entry.kind == .videoRecording {
            guard let file = entry.playableVideoURL else {
                GestureHUD.shared.show(title: "Save Failed", detail: "The recording is missing or could not be verified.")
                completion(false)
                return
            }
            GestureHUD.shared.show(title: "Saved", detail: file.lastPathComponent)
            completion(true)
            return
        }
        if let file = entry.currentCaptureURL {
            GestureHUD.shared.show(title: "Saved", detail: file.lastPathComponent)
            completion(true)
            return
        }
        // F-04B: write the never-saved capture off the main thread, then run
        // the caller's completion exactly once on every path.
        let target = CaptureHistory.shared.exportTarget(for: entry)
        Task { @MainActor in
            do {
                let url = try await ScreenCaptureService.shared.writeToDiskAsync(try await result(entry))
                finishImageExport(url, target: target, completion: completion)
            } catch {
                GestureHUD.shared.show(title: "Save Failed", detail: error.localizedDescription)
                completion(false)
            }
        }
    }

    /// 9.3 (U2): the pictures among several that have no file yet, each under a
    /// name of its own: in the export folder, or in the one that is chosen for
    /// all of them where Capture Settings asks for a name. A task, which says
    /// itself what came of it.
    static func save(_ entries: [CaptureHistoryEntry], finished: @escaping @MainActor () -> Void) {
        let pictures = entries.filter { $0.kind != .videoRecording && $0.currentCaptureURL == nil }
        // 9.6.2: a recording whose file is gone isn't saved.
        let lost = entries.filter { $0.kind == .videoRecording && $0.playableVideoURL == nil }
        guard !pictures.isEmpty else {
            if !lost.isEmpty {
                GestureHUD.shared.show(title: "Recording Missing", detail: "\(lost[0].displayName)\(lost.count > 1 ? " and \(lost.count - 1) more" : "") can’t be found.", kind: .failure)
                return finished()
            }
            GestureHUD.shared.show(title: "Saved Already", detail: "Each of them has its file.")
            return finished()
        }
        guard QuickAccessPolicy.shouldPromptSave(asksForName: CaptureSettings.asksForNameAfterCapture,
                                                 optionPressed: NSEvent.modifierFlags.contains(.option)) else {
            return save(pictures, lost: lost, in: CaptureSettings.saveDirectory, finished: finished)
        }
        let panel = AOMFilePicker.open(files: false, folders: true, directory: CaptureSettings.saveDirectory, createsFolders: true,
                                       message: "Choose a folder for the \(pictures.count) captures.", prompt: "Save")
        AOMOverlayActivation.beginSheet(panel) { response in
            guard response == .OK, let folder = panel.url else { return finished() }
            save(pictures, lost: lost, in: folder, finished: finished)
        }
    }

    private static func save(_ entries: [CaptureHistoryEntry], lost: [CaptureHistoryEntry] = [], in folder: URL, finished: @escaping @MainActor () -> Void) {
        let total = Int64(entries.count)
        let job = AOMJobs.shared.start(.capture, total == 1 ? "Save 1 Capture" : "Save \(total.formatted()) Captures",
                                       AOMJobProgress("Saving", total: total), isOnItsOwn: true)
        Task { @MainActor in
            var saved: [URL] = [], failed: [CaptureHistoryEntry] = []
            var failures = lost.map { AOMJobFailure($0.displayName, "The recording is missing.") }
            for (index, entry) in entries.enumerated() where !job.line.isStopped {
                job.report(AOMJobProgress("Saving", done: Int64(index + 1), total: total, detail: entry.displayName))
                let target = CaptureHistory.shared.exportTarget(for: entry)
                do {
                    let url = try await ScreenCaptureService.shared.writeToDiskAsync(try await result(entry), directory: folder)
                    // One that was edited meanwhile keeps its place among the unsaved ones.
                    CaptureHistory.shared.attachFile(url, ifCurrent: target)
                    saved.append(url)
                } catch {
                    failed.append(entry)
                    failures.append(AOMJobFailure(entry.displayName, error.localizedDescription))
                }
            }
            job.showInFinder(saved, in: folder)
            if !failed.isEmpty { job.onRetry = { save(failed, in: folder) {} } }
            job.end(.counted(saved.count, of: entries.count + lost.count, "saved", isStopped: job.line.isStopped, failures: failures))
            finished()
        }
    }

    /// Beside the destination first, so that one that fails leaves what was there.
    private nonisolated static func copy(_ source: URL, to destination: URL) throws {
        guard source.standardizedFileURL != destination.standardizedFileURL else { return }
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(".aom-export-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try FileManager.default.copyItem(at: source, to: temporary)
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary)
        } else {
            try FileManager.default.moveItem(at: temporary, to: destination)
        }
    }

    /// `asSheet`: of the window that has the keys. A card and a pin are too small
    /// to hold one. `name`: of the file it was opened from. Runs once.
    ///
    /// 9.3.1: offers the name a save to the export folder gives, with the user's
    /// own template, in the format it is written in. It was "Screenshot-1A2B3C4D",
    /// and one opened from a photo.heic was offered as a HEIC and written as a PNG.
    static func saveAs(_ entry: CaptureHistoryEntry, asSheet: Bool = true, name: String? = nil,
                       completion: @escaping (Bool) -> Void = { _ in }) {
        if let known = name ?? entry.fileURL?.deletingPathExtension().lastPathComponent
            ?? (entry.kind == .videoRecording ? entry.displayName : nil) {
            return askWhereToSave(entry, name: known, asSheet: asSheet, completion: completion)
        }
        Task { @MainActor in
            do {
                let named = try await CaptureNaming.defaultName(for: result(entry))
                askWhereToSave(entry, name: named, asSheet: asSheet, completion: completion)
            } catch {
                GestureHUD.shared.show(title: "Save Failed", detail: error.localizedDescription)
                completion(false)
            }
        }
    }

    private static func askWhereToSave(_ entry: CaptureHistoryEntry, name: String, asSheet: Bool, completion: @escaping (Bool) -> Void) {
        let isVideo = entry.kind == .videoRecording, format = CaptureSettings.format
        let panel = AOMFilePicker.save(name: name + "." + (isVideo ? "mp4" : format.fileExtension),
                                       types: [isVideo ? .mpeg4Movie : format.contentType], directory: CaptureSettings.saveDirectory)
        let finished: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let destination = panel.url else {
                completion(false)
                return
            }
            if isVideo {
                let source = entry.playableVideoURL, target = CaptureHistory.shared.exportTarget(for: entry)
                Task { @MainActor in
                    do {
                        guard let source else {
                            throw CaptureError.captureFailed("The recording is missing or could not be verified.")
                        }
                        // 9.2: off the main thread. A long recording saved to
                        // another disk held AOM until it was copied.
                        try await Task.detached(priority: .userInitiated) { try copy(source, to: destination) }.value
                        CaptureHistory.shared.attachFile(destination, ifCurrent: target)
                        GestureHUD.shared.show(title: "Saved", detail: destination.lastPathComponent)
                        completion(true)
                    } catch {
                        GestureHUD.shared.show(title: "Save Failed", detail: error.localizedDescription)
                        completion(false)
                    }
                }
                return
            }
            // F-04D: snapshot the export target on the main actor, then encode
            // and atomically write to the panel's URL off it. The completion
            // runs exactly once, after the write resolves.
            let target = CaptureHistory.shared.exportTarget(for: entry)
            Task { @MainActor in
                do {
                    try await ScreenCaptureService.shared.writeToURLAsync(try await result(entry), to: destination, format: format)
                    finishImageExport(destination, target: target, completion: completion)
                } catch {
                    GestureHUD.shared.show(title: "Save Failed", detail: error.localizedDescription)
                    completion(false)
                }
            }
        }
        if asSheet { AOMOverlayActivation.beginSheet(panel, finished) } else { AOMOverlayActivation.begin(panel, finished) }
    }
}

/// Window-scoped keys remain available when a SwiftUI button owns focus.
/// Text entry, modal dialogs, other windows and child sheets keep their own keys.
struct CaptureKeyEventHandler: NSViewRepresentable {
    var handle: (NSEvent) -> Bool

    func makeNSView(context: Context) -> KeyView {
        let view = KeyView()
        view.handle = handle
        return view
    }

    func updateNSView(_ view: KeyView, context: Context) {
        view.handle = handle
    }

    static func dismantleNSView(_ view: KeyView, coordinator: ()) {
        view.removeMonitor()
    }

    final class KeyView: NSView {
        var handle: ((NSEvent) -> Bool)?
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeMonitor()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window,
                      event.window === window, window.isKeyWindow,
                      window.attachedSheet == nil, NSApp.modalWindow == nil,
                      (window.firstResponder as? NSTextView)?.isEditable != true else { return event }
                return self.handle?(event) == true ? nil : event
            }
        }

        func removeMonitor() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}

struct CaptureDragHandle: View {
    var body: some View {
        HStack(spacing: AOMSpace.x3 - AOMSpace.x0_5) {
            Image(systemName: "line.3.horizontal").font(AOMFont.badge).foregroundStyle(AOMColor.textTertiary)
            Text("Drag Me").font(AOMFont.callout.weight(.medium))
            Image(systemName: "line.3.horizontal").font(AOMFont.badge).foregroundStyle(AOMColor.textTertiary)
        }
        .foregroundStyle(AOMColor.textGuide).padding(.horizontal, AOMSpace.x3 + AOMSpace.x0_5)
        .frame(height: AOMFeatureSize.barControlHeight)
        .background(AOMColor.track, in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous).strokeBorder(AOMColor.hairline, lineWidth: 0.5))
        .accessibilityLabel("Drag image to another app")
    }
}
