import AOMCore
import AppKit
import SwiftUI
import Vision
import ImageIO
import UniformTypeIdentifiers

/// Opens the annotate editor for a capture.
///
/// The editor is a separate window rather than a sheet so several captures can be
/// annotated side by side, which is what the pin-plus-annotate workflow ends up
/// doing in practice.
@MainActor
final class AnnotationEditorController {
    static let shared = AnnotationEditorController()
    private init() {}

    private var editors: [UUID: AnnotationEditorWindow] = [:]
    private var lettingGo: DispatchWorkItem?

    func open(capture: CaptureHistoryEntry, url: URL?, historyEdit: ClipboardImageEdit? = nil, marks: [AnnotationObject] = [],
              base: CGImage? = nil) {
        guard base != nil || capture.residentByteCost > 0 else {
            // 9.3.1: an older capture is unpacked from its file first, and not
            // on the main thread.
            Task { @MainActor in
                _ = await capture.loadImage()
                show(capture: capture, url: url, historyEdit: historyEdit, marks: marks)
            }
            return
        }
        show(capture: capture, url: url, historyEdit: historyEdit, marks: marks, base: base)
    }

    private func show(capture: CaptureHistoryEntry, url: URL?, historyEdit: ClipboardImageEdit?, marks: [AnnotationObject], base: CGImage? = nil) {
        let id = UUID()
        let window = AnnotationEditorWindow(capture: capture, url: url, historyEdit: historyEdit, marks: marks, base: base)
        window.onClose = { [weak self] in self?.closed(id) }
        editors[id] = window
        window.present()
    }

    /// 9.2: the last editor to go lets go of what the editors keep to draw
    /// faster: up to four captures at full size, their layers, wallpapers and
    /// blurs, all of which stayed until AOM quit.
    private func closed(_ id: UUID) {
        editors.removeValue(forKey: id)
        if editors.isEmpty { AnnotationCaches.clear() }
    }

    /// 9.3.1: a preset that is put on every new capture draws with the same
    /// caches, and there is no editor to close after it: four captures and a
    /// wallpaper of up to 8,192 px stayed until AOM quit. A minute after the
    /// last capture they go, unless an editor uses them.
    func letGoSoon() {
        lettingGo?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.lettingGo = nil
                if self.editors.isEmpty { AnnotationCaches.clear() }
            }
        }
        lettingGo = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: work)
    }

    func openProject(at url: URL) {
        do {
            let (document, scale) = try AnnotationProject.read(from: url)
            let entry = CaptureHistoryEntry(image: document.baseImage, kind: .area, capturedAt: Date(),
                                            windowTitle: url.deletingPathExtension().lastPathComponent,
                                            fileURL: nil, scale: scale)
            let id = UUID()
            let window = AnnotationEditorWindow(capture: entry, url: nil, document: document, projectURL: url)
            window.onClose = { [weak self] in self?.closed(id) }
            editors[id] = window
            window.present()
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't Open Annotation Project"
            alert.informativeText = error.localizedDescription
            AOMOverlayActivation.runModal(alert)
        }
    }

    func chooseProject() {
        let panel = AOMFilePicker.open(multiple: false, types: [AnnotationProject.contentType])
        AOMOverlayActivation.begin(panel) { response in
            if response == .OK, let url = panel.url { self.openProject(at: url) }
        }
    }

    /// Opens the most recent capture, for "Annotate Last Screenshot".
    func openMostRecent() {
        guard let entry = CaptureHistory.shared.mostRecent else {
            GestureHUD.shared.show(title: "Nothing to Annotate", detail: "Take a capture first.")
            return
        }
        open(capture: entry, url: entry.currentCaptureURL)
    }

    /// CleanShot "Open…": an image (or an AOM annotation project) from disk.
    func chooseImageOrProject() {
        let panel = AOMFilePicker.open(multiple: true, types: [.png, .jpeg, .heic, .tiff, .webP, .gif, .bmp, AnnotationProject.contentType],
                                       prompt: "Open")
        AOMOverlayActivation.begin(panel) { [weak self] response in
            guard response == .OK else { return }
            MainActor.assumeIsolated {
                for url in panel.urls { self?.openFile(at: url) }
            }
        }
    }

    /// Opens an image file for annotation; the source file is never overwritten.
    func openFile(at url: URL) {
        if url.pathExtension.lowercased() == AnnotationProject.contentType.preferredFilenameExtension {
            openProject(at: url)
            return
        }
        Task {
            guard let entry = await Self.reading(imageAt: url) else {
                GestureHUD.shared.show(title: "Couldn't Open", detail: url.lastPathComponent)
                return
            }
            open(capture: entry, url: nil)
        }
    }

    /// CleanShot "Open from Clipboard".
    func openFromClipboard() {
        guard let entry = Self.entryFromPasteboard(.general) else {
            GestureHUD.shared.show(title: "No Image on Clipboard", detail: "Copy an image or image file first.")
            return
        }
        open(capture: entry, url: nil)
    }

    static func entry(fromImageAt url: URL) -> CaptureHistoryEntry? {
        AnnotationImageFile.read(url).map { entry($0, from: url) }
    }

    /// The same with the reading and unpacking off the main thread.
    static func reading(imageAt url: URL) async -> CaptureHistoryEntry? {
        let file = await Task.detached(priority: .userInitiated) { AnnotationImageFile.read(url) }.value
        return file.map { entry($0, from: url) }
    }

    private static func entry(_ file: AnnotationImageFile, from url: URL) -> CaptureHistoryEntry {
        CaptureHistoryEntry(image: file.image, kind: .area, capturedAt: Date(),
                            windowTitle: url.deletingPathExtension().lastPathComponent,
                            fileURL: nil, scale: file.scale)
    }

    static func entryFromPasteboard(_ pasteboard: NSPasteboard) -> CaptureHistoryEntry? {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self],
                                             options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let url = urls.first, let entry = entry(fromImageAt: url) {
            return entry
        }
        guard let image = NSImage(pasteboard: pasteboard),
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let scale = image.size.width > 0 ? max(1, (CGFloat(cgImage.width) / image.size.width).rounded()) : 1
        return CaptureHistoryEntry(image: cgImage, kind: .area, capturedAt: Date(),
                                   windowTitle: "Clipboard Image", fileURL: nil, scale: scale)
    }
}

/// Bridges the SwiftUI editor's unsaved state to the window's close handling.
@MainActor
final class AnnotationEditorSession {
    var isDirty: () -> Bool = { false }
    /// F-04C: true while an asynchronous export is in flight, so the window is
    /// never torn down mid-write.
    var isBusy: () -> Bool = { false }
    /// Saves (or applies, for clipboard edits); returns false on failure.
    var commit: () -> Bool = { true }
    var close: () -> Void = {}

    /// 9.3.1: the window is gone. The first three hold the editor's view, and
    /// the view this session, so every editor that was ever opened stayed in
    /// memory with its capture, its steps of Undo and what it had drawn.
    func letGo() {
        isDirty = { false }
        isBusy = { false }
        commit = { true }
        close = {}
    }
}

/// "Do you want to save the changes you made to the screenshot?"
enum AnnotationClosePrompt {
    enum Choice: Equatable { case save, dontSave, cancel }

    static let message = "Do you want to save the changes you made to the screenshot?"
    static let buttons = ["Save", "Don't Save", "Cancel"]

    static func choice(for response: NSApplication.ModalResponse) -> Choice {
        switch response {
        case .alertFirstButtonReturn: return .save
        case .alertSecondButtonReturn: return .dontSave
        default: return .cancel
        }
    }
}

private final class AnnotationEditorWindow: NSWindowController, NSWindowDelegate, AOMUnsavedWork {
    var onClose: (() -> Void)?
    let capture: CaptureHistoryEntry
    let session = AnnotationEditorSession()
    private let historyEdit: ClipboardImageEdit?
    private var closeConfirmed = false

    init(capture: CaptureHistoryEntry, url: URL?, document: AnnotationDocument? = nil, projectURL: URL? = nil, historyEdit: ClipboardImageEdit? = nil,
         marks: [AnnotationObject] = [], base: CGImage? = nil) {
        self.capture = capture
        self.historyEdit = historyEdit
        let screen = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1440, height: 900)
        // 1120 pt fits the whole tool bar (tools, Undo/Redo and the output
        // actions) without scrolling, on screens wide enough for it.
        let width = min(screen.width - 40, min(1280, max(1120, capture.pointSize.width + 48)))
        let height = min(screen.height - 60, min(900, max(640, capture.pointSize.height + 100)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Annotate — \(capture.displayName)"
        window.applyCaptureVisibilityPreference()
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        window.isMovableByWindowBackground = false
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 740, height: 480)
        super.init(window: window)
        window.contentView = NSHostingView(rootView: AnnotationEditorView(capture: capture, fileURL: url, document: document, projectURL: projectURL, historyEdit: historyEdit, marks: marks, base: base, session: session))
        window.delegate = self
        session.close = { [weak self] in
            self?.closeConfirmed = true
            self?.window?.close()
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard !closeConfirmed else { return true }
        // F-04C: never tear the editor down in the middle of an asynchronous
        // export. The export closes the window itself on success when a commit
        // is pending; otherwise the user can close again once it finishes.
        guard !session.isBusy() else { return false }
        guard session.isDirty() else { return true }
        let alert = NSAlert()
        alert.messageText = AnnotationClosePrompt.message
        alert.informativeText = "Your changes will be lost if you don't save them."
        for title in AnnotationClosePrompt.buttons { alert.addButton(withTitle: title) }
        alert.buttons[1].keyEquivalent = "d"
        alert.buttons[1].keyEquivalentModifierMask = .command
        alert.beginSheetModal(for: sender) { [weak self] response in
            MainActor.assumeIsolated {
                guard let self else { return }
                switch AnnotationClosePrompt.choice(for: response) {
                case .save:
                    if self.session.commit() { self.session.close() }
                case .dontSave:
                    self.session.close()
                case .cancel:
                    break
                }
            }
        }
        return false
    }

    func unsavedWork(in window: NSWindow) -> String? {
        session.isDirty() || session.isBusy() ? capture.displayName : nil
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func present() {
        guard let window else { return }
        window.center()
        AOMOverlayActivation.present(window)
    }

    func windowWillClose(_ notification: Notification) {
        historyEdit?.cancel()
        session.letGo()
        // After this event, so SwiftUI isn't torn down inside its own close.
        if let window { AOMMain.async { window.contentView = nil } }
        onClose?()
    }
}

/// An uninterrupted canvas with compact tool capsules and contextual popovers.
struct AnnotationEditorView: View {
    let capture: CaptureHistoryEntry
    let fileURL: URL?
    let historyEdit: ClipboardImageEdit?
    @State var projectURL: URL?
    @State var presets = AnnotationStylePreset.load()

    @State var document: AnnotationDocument
    /// The canvas's picture, drawn again when the document changes.
    @State var renderCache = AnnotationRenderCache()
    let session: AnnotationEditorSession?
    /// Pixels in a point of the document. 9.3.1: fixed when the editor opens.
    /// It was worked out from the capture at every use, which read the full
    /// picture back from its file each time the history had let go of it.
    let scale: CGFloat
    /// What was opened and what was saved since, for the unsaved-changes prompt.
    @State private var saves: AnnotationSaves
    @State var redactKind: AnnotationKind = .pixelate
    @FocusState var textFieldFocused: Bool
    @State var tool: AnnotationKind = .arrow
    @State var style = AnnotationStyle()
    @State var selectedID: UUID?
    @State var counterValue = 1
    @State var cropMode = false
    @State var showingResize = false
    @State var showingSmartHighlight = false
    @State var showingSharePreparation = false
    @State var shareScan: AnnotationPrivacyScan?
    @State var shareApproval = AOMCancelFlag()
    @State var smartHighlightQuery = ""
    @State var smartHighlightBusy = false
    @State var cropRect: CGRect?
    @State var status: String?
    /// The file the last save wrote, for Show in Finder in the status capsule.
    @State var lastSavedURL: URL?
    /// F-04C: a full-image export is encoding/writing off the main thread; this
    /// blocks re-entry so a double click can never start two writes.
    @State var exportInFlight = false
    /// 9.3.1: Save As waits for a name; nothing is being written yet.
    @State var choosingName = false
    /// F-04C: a Done / close-Save commit is waiting for the in-flight export to
    /// finish; the export closes the window itself once the file is written.
    @State var closeAfterExport = false

    @State var colorPopover = false
    @State var optionsPopover = false
    /// The Text tool's Format popover (weight, emphasis, alignment, effects).
    @State var textFormatPopover = false
    /// Background Tool sidebar; "Remember Background tool open state".
    @AppStorage(AnnotationBackgroundPresetStore.panelOpenKey) var backgroundPanelOpen = false
    /// Objects selected in addition to `selectedID` (⇧-click, ⌘A).
    @State var extraSelection: Set<UUID> = []
    /// Drop zone under an image being dragged onto the canvas.
    @State var dropPlacement: AnnotationCombinePlacement?
    /// An image chosen with "Add Screenshot From File…" awaiting a side.
    @State var placementRequest: AnnotationPlacementRequest?
    /// Successive pastes of the same clipboard step further away.
    @State var pasteChangeCount = -1
    @State var pasteRepeat = 0
    @State var layersPopover = false
    @State var canvasLocked = false
    @State var zoom: CGFloat? = nil
    @State var shownZoom = AnnotationShownZoom()
    @State var moveOriginals: [AnnotationObject] = []
    @State var moveHasChanged = false
    /// A slider of the selection's is held.
    @State var sliding = false
    /// One of the background's is.
    @State var backgroundHeld = false
    /// Objects that keys change, until they rest for a moment.
    @State var typedIDs: Set<UUID> = []
    @State var settling: Task<Void, Never>?
    @Environment(\.displayScale) var displayScale
    @State var resizeOriginal: AnnotationObject?
    @State var cropHandleOriginal: CGRect?
    @State var cropAspect: CGFloat = 0
    @State var snapToEdges = true
    /// 8.16 (N11): smart guides while moving objects (⌘ places freely).
    @AppStorage("AOMAnnotationSmartGuides") var smartGuidesEnabled = true
    @State var smartGuides: AnnotationSmartGuides.Result?
    /// Text baselines in a picture, read once on the first guided move.
    @State var textBaselines: (image: CGImage, lines: [CGFloat])?

    /// Replacing the draft also invalidates the live freehand bounds.
    @State var canvasDraft = AnnotationCanvasDraft()
    var draft: AnnotationObject? {
        get { canvasDraft.object }
        nonmutating set { canvasDraft = AnnotationCanvasDraft(newValue) }
    }
    @State var dragStart: CGPoint?
    /// Which handle of a selected object is being dragged, if any.
    @State var activeHandle: ResizeHandle?

    // 3.3.3 eraser: the last pointer position of the drag, whether the drag
    // already took its undo snapshot, and how much it erased.
    @State var eraserMode = AnnotationSettings.eraserMode()
    @State var eraserSize = AnnotationSettings.eraserSize()
    @State var eraserLast: CGPoint?
    @State var eraserChanged = false
    @State var eraserCount = 0

    init(capture: CaptureHistoryEntry, fileURL: URL?, document: AnnotationDocument? = nil, projectURL: URL? = nil, historyEdit: ClipboardImageEdit? = nil,
         marks: [AnnotationObject] = [], base: CGImage? = nil, session: AnnotationEditorSession? = nil) {
        self.capture = capture
        self.fileURL = fileURL
        self.historyEdit = historyEdit
        self.session = session
        scale = Self.scale(of: capture)
        _projectURL = State(initialValue: projectURL)
        // 9.6.2: `base` is a capture without its covers, which only the editor has.
        let initial = document ?? AnnotationDocument(baseImage: base ?? capture.image)
        // The saved-state baseline is taken *before* an automatic preset, so a
        // preset-only edit still counts as a change worth saving.
        _saves = State(initialValue: AnnotationSaves(opened: AnnotationSavedState(initial), isProject: projectURL != nil))
        var opened = initial
        if document == nil, historyEdit == nil, let automatic = AnnotationBackgroundPresetStore.automaticBackground() {
            opened.background = automatic
        }
        // 9.4: drawn on the selection, and not in any picture yet.
        opened.objects += marks
        _document = State(initialValue: opened)
    }

    /// Closing would lose something that neither a picture nor the project has.
    var isDirty: Bool { saves.loses(AnnotationSavedState(document)) }

    /// No picture shows the document as it is now, whatever a project holds.
    var needsPicture: Bool { saves.picture != AnnotationSavedState(document) }

    /// 9.3.1: the file that shows the picture as it is now, if there is one.
    /// The capture's own file still has what a redaction covers here.
    var pictureFile: URL? {
        saves.file(showing: AnnotationSavedState(document), opened: capture.currentCaptureURL ?? fileURL)
            .flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }

    /// F-04C: records the exact document state that was written to disk.
    ///
    /// `exportedState` is captured *before* the asynchronous encode/write starts.
    /// If an edit lands while that write is in flight, `saves` has the
    /// exported snapshot and the newer edit stays dirty, instead of the old
    /// `markSaved()` behaviour that stamped the (possibly changed) live document
    /// as saved. Returns `true` when the document has moved past what was written.
    @discardableResult
    func markExported(_ exportedState: AnnotationSavedState, to file: URL? = nil) -> Bool {
        saves.wrotePicture(exportedState, to: file)
        return AnnotationSavedState(document) != exportedState
    }

    /// The project's file has `state`. Not for a clip that is being edited:
    /// Done still has to put the picture back into the clipboard's history.
    @discardableResult
    func markProjectSaved(_ state: AnnotationSavedState) -> Bool {
        if historyEdit == nil { saves.wroteProject(state) }
        return AnnotationSavedState(document) != state
    }

    static func scale(of capture: CaptureHistoryEntry) -> CGFloat {
        guard capture.pointSize.width > 0, capture.pixelWidth > 0 else {
            return capture.scale > 0 ? capture.scale : 2.0
        }
        let s = CGFloat(capture.pixelWidth) / capture.pointSize.width
        return (s.isFinite && s > 0) ? s : 2.0
    }

    var body: some View {
        VStack(spacing: 0) {
            if cropMode { cropToolbar } else { toolbar }
            Divider()
            if !cropMode {
                propertiesBar
                Divider()
            }
            HStack(spacing: 0) {
                if backgroundPanelOpen && !cropMode {
                    AnnotationBackgroundPanel(background: $document.background,
                                              beginChange: { document.beginChange(joining: $0) },
                                              held: { held in
                                                  backgroundHeld = held
                                                  if !held { document.endJoining() }
                                              },
                                              screenshotThumbnail: renderCache.thumbnail(of: document.croppedImage),
                                              onClose: { backgroundPanelOpen = false })
                        .transition(.aomSlide(.leading, fading: false))
                    Divider()
                }
                canvas
            }
            Divider()
            footer
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: selectedID) { _, new in
            if let new { extraSelection.remove(new) } else { extraSelection.removeAll() }
            forgetDrags()
        }
        .aomSheet(item: $placementRequest) { request in
            AnnotationPlacementChooser(thumbnail: request.image, choose: { placement in
                placementRequest = nil
                if let placement { combine(request.image, imageScale: request.scale, placement: placement) }
            }, chooseLayer: {
                placementRequest = nil
                insertImageLayer(request.image, imageScale: request.scale)
            })
        }
        .background(CaptureKeyEventHandler(handle: handleEditorKey))
        .onAppear {
            session?.isDirty = { isDirty }
            session?.isBusy = { exportInFlight }
            session?.commit = { commitChanges() }
        }
        // Isolated previews only: open on the Text tool (`--aom-preview-annotate-text`)
        // and its Format popover (`--aom-preview-annotate-format`) for review.
        .task {
            let args = ProcessInfo.processInfo.arguments
            guard PresetManager.isUIPreview, args.contains("--aom-preview-annotate-text") else { return }
            selectTool(.text)
            guard args.contains("--aom-preview-annotate-format") else { return }
            try? await Task.sleep(for: .seconds(1))
            textFormatPopover = true
        }
        // "Apply Previous Settings" offers the last background used in an editor.
        .onDisappear { AnnotationBackgroundPresetStore.rememberPrevious(document.background) }
        .ignoresSafeArea(.container, edges: .top)
        .aomSheet(isPresented: $showingSharePreparation, onDismiss: { shareApproval.set(); shareScan = nil }) {
            if let scan = shareScan {
                AnnotationSharePreparationView(scan: scan, name: capture.displayName, approval: shareApproval, isCurrent: {
                    scan.isCurrent(document, scale: scale) && showingSharePreparation
                }, close: { shareApproval.set(); showingSharePreparation = false })
            }
        }
        .onChange(of: document.revision) { _, _ in
            if showingSharePreparation { shareApproval.set(); showingSharePreparation = false; status = "Image changed. Prepare a fresh sharing copy." }
        }
        .onChange(of: scale) { _, _ in
            if showingSharePreparation { shareApproval.set(); showingSharePreparation = false; status = "Image scale changed. Prepare a fresh sharing copy." }
        }
        .aomSheet(isPresented: $showingResize) {
            AnnotationResizeDialog(pixelWidth: document.croppedImage.width,
                                   pixelHeight: document.croppedImage.height) { width, height, flatten in
                if document.resize(toPixelWidth: width, height: height,
                                   scale: scale, flattenAnnotations: flatten) {
                    selectedID = nil
                    cropMode = false
                    cropRect = nil
                    tool = .move
                    zoom = nil
                    showingResize = false
                    status = "Resized to \(width) × \(height) px."
                } else {
                    status = "Resize failed. Check dimensions and memory."
                }
            }
        }
        .aomSheet(isPresented: $showingSmartHighlight) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Highlight Matching Text").font(AOMFont.headline)
                AOMFootnote("Finds text on this Mac and highlights it", detail: "Finds text in this screenshot locally with Apple's Vision OCR and adds editable highlights.")
                    .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                TextField("Words to highlight", text: $smartHighlightQuery)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Text to highlight")
                HStack {
                    Spacer()
                    Button("Cancel") { showingSmartHighlight = false }
                        .keyboardShortcut(.cancelAction)
                        .disabled(smartHighlightBusy)
                    Button("Highlight") { highlightMatchingText() }
                        .aomPrimaryButton()
                        .keyboardShortcut(.defaultAction)
                        .disabled(smartHighlightBusy ||
                            smartHighlightQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if smartHighlightBusy { ProgressView("Recognizing text…").controlSize(.small) }
            }
            .padding(AOMSpace.x5)
            .frame(width: 430)
        }
    }
}
