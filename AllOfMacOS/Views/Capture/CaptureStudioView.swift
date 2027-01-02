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
            .frame(width: AOMSize.inspectorIdeal)
            .aomPaneLine()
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
                    AOMInspectorRow("Captured", text: entry.capturedAt.aomStamp)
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
                    keepingLine(frame)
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
        return count == 1 ? "1 capture in history" : "\(count.formatted()) captures in history"
    }

    // MARK: - Toolbar (the page's views and settings; the modes are in the bar)

    private func keys(_ action: CaptureShortcutAction) -> String {
        CaptureShortcuts.shared.shortcut(for: action).map { "  \($0.displayString)" } ?? ""
    }

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .automatic) {
            if studioView {
                Button("Capture Area", systemImage: "viewfinder") { CaptureCoordinator.shared.captureArea() }
                    .help("Start a new capture without closing this preview")
            }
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

        /// Under the name of one without keys.
        var about: String {
            switch id {
            case "area": "Drag a frame"
            case "window": "Click a window"
            case "fullScreen": "This display"
            case "scrolling": "A long page"
            case "text": "Copies words"
            default: "Video or GIF"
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

    /// Common commands stay on the primary strip, or its named mode menu.
    /// The other tools remain under More Tools.
    static let tileIDs = ["area", "window", "fullScreen", "scrolling", "text", "record"]
    static let screenshotModeIDs = ["window", "fullScreen", "scrolling"]
    static let persistentActionIDs = ["area", "text", "record"]

    /// A compact command strip, not a dashboard of six equal cards. Give
    /// the image library its vertical space. At narrow widths group only
    /// related screenshot modes, leaving capture, text, and recording labelled.
    private var captureTiles: some View {
        let shown = Self.tileIDs.compactMap { id in tools.first { $0.id == id } }
        return VStack(alignment: .leading, spacing: AOMSpace.x2) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AOMSpace.x2) {
                    ForEach(shown) { tool in command(tool) }
                    selfTimerMenu
                    moreMenu
                }.fixedSize()
                HStack(spacing: AOMSpace.x2) {
                    if let area = shown.first { command(area) }
                    screenshotModes(shown)
                    ForEach(shown.filter { Self.persistentActionIDs.dropFirst().contains($0.id) }) { command($0) }
                    selfTimerMenu
                    moreMenu
                }.fixedSize()
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    HStack(spacing: AOMSpace.x2) {
                        if let area = shown.first { command(area) }
                        screenshotModes(shown)
                        selfTimerMenu
                    }
                    HStack(spacing: AOMSpace.x2) {
                        ForEach(shown.filter { Self.persistentActionIDs.dropFirst().contains($0.id) }) { command($0) }
                        moreMenu
                    }
                }
            }
            if let step = recordingSteps.first, !recordingService.isRecording {
                Label(step.title + " · Choose Set Up Recording to continue", systemImage: "exclamationmark.triangle")
                    .aomText(AOMFont.callout, AOMColor.warningText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("capture.tiles", ["count": shown.count, "step": recordingSteps.first?.title ?? ""])
#endif
    }

    private func screenshotModes(_ shown: [Tool]) -> some View {
        Menu {
            ForEach(shown.filter { Self.screenshotModeIDs.contains($0.id) }) { tool in
                Button(action: tool.action) { Label(tool.title, systemImage: tool.symbol) }
            }
        } label: { Label("Screenshot Modes", systemImage: "rectangle.on.rectangle") }
            .menuStyle(.aomSoft)
            .accessibilityLabel("Screenshot Modes")
            .help("Capture a window, full screen, or scrolling page")
    }

    @ViewBuilder private func command(_ tool: Tool) -> some View {
        if tool.id == "area" {
            Button(action: tool.action) { Label(tool.title, systemImage: tool.symbol) }
                .aomPrimaryButton()
                .help(tool.shortcut.map { "\(tool.title) (\($0))" } ?? tool.about)
                .accessibilityLabel(tool.title)
                .accessibilityHint(tool.about)
        } else {
            Button(action: tool.action) {
                Label(tool.step != nil ? "Set Up Recording" : tool.title,
                      systemImage: tool.step == nil ? tool.symbol : "exclamationmark.triangle")
            }
            .buttonStyle(AOMSoftButtonStyle())
            .disabled(tool.disabled)
            .help(tool.help ?? (tool.shortcut.map { "\(tool.title) (\($0))" } ?? tool.about))
            .accessibilityLabel(tool.step != nil ? "Set Up Recording" : tool.title)
            .accessibilityValue(tool.step?.title ?? "")
            .accessibilityHint(tool.shortcut ?? tool.about)
        }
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
            Label("\(selfTimerInterval) s", systemImage: "timer")
        }
        .menuStyle(.aomSoft)
        .fixedSize()
        .accessibilityLabel("Self-Timer")
        .accessibilityValue("\(selfTimerInterval) seconds")
        .help("Self-Timer: capture an area after \(selfTimerInterval) seconds")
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
            Label("More Tools", systemImage: "ellipsis.circle")
        }
        .menuStyle(.aomSoft)
        .accessibilityLabel("More capture tools")
        .help("All-In-One, QR Code, Measure Screen and more")
    }

    /// One click per size or List, even at the minimum. Abbreviate the sizes,
    /// then Quick Look's name, before any scope is cut off; choosing a layout
    /// never changes the query.
    private func filterBar(_ frame: CaptureGallerySearch.Library) -> some View {
        let items = CaptureFilter.allCases.map { filter in
            AOMScopeItem(id: filter, title: filter.rawValue, symbol: filter.symbol, count: frame.results.count(filter))
        }
        let preview = CaptureLibraryPreview(in: frame.entries, selection: selection)
        return VStack(alignment: .leading, spacing: AOMSpace.x1) {
            Text("Capture Library")
                .aomText(AOMFont.section, AOMColor.text)
                .accessibilityAddTraits(.isHeader)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AOMSpace.x3) {
                    AOMScopeBar(items: items, selection: $selectedFilter, accessibilityLabel: "Filter captures")
                        .layoutPriority(1)
                    libraryActions(preview, compact: false)
                }
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    AOMScopeBar(items: items, selection: $selectedFilter, accessibilityLabel: "Filter captures", wrapsLabels: true)
                    HStack { Spacer(); libraryActions(preview, compact: true) }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func libraryActions(_ preview: CaptureLibraryPreview?, compact: Bool) -> some View {
        HStack(spacing: AOMSpace.x2) {
            if !selection.isPicking, selection.chosen.count <= 1 {
                Button("Select") { choose() }
                    .buttonStyle(AOMSoftButtonStyle())
                    .disabled(filteredEntries.isEmpty)
                    .accessibilityLabel("Select captures")
                    .help("Choose several captures to save or remove")
            }
            previewButton(preview, compact: false)
            layoutPicker(compact: compact)
        }
        .fixedSize()
    }

    /// 9.16.0: from "N captures have no file" straight to choosing them, and
    /// from the chosen ones to saving or removing them, beside the captures.
    @ViewBuilder private func keepingLine(_ frame: CaptureGallerySearch.Library) -> some View {
        let unsaved = frame.results.count(.unsaved)
        let isChoosing = selection.isPicking || selection.chosen.count > 1
        if unsaved > 0 || isChoosing {
            CaptureKeepingLine(
                keeping: CaptureKeeping(unsaved: unsaved), chosen: CaptureSelectionSnapshot(chosenEntries),
                isPicking: isChoosing, isSaving: savingSelection,
                select: {
                    selectedFilter = .unsaved
                    let ids = searchResults.entries(in: .unsaved).map(\.id)
                    selection.startPicking(with: nil)
                    selection.chooseAll(in: ids)
                    galleryFocused = true
                },
                save: { save(chosenEntries) }, remove: { requestRemoval(chosenEntries) },
                end: { clearSelection(); galleryFocused = true })
        }
    }

    private func previewButton(_ preview: CaptureLibraryPreview?, compact: Bool) -> some View {
        let hint = preview == nil ? (selection.chosen.count > 1 ? "Select just one capture to look at it" : "No capture to look at")
            : selection.single == nil ? "Show the first capture large (⌘Y)" : "Show the selected capture large (⌘Y)"
        return Button { look(preview) } label: {
            HStack(spacing: AOMSpace.x1) {
                if compact {
                    Image(systemName: AOMVerb.quickLook.symbol)
                } else {
                    Label(AOMVerb.quickLook.title, systemImage: AOMVerb.quickLook.symbol)
                    AOMKeycap(text: "⌘Y").accessibilityHidden(true)
                }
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
