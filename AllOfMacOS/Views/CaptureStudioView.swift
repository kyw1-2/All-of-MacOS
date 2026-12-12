import AOMCore
import AppKit
import SwiftUI

/// The Capture page (design-3.4.0 b.2 dashboard): the status header, the ten
/// capture tools in rows that never go ragged (10 → one row or 5 × 2), the
/// Screen Ruler's section, then the history gallery. The gallery is one
/// keyboard target: arrows move the selection, Return edits, Space previews,
/// ⌘C copies and Delete removes from history (b.4).
struct CaptureStudioView: View {
    /// Observed through `observation`, so a hidden Capture page does not
    /// re-render every second of a recording.
    private let history = CaptureHistory.shared
    private let recordingService = ScreenRecordingService.shared
    private let textCapture = TextCaptureSettings.shared
    @StateObject private var observation = AOMPageObservation([
        CaptureHistory.shared.aomChanges, ScreenRecordingService.shared.aomChanges, TextCaptureSettings.shared.aomChanges,
    ])
    @State private var selectedFilter: CaptureFilter = .all
    @State private var hoveredEntryID: UUID?
    @State private var selectedEntryID: UUID?
    @State private var query = ""
    @State private var galleryWidth: CGFloat = 0
    @State private var showingSettingsSheet = false
    @State private var pendingRemoval: CaptureRemovalReview?
    /// 7.40.1: the recording banner's Discard is waiting for a yes.
    @State private var confirmingDiscard = false
    @FocusState private var galleryFocused: Bool
    /// 7.36 (Codex Capture P1): the stage's zoom and pan, kept here so the
    /// keyboard reaches them — = or ⌘0 actual size, − or ⌘9 Fit, the arrows
    /// look around at 100 %, Esc goes back to Fit.
    @State private var stageActualSize = false
    @State private var stagePan: CGSize = .zero
    /// After the last capture shown is deleted, the empty state's action.
    @FocusState private var emptyActionFocused: Bool
    @StateObject private var toast = AOMToastModel()
    /// D19/D20: the library on the left, the selected capture's properties
    /// and commands in a trailing inspector when the page has room.
    @AppStorage("AOMCaptureInspector") private var showsInspector = true
    @State private var inspectorFits = false
    @State private var selectedFileBytes: Int64?
    /// 7.34 (docs/AOM-7.33-Redesign-Spec-KO.md §04, CleanShot X): Studio puts
    /// the selected capture on a dark mat with the others in a strip under
    /// it; Library is the grid and list it replaced as the first view.
    @AppStorage("AOMCaptureStudio") private var studioView = true
    /// The stage's full-size pixels, tied to the capture they belong to, so a
    /// late load for an earlier selection is dropped.
    @State private var stageImage: CaptureStageImage?
    @State private var stageFileMissing = false
    /// 7.40.2: Edit › Find… (⌘F) focuses the search through this.
    @State private var findRequest = false

    enum CaptureFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case screenshots = "Screenshots"
        case recordings = "Recordings"
        /// Kept in history: never removed by the count or age limits.
        case kept = "Kept"

        var id: String { rawValue }
    }

    private func matches(_ entry: CaptureHistoryEntry, _ filter: CaptureFilter) -> Bool {
        switch filter {
        case .all: return true
        case .screenshots: return entry.kind != .videoRecording
        case .recordings: return entry.kind == .videoRecording
        case .kept: return entry.isPinned
        }
    }

    private var filteredEntries: [CaptureHistoryEntry] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return history.entries.filter { entry in
            guard matches(entry, selectedFilter) else { return false }
            guard !needle.isEmpty else { return true }
            return entry.displayName.localizedStandardContains(needle)
                || entry.kind.displayName.localizedStandardContains(needle)
                || (entry.fileURL?.lastPathComponent.localizedStandardContains(needle) ?? false)
        }
    }

    /// The header title already counts the captures and the chips count each
    /// filter, so the context line only says when the last one was taken.
    private var subtitle: String {
        guard let latest = history.entries.first else { return "Screenshots, recordings, measuring and text recognition" }
        return "Last capture \(AOMRelativeTime.string(latest.capturedAt).lowercased())"
    }

    /// Library thumbnail size: 0 small, 1 medium, 2 large (Bear, Nova).
    @AppStorage(CaptureSettings.PreferenceKey.gridDensity) private var density = 1

    private var gridMinimum: CGFloat { CaptureGalleryMetrics.columnMinimum[min(2, max(0, density))] }

    private func count(_ filter: CaptureFilter) -> Int {
        history.entries.filter { matches($0, filter) }.count
    }

    /// The selected capture, only while it is one of the captures shown.
    private var selectedEntry: CaptureHistoryEntry? {
        guard let id = selectedEntryID else { return nil }
        return filteredEntries.first { $0.id == id }
    }

    /// 7.41 (UI/UX review C1): the capture the page is about — in Studio the
    /// one on the stage (the selected one, else the first shown), in Library
    /// the selected one. The stage, the filmstrip, the inspector and the keys
    /// all read this, so the inspector no longer asked to "select a capture"
    /// beside one already on the stage with its Edit button.
    private var currentEntry: CaptureHistoryEntry? {
        studioView && !history.entries.isEmpty ? stageEntry : selectedEntry
    }

    private var inspectorShown: Bool { showsInspector && inspectorFits && !history.entries.isEmpty }

    var body: some View {
        HStack(spacing: 0) {
            pageContent
#if DEBUG || AOM_INTERNAL_PREVIEWS
                .task { CapturePreviewSamples.seedIfRequested(into: history) }
#endif
            if inspectorShown {
                AOMDivider(axis: .vertical)
                captureInspector
                    .frame(width: AOMSize.inspectorIdeal)
                    .frame(maxHeight: .infinity)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Inspector")
            }
        }
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { updateInspectorFits(proxy.size.width) }
                    .onChange(of: proxy.size.width) { _, width in updateInspectorFits(width) }
            }
        }
        // D05: a search or filter that hides the selected capture leaves
        // nothing selected; Return, Space, ⌫ and ⌘C then do nothing.
        .onChange(of: filteredEntries.map(\.id)) { _, ids in
            // Studio always shows a capture; Library may show none selected.
            let next = AOMStableSelection.reconcile(selectedEntryID, visible: ids, autoSelectFirst: studioView)
            if next != selectedEntryID { selectedEntryID = next }
        }
        .onChange(of: studioView) { _, studio in
            if studio, selectedEntry == nil { selectedEntryID = filteredEntries.first?.id }
        }
        // 7.41 (C1): opening the page on Studio selects the capture its stage
        // shows; the reconcile above runs only when the list changes.
        .onAppear {
            if studioView, selectedEntry == nil { selectedEntryID = filteredEntries.first?.id }
        }
        .task(id: studioView ? stageEntry?.id : nil) {
            // Full-size pixels for the stage, decoded off the main thread
            // (CaptureHistoryEntry.loadImage) and dropped if the selection
            // moved on before they arrived.
            guard studioView, let entry = stageEntry else { stageImage = nil; stageFileMissing = false; return }
            stageFileMissing = entry.fileURL.map { !FileManager.default.fileExists(atPath: $0.path) } ?? false
            let id = entry.id
            let pixels = await entry.loadImage()
            guard !Task.isCancelled, stageEntry?.id == id else { return }
            stageImage = CaptureStageImage(id: id, image: pixels)
        }
        .task(id: currentEntry?.fileURL) {
            // The file's size for the inspector, read off the main thread once per selection.
            guard let url = currentEntry?.fileURL else { selectedFileBytes = nil; return }
            let bytes = await Task.detached(priority: .utility) {
                (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) }
            }.value
            guard !Task.isCancelled else { return }
            selectedFileBytes = bytes
        }
        .aomPage("Capture")
        .aomObserving(observation)
        .aomPageFocusedSceneValue(\.pageFind, AOMPageFind { findRequest = true })
        .aomPageToolbar {
            toolbarContent
            AOMToolbarSearchItem(text: $query, prompt: "Search captures", focusRequest: $findRequest)
        }
        .sheet(isPresented: $showingSettingsSheet) {
            ModuleSettingsSheet("Capture Settings", done: { showingSettingsSheet = false }) {
                CaptureSettingsView()
            }
        }
        .alert(item: $pendingRemoval) { review in
            Alert(title: Text(review.title), message: Text(review.message),
                  primaryButton: .cancel(Text("Cancel")),
                  secondaryButton: .destructive(Text(review.action)) { confirmRemoval(review) })
        }
        .aomToast(toast)
    }

    // MARK: - Studio (7.34)

    @ViewBuilder
    private var pageContent: some View {
        if studioView && !history.entries.isEmpty { studio } else { library }
    }

    /// The capture on the stage: the selected one, else the first shown.
    private var stageEntry: CaptureHistoryEntry? { selectedEntry ?? filteredEntries.first }

    /// The selected capture fills the page on a dark mat (at least 45 % of
    /// the page body at 980 × 600), with Edit and Copy beside it and the other
    /// captures in a strip below: arrows choose, Return edits, Space previews.
    private var studio: some View {
        let entries = filteredEntries
        return VStack(alignment: .leading, spacing: AOMSpace.x3) {
            header
            if recordingService.isRecording {
                activeRecordingBanner
            }
            captureToolbar
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Capture tools")
            if let entry = stageEntry {
                CaptureStage(entry: entry,
                             image: stageImage?.id == entry.id ? stageImage?.image : nil,
                             fileMissing: stageFileMissing,
                             onEdit: { CapturePreviewActions.edit(entry) },
                             onCopy: { copy(entry) },
                             onShowFolder: entry.fileURL.map { url -> () -> Void in
                                 { _ = NSWorkspace.shared.open(url.deletingLastPathComponent()) }
                             },
                             menu: AnyView(stageMenu(entry)),
                             actualSize: $stageActualSize, pan: $stagePan)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                emptyGallery
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                HStack(spacing: AOMSpace.x3) {
                    AOMScopeBar(items: CaptureFilter.allCases.map { filter in
                        AOMScopeItem(id: filter, title: filter.rawValue, count: count(filter))
                    }, selection: $selectedFilter, accessibilityLabel: "Show")
                    Spacer(minLength: AOMSpace.x2)
                    viewSwitch
                }
                if !entries.isEmpty {
                    CaptureFilmstrip(entries: entries, selectedID: stageEntry?.id,
                                     onSelect: { entry in
                                         selectedEntryID = entry.id
                                         galleryFocused = true
                                     },
                                     onEdit: { CapturePreviewActions.edit($0) })
                        .frame(height: CaptureFilmstrip.height)
                }
            }
        }
        .controlSize(.small)
        .padding(.horizontal, AOMSpace.pageMargin)
        .padding(.top, AOMSpace.pageTop)
        .padding(.bottom, AOMSpace.x3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(AOMPageTint())
        // 7.46: the page takes the keys without a ring around the whole stage;
        // the selected capture shows where they go (its object card's ring).
        .focusable()
        .focusEffectDisabled()
        .focused($galleryFocused)
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .return, .space, .delete, "c",
                           "=", "+", "-", "0", "9", .escape],
                    phases: .down) { press in
            handleKey(press, entries: entries)
        }
    }

    /// Studio or Library, in the row above the captures.
    private var viewSwitch: some View {
        Picker("View", selection: $studioView) {
            Text("Studio").tag(true)
            Text("Library").tag(false)
        }
        .aomSegmented()
        .labelsHidden()
        .fixedSize()
        .help("Studio: one capture large. Library: all captures")
    }

    @ViewBuilder
    private func stageMenu(_ entry: CaptureHistoryEntry) -> some View {
        Button("Preview") { QuickAccessExpandedPreview.shared.open(entry: entry) }
        if let url = entry.fileURL {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
        Button("Pin to Screen") {
            PinnedScreenshotController.shared.pin(entry: entry, url: entry.fileURL)
            toast.show("Pinned to the screen")
        }
        Button(entry.isPinned ? "Don't Keep" : "Keep in History") { history.togglePin(entry) }
        Divider()
        Button("Remove from History…", role: .destructive) { requestRemoval(entry) }
    }

    // MARK: - Inspector (D20)

    /// The library keeps at least this much beside the inspector.
    private static let libraryMinimum: CGFloat = 560

    private func updateInspectorFits(_ width: CGFloat) {
        let fits = AOMWorkbenchPolicy.sideBySide(
            available: width, minimum: Self.libraryMinimum + AOMSize.inspectorIdeal + AOMWorkbenchPolicy.dividerAllowance,
            current: inspectorFits)
        if fits != inspectorFits { inspectorFits = fits }
    }

    private var captureInspector: some View {
        AOMInspector {
            if let entry = currentEntry {
                AOMInspectorSection(entry.displayName, showsDivider: false) {
                    AOMInspectorRow("Kind", text: entry.kind.displayName)
                    AOMInspectorRow("Pixels", text: "\(Int(entry.pixelSize.width)) × \(Int(entry.pixelSize.height))")
                    AOMInspectorRow("Points", text: "\(Int(entry.pointSize.width)) × \(Int(entry.pointSize.height)) @\(Double(entry.scale).formatted(.number.precision(.fractionLength(0...1))))x")
                    AOMInspectorRow("Captured", text: entry.capturedAt.formatted(date: .abbreviated, time: .shortened))
                    AOMInspectorRow("Kept", text: entry.isPinned ? "Yes — past the history limits" : "No")
                }
                AOMInspectorSection("File") {
                    if let url = entry.fileURL {
                        AOMInspectorRow("Name") { Text(url.lastPathComponent).textSelection(.enabled) }
                        AOMInspectorRow("Format", text: url.pathExtension.uppercased())
                        AOMInspectorRow("Size", text: selectedFileBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "…")
                        AOMInspectorRow("Where") {
                            Text((url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                                .textSelection(.enabled)
                                .lineLimit(3)
                        }
                    } else {
                        Text("Not saved to a file.")
                            .font(AOMFont.callout)
                            .foregroundStyle(AOMColor.textGuide)
                        if !studioView { saveHistoryImage(entry) }
                    }
                }
                AOMInspectorSection("Actions") {
                    HStack(spacing: AOMSpace.x2) {
                        Button(entry.kind == .videoRecording ? "Edit Recording" : "Annotate") { CapturePreviewActions.edit(entry) }
                            .help("Open it in the editor (Return)")
                        Button("Preview") { QuickAccessExpandedPreview.shared.open(entry: entry) }
                            .help("Quick Look (Space)")
                    }
                    HStack(spacing: AOMSpace.x2) {
                        Button("Copy") { copy(entry) }.help("Copy it (⌘C)")
                        if let url = entry.fileURL {
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                        }
                    }
                }
            } else {
                AOMInspectorSection("Capture", showsDivider: false) {
                    Text("Select a capture to see its size, file and where it is saved.")
                        .font(AOMFont.callout)
                        .foregroundStyle(AOMColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: - Library (D19: commands on top, the library under them)

    /// Follow keyboard navigation in both Library layouts. Mere focus (Tab
    /// or Esc) must not arm Return, Copy or Delete on an unselected capture.
    private var library: some View {
        ScrollViewReader { proxy in
            libraryPage
                .onChange(of: libraryFocus, initial: true) { _, target in
                    guard let target, AOMFocusVisibility.shared.keyboardDriven else { return }
                    // No anchor: scroll only as far as needed to reveal the item.
                    proxy.scrollTo(target.id)
                }
        }
    }

    private var libraryFocus: CaptureLibraryFocus? {
        guard galleryFocused else { return nil }
        return CaptureLibraryFocus.target(selected: selectedEntry?.id, first: filteredEntries.first?.id)
    }

    private var libraryPage: some View {
        AOMPage {
            header
            if recordingService.isRecording {
                activeRecordingBanner
            }
            // 7.24 (menu bar spec §4.4, CleanShot X / Shottr): one slim row —
            // the five everyday modes and Record, the rest under More — so the
            // captures themselves are the page, not ten tiles above them.
            captureToolbar
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Capture tools")
            VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
                // Nothing to filter or size before the first capture.
                if !history.entries.isEmpty {
                    AOMTipCard(id: "capture.gallery", symbol: "hand.draw",
                               title: "Drag captures anywhere",
                               message: "Drag a capture into any app or the Finder. Double-click to edit it, press Space to preview it, or right-click for more.")
                        .padding(.bottom, AOMSpace.x2)
                    filterBar
                }
                gallerySection
            }
            // The ruler's settings come after the captures they sit beside.
            ScreenRulerSection()
        }
    }

    /// d.9: what Capture holds and when it last ran; recording is a status
    /// (the pill and the strip below), not an error (e.6). With additive copy
    /// on, the pill says so, so the next Copy Text never surprises (b.16).
    private var header: some View {
        let count = history.entries.count
        let status: AOMStatus? = recordingService.isRecording
            ? AOMStatus(recordingService.isPaused ? "Paused" : "Rec",
                        tone: recordingService.isPaused ? .neutral : .recording, symbol: "record.circle")
            : (textCapture.additiveClipboard ? AOMStatus("Copy Text Adds", tone: .info, symbol: "text.append") : nil)
        return AOMPageHeader(recordingService.isRecording ? "Recording the screen"
                             : (count == 0 ? "No captures yet" : "\(count) capture\(count == 1 ? "" : "s") in history"),
                             subtitle: subtitle,
                             status: status,
                             help: "Capture takes screenshots, recordings and text from any app and measures the screen. Each capture opens in Quick Access to copy, save, annotate or drag, and stays in history until you remove it.")
    }

    // MARK: - Toolbar (b.3: More, the one primary Capture action, search)

    private func keys(_ action: CaptureShortcutAction) -> String {
        CaptureShortcuts.shared.shortcut(for: action).map { "  \($0.displayString)" } ?? ""
    }

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .automatic) {
            Button {
                CaptureHistoryWindowController.shared.present()
            } label: {
                Label("History Overlay", systemImage: "clock.arrow.circlepath")
            }
            .help("Open the floating capture history")
            if !history.entries.isEmpty {
                Button {
                    withAnimation(AOMMotion.panel) { showsInspector.toggle() }
                } label: {
                    Label(showsInspector ? "Hide Inspector" : "Show Inspector", systemImage: "sidebar.trailing")
                }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .help(showsInspector ? "Hide the selected capture's details (⌥⌘I)"
                                     : "Show the selected capture's size, file and actions beside the library (⌥⌘I)")
            }
            Menu {
                Button("Open Image…") { AnnotationEditorController.shared.chooseImageOrProject() }
                Button("Toggle Desktop Icons") {
                    CaptureCoordinator.shared.toggleDesktopIcons()
                    toast.show("Desktop icons toggled")
                }
                if CaptureCoordinator.shared.canRestoreQuickAccess {
                    Button("Restore Last Closed Overlay") { CaptureCoordinator.shared.restoreRecentlyClosedOverlay() }
                }
                Divider()
                if !history.entries.isEmpty {
                    Button("Clear History…", role: .destructive) {
                        pendingRemoval = CaptureRemovalReview(all: history.entries)
                    }
                    Divider()
                }
                Button("Capture Settings…") { showingSettingsSheet = true }
            } label: {
                Label("Capture Options", systemImage: "slider.horizontal.3")
            }
            .help("Open an image, desktop icons, history and settings")
        }
        ToolbarItem(placement: .primaryAction) {
            Menu {
                // The same names as the strip on the page, one name per mode.
                Button("All-In-One\(keys(.allInOne))") { CaptureCoordinator.shared.captureAllInOne() }
                Button("Area\(keys(.captureArea))") { CaptureCoordinator.shared.captureArea() }
                Button("Window\(keys(.captureWindow))") { CaptureCoordinator.shared.captureWindowInteractive() }
                Button("Full Screen\(keys(.captureFullscreen))") { CaptureCoordinator.shared.captureFullscreen() }
                Button("Scrolling\(keys(.scrollingCapture))") { CaptureCoordinator.shared.captureScrolling() }
                Button("Previous Area\(keys(.capturePreviousArea))") { CaptureCoordinator.shared.capturePreviousArea() }
                Button("Self-Timer") { CaptureCoordinator.shared.captureWithSelfTimer() }
                Divider()
                Button("Record Screen\(keys(.recordScreen))") { recordingService.promptAndStartRecording() }
                Divider()
                Button("Text\(keys(.ocr))") { CaptureCoordinator.shared.captureText() }
                Button("QR Code") { CaptureCoordinator.shared.captureQRCode() }
                Toggle("Add Copied Text to Clipboard", isOn: Binding(
                    get: { textCapture.additiveClipboard },
                    set: { textCapture.additiveClipboard = $0 }))
                Divider()
                Button("Measure Screen\(keys(.measureScreen))") { ScreenRulerModule.measure() }
            } label: {
                Label("Capture Area", systemImage: "viewfinder")
            } primaryAction: {
                CaptureCoordinator.shared.captureArea()
            }
            .help("Capture an area\(keys(.captureArea)); open the menu for every capture tool")
        }
    }

    private func shortcut(_ action: CaptureShortcutAction) -> String? {
        CaptureShortcuts.shared.shortcut(for: action)?.displayString
    }

    // MARK: - Tools

    /// One capture tool in the strip.
    private struct Tool: Identifiable {
        let id: String
        let title: String
        let symbol: String
        var tint: Color = AOMColor.text
        var shortcut: String?
        var help: String?
        var disabled = false
        let action: () -> Void
    }

    /// Every capture mode one click away, in CleanShot's order, then Measure.
    private var tools: [Tool] {
        let text = textCapture.additiveClipboard
            ? "Copy Text\(shortcut(.ocr).map { " (\($0))" } ?? ""): adds to the text already on the clipboard"
            : nil
        return [
            Tool(id: "allInOne", title: "All-In-One", symbol: "rectangle.dashed.badge.record", shortcut: shortcut(.allInOne)) {
                CaptureCoordinator.shared.captureAllInOne()
            },
            Tool(id: "area", title: "Area", symbol: "viewfinder", shortcut: shortcut(.captureArea)) {
                CaptureCoordinator.shared.captureArea()
            },
            Tool(id: "window", title: "Window", symbol: "macwindow", shortcut: shortcut(.captureWindow)) {
                CaptureCoordinator.shared.captureWindowInteractive()
            },
            // The same glyph as the status menu's Full Screen item.
            Tool(id: "fullScreen", title: "Full Screen", symbol: "display", shortcut: shortcut(.captureFullscreen)) {
                CaptureCoordinator.shared.captureFullscreen()
            },
            Tool(id: "scrolling", title: "Scrolling", symbol: "arrow.up.and.down.text.horizontal", shortcut: shortcut(.scrollingCapture)) {
                CaptureCoordinator.shared.captureScrolling()
            },
            Tool(id: "timer", title: "Self-Timer", symbol: "timer") {
                CaptureCoordinator.shared.captureWithSelfTimer()
            },
            Tool(id: "record", title: recordingService.isRecording ? "Recording" : "Record Screen", symbol: "record.circle",
                 tint: AOMColor.danger, shortcut: shortcut(.recordScreen), disabled: recordingService.isRecording) {
                recordingService.promptAndStartRecording()
            },
            Tool(id: "text", title: "Text", symbol: textCapture.additiveClipboard ? "text.append" : "text.viewfinder",
                 shortcut: shortcut(.ocr), help: text) {
                CaptureCoordinator.shared.captureText()
            },
            Tool(id: "qr", title: "QR Code", symbol: "qrcode.viewfinder") {
                CaptureCoordinator.shared.captureQRCode()
            },
            Tool(id: "measure", title: "Measure Screen", symbol: "ruler", shortcut: shortcut(.measureScreen),
                 help: "Measure Screen\(shortcut(.measureScreen).map { " (\($0))" } ?? ""): distances and sizes on screen") {
                ScreenRulerModule.measure()
            },
        ]
    }


    static let toolbarIDs: Set<String> = ["allInOne", "area", "window", "fullScreen", "scrolling", "record"]

    /// Names and shortcuts when they fit, then names only, then symbols only
    /// (the names stay in the help tags and for VoiceOver) — never truncated.
    private var captureToolbar: some View {
        ViewThatFits(in: .horizontal) {
            captureToolbar(titles: true, shortcuts: true)
            captureToolbar(titles: true, shortcuts: false)
            captureToolbar(titles: false, shortcuts: false)
        }
    }

    // 7.38: the button and the More menu are methods of their own; as one
    // method the toolbar took 0.33 s to type-check.
    private func captureToolbar(titles: Bool, shortcuts: Bool) -> some View {
        let all = tools
        // 7.46: one bar of modes — each an icon over its name, with its
        // shortcut under it (CleanShot's capture bar), on one quiet group.
        return HStack(spacing: AOMSpace.x0_5) {
            ForEach(all.filter { Self.toolbarIDs.contains($0.id) }) { tool in
                toolbarButton(tool, titles: titles, shortcuts: shortcuts)
            }
            moreMenu(all)
        }
        .padding(AOMSpace.x1)
        .background(AOMColor.group, in: RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous))
        .fixedSize(horizontal: false, vertical: true)
    }

    /// A capture mode button's corner (it was `AOMRadius.control + 3` twice).
    private static let toolRadius: CGFloat = AOMRadius.control + 3

    private func toolbarButton(_ tool: Tool, titles: Bool, shortcuts: Bool) -> some View {
        // Record Screen is the one filled tile, while it can be started.
        let primary = tool.id == "record" && !tool.disabled && !history.entries.isEmpty
        let shape = RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
        let glyph: Color = primary ? .white : (tool.tint == AOMColor.text ? AOMColor.text : tool.tint)
        return Button(action: tool.action) {
            VStack(spacing: AOMSpace.x1) {
                Image(systemName: tool.symbol)
                    .font(AOMFont.section)
                    .foregroundStyle(glyph)
                    .frame(height: AOMIcon.row)
                if titles {
                    Text(tool.title)
                        .font(AOMFont.callout.weight(primary ? .semibold : .medium))
                        .foregroundStyle(primary ? Color.white : AOMColor.text)
                        .lineLimit(1)
                        .fixedSize()
                }
                if shortcuts, let shortcut = tool.shortcut {
                    Text(shortcut).font(AOMFont.caption)
                        .foregroundStyle(primary ? Color.white.opacity(0.85) : AOMColor.textGuide)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .padding(.horizontal, AOMSpace.x3)
            .padding(.vertical, AOMSpace.x2)
            .frame(minWidth: AOMSize.rowDetail + AOMSpace.x6)
            .background(primary ? AOMColor.dangerText : Color.clear, in: shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(tool.disabled)
        .help(tool.help ?? (tool.shortcut.map { "\(tool.title) (\($0))" } ?? tool.title))
        .accessibilityLabel(tool.title)
    }

    private func moreMenu(_ all: [Tool]) -> some View {
        Menu {
            ForEach(all.filter { !Self.toolbarIDs.contains($0.id) }) { tool in
                Button { tool.action() } label: { Label(tool.title + (tool.shortcut.map { "  \($0)" } ?? ""), systemImage: tool.symbol) }
            }
            Divider()
            Button { AnnotationEditorController.shared.chooseImageOrProject() } label: { Label("Open & Annotate…", systemImage: "pencil.and.outline") }
            Button { CaptureHistoryWindowController.shared.present() } label: { Label("History Overlay", systemImage: "clock.arrow.circlepath") }
            Button {
                CaptureCoordinator.shared.toggleDesktopIcons()
                toast.show("Desktop icons toggled")
            } label: { Label("Toggle Desktop Icons", systemImage: "menubar.dock.rectangle") }
            Toggle("Append OCR Text", isOn: Binding(get: { textCapture.additiveClipboard }, set: { textCapture.additiveClipboard = $0 }))
            Divider()
            Button { showingSettingsSheet = true } label: { Label("Capture Settings…", systemImage: "slider.horizontal.3") }
        } label: {
            Label("More", systemImage: "ellipsis.circle").font(AOMFont.callout)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Self-Timer, Text, QR Code, Measure, Open & Annotate, settings")
        .fixedSize()
    }

    /// What the gallery shows, with the thumbnail size at the trailing end of
    /// the same row (one control row above the grid, not two).
    private var filterBar: some View {
        HStack(spacing: AOMSpace.x3) {
            AOMScopeBar(items: CaptureFilter.allCases.map { filter in
                AOMScopeItem(id: filter, title: filter.rawValue, count: count(filter))
            }, selection: $selectedFilter, accessibilityLabel: "Show")
            Picker("Thumbnail size", selection: $density) {
                Image(systemName: "square.grid.3x3").tag(0).help("Small thumbnails")
                Image(systemName: "square.grid.2x2").tag(1).help("Medium thumbnails")
                Image(systemName: "rectangle.grid.1x2").tag(2).help("Large thumbnails")
                // 7.19 (D19): a list — name, kind, size and time beside a small thumbnail.
                Image(systemName: "list.bullet").tag(3).help("List")
            }
            .aomSegmented()
            .labelsHidden()
            .fixedSize()
            .help("Thumbnail size")
            viewSwitch
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(minHeight: AOMSize.rowSingle)
    }

    // MARK: - Active Recording Banner

    /// A long-running capture adds a strip under the header (d.2): the
    /// recording colour on the glyph only, the controls beside it. The header
    /// and its pill already say recording or paused, so the strip holds one
    /// line: the elapsed time and the controls.
    private var activeRecordingBanner: some View {
        HStack(spacing: AOMSpace.x3) {
            Image(systemName: "record.circle")
                .font(AOMFont.section)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(recordingService.isPaused ? AOMColor.paused : AOMColor.recording)
                .symbolEffect(.pulse, options: .repeating, isActive: !recordingService.isPaused)
                .accessibilityHidden(true)
            Text(AOMFormatters.clock(recordingService.elapsedSeconds))
                .font(AOMFont.headline.monospacedDigit())
                .foregroundStyle(AOMColor.text)
                .contentTransition(.numericText())
                .accessibilityLabel("\(recordingService.isPaused ? "Paused" : "Recording"), \(FocusDurationFormat.spoken(TimeInterval(recordingService.elapsedSeconds)))")
            Spacer(minLength: AOMSpace.x3)
            Button {
                recordingService.togglePause()
            } label: {
                Label(recordingService.isPaused ? "Resume" : "Pause",
                      systemImage: recordingService.isPaused ? "play.fill" : "pause.fill")
            }
            // 7.40: the recording bar's verb, marked destructive — the take
            // is thrown away without saving.
            // 7.40.1: asks first; one click threw the take away.
            Button("Discard…", role: .destructive) { confirmingDiscard = true }
            .help("Discard the recording without saving it")
            .confirmationDialog("Discard this recording?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
                Button("Discard", role: .destructive) {
                    guard recordingService.isRecording else { return }
                    recordingService.cancelRecording()
                    toast.show("Recording discarded", tone: .neutral)
                }
                Button("Keep Recording", role: .cancel) {}
            } message: {
                Text("The \(AOMFormatters.clock(recordingService.elapsedSeconds)) recorded so far won't be saved.")
            }
            .onChange(of: recordingService.isRecording) { _, recording in if !recording { confirmingDiscard = false } }
            Button {
                Task {
                    do {
                        _ = try await recordingService.stopRecording()
                        toast.show("Recording saved")
                    } catch {
                        toast.show("Couldn't save the recording because \(error.localizedDescription)", tone: .danger)
                    }
                }
            } label: {
                Label("Stop", systemImage: "stop.fill")
            }
            .buttonStyle(AOMPrimaryButtonStyle())
            .tint(AOMColor.recording)
        }
        .aomCard()
    }

    // MARK: - Gallery Section

    private var showsList: Bool { density == 3 }

    private var columnCount: Int {
        guard !studioView || history.entries.isEmpty else { return 1 }
        guard galleryWidth > 0, !showsList else { return 1 }
        return max(1, Int((galleryWidth + AOMSpace.tileGap) / (gridMinimum + AOMSpace.tileGap)))
    }

    @ViewBuilder
    private var gallerySection: some View {
        let entries = filteredEntries
        let focus = libraryFocus
        if entries.isEmpty {
            emptyGallery
        } else {
            Group {
                if showsList {
                    LazyVStack(spacing: 0) {
                        ForEach(entries) { entry in
                            VStack(spacing: 0) {
                                listRow(entry)
                                    .aomFocusRing(focus == .placeholder(entry.id), radius: AOMRadius.well)
                                if entry.id != entries.last?.id { AOMRowDivider(inset: AOMSpace.rowInset + 64 + AOMSpace.x3) }
                            }
                            .id(entry.id)
                        }
                    }
                    .aomCard(padding: 0)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: gridMinimum,
                                                           maximum: gridMinimum * CaptureGalleryMetrics.columnStretch),
                                                 spacing: AOMSpace.tileGap)],
                              spacing: AOMSpace.tileGap) {
                        ForEach(entries) { entry in
                            card(entry)
                                .aomFocusRing(focus == .placeholder(entry.id), radius: AOMRadius.object)
                                .id(entry.id)
                        }
                    }
                }
            }
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { galleryWidth = proxy.size.width }
                        .onChange(of: proxy.size.width) { _, width in galleryWidth = width }
                }
            }
            // 7.46: no ring around the grid; the selected object shows the selection.
            .focusable()
            .focusEffectDisabled()
            .focused($galleryFocused)
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .return, .space, .delete, "c", .escape],
                        phases: .down) { press in
                handleKey(press, entries: entries)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Captures")
        }
    }

    @ViewBuilder
    private var emptyGallery: some View {
        if !query.trimmingCharacters(in: .whitespaces).isEmpty {
            AOMEmptyState("No Results", systemImage: "magnifyingglass",
                          message: "No capture matches “\(query)”.") {
                Button("Clear Search") { query = "" }
                    .focusable()
                    .focusEffectDisabled()
                    .focused($emptyActionFocused)
                    .aomFocusRing(emptyActionFocused, radius: AOMRadius.control)
            }
            .frame(minHeight: CaptureGalleryMetrics.emptyMinHeight)
        } else if history.entries.isEmpty || selectedFilter == .all {
            // 7.40.2: the header already says "No captures yet"; this says what to do.
            AOMEmptyState("Capture an Area to Start", systemImage: "camera.badge.ellipsis",
                          message: "Screenshots and recordings you take appear here, ready to annotate, pin, copy or reopen.") {
                Button("Capture Area") { CaptureCoordinator.shared.captureArea() }
                    .buttonStyle(AOMPrimaryButtonStyle())
                    .focusable()
                    .focusEffectDisabled()
                    .focused($emptyActionFocused)
                    .aomFocusRing(emptyActionFocused, radius: AOMRadius.control)
            }
            .frame(minHeight: CaptureGalleryMetrics.emptyMinHeight)
        } else {
            AOMEmptyState("Nothing in \(selectedFilter.rawValue)", systemImage: "camera.badge.ellipsis",
                          message: selectedFilter == .kept
                            ? "Keep a capture from its menu and it stays here past the history limits."
                            : "Captures of this kind appear here.") {
                Button("Show All") { selectedFilter = .all }
                    .focusable()
                    .focusEffectDisabled()
                    .focused($emptyActionFocused)
                    .aomFocusRing(emptyActionFocused, radius: AOMRadius.control)
            }
            .frame(minHeight: CaptureGalleryMetrics.emptyMinHeight)
        }
    }

    /// 7.19 (D19): one capture as a list row.
    private func listRow(_ entry: CaptureHistoryEntry) -> some View {
        let selected = selectedEntryID == entry.id
        return HStack(spacing: AOMSpace.x3) {
            Image(nsImage: entry.thumbnail)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 64, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
                    .strokeBorder(AOMColor.hairline, lineWidth: 0.5))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text(entry.displayName).font(AOMFont.headline).lineLimit(1).truncationMode(.middle)
                Text("\(entry.kind.displayName) · \(entry.pixelWidth) × \(entry.pixelHeight)")
                    .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide).lineLimit(1)
            }
            Spacer(minLength: AOMSpace.x2)
            if entry.isPinned {
                Image(systemName: "pin.fill").font(AOMFont.caption).foregroundStyle(AOMColor.textTertiary)
                    .accessibilityLabel("Kept")
            }
            Text(entry.capturedAt, style: .relative)
                .font(AOMFont.timestamp).foregroundStyle(AOMColor.textTertiary).lineLimit(1)
                .frame(minWidth: 72, alignment: .trailing)
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x2)
        .background {
            if selected {
                RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
                    .fill(AOMColor.accent.opacity(galleryFocused ? 0.16 : 0.08))
                    .padding(.horizontal, AOMSpace.x1)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { QuickAccessExpandedPreview.shared.open(entry: entry) }
        .onTapGesture { selectedEntryID = entry.id; galleryFocused = true }
        .contextMenu {
            Button("Open & Annotate") { CapturePreviewActions.edit(entry) }
            Button("Copy") { copy(entry) }
            saveHistoryImage(entry)
            if let url = entry.fileURL {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            Button(entry.isPinned ? "Don't Keep" : "Keep in History") { history.togglePin(entry) }
            Divider()
            Button("Remove from History…", role: .destructive) { requestRemoval(entry) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.aomSelected(selected, base: .isButton))
        // 7.40: select and preview without the pointer (VO-Space did nothing).
        .accessibilityAction(.default) { selectedEntryID = entry.id; galleryFocused = true }
        .accessibilityAction(named: "Preview") { QuickAccessExpandedPreview.shared.open(entry: entry) }
        .accessibilityActions { saveHistoryImage(entry) }
    }

    private func card(_ entry: CaptureHistoryEntry) -> some View {
        CaptureCard(
            entry: entry,
            isHovered: hoveredEntryID == entry.id,
            isSelected: selectedEntryID == entry.id,
            isFocused: galleryFocused,
            onSelect: {
                selectedEntryID = entry.id
                galleryFocused = true
            },
            onEdit: { CapturePreviewActions.edit(entry) },
            onPreview: { QuickAccessExpandedPreview.shared.open(entry: entry) },
            onCopy: { copy(entry) },
            onShowInFinder: entry.fileURL.map { url in { NSWorkspace.shared.activateFileViewerSelecting([url]) } },
            onPin: {
                PinnedScreenshotController.shared.pin(entry: entry, url: entry.fileURL)
                toast.show("Pinned to the screen")
            },
            onToggleKeep: {
                let kept = !entry.isPinned
                history.togglePin(entry)
                toast.show(kept ? "Kept in history" : "No longer kept in history")
            },
            onRestoreOverlay: { CaptureCoordinator.shared.restoreToQuickAccess(entry) },
            onDelete: { requestRemoval(entry) }
        )
        .onHover { isHovering in
            if isHovering { hoveredEntryID = entry.id } else if hoveredEntryID == entry.id { hoveredEntryID = nil }
        }
    }

    // MARK: - Actions

    private func copy(_ entry: CaptureHistoryEntry) {
        CapturePreviewActions.copyReporting(entry) { failure in
            if let failure {
                toast.show("Couldn't copy “\(entry.displayName)”. \(failure)", tone: .danger)
            } else {
                toast.show("Copied “\(entry.displayName)”")
            }
        }
    }

    /// Keyboard, pointer and VoiceOver all stage the same review. No cache
    /// is retired and no selection moves until the user confirms.
    private func requestRemoval(_ entry: CaptureHistoryEntry) {
        pendingRemoval = CaptureRemovalReview(single: entry)
    }

    private func confirmRemoval(_ review: CaptureRemovalReview) {
        guard review.stillMatches(history.entries) else {
            toast.show("History changed. Nothing was removed.", tone: .neutral)
            return
        }
        guard let id = review.singleID else {
            history.removeAll()
            selectedEntryID = nil
            galleryFocused = false
            DispatchQueue.main.async { emptyActionFocused = true }
            toast.show("Capture history cleared")
            return
        }
        guard let entry = history.entries.first(where: { $0.id == id }) else { return }
        let entries = filteredEntries
        if selectedEntryID == entry.id, let index = entries.firstIndex(where: { $0.id == entry.id }) {
            let next = entries.indices.contains(index + 1) ? entries[index + 1] : (index > 0 ? entries[index - 1] : nil)
            selectedEntryID = next?.id
        }
        withAnimation(AOMMotion.standard) { history.remove(entry) }
        // 7.36: the keyboard stays with the captures — on the neighbour now
        // selected, or on the empty state's action once none is left.
        if CaptureStageKeys.focusAfterDelete(remaining: entries.filter { $0.id != entry.id }.count) == .emptyAction {
            galleryFocused = false
            DispatchQueue.main.async { emptyActionFocused = true }
        } else {
            galleryFocused = true
        }
        toast.show(entry.fileURL == nil ? "Removed “\(entry.displayName)” from history"
                                        : "Removed from history. Saved files were not changed.")
    }

    private func handleKey(_ press: KeyPress, entries: [CaptureHistoryEntry]) -> KeyPress.Result {
        // 7.34: Studio keeps this handler while a search or filter shows no
        // capture; with nothing listed every key falls through.
        guard !entries.isEmpty else { return .ignored }
        let modifiers = press.modifiers.intersection([.command, .option, .control, .shift])
        // 7.41 (C1): the keys act on the capture the page shows.
        let currentID = currentEntry?.id
        let index = entries.firstIndex { $0.id == currentID }
        let selected = index.map { entries[$0] }
        // 7.36: the stage's zoom from the keyboard (Studio only).
        if studioView, let zoom = CaptureStageKeys.zoom(for: press.characters, key: press.key, modifiers: modifiers,
                                                       actualSize: stageActualSize) {
            withAnimation(AOMMotion.standard) { stageActualSize = zoom }
            if !zoom { stagePan = .zero }
            return .handled
        }
        if studioView, stageActualSize, let delta = CaptureStageKeys.pan(for: press.key, modifiers: modifiers) {
            stagePan = CGSize(width: stagePan.width + delta.width, height: stagePan.height + delta.height)
            return .handled
        }
        // 7.40.2: Esc goes out one level at a time, as on every page: the
        // zoom first (above), then the selection. At Fit it did nothing.
        // 7.41 (C1): Studio always shows a capture, so there Esc has no
        // selection to clear (clearing it only jumped the stage to the first).
        if press.key == .escape {
            guard modifiers.isEmpty, !studioView, selectedEntryID != nil else { return .ignored }
            selectedEntryID = nil
            return .handled
        }
        switch press.key {
        case .leftArrow, .rightArrow, .upArrow, .downArrow:
            guard modifiers.isEmpty else { return .ignored }
            let step: Int
            switch press.key {
            case .leftArrow: step = -1
            case .rightArrow: step = 1
            case .upArrow: step = -columnCount
            default: step = columnCount
            }
            let target = index.map { min(entries.count - 1, max(0, $0 + step)) } ?? 0
            selectedEntryID = entries[target].id
            return .handled
        case .return:
            guard modifiers.isEmpty, let selected else { return .ignored }
            CapturePreviewActions.edit(selected)
            return .handled
        case .space:
            guard modifiers.isEmpty, let selected else { return .ignored }
            QuickAccessExpandedPreview.shared.open(entry: selected)
            return .handled
        case .delete:
            guard modifiers.isEmpty || modifiers == .command, let selected else { return .ignored }
            requestRemoval(selected)
            return .handled
        default:
            guard press.characters == "c", modifiers == .command, let selected else { return .ignored }
            copy(selected)
            return .handled
        }
    }
}

/// Freeze only the metadata the user is agreeing to remove. A capture
/// arriving while Clear All is on screen must never be cleared unseen.
/// A single-entry question instead follows its ID, not the current row.
struct CaptureRemovalReview: Identifiable {
    private struct Target: Equatable {
        let id: UUID
        let revision: Int
        let fileURL: URL?
        let pinned: Bool

        init(_ entry: CaptureHistoryEntry) {
            id = entry.id
            revision = entry.imageRevision
            fileURL = entry.fileURL
            pinned = entry.isPinned
        }
    }

    let id = UUID()
    let singleID: UUID?
    let title: String
    let message: String
    var action: String { singleID == nil ? "Clear All" : "Remove from History" }
    private let targets: [Target]

    init(single entry: CaptureHistoryEntry) {
        singleID = entry.id
        targets = [Target(entry)]
        title = entry.fileURL == nil ? "Remove this unsaved capture?" : "Remove this capture from history?"
        let time = entry.capturedAt.formatted(date: .abbreviated, time: .standard)
        let description = "“\(entry.displayName)” (\(time))"
        if let file = entry.fileURL {
            message = "\(description) will leave history. This can’t be undone. The file “\(file.lastPathComponent)” won’t be deleted."
        } else {
            message = "\(description) has no saved file. Removing it from history can’t be undone. Cancel to keep or copy it."
        }
    }

    init(all entries: [CaptureHistoryEntry]) {
        singleID = nil
        targets = entries.map(Target.init)
        title = entries.count == 1 ? "Clear the only capture?" : "Clear all \(entries.count) captures?"
        let unsaved = entries.filter { $0.fileURL == nil }.count
        let warning = unsaved == 0 ? "" : (unsaved == 1 ? "One capture has no saved file. " : "\(unsaved) captures have no saved file. ")
        let scope = entries.contains(where: { $0.isPinned }) ? "Kept captures are included. " : ""
        message = "\(warning)\(scope)Clearing history can’t be undone. Saved files won’t be deleted."
    }

    func stillMatches(_ entries: [CaptureHistoryEntry]) -> Bool {
        if let singleID {
            guard let entry = entries.first(where: { $0.id == singleID }) else { return false }
            return targets.first == Target(entry)
        }
        return !targets.isEmpty && targets == entries.map(Target.init)
    }
}

/// A keyboard cue is not a selection. Distinguish the two even when the
/// first arrow selects the same item that Tab previously highlighted.
enum CaptureLibraryFocus: Equatable {
    case placeholder(UUID)
    case selected(UUID)

    static func target(selected: UUID?, first: UUID?) -> Self? {
        guard let first else { return nil }
        if let selected { return .selected(selected) }
        return .placeholder(first)
    }

    var id: UUID {
        switch self {
        case .placeholder(let id), .selected(let id): return id
        }
    }
}

// MARK: - Subviews

private struct CaptureCard: View {
    let entry: CaptureHistoryEntry
    let isHovered: Bool
    let isSelected: Bool
    let isFocused: Bool
    let onSelect: () -> Void
    let onEdit: () -> Void
    let onPreview: () -> Void
    let onCopy: () -> Void
    var onShowInFinder: (() -> Void)?
    let onPin: () -> Void
    let onToggleKeep: () -> Void
    let onRestoreOverlay: () -> Void
    let onDelete: () -> Void

    private var isVideo: Bool { entry.kind == .videoRecording }

    // 7.38: built in typed steps (picture, footer, card, accessibility); one
    // chain took 1.2–1.9 s to type-check.
    var body: some View {
        card
            .accessibilityElement(children: .contain)
            .accessibilityLabel(accessibilityText)
            .accessibilityAddTraits(.aomSelected(isSelected))
            .accessibilityAction(named: "Copy", onCopy)
            .accessibilityAction(named: isVideo ? "Edit Recording" : "Edit", onEdit)
            .accessibilityAction(named: "Preview", onPreview)
            .accessibilityActions { saveHistoryImage(entry) }
            .accessibilityAction(named: "Remove from History…", onDelete)
    }

    /// 7.41 (C2): the name, when it was taken and its size, so captures of
    /// one kind are told apart (a localized key, as before).
    private var accessibilityText: LocalizedStringKey {
        "\(entry.spokenName)\(entry.isPinned ? ", kept in history" : "")"
    }

    /// The picture and footer as a card, with selection, clicks, drag and menu.
    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            picture
            footer
        }
        // 7.46: an object, not a block — the shared object card lifts on hover
        // and carries the selection ring (grey while the search has the keys).
        .aomObjectCard(selected: isSelected, dimSelection: !isFocused, radius: AOMRadius.object)
        .contentShape(RoundedRectangle(cornerRadius: AOMRadius.object, style: .continuous))
        // One recogniser: the first click selects at once, the second edits.
        .onTapGesture {
            if (NSApp.currentEvent?.clickCount ?? 1) >= 2 { onEdit() } else { onSelect() }
        }
        .onDrag { CaptureItemActions.dragProvider(entry) }
        .help(details)
        .contextMenu { menuItems }
    }

    /// The thumbnail in its well, the badges, and the hover actions.
    private var picture: some View {
        ZStack {
            // A quiet well like every other inset surface on the sheet.
            AOMColor.sunken
            Image(nsImage: entry.thumbnail)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .padding(AOMSpace.x2)
        }
        .aspectRatio(16 / 10, contentMode: .fit)
        .overlay(alignment: .topLeading) {
            HStack(spacing: AOMSpace.x1) {
                if isVideo { badge("Video", "play.fill", AOMColor.recording) }
                if entry.isPinned { badge("Kept in History", "bookmark.fill", AOMColor.warning) }
            }
            .padding(AOMSpace.x2)
        }
        .overlay(alignment: .bottom) {
            // Accelerators only: every one of these is also in the ⋯ menu
            // and the context menu (b.4, nothing exists only on hover).
            if isHovered {
                HStack(spacing: AOMSpace.x1 + AOMSpace.x0_5) {
                    hoverButton("doc.on.doc", "Copy", action: onCopy)
                    hoverButton(isVideo ? "scissors" : "pencil", isVideo ? "Edit Recording" : "Edit", action: onEdit)
                    if let onShowInFinder { hoverButton("folder", "Show in Finder", action: onShowInFinder) }
                    hoverButton("pin", "Pin to Screen", action: onPin)
                    Spacer(minLength: 0)
                    hoverButton("trash", "Remove from History…", role: .destructive, action: onDelete)
                }
                .padding(AOMSpace.x2)
                .transition(.opacity)
            }
        }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: AOMRadius.object, topTrailingRadius: AOMRadius.object,
                                          style: .continuous))
    }

    /// 7.46: the name, then the real metadata — kind, pixel size and when it
    /// was taken — and the menu that mirrors the hover actions.
    private var footer: some View {
        HStack(alignment: .center, spacing: AOMSpace.x2) {
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text(entry.displayName)
                    .font(AOMFont.headline)
                    .foregroundStyle(AOMColor.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(metadataLine)
                    .font(AOMFont.caption)
                    .foregroundStyle(AOMColor.textGuide)
                    .lineLimit(1)
            }
            Spacer(minLength: AOMSpace.x1)
            Menu {
                menuItems
            } label: { Image(systemName: "ellipsis") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
            .tint(AOMColor.textSecondary)
            .help("Actions")
            .accessibilityLabel("Actions for \(entry.displayName)")
        }
        .padding(.leading, AOMSpace.x3)
        .padding(.trailing, AOMSpace.x1)
        .padding(.vertical, AOMSpace.x2)
    }

    /// Kind, pixel size and time, as one dotted line of three parts.
    private var metadataLine: String {
        [entry.kind.displayName, pixelSizeText, AOMRelativeTime.string(entry.capturedAt)].aomMetaLine()
    }

    /// Flat, no shortcuts, unavailable items hidden (b.4, #126–#128).
    @ViewBuilder
    private var menuItems: some View {
        Button(isVideo ? "Edit Recording" : "Edit", action: onEdit)
        Button("Copy", action: onCopy)
        saveHistoryImage(entry)
        Button("Preview", action: onPreview)
        Button("Pin to Screen", action: onPin)
        Button("Reopen in Quick Access", action: onRestoreOverlay)
        if let onShowInFinder { Button("Show in Finder", action: onShowInFinder) }
        Divider()
        Button(entry.isPinned ? "Don't Keep in History" : "Keep in History", action: onToggleKeep)
        Button("Remove from History…", role: .destructive, action: onDelete)
    }

    private var pixelSizeText: String { "\(Int(entry.pixelSize.width))×\(Int(entry.pixelSize.height))" }

    /// The card's tooltip: the name, the kind when the name doesn't already
    /// say it, and the pixel size (the footer keeps to one line).
    private var details: String {
        let kind = entry.kind.displayName == entry.displayName ? nil : entry.kind.displayName
        return [entry.displayName, kind, pixelSizeText, entry.isPinned ? "Kept in history" : nil]
            .compactMap { $0 }.joined(separator: ", ")
    }

    private func badge(_ title: String, _ symbol: String, _ tint: Color) -> some View {
        Label(title, systemImage: symbol)
            .labelStyle(.iconOnly)
            .font(AOMFont.badge.weight(.bold))
            .foregroundStyle(AOMFeatureColor.onMedia)
            .frame(width: AOMFeatureSize.thumbnailBadge, height: AOMFeatureSize.thumbnailBadge)
            .background(tint, in: Circle())
            .help(title)
    }

    /// Actions over the thumbnail: opaque plates, so they read on any capture
    /// (no material over media in a scrolling grid).
    private func hoverButton(_ symbol: String, _ help: String, role: ButtonRole? = nil, action: @escaping () -> Void) -> some View {
        Button(role: role, action: action) {
            Image(systemName: symbol)
                .font(AOMFont.callout.weight(.semibold))
                .foregroundStyle(role == .destructive ? AOMColor.dangerText : AOMColor.text)
                .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                .background(AOMColor.raised, in: Circle())
                .overlay(Circle().strokeBorder(AOMColor.hairline, lineWidth: 0.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: - Gallery metrics

/// Gallery sizes the shared scale has no token for.
private enum CaptureGalleryMetrics {
    /// The thumbnail column minimum at the small, medium and large sizes
    /// (3.3.6: 128 / 164 / 240 → 160 / 220 / 320, so a 1320 pt window shows
    /// four medium thumbnails a row at a size you can read, as Photos' medium grid).
    static let columnMinimum: [CGFloat] = [160, 220, 320]
    /// How far a column may grow past its minimum before another one fits.
    static let columnStretch: CGFloat = 1.6
    /// The empty gallery keeps the page from collapsing under the strip.
    static let emptyMinHeight: CGFloat = 200
}

// MARK: - Settings sheet

/// The settings sheet the Capture and Clipboard pages open: the size and the
/// title bar with Done that Settings uses for the same views
/// (`SettingsSheetHost`), so Capture Settings and Clipboard Settings look the
/// same wherever they are opened.
struct ModuleSettingsSheet<Content: View>: View {
    let title: String
    let done: () -> Void
    @ViewBuilder var content: Content

    init(_ title: String, done: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.title = title
        self.done = done
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: AOMSpace.x2) {
                Text(title)
                    .font(AOMFont.headline)
                    .foregroundStyle(AOMColor.text)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: AOMSpace.x2)
                Button("Done", action: done)
                    .keyboardShortcut(.defaultAction).buttonStyle(AOMPrimaryButtonStyle())
            }
            .padding(.horizontal, AOMSpace.x4)
            .padding(.vertical, AOMSpace.x3)
            AOMDivider()
            content
        }
        .frame(minWidth: AOMSize.readableWidth, idealWidth: AOMSize.readableWidth, maxWidth: .infinity,
               minHeight: ModuleSettingsSheetMetrics.minHeight, idealHeight: ModuleSettingsSheetMetrics.idealHeight,
               maxHeight: .infinity)
        .onExitCommand(perform: done)
    }
}

/// The settings sheet's height in Settings (`SettingsHub`), which has no token.
private enum ModuleSettingsSheetMetrics {
    static let minHeight: CGFloat = 560
    static let idealHeight: CGFloat = 620
}

// MARK: - Studio subviews (7.34)

/// An unsaved recording has no playable source; never export its poster as an image.
@MainActor @ViewBuilder
private func saveHistoryImage(_ entry: CaptureHistoryEntry) -> some View {
    if entry.fileURL == nil && entry.kind != .videoRecording {
        Button("Save As…") { CapturePreviewActions.saveAs(entry) }
            .help("Save this capture to a file")
    }
}

/// The stage's full-size pixels and the capture they were decoded for.
struct CaptureStageImage {
    let id: UUID
    let image: CGImage
}

/// The selected capture on a dark neutral mat at its own aspect ratio (a
/// tall scrolling capture fits whole), its name and size under it with Edit
/// and Copy beside them. Double-click edits.
private struct CaptureStage: View {
    let entry: CaptureHistoryEntry
    let image: CGImage?
    let fileMissing: Bool
    let onEdit: () -> Void
    let onCopy: () -> Void
    let onShowFolder: (() -> Void)?
    let menu: AnyView
    /// Fit (the whole capture on the mat) or actual size (100 %: one
    /// capture pixel per screen pixel), set by clicking, the control or keys.
    @Binding var actualSize: Bool
    /// How far an actual-size capture is moved; the canvas keeps it in bounds.
    @Binding var pan: CGSize

    /// The darkroom mat: dark and neutral in both appearances, so colours in
    /// the capture read true.
    static let mat = Color.aomDynamic(light: NSColor(srgbRed: 0.165, green: 0.165, blue: 0.176, alpha: 1),
                                      dark: NSColor(srgbRed: 0.078, green: 0.078, blue: 0.086, alpha: 1))

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            ZStack {
                RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous).fill(Self.mat)
                CaptureStageCanvas(entry: entry, actualSize: $actualSize, pan: $pan, onEdit: onEdit) { picture }
                    .clipShape(RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous))
                if entry.kind == .videoRecording {
                    Image(systemName: "play.circle.fill")
                        .font(.largeTitle)
                        .foregroundStyle(Color.white.opacity(0.9))
                        .shadow(color: .black.opacity(0.4), radius: 4)
                        .accessibilityHidden(true)
                }
                if fileMissing {
                    VStack {
                        Spacer()
                        missingNotice.padding(AOMSpace.x3)
                    }
                }
            }
            .onChange(of: entry.id) { _, _ in actualSize = false }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(entry.spokenName)
            .accessibilityAddTraits(.isImage)
            .accessibilityAction(named: Text("Edit"), onEdit)
            caption
        }
    }

    private var aspect: CGFloat? {
        entry.pixelWidth > 0 && entry.pixelHeight > 0 ? CGFloat(entry.pixelWidth) / CGFloat(entry.pixelHeight) : nil
    }

    @ViewBuilder
    private var picture: some View {
        if let image {
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(.high)
                .aspectRatio(aspect, contentMode: .fit)
        } else {
            // The cached thumbnail until the full-size pixels arrive.
            Image(nsImage: entry.thumbnail)
                .resizable()
                .interpolation(.medium)
                .aspectRatio(aspect, contentMode: .fit)
        }
    }

    private var caption: some View {
        HStack(alignment: .center, spacing: AOMSpace.x2) {
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                HStack(spacing: AOMSpace.x2) {
                    Text(entry.displayName)
                        .font(AOMFont.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if entry.fileURL == nil {
                        Text("History only")
                            .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                            .fixedSize()
                            .help("This capture has not been saved to a file.")
                    }
                }
                Text("\(entry.kind.displayName), \(entry.pixelWidth) × \(entry.pixelHeight), \(AOMRelativeTime.string(entry.capturedAt).lowercased())")
                    .font(AOMFont.caption)
                    .foregroundStyle(AOMColor.textGuide)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            Spacer(minLength: AOMSpace.x2)
            Picker("Zoom", selection: $actualSize) {
                Text("Fit").tag(false)
                Text("100%").tag(true)
            }
            .aomSegmented()
            .labelsHidden()
            .fixedSize()
            .help("Fit (−) the capture, or show it at actual size (=)")
            saveHistoryImage(entry)
            Button("Copy", action: onCopy)
                .help("Copy the capture")
            Button("Edit", action: onEdit)
                .buttonStyle(AOMPrimaryButtonStyle())
                .help("Edit the capture (Return)")
            Menu { menu } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More")
            .accessibilityLabel("More actions")
        }
    }

    private var missingNotice: some View {
        HStack(spacing: AOMSpace.x2) {
            Label("The saved file was moved or deleted", systemImage: "exclamationmark.triangle")
                .font(AOMFont.callout.weight(.medium))
                .foregroundStyle(.white)
            if let onShowFolder {
                Button("Show Folder", action: onShowFolder)
            }
        }
        .padding(.horizontal, AOMSpace.x3)
        .padding(.vertical, AOMSpace.x2)
        .background(Color.black.opacity(0.55), in: Capsule())
        .environment(\.colorScheme, .dark)
    }
}

/// The other captures as one row of frames under the stage; the selected
/// one is outlined in the accent and kept in view.
private struct CaptureFilmstrip: View {
    static let height: CGFloat = 88
    static let frameWidth: CGFloat = 108
    static let frameHeight: CGFloat = 64

    let entries: [CaptureHistoryEntry]
    let selectedID: UUID?
    let onSelect: (CaptureHistoryEntry) -> Void
    let onEdit: (CaptureHistoryEntry) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: AOMSpace.x2) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        frame(entry, position: index + 1).id(entry.id)
                    }
                }
                .padding(AOMSpace.x0_5)
            }
            .scrollIndicators(.never)
            .onChange(of: selectedID) { _, id in
                guard let id else { return }
                withAnimation(AOMMotion.quick) { proxy.scrollTo(id, anchor: .center) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Captures")
    }

    private func frame(_ entry: CaptureHistoryEntry, position: Int) -> some View {
        let selected = entry.id == selectedID
        let shape = RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
        return VStack(alignment: .leading, spacing: AOMSpace.x1) {
            Image(nsImage: entry.thumbnail)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: Self.frameWidth, height: Self.frameHeight)
                .clipShape(shape)
                .overlay(shape.strokeBorder(selected ? AOMColor.accent : AOMColor.hairline, lineWidth: selected ? 2 : 0.5))
            HStack(spacing: AOMSpace.x1) {
                Text("\(position)")
                    .monospacedDigit()
                    .foregroundStyle(AOMColor.textGuide)
                    .fixedSize()
                Text(entry.displayName)
                    .foregroundStyle(selected ? AOMColor.text : AOMColor.textGuide)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .font(AOMFont.caption)
            .frame(width: Self.frameWidth, alignment: .leading)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if (NSApp.currentEvent?.clickCount ?? 1) >= 2 { onEdit(entry) } else { onSelect(entry) }
        }
        // As the Library's cards do: drag a frame into the Finder or an app.
        .onDrag { CaptureItemActions.dragProvider(entry) }
        // 7.41 (C2): thirteen frames were thirteen "Area" buttons.
        .help("\(entry.filmstripName), \(position) of \(entries.count)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.filmstripName)
        .accessibilityValue("\(position) of \(entries.count)")
        .accessibilityAddTraits(.aomSelected(selected, base: .isButton))
        .accessibilityAction { onSelect(entry) }
        .accessibilityAction(named: "Edit") { onEdit(entry) }
    }
}

/// The capture on the stage's mat. Fit shows it whole (never larger than
/// actual size, so a small capture stays sharp); a click there opens actual
/// size (100 %) centred on the clicked point, where dragging looks around and
/// a click returns to Fit. A double-click edits; in Fit the capture drags out
/// to the Finder or an app.
private struct CaptureStageCanvas<Picture: View>: View {
    let entry: CaptureHistoryEntry
    @Binding var actualSize: Bool
    @Binding var pan: CGSize
    let onEdit: () -> Void
    @ViewBuilder let picture: () -> Picture
    @State private var panStart: CGSize?

    /// The capture's size in points: its pixels at its own scale.
    private var contentSize: CGSize {
        entry.pointSize.width > 0 && entry.pointSize.height > 0
            ? entry.pointSize : CGSize(width: entry.pixelWidth, height: entry.pixelHeight)
    }

    var body: some View {
        GeometryReader { proxy in
            let mat = proxy.size
            let fit = CaptureStageGeometry.fitRect(content: contentSize, in: mat, inset: AOMSpace.x5)
            ZStack {
                if actualSize {
                    picture()
                        .frame(width: contentSize.width, height: contentSize.height)
                        .offset(CaptureStageGeometry.clamped(pan, content: contentSize, mat: mat))
                        .gesture(DragGesture()
                            .onChanged { drag in
                                let start = panStart ?? pan
                                if panStart == nil { panStart = pan }
                                pan = CaptureStageGeometry.clamped(CGSize(width: start.width + drag.translation.width,
                                                          height: start.height + drag.translation.height),
                                                   content: contentSize, mat: mat)
                            }
                            .onEnded { _ in panStart = nil })
                } else {
                    picture()
                        .frame(width: fit.width, height: fit.height)
                        .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
                        .onDrag { CaptureItemActions.dragProvider(entry) }
                }
            }
            .frame(width: mat.width, height: mat.height)
            .contentShape(Rectangle())
            // Keys move the pan by steps; it never leaves the capture's edges.
            .onChange(of: pan) { _, value in
                let inBounds = CaptureStageGeometry.clamped(value, content: contentSize, mat: mat)
                if inBounds != value { pan = inBounds }
            }
            .onTapGesture(coordinateSpace: .local) { location in
                if (NSApp.currentEvent?.clickCount ?? 1) >= 2 { onEdit(); return }
                if actualSize {
                    withAnimation(AOMMotion.standard) { actualSize = false }
                } else if let target = CaptureStageGeometry.panCentring(location, fit: fit, content: contentSize) {
                    pan = CaptureStageGeometry.clamped(target, content: contentSize, mat: mat)
                    withAnimation(AOMMotion.standard) { actualSize = true }
                }
            }
        }
        .onChange(of: actualSize) { _, on in if !on { pan = .zero } }
        .onChange(of: entry.id) { _, _ in pan = .zero }
    }
}

/// 7.36 (Codex Capture P1): the stage's keys, pure for tests.
enum CaptureStageKeys {
    enum Focus: Equatable { case captures, emptyAction }

    /// Points an arrow moves an actual-size capture; ⇧ moves four times as far.
    static let panStep: CGFloat = 64

    /// The zoom a key asks for, or nil when it isn't a zoom key: = (or +)
    /// and ⌘0 actual size, − and ⌘9 Fit, Esc back to Fit while at 100 %.
    static func zoom(for characters: String, key: KeyEquivalent, modifiers: EventModifiers, actualSize: Bool) -> Bool? {
        if key == .escape { return actualSize && modifiers.isEmpty ? false : nil }
        switch (characters, modifiers) {
        case ("=", []), ("+", []), ("+", .shift), ("=", .command), ("0", .command): return true
        case ("-", []), ("-", .command), ("9", .command): return false
        default: return nil
        }
    }

    /// How far an arrow moves the capture at 100 % (the picture moves the
    /// other way: → shows more of the right side).
    static func pan(for key: KeyEquivalent, modifiers: EventModifiers) -> CGSize? {
        guard modifiers.isEmpty || modifiers == .shift else { return nil }
        let step = modifiers == .shift ? panStep * 4 : panStep
        switch key {
        case .leftArrow: return CGSize(width: step, height: 0)
        case .rightArrow: return CGSize(width: -step, height: 0)
        case .upArrow: return CGSize(width: 0, height: step)
        case .downArrow: return CGSize(width: 0, height: -step)
        default: return nil
        }
    }

    /// Where the keyboard goes after a delete.
    static func focusAfterDelete(remaining: Int) -> Focus { remaining > 0 ? .captures : .emptyAction }
}

/// The stage's pure geometry (7.34), kept apart from the view for tests.
enum CaptureStageGeometry {
    /// Pure: the capture fitted inside the mat's inset, centred, and never
    /// scaled above actual size.
    static func fitRect(content: CGSize, in mat: CGSize, inset: CGFloat) -> CGRect {
        let available = CGSize(width: max(1, mat.width - inset * 2), height: max(1, mat.height - inset * 2))
        guard content.width > 0, content.height > 0 else {
            return CGRect(x: inset, y: inset, width: available.width, height: available.height)
        }
        let scale = min(available.width / content.width, available.height / content.height, 1)
        let size = CGSize(width: content.width * scale, height: content.height * scale)
        return CGRect(x: (mat.width - size.width) / 2, y: (mat.height - size.height) / 2, width: size.width, height: size.height)
    }

    /// Pure: how far to move an actual-size capture so the point clicked in
    /// the fitted one sits in the middle of the mat; nil outside the picture.
    static func panCentring(_ location: CGPoint, fit: CGRect, content: CGSize) -> CGSize? {
        guard fit.width > 0, fit.height > 0, fit.contains(location) else { return nil }
        let u = (location.x - fit.minX) / fit.width, v = (location.y - fit.minY) / fit.height
        return CGSize(width: content.width * (0.5 - u), height: content.height * (0.5 - v))
    }

    /// Pure: a pan that never lets the capture's edge come inside the mat.
    static func clamped(_ pan: CGSize, content: CGSize, mat: CGSize) -> CGSize {
        let maxX = max(0, (content.width - mat.width) / 2), maxY = max(0, (content.height - mat.height) / 2)
        return CGSize(width: min(max(pan.width, -maxX), maxX), height: min(max(pan.height, -maxY), maxY))
    }
}
