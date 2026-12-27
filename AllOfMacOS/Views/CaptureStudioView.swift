import AOMCore
import AppKit
import Combine
import SwiftUI

/// Capture tools above a chronological contact sheet. Selecting a capture
/// opens its actions in the bar; Space picks several, ⌘Y shows one large. The
/// same order drives the gallery, list, range selection and filmstrip.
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
    /// What is chosen, and where the keys are (9.3: one rule for every list).
    @State private var selection = AOMListSelection<UUID>()
    @State private var copyingSelection = false
    @State private var savingSelection = false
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
    /// it — is a look at one capture from the gallery (⌘Y), not a second view
    /// of the page to switch to; Esc, Space or ⌘Y brings the gallery back.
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

    /// The pictures as they are laid out now (9.4).
    private func wall(_ entries: [CaptureHistoryEntry], _ timeline: CaptureLibraryTimeline) -> AOMPictureWall {
        AOMPictureWall(shapes: entries.map { AOMPictureWall.shape(width: Double($0.pixelWidth), height: Double($0.pixelHeight)) },
                       groups: timeline.groups.map(\.range), width: Double(galleryWidth),
                       target: CaptureGalleryMetrics.lineHeight[min(2, max(0, density))], gap: Double(CaptureGalleryMetrics.gap))
    }

    /// What a list scrolls to for one of them: the line it stands in.
    private func scrollTarget(_ id: UUID, in frame: CaptureGallerySearch.Library) -> UUID {
        guard !showsList, let index = frame.entries.firstIndex(where: { $0.id == id }),
              let line = wall(frame.entries, frame.timeline).line(of: index) else { return id }
        return frame.entries[line.range.lowerBound].id
    }

    /// The capture chosen by itself, only while it is one of the captures shown.
    private var selectedEntry: CaptureHistoryEntry? {
        guard let id = selection.single else { return nil }
        return filteredEntries.first { $0.id == id }
    }

    /// 7.41 (UI/UX review C1): the capture the page is about — on the stage
    /// the one it shows (the selected one, else the first shown), in the
    /// gallery the selected one. The stage, the filmstrip, the inspector and
    /// the keys all read this.
    private var currentEntry: CaptureHistoryEntry? { onStage ? stageEntry : selectedEntry }

    private var onStage: Bool { studioView && !history.entries.isEmpty }

    /// The chosen captures in the gallery's order.
    private var chosenEntries: [CaptureHistoryEntry] {
        guard !selection.chosen.isEmpty else { return [] }
        return filteredEntries.filter { selection.contains($0.id) }
    }

    /// What the bar and the keys are about.
    private var targets: [CaptureHistoryEntry] { onStage ? [stageEntry].compactMap { $0 } : chosenEntries }

    private var inspectorShown: Bool { showsInspector && !history.entries.isEmpty }

    private var stageKey: CaptureReadingKey? {
        studioView ? stageEntry.map(CaptureReadingKey.init) : nil
    }

    private var fileKey: CaptureReadingKey? {
        guard inspectorShown, let entry = currentEntry, entry.savedCaptureURL != nil else { return nil }
        return CaptureReadingKey(entry)
    }

    var body: some View {
        // Reconcile exactly the list we rendered. The stage doesn't need a
        // timeline; command handlers always fetch a fresh live list.
        let frame = onStage ? nil : gallerySearch.library(in: history.entries, query: query, scope: selectedFilter)
        let order = (frame?.entries ?? filteredEntries).map(\.id)
        return HStack(spacing: 0) {
            pageContent(frame)
#if DEBUG || AOM_INTERNAL_PREVIEWS
                .task {
                    if let id = CapturePreviewSamples.seedIfRequested(into: history) {
                        if CommandLine.arguments.contains("--aom-preview-capture-list") {
                            density = 3
                            selection = AOMListSelection(history.entries.first(where: \.isPinned)?.id ?? id)
                            if CommandLine.arguments.contains("--aom-preview-capture-studio-list") {
                                studioView = true
                            }
                        } else {
                            selection = AOMListSelection(id)
                        }
                    }
                }
#endif
            if inspectorShown, inspectorFits { inspectorPane }
        }
        // 9.4 (U18): with no room beside the library it lies over it.
        .overlay(alignment: .trailing) {
            if inspectorShown, !inspectorFits { inspectorPane.aomElevation(.raised) }
        }
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { updateInspectorFits(proxy.size.width) }
                    .onChange(of: proxy.size.width) { _, width in updateInspectorFits(width) }
            }
        }
        // D05: a search or filter that hides the selected capture leaves
        // nothing selected; Return, ⌫ and ⌘C then do nothing.
        .onChange(of: order) { _, ids in
            // The stage always shows a capture; the gallery may show none selected.
            var next = selection
            next.reconcile(with: ids, keepsOne: studioView)
            if next != selection { selection = next }
            if studioView && ids.isEmpty { studioView = false }
        }
        .onChange(of: studioView) { _, studio in
            if studio, selectedEntry == nil { selection = AOMListSelection(filteredEntries.first?.id) }
            if !studio { stageActualSize = false }
            // The keys follow the capture to the stage and back to the gallery.
            DispatchQueue.main.async {
                if !filteredEntries.isEmpty { galleryFocused = true }
            }
        }
        .aomPageGround()
        .aomVisibleTask(id: stageKey) { await loadStage() }
        .aomVisibleTask(id: fileKey) { await readInspectorSize() }
        .aomBarContext(id: barKey) { barContext }
        .aomPage("Capture")
        .aomToolbarSubtitle(pageSummary)
        .aomObserving(observation)
        .aomPageFocusedSceneValue(\.pageFind, AOMPageFind { findRequest = true })
        .aomKeepsPage(.capture, searching: query)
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
        // One that can't be read keeps its small picture.
        guard let pixels = try? await entry.readImage(), !Task.isCancelled, stageKey == key else { return }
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

    // MARK: - Stage (⌘Y: one capture large)

    /// The capture on the stage: the selected one, else the first shown.
    private var stageEntry: CaptureHistoryEntry? { selectedEntry ?? filteredEntries.first }

    /// The capture fills the page on a dark mat, with the others in a strip
    /// below; its name and actions are in the bar. Arrows choose, Return
    /// annotates, Esc (at Fit), Space or ⌘Y goes back to the gallery.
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
                             onEdit: { edit(entry) },
                             actions: { actions(on: entry) },
                             actualSize: $stageActualSize, pan: $stagePan)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                emptyGallery(searchResults)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if !entries.isEmpty {
                CaptureFilmstrip(entries: entries, selectedID: stageEntry?.id,
                                 onSelect: { entry in selectFrame(entry.id) },
                                 onEdit: { edit($0) },
                                 actions: { actions(on: $0) })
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
        .aomWindowPart(.list) { galleryFocused = true }
        .onKeyPress(phases: .down) { handleKey($0, entries: entries) }
    }

    /// A pointer can step through the same filtered sequence as the keys.
    /// Resolve the ID again if the history changed during a click.
    private func selectFrame(_ id: UUID) {
        guard pageActivity.isActive, studioView,
              filteredEntries.contains(where: { $0.id == id }) else { return }
        selection = AOMListSelection(id)
        galleryFocused = true
    }

    private func studioBar(_ entries: [CaptureHistoryEntry]) -> some View {
        let destination = showsList ? "List" : "Gallery"
        return HStack(spacing: AOMSpace.x3) {
            Button { studioView = false } label: {
                Label(destination, systemImage: "chevron.backward")
            }
            .buttonStyle(AOMSoftButtonStyle())
            .help(stageActualSize ? "Back to the \(destination.lowercased()) (⌘Y). Esc first fits the image."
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

    // MARK: - Inspector (D20)

    /// The library keeps at least this much beside the inspector.
    private static let libraryMinimum: CGFloat = 560

    private func updateInspectorFits(_ width: CGFloat) {
        let fits = AOMWorkbenchPolicy.sideBySide(
            available: width, minimum: Self.libraryMinimum + AOMSize.inspectorIdeal + AOMWorkbenchPolicy.dividerAllowance,
            current: inspectorFits)
        if fits != inspectorFits { inspectorFits = fits }
    }

    private var inspectorPane: some View {
        captureInspector
            .frame(maxHeight: .infinity)
            .aomPaneCard([.vertical, .trailing])
            .frame(width: AOMSize.inspectorIdeal)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Inspector")
    }

    private var captureInspector: some View {
        AOMInspector {
            if !studioView, selection.chosen.count > 1 {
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
                        if entry.kind != .videoRecording {
                            Button(AOMVerb.saveAs.title) { CapturePreviewActions.saveAs(entry) }
                                .help("Save this capture to a file")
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
        let focus = galleryFocused ? frame.focus(selection) : nil
        return ScrollViewReader { proxy in
            libraryPage(frame, focus: focus, proxy: proxy)
                .onChange(of: density, initial: true) { _, _ in
                    // A pointer can return from the filmstrip or change layout
                    // without a keyboard focus event. Reveal only a real choice.
                    if let id = selection.cursor, frame.entries.contains(where: { $0.id == id }) {
                        proxy.scrollTo(scrollTarget(id, in: frame))
                    }
                }
                .onChange(of: focus, initial: true) { _, target in
                    guard let target, AOMFocusVisibility.shared.keyboardDriven else { return }
                    // No anchor: scroll only as far as needed to reveal the item.
                    proxy.scrollTo(scrollTarget(target.id, in: frame))
                }
        }
    }

    /// The capture bar and the gallery's filters stay put while the captures
    /// scroll under them (CleanShot's history, Photos' toolbar).
    private func libraryPage(_ frame: CaptureGallerySearch.Library, focus: CaptureLibraryFocus?, proxy: ScrollViewProxy) -> some View {
        let days = showsList ? [] : AOMDayRail.days(frame.entries.map(\.capturedAt))
        let showsRail = days.count > 2
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: AOMSpace.x3) {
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
                    // 9.3.1: what a full disk keeps from being stored. It was only
                    // written to the log, and gone after the next start.
                    if history.unwrittenCount > 0 {
                        AOMNotice(.warning, history.unwrittenCount == 1 ? "1 capture isn’t stored yet"
                                  : "\(history.unwrittenCount) captures aren’t stored yet",
                                  detail: "AOM couldn’t write to its history; the disk may be full. Save what you need to a file before AOM quits.") {
                            Button("Try Again") { history.writeAgain() }
                        }
                    } else if history.unavailableCount == 0, let problem = history.indexError {
                        AOMNotice(.warning, "Capture history couldn’t be saved",
                                  detail: "Captures made since are missing when AOM opens again. \(problem)") {
                            Button("Try Again") { history.writeAgain() }
                        }
                    } else if history.unavailableCount > 0, history.indexError != nil {
                        AOMNotice(.warning, "Capture history couldn’t be updated",
                                  detail: "Some captures are unavailable. Save new images separately; AOM checks again when it opens.") {
                            Button("Relaunch AOM") { AOMRelaunch.relaunch() }
                        }
                    } else if history.unavailableCount > 0 {
                        AOMNotice(.warning, history.unavailableCount == 1 ? "1 capture unavailable"
                                  : "\(history.unavailableCount) captures unavailable",
                                  detail: "AOM kept the history records and checks again when it opens.") {
                            Button("Relaunch AOM") { AOMRelaunch.relaunch() }
                        }
                    }
                    gallerySection(frame, focus: focus)
                    // The ruler's settings come after the captures they sit beside.
                    ScreenRulerSection()
                }
                .padding(.leading, AOMSpace.pageMargin)
                .padding(.trailing, showsRail ? AOMSpace.pageMargin + CaptureDayRail.width + AOMSpace.x2 : AOMSpace.pageMargin)
                // Room for the selection ring above the first row.
                .padding(.top, CaptureGalleryMetrics.gap)
                .padding(.bottom, AOMSpace.pageMargin)
            }
            .scrollIndicators(showsRail ? .hidden : .automatic)
            .aomScrollEdge()
            .overlay(alignment: .trailing) {
                if showsRail {
                    CaptureDayRail(days: days) { day in
                        guard frame.entries.indices.contains(day.first) else { return }
                        withAnimation(reduceMotion ? nil : AOMMotion.standardCurve) {
                            proxy.scrollTo(scrollTarget(frame.entries[day.first].id, in: frame), anchor: .top)
                        }
                    }
                    .padding(.trailing, AOMSpace.x3)
                }
            }
            // 9.3 (U8): the keys that count here; once something is chosen the
            // bar in this place has them.
            if !frame.entries.isEmpty, selection.chosen.isEmpty, !selection.isPicking {
                AOMKeyHints([.init(keys: "Space", title: "Select"), .init(keys: "↩", title: "Edit"),
                             .init(keys: "⌘Y", title: AOMVerb.quickLook.title), .init(keys: "⌘A", title: "Select All")])
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, AOMSpace.pageMargin)
                    .frame(minHeight: AOMSize.actionBarHeight)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// What the page holds, under its name in the toolbar (9.4): the timer and
    /// the rarer tools stand with the other ways to capture.
    private var pageSummary: String {
        let count = history.entries.count
        guard count > 0 else { return "Pictures, text and recordings of the screen" }
        let unsaved = searchResults.count(.unsaved)
        return unsaved > 0 ? "\(unsaved.formatted()) unsaved" : ""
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
                .help(showsInspector ? "Hide the selected capture's details (⌥⌘I)"
                                     : "Show the selected capture's size and file (⌥⌘I)")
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
                        Button("Select Captures") { choose() }
                            .disabled(filteredEntries.isEmpty || selection.isPicking)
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

    /// Every way to capture in one bar (9.4; six cards before, a third of the
    /// first screen with the title over them): each names itself and its keys,
    /// beside its icon where they fit a line, under its name where they don't,
    /// and in a narrow window the name alone stands under the icon. The timer
    /// and the rarer tools end it.
    private var captureTiles: some View {
        let shown = Self.tileIDs.compactMap { id in tools.first { $0.id == id } }
        return ViewThatFits(in: .horizontal) {
            toolBar(shown, .inline)
            toolBar(shown, .double)
            toolBar(shown, .compact)
            toolBar(shown, .stacked)
        }
        .padding(AOMSpace.x1)
        .aomCardBackground()
        .fixedSize(horizontal: false, vertical: true)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("capture.tiles", ["count": shown.count, "step": recordingSteps.first?.title ?? ""])
#endif
    }

    private enum ToolLook { case inline, double, compact, stacked }

    private func toolBar(_ shown: [Tool], _ look: ToolLook) -> some View {
        HStack(spacing: AOMSpace.x0_5) {
            ForEach(shown) { tile($0, look) }
            Rectangle().fill(AOMColor.hairline).frame(width: 1, height: AOMSpace.x6).padding(.horizontal, AOMSpace.x1)
                .accessibilityHidden(true)
            HStack(spacing: AOMSpace.x2) {
                selfTimerMenu
                moreMenu
            }
            .controlSize(.regular)
            .padding(.horizontal, AOMSpace.x1)
        }
    }

    private func tile(_ tool: Tool, _ look: ToolLook) -> some View {
        let stacked = look == .stacked
        let layout = stacked ? AnyLayout(VStackLayout(spacing: AOMSpace.x0_5)) : AnyLayout(HStackLayout(spacing: AOMSpace.x2))
        let words = look == .inline ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: AOMSpace.x2))
            : AnyLayout(VStackLayout(alignment: stacked ? .center : .leading, spacing: 0))
        return Button(action: tool.action) {
            layout {
                // Record's red is the light a camera shows, the only colour here.
                AOMTitleMark(tool.symbol, color: tool.id == "record" ? AOMTone.recording.color : AOMColor.text)
                    .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                words {
                    Text(stacked || look == .compact ? tool.short : tool.title).aomText(AOMFont.body.weight(.semibold), AOMColor.text)
                    if let step = tool.step {
                        Label(step.title, systemImage: "exclamationmark.triangle.fill").labelStyle(.titleAndIcon)
                            .aomText(stacked ? AOMFont.badge : AOMFont.callout, AOMColor.warningText)
                    } else if !stacked, look != .compact, let keys = tool.shortcut {
                        Text(keys).aomText(AOMFont.callout, AOMColor.textGuide)
                    }
                }
                .lineLimit(1)
                .fixedSize()
            }
            .padding(.horizontal, AOMSpace.x2)
            .frame(maxWidth: .infinity, minHeight: AOMSize.rowDetail)
            .contentShape(Rectangle())
        }
        .buttonStyle(AOMRowButtonStyle())
        .disabled(tool.disabled)
        .help(tool.help ?? (tool.shortcut.map { "\(tool.title) (\($0))" } ?? tool.title))
        .accessibilityLabel(tool.title)
        .accessibilityValue(tool.step?.title ?? tool.shortcut ?? "")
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
        let preview = CaptureLibraryPreview(in: frame.entries, selection: selection)
        return HStack(spacing: AOMSpace.x3) {
            AOMScopeBar(items: items, selection: $selectedFilter, accessibilityLabel: "Show")
                .layoutPriority(1)
            if selection.chosen.count > 1 {
                Button("Save \(selection.chosen.count)…") { save(chosenEntries) }
                    .disabled(savingSelection || chosenEntries.count != selection.chosen.count)
                    .help("Save the selected captures")
            } else if selection.single != nil {
                previewButton(preview)
            }
            ViewThatFits(in: .horizontal) {
                layoutPicker(compact: false)
                layoutPicker(compact: true)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(minHeight: AOMSize.rowSingle)
    }

    private func previewButton(_ preview: CaptureLibraryPreview?) -> some View {
        let hint = preview == nil ? (selection.chosen.count > 1 ? "Select just one capture to look at it" : "No capture to look at")
            : selection.single == nil ? "Show the first capture large (⌘Y)" : "Show the selected capture large (⌘Y)"
        return Button { look(preview) } label: {
            HStack(spacing: AOMSpace.x1) {
                Label(AOMVerb.quickLook.title, systemImage: AOMVerb.quickLook.symbol)
                AOMKeycap(text: "⌘Y").accessibilityHidden(true)
            }
        }
        .buttonStyle(AOMSoftButtonStyle())
        .fixedSize()
        .disabled(preview == nil)
        .help(hint)
        .accessibilityLabel(AOMVerb.quickLook.title)
        .accessibilityHint(hint)
    }

    /// The one that was asked for, or none when it is no longer there.
    private func look(_ preview: CaptureLibraryPreview?) {
        guard pageActivity.isActive, !studioView,
              let current = preview?.resolve(in: filteredEntries, selection: selection) else { return }
        view(current)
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

    // MARK: - Actions (9.3: one list for the bar, the menus and the keys)

    /// What the bar's words and buttons depend on.
    private struct BarKey: Equatable {
        let captures: CaptureSelectionSnapshot?
        let isPicking: Bool
        let isOnStage: Bool
        let isGone: Bool
        let isCopying: Bool
        let isSaving: Bool
    }

    private var barKey: BarKey {
        BarKey(captures: CaptureSelectionSnapshot(targets), isPicking: selection.isPicking, isOnStage: onStage,
               isGone: isGone(stageEntry), isCopying: copyingSelection, isSaving: savingSelection)
    }

    private var barContext: AOMBarContext? {
        let list = actionList(targets)
        guard list != nil || selection.isPicking else { return nil }
        let end: @MainActor () -> Void = { clearSelection(); galleryFocused = true }
        let isEnding = !onStage && (selection.isPicking || selection.chosen.count > 1)
        return AOMBarContext(title: list?.captures.title ?? "Select captures", details: list?.captures.details ?? [],
                             target: "Capture", actions: list?.actions ?? [], end: isEnding ? end : nil)
    }

    /// The stage looked for this recording's file and didn't find it.
    private func isGone(_ entry: CaptureHistoryEntry?) -> Bool {
        guard studioView, let entry, entry.kind == .videoRecording else { return false }
        return missingStageFile == CaptureReadingKey(entry)
    }

    /// What a right-click on `entry` or its "…" offers: about all the chosen
    /// ones when it is one of several.
    private func actions(on entry: CaptureHistoryEntry) -> [AOMBarAction] {
        let isOneOfSeveral = !onStage && selection.contains(entry.id) && selection.chosen.count > 1
        return actionList(isOneOfSeveral ? chosenEntries : [entry])?.actions ?? []
    }

    /// `entries`: in the gallery's order. Each action looks at them again: a
    /// menu can stay open over an edit, a search or a removal.
    private func actionList(_ entries: [CaptureHistoryEntry]) -> CaptureActionList? {
        guard let captures = CaptureSelectionSnapshot(entries) else { return nil }
        let ids = Set(entries.map(\.id)), stage = onStage
        let look: @MainActor (CaptureHistoryEntry) -> Void = { view($0) }
        let pick: @MainActor (CaptureHistoryEntry) -> Void = { choose($0) }
        return CaptureActionList(
            captures: captures,
            isPicked: selection.isPicking && ids.isSubset(of: selection.chosen),
            isGone: entries.count == 1 && isGone(entries.first),
            isCopying: copyingSelection, isSaving: savingSelection,
            page: CaptureActionList.Page(
                copy: { copy($0) }, save: { save($0) },
                look: stage ? nil : look, choose: stage ? nil : pick,
                remove: { requestRemoval($0) }, say: { toast.show($0, tone: $1) }),
            live: {
                guard pageActivity.isActive, onStage == stage else { return nil }
                let now = filteredEntries.filter { ids.contains($0.id) }
                guard captures.matches(now) else {
                    toast.show("The capture changed. Choose it again.", tone: .neutral)
                    return nil
                }
                return now
            })
    }

    /// What a double-click and Return do.
    private func edit(_ entry: CaptureHistoryEntry) {
        guard let action = actionList([entry])?.actions(only: CaptureActionList.edit).first, action.isEnabled else { return }
        action.run()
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

    /// Each period is a selection boundary within the current filtered view,
    /// not a command to copy, keep or remove everything from that day.
    private func periodHeading(_ group: CaptureLibraryTimeline.Group, library: CaptureGallerySearch.Library) -> some View {
        let total = group.range.count
        let selected = selection.chosen.isEmpty ? 0 : library.entries[group.range].reduce(0) {
            $0 + (selection.contains($1.id) ? 1 : 0)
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
                    guard pageActivity.isActive, !studioView else { return }
                    let live = gallerySearch.library(in: history.entries, query: query, scope: selectedFilter)
                    guard let ids = library.ids(of: group, live: live) else {
                        toast.show("Captures changed. Select the group again.", tone: .neutral)
                        return
                    }
                    selection.toggleGroup(ids, in: live.entries.map(\.id))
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
    private func gallerySection(_ library: CaptureGallerySearch.Library, focus: CaptureLibraryFocus?) -> some View {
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
                                        card(entry, asRow: true)
                                            .aomFocusRing(focus == .placeholder(entry.id), radius: AOMRadius.well)
                                        if entry.id != entries[group.range.upperBound - 1].id {
                                            AOMRowDivider(inset: AOMSpace.rowInset + CaptureGalleryMetrics.listWidth + AOMSpace.x3)
                                        }
                                    }
                                    .id(entry.id)
                                }
                            } header: {
                                periodHeading(group, library: library).padding(.vertical, AOMSpace.x1)
                            }
                        }
                    }
                } else {
                    let wall = wall(entries, timeline)
                    LazyVStack(alignment: .leading, spacing: CaptureGalleryMetrics.gap) {
                        ForEach(Array(zip(timeline.groups, wall.groups)), id: \.0.id) { group, lines in
                            Section {
                                ForEach(lines) { line in
                                    HStack(alignment: .top, spacing: CaptureGalleryMetrics.gap) {
                                        ForEach(Array(zip(entries[line.range], line.widths)), id: \.0.id) { entry, width in
                                            card(entry, size: CGSize(width: width, height: line.height))
                                                .aomFocusRing(focus == .placeholder(entry.id), radius: AOMRadius.well)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id(entries[line.range.lowerBound].id)
                                }
                            } header: {
                                periodHeading(group, library: library)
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
            .aomWindowPart(.list) { galleryFocused = true }
            .onKeyPress(phases: .down) { handleKey($0, entries: entries, timeline: timeline) }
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
                ContentUnavailableView.search(text: results.query) // Its button is under it, for the keys.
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

    /// Both representations offer the same actions.
    private func card(_ entry: CaptureHistoryEntry, asRow: Bool = false, size: CGSize = .zero) -> some View {
        let isChosen = selection.contains(entry.id)
        // A click can come after an edit, an eviction or a query change.
        let isShown = { pageActivity.isActive && !studioView && filteredEntries.contains { $0 === entry } }
        return CaptureCard(
            entry: entry,
            asRow: asRow,
            size: size,
            isSelected: isChosen,
            isFocused: galleryFocused,
            mark: selection.isPicking ? isChosen : isChosen && selection.chosen.count > 1 ? true : nil,
            isPicking: selection.isPicking,
            onSelect: { modifiers in
                guard isShown() else { return }
                selection.click(entry.id, command: modifiers.contains(.command), shift: modifiers.contains(.shift),
                                in: filteredEntries.map(\.id))
                galleryFocused = true
            },
            onDrag: { isShown() ? CaptureItemActions.dragProvider(entry) : NSItemProvider() },
            onEdit: { edit(entry) },
            own: { actionList([entry])?.actions(only: $0) ?? [] },
            actions: { actions(on: entry) })
    }

    // MARK: - Selection (7.48)

    /// Several are picked from here on, one after the other: `entry` is the
    /// first of them, or none yet. While they are being picked it is taken or
    /// left like by a click.
    private func choose(_ entry: CaptureHistoryEntry? = nil) {
        if let entry, selection.isPicking {
            selection.click(entry.id, in: filteredEntries.map(\.id))
        } else {
            selection.startPicking(with: entry?.id)
        }
        galleryFocused = true
    }

    private func selectAll() {
        selection.chooseAll(in: filteredEntries.map(\.id))
        galleryFocused = true
    }

    private func clearSelection() { selection.end() }

    /// ⌘Y: the capture large on the stage.
    private func view(_ entry: CaptureHistoryEntry) {
        selection = AOMListSelection(entry.id)
        studioView = true
    }

    // MARK: - Work

    /// One as a picture or its movie; several at once, saved ones as files and
    /// the rest as pictures.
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
                guard !Task.isCancelled else { return }
                guard pageActivity.isActive, !studioView else {
                    // 9.3.1: not on the page, where nobody would see it. It wasn't said at all.
                    GestureHUD.shared.show(title: "Nothing Copied", detail: "The gallery was left before the captures were ready.")
                    return
                }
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

    private func copy(_ entry: CaptureHistoryEntry) {
        // The hovered card need not be selected. Validate the original
        // selection and that exact visible card, not merely its reusable ID.
        let chosen = selection.chosen, stage = studioView
        CapturePreviewActions.copyReporting(entry, isCurrent: {
            guard pageActivity.isActive, studioView == stage, selection.chosen == chosen else { return false }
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

    /// To the export folder, or where the panel says, as Capture Settings asks;
    /// the card then reads as saved.
    private func save(_ entries: [CaptureHistoryEntry]) {
        guard entries.count > 1 else {
            if let entry = entries.first { CapturePreviewActions.save(entry) }
            return
        }
        guard !savingSelection else { return }
        savingSelection = true
        CapturePreviewActions.save(entries) { savingSelection = false }
    }

    /// Keyboard, pointer and VoiceOver all stage the same review. No cache
    /// is retired and no selection moves until the user confirms.
    private func requestRemoval(_ entries: [CaptureHistoryEntry]) {
        guard let first = entries.first else { return }
        pendingRemoval = entries.count > 1 ? CaptureRemovalReview(selection: entries) : CaptureRemovalReview(single: first)
    }

    private func confirmRemoval(_ review: CaptureRemovalReview) {
        guard review.stillMatches(history.entries) else {
            toast.show("History changed. Nothing was removed.", tone: .neutral)
            return
        }
        guard let ids = review.selectionIDs ?? review.singleID.map({ [$0] }) else {
            history.removeAll()
            clearSelection()
            focusAfterRemoval(remaining: 0)
            toast.show(history.unavailableCount > 0 ? "Available captures removed. Unavailable records kept." : "Capture history cleared")
            return
        }
        let going = Set(ids)
        guard ids.count == 1 || going == Set(chosenEntries.map(\.id)) else {
            toast.show("Selection changed. Nothing was removed.", tone: .neutral)
            return
        }
        let single = ids.count == 1 ? history.entries.first { $0.id == ids[0] } : nil
        let order = filteredEntries.map(\.id)
        // The keys land on the capture that takes its place, else on the last.
        selection.remove(going, from: order)
        withAnimation(reduceMotion ? nil : AOMMotion.standardCurve) { history.removeFromHistory(going) }
        focusAfterRemoval(remaining: order.filter { !going.contains($0) }.count)
        if let single {
            toast.show(single.hasExternalCopy ? "Removed from history. Saved files were not changed."
                                              : "Removed “\(single.displayName)” from history")
        } else {
            toast.show("Removed \(going.count) captures from history. Saved files were not changed.")
        }
    }

    /// 7.36: the keyboard stays with the captures — on the neighbour now
    /// selected, or on the empty state's action once none is left.
    private func focusAfterRemoval(remaining: Int) {
        galleryFocused = CaptureStageKeys.focusAfterDelete(remaining: remaining) == .captures
        if !galleryFocused { DispatchQueue.main.async { emptyActionFocused = true } }
    }

    // MARK: - Keys

    /// The arrows move, Space picks (⇧ takes all up to it), Esc goes out one
    /// level. Every other key belongs to an action, and is looked up in the
    /// list the bar and the menu are made from.
    private func handleKey(_ press: KeyPress, entries: [CaptureHistoryEntry],
                           timeline: CaptureLibraryTimeline? = nil) -> KeyPress.Result {
        // 7.34: the stage keeps this handler while a search or filter shows no
        // capture; with nothing listed every key falls through.
        guard pageActivity.isActive, !entries.isEmpty,
              (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return .ignored }
        let modifiers = press.modifiers.intersection([.command, .option, .control, .shift])
        // The timeline belongs to this exact render order. A key event
        // queued before a refresh must not navigate or act on a replacement.
        guard entries.elementsEqual(filteredEntries, by: { $0 === $1 }) else { return .ignored }
        let key = press.shortcutKey
        if studioView, let result = handleStageKey(press, key, modifiers) { return result }
        let order = entries.map(\.id)
        switch key {
        case .escape:
            // 7.40.2: Esc goes out one level at a time, as on every page.
            return modifiers.isEmpty && !studioView && selection.end() ? .handled : .ignored
        case .leftArrow, .rightArrow, .upArrow, .downArrow:
            guard modifiers.isEmpty || modifiers == .shift && !studioView else { return .ignored }
            let index = (studioView ? stageEntry?.id : selection.cursor).flatMap { order.firstIndex(of: $0) }
            selection.move(to: order[target(of: key, from: index, count: order.count, timeline: timeline)],
                           extending: modifiers == .shift, in: order)
            return .handled
        case .space:
            guard modifiers.isEmpty || modifiers == .shift else { return .ignored }
            selection.pick(extending: modifiers == .shift, in: order)
            return .handled
        case .return:
            guard modifiers.isEmpty, !selection.isPicking, let entry = currentEntry else { return .ignored }
            edit(entry)
            return .handled
        default:
            if modifiers == .command, key == "a", !studioView {
                selectAll()
                return .handled
            }
            // The first one when none is chosen: looking does nothing to it.
            if modifiers == .command, key == "y", let preview = CaptureLibraryPreview(in: entries, selection: selection) {
                look(preview)
                return .handled
            }
            return actionList(targets)?.actions.answer(press) == true ? .handled : .ignored
        }
    }

    /// 7.36: the stage's zoom and pan from the keyboard, and the ways back to
    /// the gallery (7.48: at Fit; the zoom answers Esc first). Nil: the key is
    /// for something else.
    private func handleStageKey(_ press: KeyPress, _ key: KeyEquivalent, _ modifiers: SwiftUI.EventModifiers) -> KeyPress.Result? {
        if let zoom = CaptureStageKeys.zoom(for: press.characters, key: press.key, modifiers: modifiers, actualSize: stageActualSize) {
            withAnimation(reduceMotion ? nil : AOMMotion.standardCurve) { stageActualSize = zoom }
            if !zoom { stagePan = .zero }
            return .handled
        }
        if stageActualSize, let delta = CaptureStageKeys.pan(for: press.key, modifiers: modifiers) {
            stagePan = CGSize(width: stagePan.width + delta.width, height: stagePan.height + delta.height)
            return .handled
        }
        let goesBack = modifiers.isEmpty && (press.key == .escape || press.key == .space)
            || modifiers == .command && key == "y"
        guard goesBack else { return nil }
        studioView = false
        return .handled
    }

    /// Where an arrow goes: up and down by the rows of the grid.
    private func target(of key: KeyEquivalent, from index: Int?, count: Int, timeline: CaptureLibraryTimeline?) -> Int {
        guard let index else { return 0 }
        if let timeline, key == .upArrow || key == .downArrow {
            return showsList || onStage ? timeline.verticalTarget(from: index, columns: 1, down: key == .downArrow)
                : wall(filteredEntries, timeline).vertical(from: index, down: key == .downArrow)
        }
        let isBack = key == .upArrow || key == (layoutDirection == .rightToLeft ? .rightArrow : .leftArrow)
        return min(count - 1, max(0, index + (isBack ? -1 : 1)))
    }
}

/// Which capture Quick Look is about to show large: the chosen one, or the
/// first while none is. A choice nobody sees any more, and several, must never
/// turn into the first one.
struct CaptureLibraryPreview {
    private let selection: AOMListSelection<UUID>
    private let key: CaptureReadingKey

    init?(in entries: [CaptureHistoryEntry], selection: AOMListSelection<UUID>) {
        guard let item = Self.candidate(in: entries, selection) else { return nil }
        self.selection = selection
        key = CaptureReadingKey(item)
    }

    func resolve(in entries: [CaptureHistoryEntry], selection: AOMListSelection<UUID>) -> CaptureHistoryEntry? {
        guard selection == self.selection, let item = Self.candidate(in: entries, selection),
              CaptureReadingKey(item) == key else { return nil }
        return item
    }

    private static func candidate(in entries: [CaptureHistoryEntry], _ selection: AOMListSelection<UUID>) -> CaptureHistoryEntry? {
        guard !selection.chosen.isEmpty else { return entries.first }
        return selection.single.flatMap { id in entries.first { $0.id == id } }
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
        let kept: Bool
        /// 7.53.7 (A23): the copy-state generation the Unsaved scope was
        /// built from; a file deleted in Finder moves it, so the scope and
        /// its count follow the badges.
        let copies: Int
        /// Moves with the file too: comparing the addresses of every capture for
        /// every consumer was most of the work (9.3.1).
        let copyRevision: Int

        func represents(_ other: CaptureHistoryEntry) -> Bool {
            entry === other && kept == other.isPinned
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

        func focus(_ selection: AOMListSelection<UUID>) -> CaptureLibraryFocus? {
            let visible = selection.cursor.flatMap { id in entries.contains(where: { $0.id == id }) ? id : nil }
            return CaptureLibraryFocus.target(selected: visible, first: entries.first?.id, isPicking: selection.isPicking)
        }

        /// The ranges describe this render only. Refuse replaced or reordered
        /// items, filter changes and a date boundary that moved the heading.
        func ids(of group: CaptureLibraryTimeline.Group, live: Self) -> [UUID]? {
            guard timeline.groups.contains(group), live.timeline.groups.contains(group),
                  entries.elementsEqual(live.entries, by: { $0 === $1 }) else { return nil }
            return entries[group.range].map(\.id)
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
                sources.append(Source(entry: entry, kept: entry.isPinned,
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
struct CaptureSelectionSnapshot: Equatable {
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
    /// Beside the title in the bar, the one that says most first.
    let details: [String]
    var count: Int { items.count }
    var single: Item? { items.count == 1 ? items.first : nil }
    var allKept: Bool { items.allSatisfy(\.kept) }
    /// Each has a file of its own.
    var allSaved: Bool { items.allSatisfy { $0.file != nil } }
    var unsaved: Int { items.lazy.filter(\.canSaveImage).count }
    var recordings: Int { items.lazy.filter(\.recording).count }
    var missingRecording: Bool { items.contains { $0.recording && $0.file == nil } }

    init?(_ entries: [CaptureHistoryEntry]) {
        guard let first = entries.first else { return nil }
        let rows = entries.map(Item.init)
        items = rows
        guard rows.count > 1 else {
            title = first.displayName
            let file = rows[0].file?.lastPathComponent ?? (rows[0].recording ? "Recording file unavailable" : "Not saved")
            details = [file, "\(first.pixelWidth) × \(first.pixelHeight)", first.capturedAt.formatted(date: .abbreviated, time: .shortened)]
            return
        }
        title = "\(rows.count.formatted()) captures"
        guard !rows.contains(where: { $0.recording && $0.file == nil }) else {
            details = ["A recording file is unavailable"]
            return
        }
        let unsaved = rows.filter(\.canSaveImage).count, kept = rows.filter(\.kept).count
        details = [unsaved > 0 ? "\(unsaved.formatted()) not saved" : nil, kept > 0 ? "\(kept.formatted()) kept" : nil].compactMap { $0 }
    }

    func matches(_ current: [CaptureHistoryEntry]) -> Bool {
        current.count == items.count && current.map(Item.init) == items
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
/// first arrow selects the same item that Tab previously highlighted. While
/// several are picked the cue goes ahead of what is chosen.
enum CaptureLibraryFocus: Equatable {
    case placeholder(UUID)
    case selected(UUID)

    static func target(selected: UUID?, first: UUID?, isPicking: Bool = false) -> Self? {
        guard let first else { return nil }
        if let selected { return isPicking ? .placeholder(selected) : .selected(selected) }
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
/// the picture on its well with the most used actions over it on hover, the
/// name and its kind, size and time under it, and "…" with all of them.
private struct CaptureCard: View {
    let entry: CaptureHistoryEntry
    let asRow: Bool
    /// The picture's place in its line; a row has none.
    let size: CGSize
    @State private var isHovered = false
    @State private var isMenuOpen = false
    let isSelected: Bool
    let isFocused: Bool
    /// A circle on its picture, with a check when it is chosen: on those that
    /// are chosen with others, and on all of them while they are being picked.
    var mark: Bool?
    var isPicking = false
    @Environment(\.controlActiveState) private var activeState
    let onSelect: (NSEvent.ModifierFlags) -> Void
    let onDrag: () -> NSItemProvider
    let onEdit: () -> Void
    /// Some of what can be done to this one, whatever else is chosen.
    let own: @MainActor (Set<AOMVerb>) -> [AOMBarAction]
    /// The menu.
    let actions: @MainActor () -> [AOMBarAction]

    private var isVideo: Bool { entry.kind == .videoRecording }
    /// An image that is only in history can be saved from the card.
    private var canSave: Bool { !entry.hasExternalCopy && !isVideo }

    var body: some View {
        interactiveObject
            .accessibilityElement(children: .contain)
            .accessibilityLabel(accessibilityText)
            .accessibilityAddTraits(.aomSelected(isSelected, base: .isButton))
            .accessibilityAction(.default) { onSelect([]) }
            .accessibilityActions { AOMSpokenActions(actions) }
            // The plate of a row draws the ring itself.
            .aomActionMenu(ring: isSelected || asRow ? nil : AOMRadius.well, isOpen: $isMenuOpen) { actions().asCaptureMenu }
            .help(details)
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
                VStack(alignment: .leading, spacing: AOMSpace.x1) {
                    picture
                    footer
                }
                .frame(width: size.width)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
        // One recogniser: the first click selects at once (⌘ and ⇧ add to
        // the selection), the second annotates.
        .onTapGesture {
            let event = NSApp.currentEvent
            // While several are picked the second click would take it back.
            if (event?.clickCount ?? 1) >= 2 { if !isPicking { onEdit() } }
            else { onSelect(event?.modifierFlags ?? []) }
        }
        .onHover { isHovered = $0 }
        .aomAnimation(.hover, value: isHovered)
        .onDrag(onDrag)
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
            AOMRowActions(target: "Capture", symbols: own(CaptureActionList.row), actions: actions)
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x2)
        // 8.9 (R-13): list rows show only the selection fill.
        .background { AOMRowPlate(selected: isSelected, ringed: isMenuOpen, inset: AOMSpace.x1) }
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
            .overlay(alignment: .topTrailing) { AOMPickMark(isPicked: mark).padding(AOMSpace.x0_5) }
            .accessibilityHidden(true)
    }

    /// The capture itself, in its own proportions (9.4), the badges, and the
    /// actions over it on hover. Only a page many screens long is cut, at its
    /// foot, and only a very wide strip stands in a well.
    private var picture: some View {
        let shape = RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
        let isStrip = entry.pixelHeight > 0 && Double(entry.pixelWidth) / Double(entry.pixelHeight) > AOMPictureWall.shapes.upperBound
        return CaptureThumbnailView(entry: entry, interpolation: .high, contentMode: isStrip ? .fit : .fill)
        .frame(width: size.width, height: size.height, alignment: isStrip ? .center : .top)
        .background(AOMColor.sunken)
        .clipShape(shape)
        .overlay { shape.strokeBorder(AOMColor.hairline, lineWidth: 0.5) }
        .overlay {
            // Around the picture, as around every object that is chosen.
            if isSelected {
                RoundedRectangle(cornerRadius: AOMRadius.well + 3, style: .continuous)
                    .strokeBorder(activeState == .inactive || !isFocused ? AOMColor.openTick : AOMColor.text, lineWidth: 2)
                    .padding(-3)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .topLeading) {
            ViewThatFits(in: .horizontal) {
                badges(compact: false)
                badges(compact: true)
            }
            .padding(AOMSpace.x2)
            .padding(.trailing, mark == nil ? 0 : AOMIcon.hitArea)
        }
        .overlay(alignment: .topTrailing) { AOMPickMark(isPicked: mark).padding(AOMSpace.x2) }
        .overlay(alignment: .bottom) {
            // Accelerators only: every one of these is also in the menu (b.4,
            // nothing exists only on hover). A click picks while they are
            // being picked, wherever it lands.
            if isHovered, !isPicking {
                hoverActions
                    .padding(.bottom, AOMSpace.x2)
                    .transition(.opacity)
            }
        }
    }

    /// 7.48: the most used ones as one plate over the picture (CleanShot's
    /// overlay). Opaque, so it reads on any capture (no material over media in
    /// a scrolling grid).
    private var hoverActions: some View {
        HStack(spacing: AOMSpace.x0_5) {
            ForEach(own(CaptureActionList.plate).filter { $0.isEnabled && !($0.verb == .showInFinder && canSave) }) { action in
                hoverButton(action)
            }
        }
        .padding(AOMSpace.x0_5)
        .background(AOMColor.raised, in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous).strokeBorder(AOMColor.hairline, lineWidth: 0.5))
        .aomCardShadow()
    }

    /// The name and when it was taken, on one line under the picture: the
    /// picture says the rest. Its kind and size are in the tip, the list, the
    /// inspector and what VoiceOver reads; the menu is at its end.
    private var footer: some View {
        HStack(spacing: AOMSpace.x1) {
            Text(entry.displayName)
                .aomText(AOMFont.callout.weight(.medium), AOMColor.text)
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)
            ViewThatFits(in: .horizontal) {
                Text(AOMRelativeTime.string(entry.capturedAt)).fixedSize()
                Color.clear.frame(width: 0, height: 0)
            }
            .aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
            .accessibilityLabel(metadataLine)
            .help(metadataLine)
            Spacer(minLength: 0)
            if isHovered || isMenuOpen || isSelected { AOMActionsButton("Capture Actions", actions) }
        }
        .frame(height: AOMIcon.hitArea)
        .padding(.leading, AOMSpace.x0_5)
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

    private func hoverButton(_ action: AOMBarAction) -> some View {
        Button { action.run() } label: {
            Image(systemName: action.identity.symbol)
                .aomText(AOMFont.callout.weight(.semibold), AOMColor.text)
                .frame(width: AOMIcon.hitArea + AOMSpace.x1, height: AOMIcon.hitArea)
                .contentShape(Rectangle())
        }
        .buttonStyle(CaptureHoverActionStyle())
        .help([action.title, action.keysText.map { "(\($0))" }].compactMap { $0 }.joined(separator: " "))
        .accessibilityLabel(action.title)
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
                .background(configuration.isPressed ? AOMFill.page(.pressed) : hovering ? AOMFill.page(.raised) : .clear,
                            in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
                .aomPressDip(configuration.isPressed)
                .onHover { hovering = $0 }
                .aomAnimation(.hover, value: hovering)
        }
    }
}

// MARK: - Gallery metrics

/// Gallery sizes the shared scale has no token for.
private enum CaptureGalleryMetrics {
    static let listWidth: CGFloat = 64
    static let listHeight: CGFloat = 40
    /// About how high a line of pictures is at the small, medium and large
    /// sizes: a 1320 pt window shows four or five medium ones across.
    static let lineHeight: [Double] = [104, 164, 248]
    /// 7.48: between the cards, so their shadows and rings have room.
    static let gap: CGFloat = AOMSpace.x3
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
/// tall scrolling capture fits whole). Its name, its size and what can be done
/// to it are in the bar (9.3). Double-click annotates.
private struct CaptureStage: View {
    let entry: CaptureHistoryEntry
    let image: CGImage?
    let fileMissing: Bool
    let onEdit: () -> Void
    let actions: @MainActor () -> [AOMBarAction]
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
        ZStack {
            RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous).fill(Self.mat)
            CaptureStageCanvas(entry: entry, actualSize: $actualSize, pan: $pan, onEdit: onEdit) { picture }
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
        .accessibilityActions { AOMSpokenActions(actions) }
        .aomActionMenu { actions().asCaptureMenu }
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
    let actions: @MainActor (CaptureHistoryEntry) -> [AOMBarAction]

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
                        shape.strokeBorder(active ? AOMColor.text : AOMColor.textGuide, lineWidth: 2)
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
            if (NSApp.currentEvent?.clickCount ?? 1) >= 2 { onEdit(entry) } else { onSelect(entry) }
        }
        // As the Library's cards do: drag a frame into the Finder or an app.
        .onDrag { CaptureItemActions.dragProvider(entry) }
        .accessibilityElement(children: .ignore)
        // 7.41 (C2): thirteen frames were thirteen "Area" buttons.
        .accessibilityLabel(entry.filmstripName)
        .accessibilityValue("\(position) of \(entries.count)")
        .accessibilityAddTraits(.aomSelected(selected, base: .isButton))
        .accessibilityAction { onSelect(entry) }
        .accessibilityActions { AOMSpokenActions { actions(entry) } }
        .aomActionMenu(ring: selected ? nil : AOMRadius.well) { actions(entry).asCaptureMenu }
        .help("\(entry.filmstripName), \(position) of \(entries.count)")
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

    @Environment(\.displayScale) private var displayScale

    /// 9.6.2: a pixel of it on one of the display it is looked at on. It went
    /// by the display it was taken on, which halved it on an ordinary one.
    private var contentSize: CGSize {
        guard entry.pixelWidth > 0, entry.pixelHeight > 0 else { return entry.pointSize }
        let scale = max(1, displayScale)
        return CGSize(width: CGFloat(entry.pixelWidth) / scale, height: CGFloat(entry.pixelHeight) / scale)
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
