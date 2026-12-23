import AOMCore
import AppKit
import SwiftUI
import Vision
import ImageIO
import UniformTypeIdentifiers

extension AnnotationEditorView {
    // MARK: - Output

    /// The document at full size. 9.2: the picture the editor shows is that
    /// one, so Copy, Save, Pin and the rest take it instead of drawing the
    /// whole document again.
    func renderedImage() -> CGImage? {
        renderCache.picture(of: document, scale: scale)
    }

    /// F-04C: the editor's own encode/write queue. `ScreenCaptureService.writeToDiskAsync`
    /// always derives the file name with `CaptureNaming.defaultName(for:)`, which
    /// would drop the editor's "… Edited" suffix. The service's synchronous
    /// `writeToDisk(_:fileName:)` keeps that name, and `ScreenCaptureService` is
    /// not main-actor isolated, so it is run here off the main thread. This is the
    /// same encode/write work `writeToDiskAsync` performs on its private queue.
    private static let exportQueue = DispatchQueue(label: "com.kyw.allofmacos.annotation-export",
                                                   qos: .userInitiated)

    /// Encodes and writes a named export on `exportQueue`, never on the main actor.
    private func writeEditedToDisk(_ result: CaptureResult, fileName: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            Self.exportQueue.async {
                continuation.resume(with: Result<URL, Error> {
                    try ScreenCaptureService.shared.writeToDisk(result, fileName: fileName)
                })
            }
        }
    }

    /// Encodes to `format` and atomically writes to a user-chosen Save As path,
    /// off the main actor.
    private func encodeAndWrite(_ result: CaptureResult, format: CaptureFormat, to url: URL) async throws {
        try await withCheckedThrowingContinuation { continuation in
            Self.exportQueue.async {
                continuation.resume(with: Result<Void, Error> {
                    let data = try ScreenCaptureService.shared.encode(result, format: format)
                    try data.write(to: url, options: .atomic)
                })
            }
        }
    }

    func copyToClipboard(completionStatus: String? = nil) {
        guard let image = renderedImage() else { return }
        let result = CaptureResult(image: image, globalRect: .zero, scale: scale, kind: capture.kind,
                                   windowTitle: capture.windowTitle, capturedAt: capture.capturedAt)
        // F-04C: encode the full-resolution image off the main thread and only
        // report success once the pasteboard actually holds the pixels.
        Task { @MainActor in
            do {
                try await ScreenCaptureService.shared.copyToClipboardAsync(result)
                status = completionStatus ?? "Copied to clipboard."
            } catch {
                status = "Copy failed: \(error.localizedDescription)"
            }
        }
    }

    /// "Add Screenshot From File…" (⌘I): pick an image, then a side.
    func addScreenshot() {
        let panel = AOMFilePicker.open(folders: false, multiple: false, types: [.image], message: "Choose an image, then where to place it.",
                                       prompt: "Add Screenshot")
        panel.begin { response in
            guard response == .OK, let url = panel.url,
                  let entry = AnnotationEditorController.entry(fromImageAt: url) else {
                if response == .OK { status = "Could not add that image." }
                return
            }
            placementRequest = AnnotationPlacementRequest(image: entry.image, scale: entry.scale)
        }
    }

    func dragProvider() -> NSItemProvider {
        guard let image = renderedImage() else { return NSItemProvider() }
        let bitmap = NSBitmapImageRep(cgImage: image)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { return NSItemProvider() }
        let provider = NSItemProvider()
        provider.suggestedName = capture.displayName + " Edited.png"
        provider.registerDataRepresentation(forTypeIdentifier: "public.png", visibility: .all) { completion in
            completion(data, nil)
            return nil
        }
        return provider
    }

    func restoreSelectionAfterHistoryChange() {
        draft = nil
        if let object = document.objects.first(where: { $0.id == selectedID }) {
            style = object.style
        } else {
            selectedID = nil
        }
    }

    func handleEditorKey(_ event: NSEvent) -> Bool {
        guard !cropMode, !showingResize, !showingSmartHighlight, placementRequest == nil,
              !colorPopover, !optionsPopover, !layersPopover else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        // Object clipboard. The key monitor never sees keys while a text field
        // is being edited, so text copy/paste keeps working there.
        if modifiers == .command, let key = event.charactersIgnoringModifiers?.lowercased() {
            switch key {
            case "c": copyObjects(); return true
            case "v": return pasteObjects()
            case "d": duplicateObjects(); return true
            case "a": selectAllObjects(); return true
            default: return false
            }
        }
        guard modifiers.isEmpty || modifiers == .shift else { return false }
        // CleanShot single-letter tool keys (never while typing: the key
        // handler skips editable text views).
        if modifiers.isEmpty, !event.isARepeat,
           let character = event.charactersIgnoringModifiers?.first,
           let item = AnnotationToolbarItem.forShortcut(character) {
            selectToolbarItem(item)
            return true
        }
        if event.keyCode == 53 {
            guard selectedID != nil || tool != .move else { return false }
            selectedID = nil
            selectTool(.move)
            return true
        }
        guard !canvasLocked, selectedID != nil else { return false }
        if event.keyCode == 51 || event.keyCode == 117 {
            if !event.isARepeat { deleteSelection() }
            return true
        }
        guard tool == .move else { return false }
        let step: CGFloat = (modifiers == .shift ? 10 : 1) / scale
        let delta: CGPoint
        switch event.keyCode {
        case 123: delta = CGPoint(x: -step, y: 0)
        case 124: delta = CGPoint(x: step, y: 0)
        case 125: delta = CGPoint(x: 0, y: step)
        case 126: delta = CGPoint(x: 0, y: -step)
        default: return false
        }
        if !event.isARepeat { document.beginChange() }
        for object in document.objects where selectedIDs.contains(object.id) {
            document.update(object.offsetBy(dx: delta.x, dy: delta.y))
        }
        return true
    }

    func deleteSelection() {
        guard selectedID != nil else { return }
        document.removeObjects(selectedIDs)
        selectedID = nil
    }

    // MARK: - Selection & object clipboard

    /// Primary selection plus any ⇧-click additions.
    var selectedIDs: Set<UUID> {
        selectedID.map { extraSelection.union([$0]) } ?? []
    }

    /// Selected objects in z-order.
    private var selectedObjects: [AnnotationObject] {
        let ids = selectedIDs
        return document.objects.filter { ids.contains($0.id) }
    }

    func toggleSelection(_ id: UUID) {
        if id == selectedID {
            selectedID = extraSelection.first
        } else if extraSelection.contains(id) {
            extraSelection.remove(id)
        } else {
            if let primary = selectedID { extraSelection.insert(primary) }
            selectedID = id
        }
    }

    func makePrimary(_ id: UUID) {
        guard id != selectedID else { return }
        if let primary = selectedID { extraSelection.insert(primary) }
        extraSelection.remove(id)
        selectedID = id
    }

    func select(_ ids: [UUID]) {
        if tool != .move { selectTool(.move) }
        selectedID = ids.last
        extraSelection = Set(ids.dropLast())
        if let last = ids.last, let object = document.objects.first(where: { $0.id == last }) { style = object.style }
    }

    /// ⌘C: the selected objects (editable, AOM-private) plus a PNG of them.
    /// With nothing selected, the whole image is copied instead.
    func copyObjects() {
        let objects = selectedObjects
        guard !objects.isEmpty else {
            // F-04C: the copy is asynchronous, so hand it the final status text
            // instead of overwriting it right after the call returns.
            copyToClipboard(completionStatus: "No object selected — copied the whole image (⇧⌘C).")
            return
        }
        let image = document.renderObjectsImage(ids: Set(objects.map(\.id)), scale: scale)
        if AnnotationObjectClipboard.write(objects, image: image, scale: scale) {
            pasteChangeCount = NSPasteboard.general.changeCount
            pasteRepeat = 0
            status = objects.count == 1 ? "Copied object." : "Copied \(objects.count) objects."
        } else {
            status = "Could not copy the object."
        }
    }

    /// ⌘V: pastes AOM objects, offset a little further on every repeat.
    @discardableResult
    func pasteObjects() -> Bool {
        guard let objects = AnnotationObjectClipboard.read() else {
            // An image (or image file) on the clipboard pastes as a free layer.
            if let entry = AnnotationEditorController.entryFromPasteboard(.general) {
                insertImageLayer(entry.image, imageScale: entry.scale)
                return true
            }
            status = "Nothing to paste. Copy an annotation object (⌘C) or an image first."
            return false
        }
        let changeCount = NSPasteboard.general.changeCount
        pasteRepeat = changeCount == pasteChangeCount ? pasteRepeat + 1 : 1
        pasteChangeCount = changeCount
        let ids = document.insertCopies(of: objects, offset: AnnotationObjectClipboard.pasteStep * CGFloat(pasteRepeat))
        select(ids)
        status = ids.count == 1 ? "Pasted object." : "Pasted \(ids.count) objects."
        return true
    }

    /// ⌘D: duplicates in place (offset), without touching the clipboard.
    func duplicateObjects() {
        let objects = selectedObjects
        guard !objects.isEmpty else { status = "Select an object to duplicate."; return }
        let ids = document.insertCopies(of: objects, offset: AnnotationObjectClipboard.pasteStep)
        select(ids)
        status = ids.count == 1 ? "Duplicated object." : "Duplicated \(ids.count) objects."
    }

    func selectAllObjects() {
        guard !document.objects.isEmpty else { return }
        select(document.objects.map(\.id))
    }

    // MARK: - Combine, print, redaction flattening

    /// Places an image next to the canvas on `placement` (drop zones / ⌘I).
    func combine(_ image: CGImage, imageScale: CGFloat?, placement: AnnotationCombinePlacement) {
        if document.combine(image, placement: placement, scale: scale, imageScale: imageScale) {
            selectedID = nil
            zoom = nil
            status = "Image added — \(placement.title.lowercased())."
        } else {
            status = "Could not add that image (too large?)."
        }
    }

    func printImage() {
        guard let image = renderedImage() else { status = "Nothing to print."; return }
        CapturePrintController.print(image: image, scale: scale, title: capture.displayName,
                                     window: NSApp.keyWindow)
    }

    /// Asks first (9.2): what the redactions cover goes for good, with the
    /// undo history that still held it. The status promised an Undo.
    func flattenRedactions() {
        let alert = NSAlert()
        alert.messageText = "Flatten the redactions into the image?"
        alert.informativeText = "What they cover is removed for good, here and in a project you save. This can’t be undone."
        alert.addButton(withTitle: "Flatten"); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn, document.flattenRedactions(scale: scale) else { return }
        selectedID = nil
        status = "Redactions flattened into the image. What they covered is gone."
    }

    /// Small screenshot copy for the Background Tool's Blurred swatch.
    var backgroundThumbnail: CGImage? {
        let image = document.croppedImage
        let side = 96
        let factor = CGFloat(side) / CGFloat(max(image.width, image.height, 1))
        let w = max(1, Int(CGFloat(image.width) * factor)), h = max(1, Int(CGFloat(image.height) * factor))
        guard let ctx = AOMBitmap.context(width: w, height: h, alpha: .premultipliedFirst) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    func saveStylePreset() {
        let alert = NSAlert()
        alert.messageText = "Save Style Preset"
        let input = NSTextField(string: "Style \(presets.count + 1)")
        input.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = input
        alert.addButton(withTitle: "Save"); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        presets.insert(AnnotationStylePreset(name: String(name.prefix(80)), style: style), at: 0)
        presets = Array(presets.prefix(30))
        AnnotationStylePreset.save(presets)
    }

    func saveProject(saveAs: Bool) {
        guard !exportInFlight else { return }
        func write(_ url: URL) {
            // The project holds the original as a PNG: made and written on the
            // export queue (9.2), like every other file of the editor's.
            let document = document, scale = scale
            exportInFlight = true
            Task { @MainActor in
                defer { exportInFlight = false }
                do {
                    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                        Self.exportQueue.async {
                            continuation.resume(with: Result { try AnnotationProject(document: document, scale: scale).write(to: url) })
                        }
                    }
                    projectURL = url
                    status = "Saved editable project. Original image is retained."
                } catch { status = "Project save failed: \(error.localizedDescription)" }
            }
        }
        if !saveAs, let projectURL { write(projectURL); return }
        let panel = AOMFilePicker.save(name: capture.displayName + ".aomannotation", types: [AnnotationProject.contentType],
                                       message: "Editable projects include the original image under all annotations. Export a flattened image to share redactions.")
        panel.begin { response in
            if response == .OK, let url = panel.url { write(url) }
        }
    }

    func saveAs(format: CaptureFormat = CaptureSettings.format) {
        guard !exportInFlight, let image = renderedImage() else { return }
        // F-04C: remember the exact document state this `image` was rendered from.
        // The write below is asynchronous, so a later edit must not be stamped as
        // saved just because the old snapshot finished encoding.
        let exportedState = AnnotationSavedState(document)
        let panel = AOMFilePicker.save(types: [format.contentType])
        panel.nameFieldStringValue = CaptureNaming.defaultName(
            for: CaptureResult(image: image, globalRect: .zero, scale: scale, kind: capture.kind,
                               windowTitle: capture.windowTitle, capturedAt: capture.capturedAt))
            + " Edited." + format.fileExtension
        panel.directoryURL = CaptureSettings.saveDirectory
        exportInFlight = true
        panel.begin { response in
            guard response == .OK, let url = panel.url else { exportInFlight = false; return }
            Task { @MainActor in
                defer { exportInFlight = false }
                let result = CaptureResult(image: image, globalRect: .zero, scale: scale, kind: capture.kind,
                                           windowTitle: capture.windowTitle, capturedAt: capture.capturedAt)
                do {
                    // F-04C: the full-resolution encode and the atomic write run
                    // on the export queue, never on the main actor.
                    try await encodeAndWrite(result, format: format, to: url)
                    lastSavedURL = url
                    if markExported(exportedState) {
                        status = "Saved \(url.lastPathComponent). Newer changes are not saved yet."
                    } else {
                        status = "Saved \(url.lastPathComponent)."
                    }
                } catch {
                    status = "Save failed: \(error.localizedDescription)"
                }
            }
        }
    }

    /// ⌘S: a new "… Edited" file in the export location. Source files are
    /// never overwritten.
    ///
    /// F-04C: the encode/write runs off the main thread. The Bool says whether a
    /// save was started, not whether it finished; the status (and, for a commit,
    /// the window close) is applied from the completion.
    @discardableResult
    func saveToExportLocation() -> Bool {
        guard !exportInFlight else { return false }
        guard let image = renderedImage() else { status = "Nothing to save."; return false }
        // F-04C: snapshot the document state this export actually writes. The
        // encode/write below is asynchronous; edits made while it runs must stay
        // dirty instead of being marked saved by a completion-time `markSaved()`.
        let exportedState = AnnotationSavedState(document)
        let result = CaptureResult(image: image,
                                   globalRect: CGRect(x: 0, y: 0, width: CGFloat(image.width) / scale,
                                                      height: CGFloat(image.height) / scale),
                                   scale: scale, kind: capture.kind,
                                   windowTitle: capture.windowTitle, capturedAt: capture.capturedAt)
        // Keep the editor's own " Edited" suffix; `writeToDiskAsync` cannot take
        // a file name, so `writeEditedToDisk` preserves the exact result name.
        let name = CaptureNaming.defaultName(for: result) + " Edited"
        exportInFlight = true
        Task { @MainActor in
            defer { exportInFlight = false }
            do {
                let url = try await writeEditedToDisk(result, fileName: name)
                lastSavedURL = url
                if markExported(exportedState) {
                    // The file holds the pre-await snapshot; the user kept editing.
                    // Keep the newer edits dirty and leave the window open so they
                    // are not silently dropped by a `closeAfterExport` close.
                    closeAfterExport = false
                    status = "Saved \(url.lastPathComponent). Newer changes are not saved yet."
                } else {
                    status = "Saved \(url.lastPathComponent)."
                    if closeAfterExport {
                        closeAfterExport = false
                        // The window goes away with the message: say it outside.
                        GestureHUD.shared.show(title: "Saved", detail: url.lastPathComponent)
                        session?.close()
                    }
                }
            } catch {
                closeAfterExport = false
                status = "Save failed: \(error.localizedDescription)"
            }
        }
        return true
    }

    func applyToHistory(closeWhenDone: Bool) {
        guard !exportInFlight, let historyEdit else { return }
        guard let image = renderedImage() else { status = "Could not render the image."; return }
        let exportedState = AnnotationSavedState(document)
        exportInFlight = true
        historyEdit.apply(image) { outcome in
            exportInFlight = false
            switch outcome {
            case .failure(let failure):
                status = failure.message
            case .success:
                if markExported(exportedState) {
                    status = "Updated clipboard history. Newer changes are not saved yet."
                } else {
                    status = "Updated clipboard history."
                    if closeWhenDone { session?.close() }
                }
            }
        }
    }

    /// Save (or update the original entry for clipboard history edits).
    func commitChanges() -> Bool {
        guard !exportInFlight else { return false }
        AnnotationBackgroundPresetStore.rememberPrevious(document.background)
        if historyEdit != nil {
            applyToHistory(closeWhenDone: true)
            return false
        }
        // F-04C: the export is asynchronous, so return false to keep the
        // synchronous Done / close-Save path from closing the window before the
        // file is written. `saveToExportLocation` closes it from its completion
        // on success, and on failure the editor stays open with the error.
        closeAfterExport = true
        if !saveToExportLocation() {
            closeAfterExport = false
            return false
        }
        return false
    }

    /// Done: keep the changes, then close.
    func done() {
        guard !exportInFlight else { return }
        if isDirty, !commitChanges() { return }
        session?.close()
    }

    func pin() {
        guard let image = renderedImage() else { return }
        let entry = CaptureHistoryEntry(image: image, kind: capture.kind, capturedAt: capture.capturedAt,
                                        windowTitle: capture.windowTitle, fileURL: capture.currentCaptureURL ?? fileURL)
        PinnedScreenshotController.shared.pin(entry: entry, url: capture.currentCaptureURL ?? fileURL)
        status = "Pinned to screen."
    }
}
