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
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let visible = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1440, height: 900)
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
        window.center()
        window.contentView = NSHostingView(rootView: CapturePreviewContent(entry: entry, fullSizeChrome: true,
            onClose: { [weak window] in window?.close() }))
        window.makeKeyAndOrderFront(nil)
        windows[entry.id] = window
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }
        windows = windows.filter { $0.value !== closing }
    }
}

struct CapturePreviewContent: View {
    let entry: CaptureHistoryEntry
    var fullSizeChrome = false
    var onClose: () -> Void = {}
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
                Button { if CapturePreviewActions.edit(entry) { onClose() } } label: {
                    Label(isVideo ? "Edit Recording" : "Annotate", systemImage: isVideo ? "film.stack" : "pencil")
                        .aomText(AOMFont.callout.weight(.medium), AOMColor.text)
                        .padding(.horizontal, AOMSpace.x3).frame(height: AOMFeatureSize.barControlHeight)
                        .background(AOMColor.track, in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
                }
                .keyboardShortcut("e", modifiers: .command)
                .disabled(isVideo && entry.savedCaptureURL == nil)
                Button { saveAs() } label: {
                    Text("Save as…").font(AOMFont.headline)
                        .foregroundStyle(AOMColor.onAccent(AOMColor.accent))
                        .padding(.horizontal, AOMSpace.x4).frame(height: AOMFeatureSize.barControlHeight)
                        .background(AOMColor.accent, in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
                }.keyboardShortcut("s", modifiers: .command)
                    .disabled(isVideo && entry.savedCaptureURL == nil)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, AOMSpace.x3).frame(height: AOMSize.rowDetail)
            .background(.bar)
            AOMDivider()
            canvas
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .underPageBackgroundColor))
            AOMDivider()
            HStack(spacing: AOMSpace.x2) {
                if !isVideo {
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
                    .help("Zoom")
                }
                Spacer(minLength: AOMSpace.x2)
                if !isVideo {
                    Button { pin() } label: {
                        previewAction("pin.fill")
                    }.keyboardShortcut("p", modifiers: .command).help("Pin to Screen (⌘P) · ⌥ keeps the preview open")
                }
                if entry.savedCaptureURL != nil {
                    CaptureShareButton(entry: entry)
                        .frame(width: AOMFeatureSize.barButtonWidth - AOMSpace.x0_5, height: AOMSize.rowSingle)
                        .background(AOMColor.track, in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
                }
                Button { copy() } label: {
                    previewAction("doc.on.doc.fill")
                }.keyboardShortcut("c", modifiers: .command).help("Copy (⌘C) · ⌥ keeps the preview open")
                    .disabled(isVideo && entry.savedCaptureURL == nil)
                Button(action: onClose) { previewAction("xmark") }
                    .keyboardShortcut(.escape, modifiers: []).help("Close Preview (Space or Esc)")
            }
            .overlay {
                CaptureDragHandle()
                    .onDrag { CaptureItemActions.dragProvider(entry) }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, AOMSpace.x3).frame(height: AOMSize.rowDetail)
            .background(.bar)
        }
        .background(AOMColor.canvas)
        .background(CaptureKeyEventHandler { event in
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if (event.keyCode == 49 && modifiers.isEmpty) ||
                (event.keyCode == 13 && modifiers == .command) {
                if !event.isARepeat { onClose() }
                return true
            }
            guard !isVideo, modifiers == .command else { return false }
            switch event.charactersIgnoringModifiers {
            case "0": zoom = nil
            case "1": zoom = 1
            default: return false
            }
            return true
        })
        .onAppear {
            if let url = entry.playableVideoURL { player = AVPlayer(url: url) }
        }
        .task(id: entry.thumbnailKey) {
            if !isVideo { picture = await entry.loadImage() }
        }
        .onDisappear { player?.pause(); player = nil }
    }

    // Same rule as the Quick Access card (QuickAccessPolicy.closesSurface):
    // a completed action closes the preview, ⌥ keeps it, a failure never does.

    private func copy() {
        let keepOpen = NSEvent.modifierFlags.contains(.option)
        CapturePreviewActions.copy(entry) { ok in
            if QuickAccessPolicy.closesSurface(afterSucceeded: ok, optionPressed: keepOpen) { onClose() }
        }
    }

    private func saveAs() {
        let keepOpen = NSEvent.modifierFlags.contains(.option)
        CapturePreviewActions.saveAs(entry) { ok in
            if QuickAccessPolicy.closesSurface(afterSucceeded: ok, optionPressed: keepOpen) { onClose() }
        }
    }

    private func pin() {
        let keepOpen = NSEvent.modifierFlags.contains(.option)
        PinnedScreenshotController.shared.pin(entry: entry, url: entry.currentCaptureURL)
        if QuickAccessPolicy.closesSurface(afterSucceeded: true, optionPressed: keepOpen) { onClose() }
    }

    private func previewAction(_ symbol: String) -> some View {
        Image(systemName: symbol).font(AOMFont.body.weight(.medium))
            .foregroundStyle(AOMColor.text)
            .frame(width: AOMFeatureSize.barButtonWidth - AOMSpace.x0_5, height: AOMSize.rowSingle)
            .background(AOMColor.track, in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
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

/// Resolve only on the user's click, not when SwiftUI last rendered a URL.
@MainActor
private struct CaptureShareButton: NSViewRepresentable {
    let entry: CaptureHistoryEntry
    func makeCoordinator() -> Coordinator { Coordinator(entry) }
    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(image: NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: "Share") ?? NSImage(size: .zero),
                              target: context.coordinator, action: #selector(Coordinator.share(_:)))
        button.isBordered = false
        button.toolTip = "Share"
        button.setAccessibilityLabel("Share")
        return button
    }
    func updateNSView(_ button: NSButton, context: Context) { context.coordinator.entry = entry }
    @MainActor final class Coordinator: NSObject {
        var entry: CaptureHistoryEntry
        init(_ entry: CaptureHistoryEntry) { self.entry = entry }
        @objc func share(_ sender: NSButton) { CapturePreviewActions.share(entry, from: sender) }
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
            .help("Check the original folder for \(url.lastPathComponent). No file will be opened.")
        }
    }
}

@MainActor
enum CapturePreviewActions {
    /// Unpacked off the main thread when the history let the picture go.
    private static func result(_ entry: CaptureHistoryEntry) async -> CaptureResult {
        CaptureResult(image: await entry.loadImage(), globalRect: .zero, scale: entry.scale,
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

    static func share(_ entry: CaptureHistoryEntry, from view: NSView) {
        guard let item = shareItem(entry) else {
            GestureHUD.shared.show(title: "Recording Unavailable", detail: "No verified MP4 to share.")
            return
        }
        NSSharingServicePicker(items: [item]).show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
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
                let item = try await clipboard.prepare(await result(entry))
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
                let url = try await ScreenCaptureService.shared.writeToDiskAsync(await result(entry))
                finishImageExport(url, target: target, completion: completion)
            } catch {
                GestureHUD.shared.show(title: "Save Failed", detail: error.localizedDescription)
                completion(false)
            }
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

    static func saveAs(_ entry: CaptureHistoryEntry, completion: @escaping (Bool) -> Void = { _ in }) {
        let panel = NSSavePanel()
        let isVideo = entry.kind == .videoRecording
        panel.allowedContentTypes = [isVideo ? .mpeg4Movie : CaptureSettings.format.contentType]
        panel.directoryURL = CaptureSettings.saveDirectory
        panel.nameFieldStringValue = entry.fileURL?.lastPathComponent
            ?? "Screenshot-\(entry.id.uuidString.prefix(8)).\(isVideo ? "mp4" : CaptureSettings.format.fileExtension)"
        let finished: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let destination = panel.url else {
                completion(false)
                return
            }
            if isVideo {
                let source = entry.playableVideoURL, id = entry.id
                Task { @MainActor in
                    do {
                        guard let source else {
                            throw CaptureError.captureFailed("The recording is missing or could not be verified.")
                        }
                        // 9.2: off the main thread. A long recording saved to
                        // another disk held AOM until it was copied.
                        try await Task.detached(priority: .userInitiated) { try copy(source, to: destination) }.value
                        CaptureHistory.shared.attachFile(destination, to: id)
                        GestureHUD.shared.show(title: "Saved", detail: destination.lastPathComponent)
                        completion(true)
                    } catch {
                        GestureHUD.shared.show(title: "Save Failed", detail: error.localizedDescription)
                        completion(false)
                    }
                }
                return
            }
            // F-04D: snapshot the format and export target on the main actor,
            // then encode and atomically write to the panel's URL off it. The
            // completion runs exactly once, after the write resolves.
            let format = CaptureSettings.format
            let target = CaptureHistory.shared.exportTarget(for: entry)
            Task { @MainActor in
                do {
                    try await ScreenCaptureService.shared.writeToURLAsync(await result(entry), to: destination, format: format)
                    finishImageExport(destination, target: target, completion: completion)
                } catch {
                    GestureHUD.shared.show(title: "Save Failed", detail: error.localizedDescription)
                    completion(false)
                }
            }
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: finished)
        } else {
            panel.begin(completionHandler: finished)
        }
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
