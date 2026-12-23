import AOMCore
import AppKit
import Combine
import SwiftUI

/// Capture tools above a chronological contact sheet. Selecting a capture
/// opens its actions; Space enters the full-resolution studio. The same
/// order drives the gallery, list, range selection and filmstrip.
struct CaptureStudioView: View {
    /// Observed through `observation`, so a hidden Capture page does not
    /// re-render every second of a recording.
    private let history = CaptureHistory.shared
    private let recordingService = ScreenRecordingService.shared
    private let textCapture = TextCaptureSettings.shared
    @StateObject private var observation = AOMPageObservation([
        CaptureHistory.shared.aomChanges, TextCaptureSettings.shared.aomChanges,
        // 9.2: whether it records, not how long. Each second of a recording
        // searched and drew the whole gallery again; the clock counts by itself.
        ScreenRecordingService.shared.$isRecording.combineLatest(ScreenRecordingService.shared.$isPaused)
            .removeDuplicates { $0 == $1 }.dropFirst().map { _ in () }.eraseToAnyPublisher(),
        // Refresh Today/Yesterday even when the library stays untouched.
        // The page gate coalesces a missed day or time-zone change while hidden.
        NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
            .merge(with: NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange))
            .map { _ in () }.eraseToAnyPublisher(),
    ])
    @Environment(\.aomPageActivity) private var pageActivity
    @Environment(\.aomReduceMotion) private var reduceMotion
    @State private var selectedFilter: CaptureFilter = .all
    /// The capture the keys act on (the anchor of a ⇧-click run).
    @State private var selectedEntryID: UUID?
    /// 7.48: the other captures chosen with ⌘- or ⇧-click.
    @State private var selection: Set<UUID> = []
    @State private var copyingSelection = false
    @State private var query = ""
    @State private var gallerySearch = CaptureGallerySearch()
    @State private var galleryWidth: CGFloat = 0
    @State private var showingSettingsSheet = false
    /// What a recording would be missing, read when the page shows, when AOM
    /// comes back from System Settings and when the settings sheet closes.
    @State private var recordingSteps: [RecordingStep] = []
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
    /// 7.48: the inspector waits until it is asked for (⌥⌘I), so the gallery
    /// has the page's width and a click never reflows it.
    @AppStorage("AOMCaptureInspector") private var showsInspector = false
    @State private var inspectorFits = false
    @State private var fileReading: (key: CaptureReadingKey, bytes: Int64?)?
    @Environment(\.layoutDirection) private var layoutDirection
    /// 7.48: the stage — the capture large on the dark mat, the filmstrip under
    /// it — is a look at one capture from the gallery (Space), not a second
    /// view of the page to switch to; Esc or Space brings the gallery back.
    @State private var studioView = false
    /// The stage's full-size pixels, tied to the capture they belong to, so a
    /// late load for an earlier selection is dropped.
    @State private var stageImage: CaptureStageImage?
    @State private var missingStageFile: CaptureReadingKey?
    /// 7.40.2: Edit › Find… (⌘F) focuses the search through this.
    @State private var findRequest = false
    /// The Self-Timer's countdown, the key Capture Settings sets too.
    @AppStorage("AOMCaptureSelfTimerInterval") private var selfTimerInterval = 2

    enum CaptureFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case screenshots = "Screenshots"
        case recordings = "Recordings"
        /// Images that can still be saved. A recording poster is not an image export.
        case unsaved = "Unsaved"
        /// Kept in history: never removed by the count or age limits.
        case kept = "Kept"

        var symbol: String {
            switch self {
            case .all: "rectangle.stack"
            case .screenshots: "photo"
            case .recordings: "video"
            case .unsaved: "tray"
            case .kept: "bookmark"
            }
        }
    }

    private var searchResults: CaptureGallerySearch.Results {
        gallerySearch.results(in: history.entries, query: query)
    }

    private var filteredEntries: [CaptureHistoryEntry] {
        searchResults.entries(in: selectedFilter)
    }

    /// Library thumbnail size: 0 small, 1 medium, 2 large (Bear, Nova).
    @AppStorage(CaptureSettings.PreferenceKey.gridDensity) private var density = 1

    private var gridMinimum: CGFloat { CaptureGalleryMetrics.columnMinimum[min(2, max(0, density))] }

    /// The selected capture, only while it is one of the captures shown.
    private var selectedEntry: CaptureHistoryEntry? {
        guard let id = selectedEntryID else { return nil }
        return filteredEntries.first { $0.id == id }
    }

    /// 7.41 (UI/UX review C1): the capture the page is about — on the stage
    /// the one it shows (the selected one, else the first shown), in the
    /// gallery the selected one. The stage, the filmstrip, the inspector and
    /// the keys all read this.
    private var currentEntry: CaptureHistoryEntry? {
        studioView && !history.entries.isEmpty ? stageEntry : selectedEntry
    }

    /// 7.48: every capture chosen, the selected one and the ⌘/⇧-clicked ones.
    private var chosenIDs: Set<UUID> {
        var ids = selection
        if let selectedEntryID { ids.insert(selectedEntryID) }
        return ids
    }

    /// The chosen captures in the gallery's order.
    private var chosenEntries: [CaptureHistoryEntry] {
        let ids = chosenIDs
        guard !ids.isEmpty else { return [] }
        return filteredEntries.filter { ids.contains($0.id) }
    }

    private var inspectorShown: Bool { showsInspector && inspectorFits && !history.entries.isEmpty }

    private var stageKey: CaptureReadingKey? {
        studioView ? stageEntry.map(CaptureReadingKey.init) : nil
    }

    private var fileKey: CaptureReadingKey? {
        guard inspectorShown, selection.isEmpty, let entry = currentEntry, entry.savedCaptureURL != nil else { return nil }
        return CaptureReadingKey(entry)
    }

    var body: some View {
        // Reconcile exactly the list we rendered. The stage doesn't need a
        // timeline; command handlers always fetch a fresh live list.
        let frame = studioView && !history.entries.isEmpty ? nil :
            gallerySearch.library(in: history.entries, query: query, scope: selectedFilter)
        let order = (frame?.entries ?? filteredEntries).map(\.id)
        return HStack(spacing: 0) {
            pageContent(frame)
#if DEBUG || AOM_INTERNAL_PREVIEWS
                .task {
                    if let id = CapturePreviewSamples.seedIfRequested(into: history) {
                        if CommandLine.arguments.contains("--aom-preview-capture-list") {
                            density = 3
                            selectedEntryID = history.entries.first(where: \.isPinned)?.id ?? id
                            if CommandLine.arguments.contains("--aom-preview-capture-studio-list") {
                                studioView = true
                            }
                        } else {
                            selectedEntryID = id
                        }
                    }
                }
#endif
            if inspectorShown {
                captureInspector
                    .frame(maxHeight: .infinity)
                    .aomPaneCard([.vertical, .trailing])
                    .frame(width: AOMSize.inspectorIdeal)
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
        .onChange(of: order) { _, ids in
            // The stage always shows a capture; the gallery may show none selected.
            let next = CaptureGallerySelection.reconcile(anchor: selectedEntryID, others: selection,
                                                          order: ids, stage: studioView)
            if next.anchor != selectedEntryID { selectedEntryID = next.anchor }
            if next.others != selection { selection = next.others }
            if studioView && ids.isEmpty { studioView = false }
        }
        .onChange(of: studioView) { _, studio in
            if studio, selectedEntry == nil { selectedEntryID = filteredEntries.first?.id }
            if !studio { stageActualSize = false }
            // The keys follow the capture to the stage and back to the gallery.
            DispatchQueue.main.async {
                if !filteredEntries.isEmpty { galleryFocused = true }
            }
        }
        .aomPageGround()
        .aomVisibleTask(id: stageKey) { await loadStage() }
        .aomVisibleTask(id: fileKey) { await readInspectorSize() }
        .aomPage("Capture")
        .aomObserving(observation)
        .aomPageFocusedSceneValue(\.pageFind, AOMPageFind { findRequest = true })
        .aomPageToolbar {
            toolbarContent
            AOMToolbarSearchItem(text: $query, prompt: "Search captures", focusRequest: $findRequest)
        }
        .aomSheet(isPresented: $showingSettingsSheet) {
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
        .aomOnPageVisibilityChange { visible in
            // 9.2: a capture looked at large goes with the page.
            if visible { readRecordingSteps() } else { stageImage = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in if pageActivity.isActive { readRecordingSteps() } }
        .onChange(of: showingSettingsSheet) { _, open in if !open { readRecordingSteps() } }
    }

    private func readRecordingSteps() {
        // A picture never depends on the runner's permissions.
        if PresetManager.isUIPreview {
            recordingSteps = CommandLine.arguments.contains("--aom-preview-recording-step") ? [.microphone] : []
            return
        }
        // 9.2: macOS works out how much could be freed on the disk before it
        // says how much there is.
        Task {
            let steps = await Task.detached(priority: .utility) { RecordingStep.missing() }.value
            if steps != recordingSteps { recordingSteps = steps }
        }
    }

    /// A hidden gallery, an inspector without a selection and a multi-item
    /// summary need neither a full bitmap nor a file-size lookup.
    private func loadStage() async {
        guard studioView, let entry = stageEntry else { stageImage = nil; missingStageFile = nil; return }
        let key = CaptureReadingKey(entry)
        missingStageFile = nil
        if key.file != nil {
            let missing = await Task.detached(priority: .userInitiated) {
                key.verifiedSize == nil
            }.value
            guard !Task.isCancelled, stageKey == key else { return }
            if missing { missingStageFile = key }
        }
        guard stageImage?.key != key else { return }
        let pixels = await entry.loadImage()
        guard !Task.isCancelled, stageKey == key else { return }
        stageImage = CaptureStageImage(key: key, image: pixels)
    }

    private func readInspectorSize() async {
        guard let key = fileKey else { fileReading = nil; return }
        let bytes = await Task.detached(priority: .utility) { key.verifiedSize }.value
        guard !Task.isCancelled, fileKey == key else { return }
        fileReading = (key, bytes)
    }

    @ViewBuilder
    private func pageContent(_ frame: CaptureGallerySearch.Library?) -> some View {
        if let frame { library(frame) } else { studio }
    }

    // MARK: - Stage (Space: one capture large)

    /// The capture on the stage: the selected one, else the first shown.
    private var stageEntry: CaptureHistoryEntry? { selectedEntry ?? filteredEntries.first }

    /// The capture fills the page on a dark mat, with Annotate and Copy beside
    /// it and the others in a strip below: arrows choose, Return annotates,
    /// Esc (at Fit) or Space goes back to the gallery.
    private var studio: some View {
        let entries = filteredEntries
        return VStack(alignment: .leading, spacing: AOMSpace.x2) {
            studioBar(entries)
            if recordingService.isRecording {
                activeRecordingBanner
            }
            if let entry = stageEntry {
                let key = CaptureReadingKey(entry)
                CaptureStage(entry: entry,
                             image: stageImage?.key == key ? stageImage?.image : nil,
                             fileMissing: missingStageFile == key,
                             onEdit: {
                                 guard pageActivity.isActive, studioView, stageEntry === entry,
                                       CaptureReadingKey(entry) == key, entry.studioMediaAvailable else { return }
                                 CapturePreviewActions.edit(entry)
                             },
                             onCopy: { copy(entry) },
                             menu: AnyView(stageMenu(entry)),
                             actualSize: $stageActualSize, pan: $stagePan)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                emptyGallery(searchResults)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if !entries.isEmpty {
                CaptureFilmstrip(entries: entries, selectedID: stageEntry?.id,
                                 onSelect: { entry in selectFrame(entry.id) },
                                 onEdit: { entry in
                                     guard pageActivity.isActive, studioView, entry.studioMediaAvailable,
                                           filteredEntries.contains(where: { $0 === entry }) else { return }
                                     CapturePreviewActions.edit(entry)
                                 })
                    .frame(height: CaptureFilmstrip.height)
            }
        }
        .padding(.horizontal, AOMSpace.pageMargin)
        .padding(.top, AOMSpace.pageTop)
        .padding(.bottom, AOMSpace.x3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // 7.46: the page takes the keys without a ring around the whole stage;
        // the selected capture shows where they go.
        .focusable()
        .focusEffectDisabled()
        .focused($galleryFocused)
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .return, .space, .delete, "c",
                           "=", "+", "-", "0", "9", .escape],
                    phases: .down) { press in
            handleKey(press, entries: entries)
        }
    }

    /// A pointer can step through the same filtered sequence as the keys.
    /// Resolve the ID again if the history changed during a click.
    private func selectFrame(_ id: UUID) {
        guard pageActivity.isActive, studioView,
              filteredEntries.contains(where: { $0.id == id }) else { return }
        selectedEntryID = id
        selection = []
        galleryFocused = true
    }

    private func studioBar(_ entries: [CaptureHistoryEntry]) -> some View {
        let destination = showsList ? "List" : "Gallery"
        return HStack(spacing: AOMSpace.x3) {
            Button { studioView = false } label: {
                Label(destination, systemImage: "chevron.backward")
            }
            .buttonStyle(AOMSoftButtonStyle())
            .help(stageActualSize ? "Back to the \(destination.lowercased()). Esc first fits the image."
                  : "Back to the \(destination.lowercased()) (Esc)")
#if DEBUG || AOM_INTERNAL_PREVIEWS
            .aomPreviewSection("capture.studio.return", [
                "destination": destination, "selected": selectedEntry != nil, "frames": entries.count
            ])
#endif
            Spacer(minLength: 0)
            if let entry = stageEntry, let index = entries.firstIndex(where: { $0.id == entry.id }) {
                HStack(spacing: AOMSpace.x2) {
                    AOMIconButton("chevron.backward", label: "Previous capture") {
                        if index > 0 { selectFrame(entries[index - 1].id) }
                    }
                    .disabled(index == 0)
                    Text("\(index + 1) of \(entries.count)")
                        .font(AOMFont.metric)
                        .fixedSize()
                    AOMIconButton("chevron.forward", label: "Next capture") {
                        if index + 1 < entries.count { selectFrame(entries[index + 1].id) }
                    }
                    .disabled(index + 1 == entries.count)
                }
                Spacer(minLength: 0)
                AOMSegmented("Zoom", selection: $stageActualSize) {
                    Text("Fit").tag(false)
                    Text("100%").tag(true)
                }
                .labelsHidden()
                .fixedSize()
                .help("Fit (−) the capture, or show it at actual size (=)")
            }
        }
        .frame(minHeight: AOMSize.rowStandard)
    }

    private func reveal(_ entry: CaptureHistoryEntry, expected url: URL) {
        guard entry.currentCaptureURL == url else {
            toast.show("The capture file is missing or could not be verified.", tone: .warning)
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @ViewBuilder
    private func stageMenu(_ entry: CaptureHistoryEntry) -> some View {
        Button("Open in Window") { QuickAccessExpandedPreview.shared.open(entry: entry) }
        if let url = entry.savedCaptureURL {
            Button("Show in Finder") { reveal(entry, expected: url) }
        }
        Button("Pin to Screen") {
            PinnedScreenshotController.shared.pin(entry: entry, url: entry.currentCaptureURL)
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
            if !studioView, !selection.isEmpty {
                let chosen = chosenEntries
                let recordings = chosen.lazy.filter { $0.kind == .videoRecording }.count
                AOMInspectorSection("Selection", showsDivider: false) {
                    AOMInspectorRow("Captures", text: chosen.count.formatted())
                    AOMInspectorRow("Images", text: (chosen.count - recordings).formatted())
                    AOMInspectorRow("Recordings", text: recordings.formatted())
                    AOMInspectorRow("Kept", text: chosen.lazy.filter(\.isPinned).count.formatted())
                }
            } else if let entry = currentEntry {
                AOMInspectorSection(entry.displayName, showsDivider: false) {
                    AOMInspectorRow("Kind", text: entry.kind.displayName)
                    AOMInspectorRow("Pixels", text: "\(Int(entry.pixelSize.width)) × \(Int(entry.pixelSize.height))")
                    AOMInspectorRow("Points", text: "\(Int(entry.pointSize.width)) × \(Int(entry.pointSize.height)) @\(Double(entry.scale).formatted(.number.precision(.fractionLength(0...1))))x")
                    AOMInspectorRow("Captured", text: entry.capturedAt.formatted(date: .abbreviated, time: .shortened))
                    AOMInspectorRow("Kept", text: entry.isPinned ? "Yes — past the history limits" : "No")
                }
                AOMInspectorSection("File") {
                    if let url = entry.savedCaptureURL {
                        AOMInspectorRow("Name") { Text(url.lastPathComponent).textSelection(.enabled) }
                        AOMInspectorRow("Format", text: url.pathExtension.uppercased())
                        AOMInspectorRow("Size") {
                            if let fileReading, fileReading.key == CaptureReadingKey(entry) {
                                Text(fileReading.bytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "Unavailable")
                            } else {
                                ProgressView().controlSize(.mini).accessibilityLabel("Reading file size")
                            }
                        }
                        AOMInspectorRow("Where") {
                            Text((url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                                .textSelection(.enabled)
                                .lineLimit(3)
                        }
                    } else {
                        if entry.fileURL != nil {
                            Text("The saved file is missing or can't be verified.")
                                .aomText(AOMFont.callout, AOMColor.textGuide)
                            CaptureReviewFolderButton(entry: entry)
                        } else {
                            Text("Not saved to a file.")
                                .aomText(AOMFont.callout, AOMColor.textGuide)
                        }
                        if !studioView { saveHistoryImage(entry) }
                    }
                }
                AOMInspectorSection("Actions") {
                    HStack(spacing: AOMSpace.x2) {
                        Button(entry.kind == .videoRecording ? "Edit Recording" : "Annotate") {
                            guard pageActivity.isActive, selection.isEmpty, currentEntry === entry,
                                  entry.studioMediaAvailable else { return }
                            CapturePreviewActions.edit(entry)
                        }
                        .disabled(!selection.isEmpty || !entry.studioMediaAvailable)
                        .help("Open it in the editor (Return)")
                        if !studioView {
                            Button("Quick Look") {
                                guard pageActivity.isActive, selection.isEmpty, currentEntry === entry else { return }
                                view(entry)
                            }
                            .disabled(!selection.isEmpty)
                            .help("Show it large on this page (Space)")
                        }
                    }
                    HStack(spacing: AOMSpace.x2) {
                        Button("Copy") {
                            guard pageActivity.isActive, selection.isEmpty, currentEntry === entry else { return }
                            copy(entry)
                        }
                        .disabled(!selection.isEmpty || !entry.studioMediaAvailable)
                        .help("Copy it (⌘C)")
                        if let url = entry.savedCaptureURL {
                            Button("Show in Finder") { reveal(entry, expected: url) }
                        }
                    }
                }
            } else {
                AOMInspectorSection("Capture", showsDivider: false) {
                    Text("Select a capture to see its size, file and where it is saved.")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: - Library (7.48: the capture bar over the gallery)

    /// Follow keyboard navigation in both gallery layouts. Mere focus (Tab
    /// or Esc) must not arm Return, Copy or Delete on an unselected capture.
    private func library(_ frame: CaptureGallerySearch.Library) -> some View {
        let focus = galleryFocused ? frame.focus(selectedEntryID) : nil
        let chosen = chosenIDs
        return ScrollViewReader { proxy in
            libraryPage(frame, focus: focus, chosen: chosen)
                .onChange(of: density, initial: true) { _, _ in
                    // A pointer can return from the filmstrip or change layout
                    // without a keyboard focus event. Reveal only a real choice.
                    if let id = selectedEntryID, frame.entries.contains(where: { $0.id == id }) {
                        proxy.scrollTo(id)
                    }
                }
                .onChange(of: focus, initial: true) { _, target in
                    guard let target, AOMFocusVisibility.shared.keyboardDriven else { return }
                    // No anchor: scroll only as far as needed to reveal the item.
                    proxy.scrollTo(target.id)
                }
        }
    }

    /// The capture bar and the gallery's filters stay put while the captures
    /// scroll under them (CleanShot's history, Photos' toolbar).
    private func libraryPage(_ frame: CaptureGallerySearch.Library, focus: CaptureLibraryFocus?,
                             chosen: Set<UUID>) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: AOMSpace.x4) {
                pageHeader
                if recordingService.isRecording {
                    activeRecordingBanner
                }
                captureTiles
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Capture tools")
                    .aomCoachAnchor("capture.tools")
                    .modifier(CaptureScreenAccessNotice())
                if !history.entries.isEmpty {
                    filterBar(frame)
                }
            }
            .padding(.horizontal, AOMSpace.pageMargin)
            .padding(.top, AOMSpace.pageTop)
            .padding(.bottom, AOMSpace.x1)
            ScrollView {
                VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                    if history.unavailableCount > 0, history.indexError != nil {
                        AOMNotice(.warning, "Capture history couldn’t be updated",
                                  detail: "Some captures are unavailable. Save new images separately and reopen AOM to check again.")
                    } else if history.unavailableCount > 0 {
                        AOMNotice(.warning, history.unavailableCount == 1 ? "1 capture unavailable"
                                  : "\(history.unavailableCount) captures unavailable",
                                  detail: "AOM kept the history records and will check again when you reopen it.")
                    }
                    gallerySection(frame, focus: focus, chosen: chosen)
                    // The ruler's settings come after the captures they sit beside.
                    ScreenRulerSection()
                }
                .padding(.horizontal, AOMSpace.pageMargin)
                // Room for the selection ring above the first row.
                .padding(.top, CaptureGalleryMetrics.gap)
                .padding(.bottom, AOMSpace.pageMargin)
            }
            .scrollIndicators(.automatic)
            .aomScrollEdge()
            if let snapshot = frame.selection(chosen) {
                selectionStrip(snapshot)
                    .padding(.horizontal, AOMSpace.x4)
                    .padding(.vertical, AOMSpace.x3)
                    .aomCardBackground()
                    .padding(.horizontal, AOMSpace.pageMargin)
                    .padding(.bottom, AOMSpace.x3)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// What the page holds, the timer and the rarer tools.
    private var pageHeader: some View {
        let count = history.entries.count
        let unsaved = searchResults.count(.unsaved)
        return AOMPageHeader("Capture", subtitle: count == 0 ? "Pictures, text and recordings of the screen"
                             : ["\(count.formatted()) capture\(count == 1 ? "" : "s")", unsaved > 0 ? "\(unsaved.formatted()) not saved" : nil].compactMap { $0 }.joined(separator: ", ")) {
            selfTimerMenu
            moreMenu
        }
    }

    // MARK: - Toolbar (the page's views and settings; the modes are in the bar)

    private func keys(_ action: CaptureShortcutAction) -> String {
        CaptureShortcuts.shared.shortcut(for: action).map { "  \($0.displayString)" } ?? ""
    }

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .automatic) {
            if !history.entries.isEmpty {
                Button {
                    withAnimation(reduceMotion ? nil : AOMMotion.panelCurve) { showsInspector.toggle() }
                } label: {
                    Label(showsInspector ? "Hide Inspector" : "Show Inspector", systemImage: "sidebar.trailing")
                }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(!inspectorFits)
                .help(!inspectorFits ? "Widen the window to show the inspector"
                      : showsInspector ? "Hide the selected capture's details (⌥⌘I)"
                                       : "Show the selected capture's size, file and actions (⌥⌘I)")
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
                    if !studioView {
                        Button("Select All") { selectAll() }
                            .disabled(filteredEntries.isEmpty)
                    }
                    Button(history.unavailableCount > 0 ? "Clear Available Captures…" : "Clear History…", role: .destructive) {
                        pendingRemoval = CaptureRemovalReview(all: history.entries, unavailableCount: history.unavailableCount)
                    }
                    Divider()
                }
                Button("Capture Settings…") { showingSettingsSheet = true }
            } label: {
                Label("Capture Options", systemImage: "slider.horizontal.3")
            }
            .help("Open an image, desktop icons, history and settings")
        }
    }

    private func shortcut(_ action: CaptureShortcutAction) -> String? {
        CaptureShortcuts.shared.shortcut(for: action)?.displayString
    }

    // MARK: - Capture bar

    /// One capture tool in the bar or under More.
    private struct Tool: Identifiable {
        let id: String
        let title: String
        let symbol: String
        var shortcut: String?
        var help: String?
        var disabled = false
        /// What is missing before it can start (9.0-t).
        var step: RecordingStep?
        let action: () -> Void

        /// One word under the icon where six tiles share a narrow row.
        var short: String {
            switch id {
            case "area": "Area"
            case "fullScreen": "Full"
            case "scrolling": "Scroll"
            case "text": "Text"
            case "record": "Record"
            default: title
            }
        }
    }

    /// Every capture mode, in CleanShot's order, then Measure.
    private var tools: [Tool] {
        let text = textCapture.additiveClipboard
            ? "Text\(shortcut(.ocr).map { " (\($0))" } ?? ""): adds to the text already on the clipboard"
            : nil
        return [
            Tool(id: "allInOne", title: "All-In-One", symbol: "rectangle.dashed.badge.record", shortcut: shortcut(.allInOne)) {
                CaptureCoordinator.shared.captureAllInOne()
            },
            Tool(id: "area", title: "Capture Area", symbol: "viewfinder", shortcut: shortcut(.captureArea)) {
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
            Tool(id: "text", title: textCapture.additiveClipboard ? "Append Text" : "Text", symbol: textCapture.additiveClipboard ? "text.append" : "text.viewfinder",
                 shortcut: shortcut(.ocr), help: text) {
                CaptureCoordinator.shared.captureText()
            },
            Tool(id: "record", title: recordingService.isRecording ? "Recording" : "Record Screen", symbol: "record.circle",
                 shortcut: shortcut(.recordScreen), help: recordingSteps.first?.detail, disabled: recordingService.isRecording,
                 step: recordingSteps.first) {
                if let pane = recordingSteps.first?.privacyPane.flatMap(URL.init(string:)) { NSWorkspace.shared.open(pane) }
                else if recordingSteps.isEmpty { recordingService.promptAndStartRecording() }
                else { showingSettingsSheet = true }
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

    /// The modes with a tile of their own, in order; the rest are under More.
    static let tileIDs = ["area", "window", "fullScreen", "scrolling", "text", "record"]

    /// Every way to capture as a tile that names itself and its keys: beside
    /// its icon where six fit a row, under it in a narrow window.
    private var captureTiles: some View {
        let shown = Self.tileIDs.compactMap { id in tools.first { $0.id == id } }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: AOMSpace.x3) { ForEach(shown) { tile($0, stacked: false) } }
            HStack(spacing: AOMSpace.x2) { ForEach(shown) { tile($0, stacked: true) } }
        }
        .fixedSize(horizontal: false, vertical: true)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("capture.tiles", ["count": shown.count, "step": recordingSteps.first?.title ?? ""])
#endif
    }

    private func tile(_ tool: Tool, stacked: Bool) -> some View {
        let layout = stacked ? AnyLayout(VStackLayout(spacing: AOMSpace.x2)) : AnyLayout(HStackLayout(spacing: AOMSpace.x2 + AOMSpace.x0_5))
        return Button(action: tool.action) {
            layout {
                // Record's red is the light a camera shows, the only colour here.
                AOMTitleMark(tool.symbol, color: tool.id == "record" ? AOMTone.recording.color : AOMColor.text)
                    .frame(width: AOMIcon.launcherTile, height: AOMIcon.launcherTile)
                VStack(alignment: stacked ? .center : .leading, spacing: 0) {
                    Text(stacked ? tool.short : tool.title).aomText(AOMFont.headline.weight(.semibold), AOMColor.text)
                    if let step = tool.step {
                        Label(step.title, systemImage: "exclamationmark.triangle.fill").labelStyle(.titleAndIcon)
                            .aomText(stacked ? AOMFont.badge : AOMFont.callout, AOMColor.warningText)
                    } else if !stacked {
                        Text(tool.shortcut ?? "Click to start").aomText(AOMFont.callout, AOMColor.textGuide)
                    }
                }
                .lineLimit(1)
                .fixedSize()
                if !stacked { Spacer(minLength: 0) }
            }
            .padding(.horizontal, stacked ? AOMSpace.x2 : AOMSpace.x3)
            .padding(.vertical, AOMSpace.x3)
            .frame(minWidth: stacked ? 88 : 142, maxWidth: .infinity)
        }
        .buttonStyle(AOMCardButtonStyle(radius: AOMRadius.card))
        .disabled(tool.disabled)
        .help(tool.help ?? (tool.shortcut.map { "\(tool.title) (\($0))" } ?? tool.title))
        .accessibilityLabel(tool.title)
        .accessibilityValue(tool.step?.title ?? "")
    }

    /// 7.48: the Self-Timer and how long it counts (Capture Settings'
    /// interval). 9.0: one menu; a click used to start it and only a long
    /// press showed the lengths.
    private var selfTimerMenu: some View {
        Menu {
            Button("Capture an Area in \(selfTimerInterval) Seconds") { CaptureCoordinator.shared.captureWithSelfTimer() }
            Divider()
            AOMPicker("Count Down", selection: $selfTimerInterval, SelfTimerInterval.choices, id: \.self) { Text("\($0) Seconds").tag($0) }
            .pickerStyle(.inline)
        } label: {
            Label("\(selfTimerInterval) s Timer", systemImage: "timer").monospacedDigit()
        }
        .menuStyle(.aomSoft)
        .fixedSize()
        .help("Self-Timer: capture an area after \(selfTimerInterval) seconds")
        .accessibilityLabel("Self-Timer")
        .accessibilityValue("\(selfTimerInterval) seconds")
    }

    private var moreMenu: some View {
        Menu {
            ForEach(tools.filter { !Self.tileIDs.contains($0.id) }) { tool in
                Button { tool.action() } label: { Label(tool.title + (tool.shortcut.map { "  \($0)" } ?? ""), systemImage: tool.symbol) }
            }
            Divider()
            Button("Previous Area\(keys(.capturePreviousArea))") { CaptureCoordinator.shared.capturePreviousArea() }
            Button { AnnotationEditorController.shared.chooseImageOrProject() } label: { Label("Open and Annotate…", systemImage: "pencil.and.outline") }
            Toggle("Add Copied Text to Clipboard", isOn: Binding(get: { textCapture.additiveClipboard },
                                                                 set: { textCapture.additiveClipboard = $0 }))
        } label: {
            Text("More")
        }
        .menuStyle(.aomSoft)
        .fixedSize()
        .accessibilityLabel("More capture tools")
        .help("All-In-One, QR Code, Measure Screen and more")
    }

    /// One click per size or List, even at the minimum. Abbreviate the
    /// sizes before the scopes; choosing a layout never changes the query.
    private func filterBar(_ frame: CaptureGallerySearch.Library) -> some View {
        let items = CaptureFilter.allCases.map { filter in
            AOMScopeItem(id: filter, title: filter.rawValue, symbol: filter.symbol, count: frame.results.count(filter))
        }
        let preview = CaptureLibraryPreview(in: frame.entries, anchor: selectedEntryID, others: selection,
                                            allowFirst: true)
        return HStack(spacing: AOMSpace.x3) {
            AOMScopeBar(items: items, selection: $selectedFilter, accessibilityLabel: "Show")
                .layoutPriority(1)
            previewButton(preview)
            ViewThatFits(in: .horizontal) {
                layoutPicker(compact: false)
                layoutPicker(compact: true)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(minHeight: AOMSize.rowSingle)
    }

    private func previewButton(_ preview: CaptureLibraryPreview?) -> some View {
        let explicit = preview?.anchor != nil
        let hint = preview == nil && selection.isEmpty ? "No capture to preview" : selection.isEmpty
            ? (explicit ? "Preview the selected capture in Studio (Space)" : "Preview the first capture in Studio")
            : "Select just one capture to preview"
        return Button {
            guard pageActivity.isActive, !studioView,
                  let current = preview?.resolve(in: filteredEntries, anchor: selectedEntryID, others: selection) else { return }
            view(current)
        } label: {
            HStack(spacing: AOMSpace.x1) {
                Label(preview != nil && !explicit ? "Preview First" : "Preview", systemImage: "eye")
                if explicit { AOMKeycap(text: "Space").accessibilityHidden(true) }
            }
        }
        .buttonStyle(AOMSoftButtonStyle())
        .fixedSize()
        .disabled(preview == nil)
        .help(hint)
        .accessibilityLabel("Preview in Studio")
        .accessibilityHint(hint)
    }

    private func layoutPicker(compact: Bool) -> some View {
        AOMSegmented("Capture layout", selection: $density) {
            Text(compact ? "S" : "Small").accessibilityLabel("Small thumbnails").tag(0)
            Text(compact ? "M" : "Medium").accessibilityLabel("Medium thumbnails").tag(1)
            Text(compact ? "L" : "Large").accessibilityLabel("Large thumbnails").tag(2)
            Text("List").tag(3)
        }
        .labelsHidden()
        .controlSize(.regular)
        .fixedSize()
        .help("Small, medium or large thumbnails, or a list")
    }

    /// The gallery and list share a stationary action strip. A narrow window
    /// wraps actions, not the scope row. Mere keyboard focus shows no strip.
    private func selectionStrip(_ snapshot: CaptureSelectionSnapshot) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: AOMSpace.x3) {
                selectionSummary(snapshot)
                Spacer(minLength: AOMSpace.x2)
                HStack(spacing: AOMSpace.x2) { selectionButtons(snapshot) }.fixedSize()
            }
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                selectionSummary(snapshot)
                AOMFlowLayout(spacing: AOMSpace.x2, lineSpacing: AOMSpace.x2) {
                    selectionButtons(snapshot)
                }
            }
        }
        .controlSize(.regular)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Selected captures")
        .accessibilityIdentifier("CaptureSelectionStrip")
    }

    private func selectionSummary(_ snapshot: CaptureSelectionSnapshot) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
            Text(snapshot.title)
                .font(AOMFont.headline)
                .lineLimit(1).truncationMode(.middle)
            Text(snapshot.detail)
                .aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide)
                .lineLimit(1).truncationMode(.middle)
        }
        .help(snapshot.title + "\n" + snapshot.detail)
    }

    private func liveSelection(_ snapshot: CaptureSelectionSnapshot) -> [CaptureHistoryEntry]? {
        guard pageActivity.isActive, !studioView else { return nil }
        let current = chosenEntries
        guard chosenIDs.count == current.count, snapshot.matches(current) else {
            toast.show("Selection changed. Choose the capture again.", tone: .neutral)
            return nil
        }
        return current
    }

    /// 7.66 (redesign P0): the bar's verbs in reading order, Copy last and
    /// filled; Preview, Keep and Deselect wait in the menu (and on Space,
    /// the context menu and Esc).
    @ViewBuilder
    private func selectionButtons(_ snapshot: CaptureSelectionSnapshot) -> some View {
        AOMIconMenu(label: "More Actions", help: "Preview, keep in history, or deselect (Esc)") {
            if snapshot.single != nil {
                Button("Preview") {
                    if let entry = liveSelection(snapshot)?.first { view(entry) }
                }
            }
            // Keeping is one-way here: a second click cannot evict an older image.
            Button(snapshot.allKept ? "Kept" : "Keep in History") {
                if let current = liveSelection(snapshot) { keep(current) }
            }
            .disabled(snapshot.allKept)
            Divider()
            Button("Deselect All") {
                if liveSelection(snapshot) != nil { clearSelection(); galleryFocused = true }
            }
        }
        Button(role: .destructive) {
            guard let current = liveSelection(snapshot) else { return }
            if current.count == 1, let entry = current.first { requestRemoval(entry) }
            else { pendingRemoval = CaptureRemovalReview(selection: current) }
        } label: {
            Label("Remove…", systemImage: "trash").labelStyle(.iconOnly)
        }
        .help("Review removal from history (⌫)")
        if let item = snapshot.single {
            Button(item.recording ? "Edit Recording" : "Annotate") {
                guard let entry = liveSelection(snapshot)?.first else { return }
                guard !item.recording || entry.playableVideoURL != nil else {
                    toast.show("The recording file is unavailable.", tone: .warning)
                    return
                }
                CapturePreviewActions.edit(entry)
            }
            .disabled(snapshot.missingRecording)
            if item.canSaveImage {
                Button("Save As…") {
                    if let entry = liveSelection(snapshot)?.first { CapturePreviewActions.saveAs(entry) }
                }
                .help("Choose where to save the image")
#if DEBUG || AOM_INTERNAL_PREVIEWS
                .onGeometryChange(for: Bool.self, of: { $0.size.width > 0 && $0.size.height > 0 }) { laidOut in
                    guard CapturePreviewSamples.isRequested, CommandLine.arguments.contains("--aom-preview-capture-selection") else { return }
                    AOMPreviewLayoutReport.note("Capture", ["singleUnsavedSelection": laidOut])
                }
#endif
            } else if let file = item.file {
                Button("Show in Finder") {
                    guard let entry = liveSelection(snapshot)?.first else { return }
                    reveal(entry, expected: file)
                }
                .help(file.path)
            }
        }
        Button(copyingSelection ? "Copying…" : "Copy") {
            if let current = liveSelection(snapshot) { copy(current) }
        }
        .aomPrimaryButton()
        .disabled(copyingSelection || snapshot.missingRecording)
        .help("Copy the selection (⌘C)")
    }

    // MARK: - Active Recording Banner

    /// A long-running capture adds a strip above the bar (d.2): the recording
    /// colour on the glyph only, the controls beside it: the elapsed time and
    /// the controls.
    private var activeRecordingBanner: some View {
        HStack(spacing: AOMSpace.x3) {
            Image(systemName: "record.circle")
                .font(AOMFont.section)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(recordingService.isPaused ? AOMColor.paused : AOMColor.recording)
                .accessibilityHidden(true)
            Text(recordingService.isPaused ? "Paused" : "Recording")
                .aomText(AOMFont.headline, AOMColor.text)
            CaptureRecordingClock()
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
            .aomPrimaryButton()
            .tint(AOMColor.recording)
            // 7.66: Stop stays whole in the narrowest window.
            .fixedSize()
            .layoutPriority(1)
        }
        .aomCard()
    }

    // MARK: - Gallery Section

    private var showsList: Bool { density == 3 }

    private var columnCount: Int {
        guard !studioView || history.entries.isEmpty else { return 1 }
        guard galleryWidth > 0, !showsList else { return 1 }
        return max(1, Int((galleryWidth + CaptureGalleryMetrics.gap) / (gridMinimum + CaptureGalleryMetrics.gap)))
    }

    /// Each period is a selection boundary within the current filtered view,
    /// not a command to copy, keep or remove everything from that day.
    private func periodHeading(_ group: CaptureLibraryTimeline.Group, library: CaptureGallerySearch.Library,
                               chosen: Set<UUID>) -> some View {
        let total = group.range.count
        let selected = chosen.isEmpty ? 0 : library.entries[group.range].reduce(0) {
            $0 + (chosen.contains($1.id) ? 1 : 0)
        }
        let all = selected == total
        let status = selected == 0 ? total.formatted() : "\(selected.formatted()) of \(total.formatted()) selected"
        return HStack(spacing: AOMSpace.x2) {
            HStack(spacing: AOMSpace.x2) {
                Text(group.period.rawValue).aomText(AOMFont.section, AOMColor.text)
                Text(status).aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if total > 1 {
                let action = all ? "Deselect" : "Select"
                let hint = "\(action) \(total) captures, \(group.period.rawValue)"
                Button {
                    guard pageActivity.isActive, !studioView, chosenIDs == chosen else { return }
                    let live = gallerySearch.library(in: history.entries, query: query, scope: selectedFilter)
                    guard let next = library.toggleGroup(group, live: live, anchor: selectedEntryID, chosen: chosen) else {
                        toast.show("Captures changed. Select the group again.", tone: .neutral)
                        return
                    }
                    selectedEntryID = next.anchor
                    selection = next.others
                    galleryFocused = true
                } label: {
                    Text("\(action) \(total.formatted())")
                        .aomText(AOMFont.callout.weight(.medium).monospacedDigit(), AOMColor.textGuide)
                        .frame(minHeight: AOMIcon.hitArea)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .aomCalmHover(radius: AOMRadius.control)
                .accessibilityLabel(hint)
                .help(hint + ". Keep selections in other groups.")
            }
        }
        .padding(.top, group.range.lowerBound == 0 ? 0 : AOMSpace.x2)
    }

    @ViewBuilder
    private func gallerySection(_ library: CaptureGallerySearch.Library, focus: CaptureLibraryFocus?,
                                chosen: Set<UUID>) -> some View {
        let entries = library.entries
        if entries.isEmpty {
            emptyGallery(library.results)
        } else {
            let timeline = library.timeline
            Group {
                if showsList {
                    LazyVStack(spacing: 0) {
                        ForEach(timeline.groups) { group in
                            Section {
                                ForEach(entries[group.range]) { entry in
                                    VStack(spacing: 0) {
                                        card(entry, chosen: chosen, asRow: true)
                                            .aomFocusRing(focus == .placeholder(entry.id), radius: AOMRadius.well)
                                        if entry.id != entries[group.range.upperBound - 1].id {
                                            AOMRowDivider(inset: AOMSpace.rowInset + CaptureGalleryMetrics.listWidth + AOMSpace.x3)
                                        }
                                    }
                                    .id(entry.id)
                                }
                            } header: {
                                periodHeading(group, library: library, chosen: chosen).padding(.vertical, AOMSpace.x1)
                            }
                        }
                    }
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: gridMinimum,
                                                           maximum: gridMinimum * CaptureGalleryMetrics.columnStretch),
                                                 spacing: CaptureGalleryMetrics.gap)],
                              spacing: CaptureGalleryMetrics.gap) {
                        ForEach(timeline.groups) { group in
                            Section {
                                ForEach(entries[group.range]) { entry in
                                    card(entry, chosen: chosen)
                                        .aomFocusRing(focus == .placeholder(entry.id), radius: AOMRadius.card)
                                        .id(entry.id)
                                }
                            } header: {
                                periodHeading(group, library: library, chosen: chosen)
                            }
                        }
                    }
                }
            }
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width in
                galleryWidth = width
            }
            // 7.46: no ring around the grid; the selected object shows the selection.
            .focusable()
            .focusEffectDisabled()
            .focused($galleryFocused)
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .return, .space, .delete, "c", "a", .escape],
                        phases: .down) { press in
                handleKey(press, entries: entries, timeline: timeline)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Captures")
        }
    }

    @ViewBuilder
    private func emptyGallery(_ results: CaptureGallerySearch.Results) -> some View {
        if let action = results.showAllAction(from: selectedFilter) {
            AOMEmptyState("No Matches in \(selectedFilter.rawValue)", systemImage: "magnifyingglass",
                          message: selectedFilter == .kept
                            ? "Saving a file doesn’t mark it as kept. Use Keep in History to add a match here."
                            : selectedFilter == .unsaved ? "Other captures match, but none is an unsaved image."
                            : "Other captures match “\(results.query)”.") {
                Button(action) {
                    // Widen only the scope, never the user's selection. In particular,
                    // no previously hidden capture should become a Delete target.
                    clearSelection()
                    selectedFilter = .all
                    DispatchQueue.main.async { galleryFocused = true }
                }
                .focusable()
                .focusEffectDisabled()
                .focused($emptyActionFocused)
                .aomFocusRing(emptyActionFocused, radius: AOMRadius.control)
            }
            .frame(minHeight: CaptureGalleryMetrics.emptyMinHeight)
        } else if !results.query.isEmpty {
            VStack(spacing: AOMSpace.x2) {
                ContentUnavailableView.search(text: results.query)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Clear Search") { query = "" }
                    .focusable()
                    .focusEffectDisabled()
                    .focused($emptyActionFocused)
                    .aomFocusRing(emptyActionFocused, radius: AOMRadius.control)
            }
            .frame(maxWidth: .infinity, minHeight: CaptureGalleryMetrics.emptyMinHeight)
        } else if history.entries.isEmpty || selectedFilter == .all {
            // Capture Area already leads the toolbar; the first-run entry
            // here opens an existing image without repeating that command.
            AOMEmptyState("Your captures appear here", systemImage: "camera.viewfinder",
                          message: emptyInvitation) {
                Button("Open an Image…") { AnnotationEditorController.shared.chooseImageOrProject() }
                    .help("Annotate an image you already have")
                    .buttonStyle(AOMSoftButtonStyle())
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
                            : selectedFilter == .unsaved ? "Images without a saved file appear here, even when kept."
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

    /// What the empty gallery says: the shortcut first, when there is one.
    private var emptyInvitation: String {
        let lead = shortcut(.captureArea).map { "Press \($0) in any app, or use the bar above." } ?? "Use the bar above in any app."
        return "\(lead) Every capture lands here, ready to copy, annotate, pin or drag."
    }

    /// Both representations expose the same commands and permission gates.
    private func card(_ entry: CaptureHistoryEntry, chosen: Set<UUID>, asRow: Bool = false) -> some View {
        let key = CaptureReadingKey(entry)
        let kept = entry.isPinned
        // A menu can outlive an edit, an eviction or a query change. Resolve
        // this card, never "the selected one", against the live filtered list.
        let liveList: () -> [CaptureHistoryEntry]? = {
            guard pageActivity.isActive, !studioView, CaptureReadingKey(entry) == key else { return nil }
            let entries = filteredEntries
            return entries.contains(where: { $0 === entry }) ? entries : nil
        }
        let current = { liveList() != nil }
        return CaptureCard(
            entry: entry,
            asRow: asRow,
            isSelected: chosen.contains(entry.id),
            isFocused: galleryFocused,
            showsCheck: chosen.count > 1 && chosen.contains(entry.id),
            onSelect: { modifiers in
                if let live = liveList() { select(entry, modifiers: modifiers, in: live) }
            },
            onDrag: { current() ? CaptureItemActions.dragProvider(entry) : NSItemProvider() },
            onEdit: { if current(), entry.studioMediaAvailable { CapturePreviewActions.edit(entry) } },
            onView: { if current() { view(entry) } },
            onPreview: { if current() { QuickAccessExpandedPreview.shared.open(entry: entry) } },
            onCopy: { if current(), entry.studioMediaAvailable { copy(entry) } },
            onSave: { if current() { save(entry) } },
            onShowInFinder: entry.savedCaptureURL.map { url in { if current() { reveal(entry, expected: url) } } },
            onPin: {
                guard current() else { return }
                PinnedScreenshotController.shared.pin(entry: entry, url: entry.currentCaptureURL)
                toast.show("Pinned to the screen")
            },
            onToggleKeep: {
                guard current(), kept == entry.isPinned else { return }
                history.togglePin(entry)
                toast.show(kept ? "No longer kept in history" : "Kept in history")
            },
            onRestoreOverlay: { if current() { CaptureCoordinator.shared.restoreToQuickAccess(entry) } },
            onDelete: { if current() { requestRemoval(entry) } }
        )
    }

    // MARK: - Selection (7.48)

    private func select(_ entry: CaptureHistoryEntry, modifiers: NSEvent.ModifierFlags, in live: [CaptureHistoryEntry]) {
        let next = CaptureGallerySelection.click(entry.id, command: modifiers.contains(.command),
                                                 shift: modifiers.contains(.shift),
                                                 anchor: selectedEntryID, others: selection,
                                                 order: live.map(\.id))
        selectedEntryID = next.anchor
        selection = next.others
        galleryFocused = true
    }

    private func selectAll() {
        let ids = filteredEntries.map(\.id)
        guard let first = selectedEntryID.flatMap({ ids.contains($0) ? $0 : nil }) ?? ids.first else { return }
        selectedEntryID = first
        selection = Set(ids).subtracting([first])
        galleryFocused = true
    }

    private func clearSelection() {
        selectedEntryID = nil
        selection = []
    }

    /// Space: the capture large on the stage.
    private func view(_ entry: CaptureHistoryEntry) {
        selectedEntryID = entry.id
        selection = []
        studioView = true
    }

    // MARK: - Actions

    private func copy(_ entry: CaptureHistoryEntry) {
        // The hovered card need not be selected. Validate the original
        // selection and that exact visible card, not merely its reusable ID.
        let anchor = selectedEntryID
        let ids = chosenIDs
        let stage = studioView
        CapturePreviewActions.copyReporting(entry, isCurrent: {
            guard pageActivity.isActive, studioView == stage, selectedEntryID == anchor, chosenIDs == ids else {
                return false
            }
            if stage { return stageEntry === entry }
            return filteredEntries.contains { $0 === entry }
        }) { failure in
            if let failure {
                toast.show("Couldn't copy “\(entry.displayName)”. \(failure)", tone: .danger)
            } else {
                toast.show("Copied “\(entry.displayName)”")
            }
        }
    }

    /// Several captures at once: saved files as files, the rest as images.
    private func copy(_ entries: [CaptureHistoryEntry]) {
        guard entries.count > 1 else {
            if let entry = entries.first { copy(entry) }
            return
        }
        guard !copyingSelection else { return }
        copyingSelection = true
        let request = CaptureGalleryClipboard(entries)
        let change = NSPasteboard.general.changeCount
        Task { @MainActor in
            defer { copyingSelection = false }
            do {
                let items = try await request.prepare()
                // Don't overwrite something copied while these were loading,
                // or send an earlier edit after the selection has changed.
                guard !Task.isCancelled, pageActivity.isActive, !studioView else { return }
                guard request.matches(chosenEntries), NSPasteboard.general.changeCount == change else {
                    toast.show("Selection or clipboard changed. Nothing copied.", tone: .neutral)
                    return
                }
                NSPasteboard.general.clearContents()
                guard NSPasteboard.general.writeObjects(items) else {
                    throw CaptureError.captureFailed("Couldn't copy the captures.")
                }
                toast.show("Copied \(entries.count) captures")
            } catch {
                toast.show(error.localizedDescription, tone: .danger)
            }
        }
    }

    /// Hover's Save: to the export location (or the panel, as Capture
    /// Settings asks); the card then reads as saved.
    private func save(_ entry: CaptureHistoryEntry) {
        CapturePreviewActions.save(entry)
    }

    private func keep(_ entries: [CaptureHistoryEntry]) {
        history.keepInHistory(Set(entries.map(\.id)))
        toast.show(entries.count == 1 ? "Kept in history" : "Kept \(entries.count) captures in history")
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
        if let ids = review.selectionIDs {
            let chosen = Set(ids)
            guard chosen == Set(chosenEntries.map(\.id)) else {
                toast.show("Selection changed. Nothing was removed.", tone: .neutral)
                return
            }
            let entries = filteredEntries
            // The keyboard lands on the capture after the run, else before it.
            var after: CaptureHistoryEntry?
            if let last = entries.lastIndex(where: { chosen.contains($0.id) }) {
                after = entries[(last + 1)...].first(where: { !chosen.contains($0.id) })
            }
            if after == nil { after = entries.last(where: { !chosen.contains($0.id) }) }
            selection = []
            selectedEntryID = after?.id
            withAnimation(reduceMotion ? nil : AOMMotion.standardCurve) { history.removeFromHistory(chosen) }
            if after == nil {
                galleryFocused = false
                DispatchQueue.main.async { emptyActionFocused = true }
            } else {
                galleryFocused = true
            }
            toast.show("Removed \(chosen.count) captures from history. Saved files were not changed.")
            return
        }
        guard let id = review.singleID else {
            history.removeAll()
            clearSelection()
            galleryFocused = false
            DispatchQueue.main.async { emptyActionFocused = true }
            toast.show(history.unavailableCount > 0 ? "Available captures removed. Unavailable records kept." : "Capture history cleared")
            return
        }
        guard let entry = history.entries.first(where: { $0.id == id }) else { return }
        let entries = filteredEntries
        let next = CaptureGallerySelection.removing(entry.id, anchor: selectedEntryID,
                                                    others: selection, order: entries.map(\.id))
        selectedEntryID = next.anchor
        selection = next.others
        withAnimation(reduceMotion ? nil : AOMMotion.standardCurve) { history.remove(entry) }
        // 7.36: the keyboard stays with the captures — on the neighbour now
        // selected, or on the empty state's action once none is left.
        if CaptureStageKeys.focusAfterDelete(remaining: entries.filter { $0.id != entry.id }.count) == .emptyAction {
            galleryFocused = false
            DispatchQueue.main.async { emptyActionFocused = true }
        } else {
            galleryFocused = true
        }
        toast.show(entry.hasExternalCopy ? "Removed from history. Saved files were not changed."
                                         : "Removed “\(entry.displayName)” from history")
    }

    private func handleKey(_ press: KeyPress, entries: [CaptureHistoryEntry],
                           timeline: CaptureLibraryTimeline? = nil) -> KeyPress.Result {
        // 7.34: the stage keeps this handler while a search or filter shows no
        // capture; with nothing listed every key falls through.
        guard pageActivity.isActive, !entries.isEmpty,
              (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return .ignored }
        let modifiers = press.modifiers.intersection([.command, .option, .control, .shift])
        // The timeline belongs to this exact render order. A key event
        // queued before a refresh must not navigate or act on a replacement.
        let live = filteredEntries
        guard entries.elementsEqual(live, by: { $0 === $1 }) else { return .ignored }
        let index = selectedEntryID.flatMap { id in entries.firstIndex { $0.id == id } }
            ?? (studioView ? entries.indices.first : nil)
        let selected = index.map { entries[$0] }
        // 7.36: the stage's zoom from the keyboard (on the stage only).
        if studioView, let zoom = CaptureStageKeys.zoom(for: press.characters, key: press.key, modifiers: modifiers,
                                                       actualSize: stageActualSize) {
            withAnimation(reduceMotion ? nil : AOMMotion.standardCurve) { stageActualSize = zoom }
            if !zoom { stagePan = .zero }
            return .handled
        }
        if studioView, stageActualSize, let delta = CaptureStageKeys.pan(for: press.key, modifiers: modifiers) {
            stagePan = CGSize(width: stagePan.width + delta.width, height: stagePan.height + delta.height)
            return .handled
        }
        // 7.48: the stage is a look from the gallery — at Fit, Esc or Space
        // goes back to it (the zoom answered Esc first, above).
        if studioView, modifiers.isEmpty, press.key == .escape || press.key == .space {
            studioView = false
            return .handled
        }
        // 7.40.2: Esc goes out one level at a time, as on every page: the
        // zoom first (above), then the selection.
        if press.key == .escape {
            guard modifiers.isEmpty, !studioView, selectedEntryID != nil else { return .ignored }
            clearSelection()
            return .handled
        }
        switch press.key {
        case .leftArrow, .rightArrow, .upArrow, .downArrow:
            guard modifiers.isEmpty else { return .ignored }
            let target: Int
            if let index, let timeline, press.key == .upArrow || press.key == .downArrow {
                target = timeline.verticalTarget(from: index, columns: columnCount, down: press.key == .downArrow)
            } else {
                let rtl = layoutDirection == .rightToLeft
                let step: Int
                switch press.key {
                case .leftArrow: step = rtl ? 1 : -1
                case .rightArrow: step = rtl ? -1 : 1
                case .upArrow: step = -1
                default: step = 1
                }
                target = index.map { min(entries.count - 1, max(0, $0 + step)) } ?? 0
            }
            selectedEntryID = entries[target].id
            selection = []
            return .handled
        case .return:
            guard modifiers.isEmpty, selection.isEmpty, let selected, selected.studioMediaAvailable,
                  !studioView || selected.kind != .videoRecording || missingStageFile != CaptureReadingKey(selected)
                  else { return .ignored }
            CapturePreviewActions.edit(selected)
            return .handled
        case .space:
            guard modifiers.isEmpty, !studioView,
                  let preview = CaptureLibraryPreview(in: entries, anchor: selectedEntryID,
                                                      others: selection, allowFirst: false),
                  let current = preview.resolve(in: live, anchor: selectedEntryID,
                                                others: selection) else { return .ignored }
            view(current)
            return .handled
        case .delete:
            guard modifiers.isEmpty || modifiers == .command, let selected else { return .ignored }
            let ids = chosenIDs
            let chosen = studioView ? [selected] : live.filter { ids.contains($0.id) }
            guard studioView || chosen.count == ids.count else { return .ignored }
            if chosen.count > 1 {
                pendingRemoval = CaptureRemovalReview(selection: chosen)
            } else {
                requestRemoval(selected)
            }
            return .handled
        default:
            if press.characters == "a", modifiers == .command, !studioView {
                selectAll()
                return .handled
            }
            guard press.characters == "c", modifiers == .command, let selected else { return .ignored }
            let ids = chosenIDs
            let chosen = studioView ? [selected] : live.filter { ids.contains($0.id) }
            guard studioView || chosen.count == ids.count,
                  !studioView || selected.kind != .videoRecording || missingStageFile != CaptureReadingKey(selected),
                  chosen.allSatisfy(\.studioMediaAvailable) else { return .ignored }
            if chosen.count > 1 { copy(chosen) } else { copy(selected) }
            return .handled
        }
    }
}

/// The header alone can preview the first item without selecting it. A
/// stale explicit anchor must never degrade into an implicit first item.
struct CaptureLibraryPreview {
    let anchor: UUID?
    private let key: CaptureReadingKey

    init?(in entries: [CaptureHistoryEntry], anchor: UUID?, others: Set<UUID>, allowFirst: Bool) {
        guard others.isEmpty, anchor != nil || allowFirst,
              let item = Self.candidate(in: entries, anchor: anchor) else { return nil }
        self.anchor = anchor
        key = CaptureReadingKey(item)
    }

    func resolve(in entries: [CaptureHistoryEntry], anchor: UUID?, others: Set<UUID>) -> CaptureHistoryEntry? {
        guard self.anchor == anchor, others.isEmpty,
              let item = Self.candidate(in: entries, anchor: anchor), CaptureReadingKey(item) == key else { return nil }
        return item
    }

    private static func candidate(in entries: [CaptureHistoryEntry], anchor: UUID?) -> CaptureHistoryEntry? {
        if let anchor { return entries.first { $0.id == anchor } }
        return entries.first
    }
}

extension CaptureHistoryEntry {
    /// A recording's history thumbnail is not editable/copyable media.
    /// This is the cached UI decision; editor/copy reverify on dispatch.
    var studioMediaAvailable: Bool { kind != .videoRecording || hasExternalCopy }
}

/// Consecutive ranges over the filtered history, not new copies or a
/// second sort. Even a backwards clock change cannot reorder a range
/// selection. Use local day boundaries (including DST), not 24-hour spans.
struct CaptureLibraryTimeline {
    enum Period: String { case today = "Today", yesterday = "Yesterday", recent = "Earlier This Week", older = "Earlier" }

    struct Group: Identifiable, Equatable {
        let period: Period
        let range: Range<Int>
        var id: Int { range.lowerBound }
    }
    let groups: [Group]

    init<Item>(_ items: [Item], date: KeyPath<Item, Date>, now: Date = Date(), calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        let week = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? yesterday
        var sections: [Group] = []
        var previous: Period?
        var start = 0
        for index in items.indices {
            let time = items[index][keyPath: date]
            let period: Period = time >= today ? .today : time >= yesterday ? .yesterday : time >= week ? .recent : .older
            if period != previous {
                if let previous { sections.append(Group(period: previous, range: start..<index)) }
                start = index
                previous = period
            }
        }
        if let previous { sections.append(Group(period: previous, range: start..<items.count)) }
        groups = sections
    }

    /// Start each section on a fresh row. At a short row, clamp to its
    /// last tile rather than skipping a day or selecting the wrong object.
    func verticalTarget(from index: Int, columns: Int, down: Bool) -> Int {
        guard columns > 0, let section = groups.firstIndex(where: { $0.range.contains(index) }) else { return index }
        let range = groups[section].range
        let column = (index - range.lowerBound) % columns
        if down {
            let next = index - column + columns
            if next < range.upperBound { return min(next + column, range.upperBound - 1) }
            guard groups.indices.contains(section + 1) else { return index }
            let following = groups[section + 1].range
            return min(following.lowerBound + column, following.upperBound - 1)
        }
        if index - columns >= range.lowerBound { return index - columns }
        guard section > 0 else { return index }
        let prior = groups[section - 1].range
        let lastRow = prior.lowerBound + (prior.count - 1) / columns * columns
        return min(lastRow + column, prior.upperBound - 1)
    }
}

/// The gallery, scope chips, inspector and key handlers all ask for the same
/// search. Index metadata once, not once per chip or consumer. Never decode a
/// thumbnail or keep an entry (and its pixels) alive after it leaves history.
@MainActor
final class CaptureGallerySearch {
    typealias Scope = CaptureStudioView.CaptureFilter

    struct Results {
        let query: String
        fileprivate let history: [CaptureHistoryEntry]
        fileprivate let indices: [Scope: [Int]]

        func count(_ scope: Scope) -> Int { indices[scope]?.count ?? 0 }

        func entries(in scope: Scope) -> [CaptureHistoryEntry] {
            if scope == .all && query.isEmpty { return history }
            return (indices[scope] ?? []).map { history[$0] }
        }

        func showAllAction(from scope: Scope) -> String? {
            let total = count(.all)
            guard !query.isEmpty, count(scope) == 0, total > 0 else { return nil }
            return total == 1 ? "See 1 match" : "See all \(total) matches"
        }
    }

    // Identity covers immutable title/kind. Save, edit and Keep can change
    // these two fields in place without changing a capture's ID or order.
    private struct Source {
        weak var entry: CaptureHistoryEntry?
        let file: URL?
        let kept: Bool
        /// 7.53.7 (A23): the copy-state generation the Unsaved scope was
        /// built from; a file deleted in Finder moves it, so the scope and
        /// its count follow the badges.
        let copies: Int
        let copyRevision: Int

        func represents(_ other: CaptureHistoryEntry) -> Bool {
            entry === other && file == other.fileURL && kept == other.isPinned
                && copies == CaptureHistoryEntry.copyGeneration && copyRevision == other.copyRevision
        }
    }

    private var sources: [Source] = []
    private var needle = ""
    private var indices: [Scope: [Int]] = [:]
    private(set) var scans = 0
    // Cache boundaries only. A selection change doesn't recalculate every
    // date, and changing query, scope, locale, or day can't reuse old ranges.
    private var periods: (scan: Int, scope: Scope, calendar: Calendar, day: Date, timeline: CaptureLibraryTimeline)?

    /// One view evaluation owns a frame. It is never stored by the search
    /// cache, so evicted media are not retained, and an action cannot use
    /// this as a substitute for checking current history and file identity.
    struct Library {
        let results: Results
        let entries: [CaptureHistoryEntry]
        let timeline: CaptureLibraryTimeline

        func focus(_ anchor: UUID?) -> CaptureLibraryFocus? {
            let visible = anchor.flatMap { id in entries.contains(where: { $0.id == id }) ? id : nil }
            return CaptureLibraryFocus.target(selected: visible, first: entries.first?.id)
        }

        func selection(_ chosen: Set<UUID>) -> CaptureSelectionSnapshot? {
            guard !chosen.isEmpty else { return nil }
            return CaptureSelectionSnapshot(entries.filter { chosen.contains($0.id) })
        }

        /// The ranges describe this render only. Refuse replaced or reordered
        /// items, filter changes and a date boundary that moved the heading.
        func toggleGroup(_ group: CaptureLibraryTimeline.Group, live: Self,
                         anchor: UUID?, chosen: Set<UUID>) -> CaptureGallerySelection.Result? {
            guard timeline.groups.contains(group), live.timeline.groups.contains(group),
                  entries.elementsEqual(live.entries, by: { $0 === $1 }) else { return nil }
            let ids = Set(entries[group.range].map(\.id))
            let updated = ids.isSubset(of: chosen) ? chosen.subtracting(ids) : chosen.union(ids)
            let retained = anchor.flatMap { updated.contains($0) ? $0 : nil }
            return CaptureGallerySelection.reconcile(anchor: retained, others: updated,
                                                     order: entries.map(\.id), stage: false)
        }
    }

    func library(in entries: [CaptureHistoryEntry], query: String, scope: Scope,
                 now: Date = Date(), calendar: Calendar = .current) -> Library {
        let results = results(in: entries, query: query)
        let shown = results.entries(in: scope)
        let day = calendar.startOfDay(for: now)
        if let periods, periods.scan == scans, periods.scope == scope, periods.calendar == calendar, periods.day == day {
            return Library(results: results, entries: shown, timeline: periods.timeline)
        }
        let timeline = CaptureLibraryTimeline(shown, date: \.capturedAt, now: now, calendar: calendar)
        periods = (scans, scope, calendar, day, timeline)
        return Library(results: results, entries: shown, timeline: timeline)
    }

    func results(in entries: [CaptureHistoryEntry], query: String) -> Results {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if term != needle || sources.count != entries.count
            || !entries.indices.allSatisfy({ sources[$0].represents(entries[$0]) }) {
            scans += 1
            needle = term
            sources.removeAll(keepingCapacity: true)
            indices.removeAll(keepingCapacity: true)
            for (index, entry) in entries.enumerated() {
                sources.append(Source(entry: entry, file: entry.fileURL, kept: entry.isPinned,
                                      copies: CaptureHistoryEntry.copyGeneration, copyRevision: entry.copyRevision))
                guard term.isEmpty
                    || entry.displayName.localizedStandardContains(term)
                    || entry.kind.displayName.localizedStandardContains(term)
                    || entry.fileURL?.lastPathComponent.localizedStandardContains(term) == true else { continue }
                indices[.all, default: []].append(index)
                let kind: Scope = entry.kind == .videoRecording ? .recordings : .screenshots
                indices[kind, default: []].append(index)
                // 7.53.6: a saved file deleted in Finder counts as unsaved.
                if entry.kind != .videoRecording && !entry.hasExternalCopy {
                    indices[.unsaved, default: []].append(index)
                }
                if entry.isPinned { indices[.kept, default: []].append(index) }
            }
        }
        return Results(query: term, history: entries, indices: indices)
    }
}

/// Use cached file status without reading media, decoding thumbnails, or
/// retaining captures. Even an unavailable file association identifies a row.
struct CaptureSelectionSnapshot {
    struct Item: Equatable {
        let id: UUID
        let identity: ObjectIdentifier
        let revision: Int
        let association: URL?
        let fileIdentity: String?
        let file: URL?
        let kept: Bool
        let recording: Bool
        var canSaveImage: Bool { !recording && file == nil }

        init(_ entry: CaptureHistoryEntry) {
            id = entry.id
            identity = ObjectIdentifier(entry)
            revision = entry.imageRevision
            association = entry.fileURL
            fileIdentity = entry.fileIdentity
            file = entry.savedCaptureURL
            kept = entry.isPinned
            recording = entry.kind == .videoRecording
        }
    }

    private let items: [Item]
    let title: String
    let detail: String
    var single: Item? { items.count == 1 ? items.first : nil }
    var allKept: Bool { items.allSatisfy(\.kept) }
    var missingRecording: Bool { items.contains { $0.recording && $0.file == nil } }

    init?(_ entries: [CaptureHistoryEntry]) {
        guard let first = entries.first else { return nil }
        let rows = entries.map(Item.init)
        items = rows
        if rows.count == 1 {
            title = first.displayName
            detail = rows.first?.file?.lastPathComponent
                ?? (first.kind == .videoRecording ? "Recording file unavailable" : "Unsaved image")
        } else {
            title = "\(rows.count) selected"
            if rows.contains(where: { $0.recording && $0.file == nil }) {
                detail = "A recording file is unavailable"
            } else {
                let unsaved = rows.filter(\.canSaveImage).count
                let kept = rows.filter(\.kept).count
                detail = ["\(unsaved) unsaved", "\(kept) kept"].aomMetaLine()
            }
        }
    }

    func matches(_ current: [CaptureHistoryEntry]) -> Bool {
        current.count == items.count && current.map(Item.init) == items
    }
}

/// 7.48: what a click does to the gallery's selection (Finder's rules), pure
/// for tests. A plain click chooses that capture alone; ⌘ adds it (and the
/// keys follow it) or takes it out; ⇧ chooses the run from the anchor to it.
enum CaptureGallerySelection {
    struct Result: Equatable {
        var anchor: UUID?
        var others: Set<UUID>
    }

    /// A filter can hide the keyboard anchor but leave other selections on
    /// screen. Promote the first remaining card so Delete/Copy and the visible
    /// highlight always agree. Never resurrect an invisible selection.
    static func reconcile(anchor: UUID?, others: Set<UUID>, order: [UUID], stage: Bool) -> Result {
        let visible = Set(order)
        var kept = others.intersection(visible)
        let next = anchor.flatMap { visible.contains($0) ? $0 : nil }
            ?? order.first(where: { kept.contains($0) })
            ?? (stage ? order.first : nil)
        if let next { kept.remove(next) }
        return Result(anchor: next, others: stage ? [] : kept)
    }

    /// A context-menu removal acts on one card. Never silently add its
    /// unselected neighbour to a surviving multi-selection.
    static func removing(_ id: UUID, anchor: UUID?, others: Set<UUID>, order: [UUID]) -> Result {
        let visible = order.filter { $0 != id }
        let remaining = reconcile(anchor: anchor, others: others, order: visible, stage: false)
        guard remaining.anchor == nil, anchor == id, let index = order.firstIndex(of: id),
              !visible.isEmpty else { return remaining }
        return Result(anchor: visible[min(index, visible.count - 1)], others: [])
    }

    static func click(_ id: UUID, command: Bool, shift: Bool, anchor: UUID?, others: Set<UUID>,
                      order: [UUID]) -> Result {
        var chosen = others
        if let anchor { chosen.insert(anchor) }
        if command {
            if chosen.contains(id) {
                chosen.remove(id)
                let next = anchor == id ? order.first(where: chosen.contains) : anchor
                return Result(anchor: next, others: chosen.subtracting([next].compactMap { $0 }))
            }
            if anchor == nil { return Result(anchor: id, others: []) }
            return Result(anchor: id, others: chosen)
        }
        if shift, let anchor, let from = order.firstIndex(of: anchor), let to = order.firstIndex(of: id) {
            let run = Set(order[min(from, to)...max(from, to)])
            return Result(anchor: anchor, others: run.subtracting([anchor]))
        }
        return Result(anchor: id, others: [])
    }
}

/// Freeze only the metadata the user is agreeing to remove. A capture
/// arriving while Clear All is on screen must never be cleared unseen.
/// A single-entry question instead follows its ID, not the current row; a
/// question about several chosen captures (7.48) follows exactly those.
struct CaptureRemovalReview: Identifiable {
    private struct Target: Equatable {
        let id: UUID
        let object: ObjectIdentifier
        let revision: Int
        let fileURL: URL?
        let fileIdentity: String?
        /// 7.53.6: read again when the removal is confirmed — a file
        /// deleted while the question was open changes what is lost.
        let copy: CaptureHistoryEntry.SavedCopy
        let pinned: Bool

        init(_ entry: CaptureHistoryEntry) {
            id = entry.id
            object = ObjectIdentifier(entry)
            revision = entry.imageRevision
            fileURL = entry.fileURL
            fileIdentity = entry.fileIdentity
            copy = entry.currentSavedCopy
            pinned = entry.isPinned
        }
    }

    let id = UUID()
    let singleID: UUID?
    /// 7.48: the captures chosen together in the gallery; nil for one capture
    /// or for all of them.
    let selectionIDs: [UUID]?
    let title: String
    let message: String
    let action: String
    private let targets: [Target]

    init(single entry: CaptureHistoryEntry) {
        singleID = entry.id
        selectionIDs = nil
        action = "Remove from History"
        targets = [Target(entry)]
        let time = entry.capturedAt.formatted(date: .abbreviated, time: .standard)
        let description = "“\(entry.displayName)” (\(time))"
        if entry.kind == .videoRecording && entry.savedCopy != .external {
            title = "Remove this recording from history?"
            message = "\(description) has no verified MP4. History holds only a preview. Removing it can’t be undone. Cancel to review the original folder in Finder."
            return
        }
        switch (entry.savedCopy, entry.fileURL) {
        case (.external, let file?):
            title = "Remove this capture from history?"
            message = "\(description) will leave history. This can’t be undone. The file “\(file.lastPathComponent)” won’t be deleted."
        case (.missing, let file?):
            // 7.53.6 (Astra 7.53.5 review): saved once, but that file is gone.
            title = "Remove the last copy of this capture?"
            message = "\(description) was saved as “\(file.lastPathComponent)”, but that file is no longer there, so history holds the only copy. Removing it can’t be undone. Cancel, then Save As… to keep it."
        case (.unverified, let file?):
            // 7.53.7 (A22): something else is at the path, or its disk is away.
            title = "Remove what may be the last copy?"
            message = "\(description) was saved as “\(file.lastPathComponent)”, but the file there now can’t be confirmed as this capture (it was replaced, is empty, or its disk isn’t connected). Removing it can’t be undone. Cancel, then Save As… to keep it."
        default:
            title = "Remove this unsaved capture?"
            message = "\(description) has no saved file. Removing it from history can’t be undone. Cancel to keep or copy it."
        }
    }

    init(all entries: [CaptureHistoryEntry], unavailableCount: Int = 0) {
        singleID = nil
        selectionIDs = nil
        action = unavailableCount > 0 ? "Clear Available" : "Clear All"
        targets = entries.map(Target.init)
        if unavailableCount > 0 {
            title = entries.count == 1 ? "Clear the available capture?" : "Clear \(entries.count) available captures?"
        } else {
            title = entries.count == 1 ? "Clear the only capture?" : "Clear all \(entries.count) captures?"
        }
        let unsaved = entries.filter { !$0.hasExternalCopy }.count
        let warning = unsaved == 0 ? "" : (unsaved == 1 ? "One capture has no saved file. " : "\(unsaved) captures have no saved file. ")
        let scope = entries.contains(where: { $0.isPinned }) ? "Kept captures are included. " : ""
        let kept = unavailableCount > 0 ? "Unavailable records will be kept. " : ""
        message = "\(warning)\(scope)\(kept)Clearing history can’t be undone. Saved files won’t be deleted."
    }

    /// 7.48: the captures chosen with ⌘- or ⇧-click, and only those.
    init(selection entries: [CaptureHistoryEntry]) {
        singleID = nil
        selectionIDs = entries.map(\.id)
        action = "Remove \(entries.count) Captures"
        targets = entries.map(Target.init)
        title = "Remove \(entries.count) captures from history?"
        let unsaved = entries.filter { !$0.hasExternalCopy }.count
        let warning = unsaved == 0 ? "" : (unsaved == 1 ? "One of them has no saved file. " : "\(unsaved) of them have no saved file. ")
        let scope = entries.contains(where: { $0.isPinned }) ? "Kept captures are included. " : ""
        message = "\(warning)\(scope)This can’t be undone. Saved files won’t be deleted."
    }

    func stillMatches(_ entries: [CaptureHistoryEntry]) -> Bool {
        if let singleID {
            guard let entry = entries.first(where: { $0.id == singleID }) else { return false }
            return targets.first == Target(entry)
        }
        if let selectionIDs {
            // Every chosen capture is still there, unchanged; the others may differ.
            let ids = Set(selectionIDs)
            return ids.count > 1 && ids.count == targets.count
                && entries.filter { ids.contains($0.id) }.map(Target.init) == targets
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

/// 7.48: one capture in the gallery (CleanShot's history item, Paste's card):
/// the picture on its well with the actions over it on hover, the name and
/// its kind, size and time under it, and a menu that holds the same actions.
private struct CaptureCard: View {
    let entry: CaptureHistoryEntry
    let asRow: Bool
    @State private var isHovered = false
    let isSelected: Bool
    let isFocused: Bool
    /// A check on each chosen card while several are chosen.
    var showsCheck = false
    let onSelect: (NSEvent.ModifierFlags) -> Void
    let onDrag: () -> NSItemProvider
    let onEdit: () -> Void
    let onView: () -> Void
    let onPreview: () -> Void
    let onCopy: () -> Void
    let onSave: () -> Void
    var onShowInFinder: (() -> Void)?
    let onPin: () -> Void
    let onToggleKeep: () -> Void
    let onRestoreOverlay: () -> Void
    let onDelete: () -> Void

    private var isVideo: Bool { entry.kind == .videoRecording }
    /// An image that is only in history can be saved from the card.
    private var canSave: Bool { !entry.hasExternalCopy && !isVideo }

    var body: some View {
        interactiveObject
            .accessibilityElement(children: .contain)
            .accessibilityLabel(accessibilityText)
            .accessibilityAddTraits(.aomSelected(isSelected, base: .isButton))
            .accessibilityAction(.default) { onSelect([]) }
            .accessibilityAction(named: isSelected ? "Deselect" : "Add to Selection") { onSelect(.command) }
            .accessibilityActions {
                if entry.studioMediaAvailable {
                    Button("Copy", action: onCopy)
                    Button(isVideo ? "Edit Recording" : "Annotate", action: onEdit)
                }
                saveHistoryImage(entry)
            }
            .accessibilityAction(named: "Preview in Studio", onView)
            .accessibilityAction(named: "Pin to Screen", onPin)
            .accessibilityAction(named: "Remove from History…", onDelete)
    }

    private var accessibilityText: LocalizedStringKey {
        "\(entry.spokenName), \(storageLabel)\(entry.isPinned ? ", kept in history" : "")"
    }

    private var storageLabel: String {
        if entry.hasExternalCopy { return "Saved" }
        return isVideo ? "Recording unavailable" : "Unsaved"
    }

    private var interactiveObject: some View {
        Group {
            if asRow {
                listRow
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    picture
                    footer
                }
                .aomObjectCard(selected: isSelected, dimSelection: !isFocused, radius: AOMRadius.card)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: asRow ? AOMRadius.well : AOMRadius.card, style: .continuous))
        // One recogniser: the first click selects at once (⌘ and ⇧ add to
        // the selection), the second annotates.
        .onTapGesture {
            let event = NSApp.currentEvent
            if (event?.clickCount ?? 1) >= 2 {
                if entry.studioMediaAvailable { onEdit() }
            } else { onSelect(event?.modifierFlags ?? []) }
        }
        .onHover { isHovered = $0 }
        .aomAnimation(.hover, value: isHovered)
        .onDrag(onDrag)
        .help(details)
        .contextMenu { menuItems }
    }

    // A long or portrait capture must remain identifiable in List too.
    // Saving a file and keeping it past the history limits are independent.
    @ViewBuilder private var listRow: some View {
        let ink = AOMColor.text, guide = AOMColor.textGuide
        let kind = entry.displayName == entry.kind.displayName ? nil : entry.kind.displayName
        let secondary = [kind, pixelSizeText, storageLabel].compactMap { $0 }.aomMetaLine()
        let row = HStack(spacing: AOMSpace.x3) {
            listPicture
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text(entry.displayName).aomText(AOMFont.headline, ink)
                    .lineLimit(1).truncationMode(.middle)
                Text(secondary).aomText(AOMFont.callout.monospacedDigit(), guide)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: AOMSpace.x2)
            if entry.isPinned {
                Label("Kept", systemImage: "bookmark.fill")
                    .aomText(AOMFont.callout, ink)
                    .fixedSize()
                    .help("Kept in history beyond its usual limits")
            }
            Text(AOMRelativeTime.string(entry.capturedAt))
                .aomText(AOMFont.timestamp.monospacedDigit(), guide)
                .lineLimit(1)
                .frame(minWidth: 72, alignment: .trailing)
                .fixedSize()
            actionsMenu
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x2)
        // 8.9 (R-13): list rows show only the selection fill.
        .background { AOMRowPlate(selected: isSelected, inset: AOMSpace.x1) }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        if isSelected && AOMPreviewSection.enabled {
            row.aomPreviewSection("capture.list", [
                "listView": asRow, "selected": isSelected, "kept": entry.isPinned, "unsaved": canSave,
            ])
        } else {
            row
        }
#else
        row
#endif
    }

    private var listPicture: some View {
        let shape = RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
        return CaptureThumbnailView(entry: entry)
            .frame(width: CaptureGalleryMetrics.listWidth, height: CaptureGalleryMetrics.listHeight)
            .background(AOMColor.sunken, in: shape)
            .clipShape(shape)
            .overlay(shape.strokeBorder(AOMColor.hairline, lineWidth: 0.5))
            .accessibilityHidden(true)
    }

    /// The capture on its well, the badges, and the actions over it on hover.
    private var picture: some View {
        ZStack {
            // 7.66 (redesign P0): a light well, not the studio's dark mat —
            // still apart from the card, so transparent and portrait
            // captures keep their edges; the picture fits, never cropped.
            AOMColor.sunken
            CaptureThumbnailView(entry: entry, interpolation: .high)
                .clipShape(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
                .padding(AOMSpace.x2)
        }
        .aspectRatio(CaptureGalleryMetrics.thumbnailAspect, contentMode: .fit)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: AOMRadius.card, topTrailingRadius: AOMRadius.card,
                                          style: .continuous))
        .overlay(alignment: .topLeading) {
            ViewThatFits(in: .horizontal) {
                badges(compact: false)
                badges(compact: true)
            }
            .padding(AOMSpace.x2)
            .padding(.trailing, showsCheck ? AOMIcon.hitArea : 0)
        }
        .overlay(alignment: .topTrailing) {
            if showsCheck {
                Image(systemName: "checkmark.circle.fill")
                    .font(AOMFont.section)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(AOMColor.onAccent(AOMColor.accent), AOMColor.accent)
                    .padding(AOMSpace.x2)
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .bottom) {
            // Accelerators only: every one of these is also in the ⋯ menu
            // and the context menu (b.4, nothing exists only on hover).
            if isHovered {
                hoverActions
                    .padding(.bottom, AOMSpace.x2)
                    .transition(.opacity)
            }
        }
    }

    /// 7.48: Copy, Save (or Show in Finder once saved), Annotate, Pin and
    /// Quick Look as one plate over the picture (CleanShot's overlay).
    /// Opaque, so it reads on any capture (no material over media in a
    /// scrolling grid).
    private var hoverActions: some View {
        HStack(spacing: AOMSpace.x0_5) {
            if entry.studioMediaAvailable { hoverButton("doc.on.doc", "Copy", action: onCopy) }
            if canSave {
                hoverButton("square.and.arrow.down", "Save", action: onSave)
            } else if let onShowInFinder {
                hoverButton("folder", "Show in Finder", action: onShowInFinder)
            }
            if entry.studioMediaAvailable {
                hoverButton(isVideo ? "scissors" : "pencil.tip", isVideo ? "Edit Recording" : "Annotate", action: onEdit)
            }
            hoverButton("pin", "Pin to Screen", action: onPin)
            hoverButton("arrow.up.left.and.arrow.down.right", "Preview in Studio", action: onView)
        }
        .padding(AOMSpace.x0_5)
        .background(AOMColor.raised, in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous).strokeBorder(AOMColor.hairline, lineWidth: 0.5))
        .aomCardShadow()
    }

    /// 7.46: the name, then the real metadata — kind, pixel size and when it
    /// was taken — and the menu that mirrors the hover actions.
    private var footer: some View {
        HStack(alignment: .center, spacing: AOMSpace.x2) {
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text(entry.displayName)
                    .aomText(AOMFont.pageStatus, AOMColor.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                ViewThatFits(in: .horizontal) {
                    Text(metadataLine).fixedSize()
                    Text(compactMetadata).fixedSize()
                    Text(AOMRelativeTime.string(entry.capturedAt))
                }
                .aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide)
                .lineLimit(1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(metadataLine)
                .help(metadataLine)
            }
            Spacer(minLength: AOMSpace.x1)
            actionsMenu
        }
        .padding(.leading, AOMSpace.x3)
        .padding(.trailing, AOMSpace.x1)
        .padding(.vertical, AOMSpace.x2)
    }

    private var actionsMenu: some View {
        AOMIconMenu(label: "Actions for \(entry.displayName)", help: "Actions") { menuItems }
    }

    /// The name above may already give the kind. Keep the age intact
    /// rather than truncating the tail of a three-part line.
    private var metadataLine: String {
        if entry.displayName == entry.kind.displayName { return compactMetadata }
        return [entry.kind.displayName, pixelSizeText, AOMRelativeTime.string(entry.capturedAt)].aomMetaLine()
    }

    private var compactMetadata: String {
        [pixelSizeText, AOMRelativeTime.string(entry.capturedAt)].aomMetaLine()
    }

    /// The hover actions first, in their order, then the rest (b.4: flat,
    /// unavailable items hidden).
    @ViewBuilder
    private var menuItems: some View {
        Button("Copy", action: onCopy).disabled(!entry.studioMediaAvailable)
        if canSave { Button("Save", action: onSave) }
        saveHistoryImage(entry)
        if let onShowInFinder { Button("Show in Finder", action: onShowInFinder) }
        Button(isVideo ? "Edit Recording" : "Annotate", action: onEdit).disabled(!entry.studioMediaAvailable)
        Button("Pin to Screen", action: onPin)
        Button("Preview in Studio", action: onView)
        Divider()
        Button("Open in Window", action: onPreview)
        Button("Reopen in Quick Access", action: onRestoreOverlay)
        Button(entry.isPinned ? "Don't Keep in History" : "Keep in History", action: onToggleKeep)
        Divider()
        Button("Remove from History…", role: .destructive, action: onDelete)
    }

    private var pixelSizeText: String { "\(Int(entry.pixelSize.width))×\(Int(entry.pixelSize.height))" }

    /// The card's tooltip: the name, the kind when the name doesn't already
    /// say it, the pixel size, and what a drag does.
    private var details: String {
        let kind = entry.kind.displayName == entry.displayName ? nil : entry.kind.displayName
        return [entry.displayName, kind, pixelSizeText, entry.isPinned ? "kept in history" : nil, "drag to export"]
            .compactMap { $0 }.joined(separator: ", ")
    }

    private func badges(compact: Bool) -> some View {
        HStack(spacing: AOMSpace.x1) {
            if isVideo {
                if entry.studioMediaAvailable { badge("Recording", "video.fill", compact: compact) }
                else { badge("Unavailable", "video.slash.fill", compact: compact) }
            }
            if canSave && (isSelected || isHovered) { badge("Unsaved", "tray.full", compact: compact) }
            if entry.isPinned { badge("Kept", "bookmark.fill", compact: compact) }
        }
        .fixedSize()
    }

    /// Opaque ink and backing stay legible over arbitrary capture pixels.
    private func badge(_ title: String, _ symbol: String, compact: Bool) -> some View {
        HStack(spacing: AOMSpace.x1) {
            Image(systemName: symbol)
            if !compact { Text(title) }
        }
        .aomText(AOMFont.caption.weight(.semibold), AOMColor.text)
        .padding(.horizontal, compact ? 0 : AOMSpace.x2)
        .frame(minWidth: AOMFeatureSize.thumbnailBadge, minHeight: AOMFeatureSize.thumbnailBadge)
        .background(AOMColor.object, in: Capsule())
        .overlay(Capsule().strokeBorder(AOMColor.hairline, lineWidth: 1))
        .help(title == "Kept" ? "Kept in history" : title)
        .accessibilityHidden(true)
    }

    private func hoverButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .aomText(AOMFont.callout.weight(.semibold), AOMColor.text)
                .frame(width: AOMIcon.hitArea + AOMSpace.x1, height: AOMIcon.hitArea)
                .contentShape(Rectangle())
        }
        .buttonStyle(CaptureHoverActionStyle())
        .help(help)
        .accessibilityLabel(CaptureHoverActionStyle.spoken(help))
    }
}

/// A button on the card's hover plate: a soft fill on hover and press.
private struct CaptureHoverActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @State private var hovering = false

        var body: some View {
            configuration.label
                .background(AOMColor.text.opacity(configuration.isPressed ? 0.12 : (hovering ? 0.07 : 0)),
                            in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
                .aomPressDip(configuration.isPressed)
                .onHover { hovering = $0 }
                .aomAnimation(.hover, value: hovering)
        }
    }

    /// "Quick Look (Space)" → "Quick Look".
    static func spoken(_ help: String) -> String {
        guard let open = help.lastIndex(of: "("), help.hasSuffix(")") else { return help }
        return String(help[..<open]).trimmingCharacters(in: .whitespaces)
    }
}

// MARK: - Gallery metrics

/// Gallery sizes the shared scale has no token for.
private enum CaptureGalleryMetrics {
    static let listWidth: CGFloat = 64
    static let listHeight: CGFloat = 40
    /// The thumbnail column minimum at the small, medium and large sizes
    /// (3.3.6: 128 / 164 / 240 → 160 / 220 / 320, so a 1320 pt window shows
    /// four medium thumbnails a row at a size you can read, as Photos' medium grid).
    static let columnMinimum: [CGFloat] = [160, 220, 320]
    /// How far a column may grow past its minimum before another one fits.
    static let columnStretch: CGFloat = 1.6
    /// 7.48: between the cards, so their shadows and rings have room.
    static let gap: CGFloat = AOMSpace.x3
    /// The picture well's shape: a screen's, roughly.
    static let thumbnailAspect: CGFloat = 16 / 10
    /// The empty gallery holds the page's middle under the bar.
    static let emptyMinHeight: CGFloat = 320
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
                    .aomText(AOMFont.headline, AOMColor.text)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: AOMSpace.x2)
                Button("Done", action: done)
                    .keyboardShortcut(.defaultAction).aomPrimaryButton()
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
    if !entry.hasExternalCopy && entry.kind != .videoRecording {
        Button("Save As…") { CapturePreviewActions.saveAs(entry) }
            .help("Save this capture to a file")
    }
}

/// An in-place edit, a Save As or a replacement using the same UUID must
/// not reuse a loaded image or size. No image data is held by the key.
struct CaptureReadingKey: Equatable {
    let id: UUID
    let object: ObjectIdentifier
    let revision: Int
    let file: URL?
    let fileIdentity: String?

    init(_ entry: CaptureHistoryEntry) {
        id = entry.id
        object = ObjectIdentifier(entry)
        revision = entry.imageRevision
        file = entry.fileURL
        fileIdentity = entry.fileIdentity
    }

    /// One off-main metadata lookup; don't attribute a replacement's size
    /// or a symlink's target to this capture.
    var verifiedSize: Int64? {
        guard let file, file.isFileURL, let fileIdentity, let facts = CaptureHistoryEntry.facts(file.path),
              facts.identity == fileIdentity, facts.isRegularFile, facts.size > 0 else { return nil }
        return facts.size
    }
}

struct CaptureStageImage {
    let key: CaptureReadingKey
    let image: CGImage
}

/// The selected capture on a dark neutral mat at its own aspect ratio (a
/// tall scrolling capture fits whole), its name and size under it with
/// Annotate and Copy beside them. Double-click annotates.
private struct CaptureStage: View {
    let entry: CaptureHistoryEntry
    let image: CGImage?
    let fileMissing: Bool
    let onEdit: () -> Void
    let onCopy: () -> Void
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

    private var mediaAvailable: Bool {
        entry.studioMediaAvailable && (entry.kind != .videoRecording || !fileMissing)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            ZStack {
                RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous).fill(Self.mat)
                CaptureStageCanvas(entry: entry, actualSize: $actualSize, pan: $pan,
                                   onEdit: { if mediaAvailable { onEdit() } }) { picture }
                    .clipShape(RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous))
                if entry.kind == .videoRecording && mediaAvailable {
                    Image(systemName: "play.circle.fill")
                        .aomText(AOMFont.pageDisplay.weight(.regular), Color.white.opacity(0.9))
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
            .accessibilityElement(children: .contain)
            .accessibilityLabel(entry.spokenName)
            .accessibilityAddTraits(.isImage)
            .accessibilityActions {
                if mediaAvailable { Button("Edit", action: onEdit) }
            }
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
            // The small picture until the full-size pixels arrive.
            CaptureThumbnailView(entry: entry)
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
                    switch entry.savedCopy {
                    case .unsaved:
                        Text("History only")
                            .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                            .fixedSize()
                            .help("This capture has not been saved to a file.")
                    case .missing:
                        // 7.53.6: saved once, the file is gone.
                        Text("File missing")
                            .font(AOMFont.caption).foregroundStyle(AOMColor.warning)
                            .fixedSize()
                            .help("The saved file is gone; only this history copy is left.")
                    case .unverified:
                        // 7.53.7 (A22): not provably the saved copy.
                        Text("Check file")
                            .font(AOMFont.caption).foregroundStyle(AOMColor.warning)
                            .fixedSize()
                            .help("The saved file was replaced or can’t be reached.")
                    case .external:
                        EmptyView()
                    }
                }
                Text("\(entry.kind.displayName), \(entry.pixelWidth) × \(entry.pixelHeight), \(AOMRelativeTime.string(entry.capturedAt).lowercased())")
                    .aomText(AOMFont.caption, AOMColor.textGuide)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            Spacer(minLength: AOMSpace.x2)
            saveHistoryImage(entry)
            Button(action: onCopy) { Label("Copy", systemImage: "doc.on.doc") }
                .disabled(!mediaAvailable)
                .help("Copy the capture (⌘C)")
            Button(entry.kind == .videoRecording ? "Edit Recording" : "Annotate", action: onEdit)
                .aomPrimaryButton()
                .disabled(!mediaAvailable)
                .help("Open it in the editor (Return)")
            AOMIconMenu(label: "More actions", help: "More") { menu }
        }
        .padding(.horizontal, AOMSpace.x3)
        .padding(.vertical, AOMSpace.x2)
        .aomCardBackground()
    }

    private var missingNotice: some View {
        HStack(spacing: AOMSpace.x2) {
            Label("The saved file is missing or unverified", systemImage: "exclamationmark.triangle")
                .aomText(AOMFont.callout.weight(.medium), .white)
            CaptureReviewFolderButton(entry: entry)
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
    @Environment(\.aomReduceMotion) private var reduceMotion
    static let frameWidth: CGFloat = 110
    static let frameHeight: CGFloat = 62
    static let height = frameHeight + AOMSpace.x10
    @Environment(\.controlActiveState) private var activeState

    let entries: [CaptureHistoryEntry]
    let selectedID: UUID?
    let onSelect: (CaptureHistoryEntry) -> Void
    let onEdit: (CaptureHistoryEntry) -> Void

    private struct Position: Identifiable {
        let index: Int
        let id: UUID
    }

    var body: some View {
        let frames = entries.indices.lazy.map { Position(index: $0, id: entries[$0].id) }
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: AOMSpace.x3) {
                    ForEach(frames) { item in
                        frame(entries[item.index], position: item.index + 1).id(item.id)
                    }
                }
                .padding(AOMSpace.x2)
            }
            .scrollIndicators(.automatic)
            .onChange(of: selectedID, initial: true) { previous, id in
                guard let id else { return }
                if previous == id || reduceMotion { proxy.scrollTo(id, anchor: .center) }
                else { withAnimation(AOMMotion.quick) { proxy.scrollTo(id, anchor: .center) } }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Captures")
    }

    private func frame(_ entry: CaptureHistoryEntry, position: Int) -> some View {
        let selected = entry.id == selectedID
        let active = activeState == .active || activeState == .key
        let shape = RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
        return VStack(alignment: .leading, spacing: AOMSpace.x1) {
            CaptureThumbnailView(entry: entry)
                .frame(width: Self.frameWidth, height: Self.frameHeight)
                .background(CaptureStage.mat)
                .clipShape(shape)
                .overlay {
                    if selected {
                        shape.strokeBorder(active ? AOMColor.accent : AOMColor.textGuide, lineWidth: 2)
                            .padding(-3)
                    }
                }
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
            .font(AOMFont.caption.weight(selected ? .semibold : .regular))
            .frame(width: Self.frameWidth, alignment: .leading)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if (NSApp.currentEvent?.clickCount ?? 1) >= 2 {
                if entry.studioMediaAvailable { onEdit(entry) }
            } else { onSelect(entry) }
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
        .accessibilityActions {
            if entry.studioMediaAvailable { Button("Edit") { onEdit(entry) } }
        }
    }
}

/// The capture on the stage's mat. Fit shows it whole (never larger than
/// actual size, so a small capture stays sharp); a click there opens actual
/// size (100 %) centred on the clicked point, where dragging looks around and
/// a click returns to Fit. A double-click edits; in Fit the capture drags out
/// to the Finder or an app.
private struct CaptureStageCanvas<Picture: View>: View {
    @Environment(\.aomReduceMotion) private var reduceMotion
    let entry: CaptureHistoryEntry
    @Binding var actualSize: Bool
    @Binding var pan: CGSize
    let onEdit: () -> Void
    @ViewBuilder let picture: () -> Picture
    /// Where the picture is while it is dragged.
    @State private var dragged: CGSize?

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
                        .offset(CaptureStageGeometry.clamped(dragged ?? pan, content: contentSize, mat: mat))
                        .gesture(DragGesture()
                            .onChanged { drag in
                                // 9.2: the page hears of it at the end. Every step
                                // had it work out its filmstrip and inspector anew.
                                dragged = CaptureStageGeometry.clamped(CGSize(width: pan.width + drag.translation.width,
                                                                              height: pan.height + drag.translation.height),
                                                                       content: contentSize, mat: mat)
                            }
                            .onEnded { _ in
                                if let dragged { pan = dragged }
                                dragged = nil
                            })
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
                    withAnimation(reduceMotion ? nil : AOMMotion.standardCurve) { actualSize = false }
                } else if let target = CaptureStageGeometry.panCentring(location, fit: fit, content: contentSize) {
                    pan = CaptureStageGeometry.clamped(target, content: contentSize, mat: mat)
                    withAnimation(reduceMotion ? nil : AOMMotion.standardCurve) { actualSize = true }
                }
            }
        }
        .onChange(of: actualSize) { _, on in if !on { pan = .zero } }
        .onChange(of: entry.id) { _, _ in pan = .zero }
    }
}

/// How long the recording runs, in the page's banner.
private struct CaptureRecordingClock: View {
    @ObservedObject private var recorder = ScreenRecordingService.shared

    var body: some View {
        Text(AOMFormatters.clock(recorder.elapsedSeconds))
            .aomText(AOMFont.metric, AOMColor.text)
            .contentTransition(.numericText())
            .accessibilityLabel("\(recorder.isPaused ? "Paused" : "Recording"), \(FocusDurationFormat.spoken(TimeInterval(recorder.elapsedSeconds)))")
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
