import AOMCore
import AppKit
import AVKit
import CoreImage
import SwiftUI
import UniformTypeIdentifiers

/// Non-destructive MP4 trimming and short animated-GIF export from Capture History.
///
/// Laid out as a standard page: the preview, then one section per job (trim,
/// cut sequence, zoom, background, cursor, clicks, shortcut and camera layers,
/// output, export), each a card of rows, so every option sits with the ones
/// it works with.
struct RecordingExportEditor: View {
    let source: URL
    var onClose: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    /// The camera's own movie, open while it is shown.
    @State private var camera: AOMStudioCameraFrames?
    @State private var savingSoon: Task<Void, Never>?
    @State private var pointer = SmoothedPointer()

    /// The pointer's path as it was smoothed last. 9.2: up to 60,000 points
    /// went through the filter with every drawing of the editor.
    private final class SmoothedPointer {
        private var made: (count: Int, smoothing: Double, points: [AOMCursorPoint])?

        func points(of track: AOMCursorTrack?, smoothing: Double) -> [AOMCursorPoint] {
            let points = track?.points ?? []
            if let made, made.count == points.count, made.smoothing == smoothing { return made.points }
            let smooth = AOMOneEuroFilter.filter(points, smoothing: smoothing)
            made = (points.count, smoothing, smooth)
            return smooth
        }
    }
    @State private var duration = 0.0
    @State private var start = 0.0
    @State private var end = 0.0
    @State private var fps = 8
    /// GIF options (3.3.3); shared with the recording settings.
    @AppStorage(CaptureSettings.RecordingKey.gifMaxDimension) private var gifSize = 960
    @AppStorage(CaptureSettings.RecordingKey.gifLoops) private var gifLoops = true
    @State private var muteAudio = false
    @State private var quality: RecordingExportService.StudioQuality = .high
    @State private var previewPlayer: AVPlayer?
    @State private var loadFailed = false
    @State private var projectFile: AOMStudioProjectFile?
    @State private var savedDraft: AOMStudioProject?
    @State private var draftClipID = UUID()
    @State private var audioTrackCount: Int?
    @State private var embeddedTrack: AOMCursorTrack?
    @State private var missingPicture = false
    @State private var zoomKeyframes: [AOMStudioZoomKeyframe] = []
    @State private var zoomAt = 0.0
    @State private var zoomLevel = 1.6
    @State private var focusX = 0.5
    @State private var focusY = 0.5
    @State private var background = AOMVideoBackground()
    @State private var motionBlurRadius = 0.0
    @State private var editableCursorTrack: AOMCursorTrack?
    @State private var includeSmoothedCursor = true
    @State private var cursorSize = 1.0
    @State private var isExporting = false
    @State private var status = ""
    /// The status line's tone: a failure reads as one (3.3 showed "Export
    /// failed" in grey, and every message green after one export).
    @State private var statusTone: AOMTone = .neutral
    /// Sources with an export running; the window refuses to close meanwhile.
    static var exporting: Set<URL> = []
    @State private var resultURL: URL?
    @State private var clips: [AOMStudioClip] = []
    @State private var cuttingSilences = false
    /// Reading the sound, ended with the window.
    @State private var listening: Task<Void, Never>?
    @State private var silenceStrength = 1
    /// 7.23: pauses found in the sound (source time), drawn hatched on the strip.
    @State private var silenceMarks: [ClosedRange<Double>] = []
    /// How loud it is all along, read once: another strength looks at it again.
    @State private var levels: [Float] = []
    /// Pauses that were clicked away on the timeline.
    @State private var sparedPauses: Set<Int> = []
    @State private var showsCuts = false
    @StateObject private var playhead = RecordingPlayhead()
    @Environment(\.undoManager) private var undoManager
    /// What Undo goes back to: the edits as they were when the hand last let go.
    @State private var settled: Edits?
    @State private var isPuttingBack = false
    @State private var findingPauses = false
    /// 7.23: the camera layer fades out for pauses of 1.4 s or more.
    @State private var cameraHidden: [[Double]] = []
    @State private var cursorSmoothing = 0.5
    @State private var zoomLength = 3.0
    @State private var followCursor = false
    @State private var outputAspect: AOMStudioAspect = .source
    @State private var outputResolution: AOMStudioResolution = .source
    @State private var cursorStyle: AOMStudioCursorStyle = .arrow
    @State private var showRipples = true
    @State private var clickStyle = AOMClickStyle.legacy
    @State private var highlightOn = false
    @State private var highlight = AOMCursorHighlight()
    @State private var showKeys = true
    @State private var keyScale = 1.0
    @State private var keyY = 0.9
    @State private var keyStyle: AOMKeystrokeStyle = .dark
    @State private var showCamera = true
    @State private var cameraSize = 0.24
    @State private var cameraX = 0.84
    @State private var cameraY = 0.84
    @State private var cameraRoundness = 0.18
    @State private var keyEvents: [AOMKeystrokeEvent] = []
    @State private var editingKeyframeID: UUID?
    @State private var previewIsSequence = false

    private var exportClips: [AOMStudioClip] { clips.isEmpty ? [AOMStudioClip(start: start, end: end)] : clips }
    private var outputDuration: Double { exportClips.reduce(0) { $0 + $1.duration } }

    /// The parts as the timeline shows them; one that was never split has a name too.
    private var parts: [AOMStudioClip] { clips.isEmpty ? [AOMStudioClip(id: draftClipID, start: start, end: end)] : clips }

    /// The pauses that would be cut now.
    private var pausesToCut: [ClosedRange<Double>] { silenceMarks.enumerated().filter { !sparedPauses.contains($0.offset) }.map(\.element) }

    private func setParts(_ next: [AOMStudioClip]) {
        restoreSourcePreview()
        if clips.isEmpty, next.count == 1 {
            (start, end) = (next[0].start, next[0].end)
        } else {
            clips = next
        }
        saveSoon()
    }

    // MARK: Undo

    /// Everything a person changes here.
    private struct Edits: Equatable {
        var start: Double, end: Double
        var clips: [AOMStudioClip]
        var settings: AOMStudioSettings
        var muteAudio: Bool

        func name(since old: Edits) -> String {
            if (start, end) != (old.start, old.end) || clips != old.clips { return "Cut" }
            if settings.keyframes != old.settings.keyframes { return "Zoom Edit" }
            if settings.keystrokes != old.settings.keystrokes { return "Shortcut Edit" }
            return "Change"
        }
    }

    private var edits: Edits { Edits(start: start, end: end, clips: clips, settings: studioSettings, muteAudio: muteAudio) }

    /// One step of ⌘Z for what one press, one drag or one button changed.
    private func settle() {
        let new = edits
        defer { settled = new; isPuttingBack = false }
        guard let old = settled, old != new, !isPuttingBack else { return }
        AOMUndo.perform(new.name(since: old), undoManager: undoManager, perform: { putBack(new) }, revert: { putBack(old) })
    }

    private func putBack(_ old: Edits) {
        guard edits != old else { return }
        isPuttingBack = true
        (start, end, clips, muteAudio) = (old.start, old.end, old.clips, old.muteAudio)
        restore(old.settings)
        saveSoon()
    }

    /// Keeps the first `seconds` of what is exported now.
    private func trim(to seconds: Double) {
        guard !clips.isEmpty else { return end = min(end, start + seconds) }
        clips = Self.first(seconds, of: clips)
        saveProject()
    }

    static func first(_ seconds: Double, of clips: [AOMStudioClip]) -> [AOMStudioClip] {
        var left = seconds
        return clips.compactMap { clip in
            guard left > 0.05 else { return nil }
            var kept = clip
            kept.end = min(clip.end, clip.start + left)
            left -= kept.duration
            return kept
        }
    }

    private var validRange: Bool {
        duration > 0 && start >= 0 && end > start + 0.05 && end <= duration + 0.05
    }

    /// The window height for this screen (the controller sizes the window the same
    /// way): the pointer's, where it opens.
    static var preferredHeight: CGFloat {
        min(AOMFeatureSize.recordingEditorHeight.upperBound,
            max(AOMFeatureSize.recordingEditorHeight.lowerBound,
                (NSScreen.underPointer?.visibleFrame.height ?? 940) - AOMFeatureSize.recordingEditorScreenMargin))
    }

    var body: some View {
        // The preview stays in view while the options below scroll, so every
        // change is seen where it is made (3.3 scrolled the picture away).
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: AOMSpace.x3) {
                // The window's title says what it does; a sheet has none.
                AOMPageHeader(onClose == nil ? "Edit Recording" : source.lastPathComponent, subtitle: onClose == nil ? source.lastPathComponent : nil,
                              help: "Studio saves edits separately from the movie. If the project can’t be opened, save your edits to a new copy. Ranges, zooms and layers stay anchored to the recording's own time, so reordering never moves them.", identity: false) {
                    Button("Close") { if let onClose { onClose() } else { dismiss() } }
                        .keyboardShortcut(.cancelAction)
                        .disabled(isExporting)
                        .help(isExporting ? "Wait for the export to finish" : "Close (Esc)")
                }
                if let problem = projectFile?.problem {
                    AOMNotice(.warning, "Project autosave paused", detail: problem.localizedDescription) {
                        if problem != .sourceChanged {
                            Button("Save a Copy…") { saveProjectCopy() }
                                .disabled(isExporting)
                                .help("Save these edits to a new file without replacing the previous project")
                        }
                    }
                }
                if duration > 0, let previewPlayer {
                    AOMPlayerView(player: previewPlayer)
                        .frame(minHeight: AOMFeatureSize.videoPreviewHeight, maxHeight: AOMFeatureSize.videoPreviewHeight * 1.5)
                        .clipShape(RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous)
                            .strokeBorder(AOMColor.hairline, lineWidth: 0.5))
                        .accessibilityLabel("Recording preview")
                    RecordingTimeline(playhead: playhead, duration: duration, clips: parts, pauses: silenceMarks, spared: sparedPauses,
                                      keys: $keyEvents, zooms: $zoomKeyframes, showsKeys: showKeys, showsCuts: $showsCuts,
                                      edit: { setParts($0) }, toggle: { sparedPauses.formSymmetricDifference([$0]) }, split: { splitAtPlayhead() })
                        .disabled(isExporting)
                }
                statusLine
            }
            .padding(.horizontal, AOMSpace.pageMargin)
            .padding(.top, AOMSpace.x4)
            .padding(.bottom, AOMSpace.x3)
            AOMDivider()
            ScrollView {
                VStack(alignment: .leading, spacing: AOMSpace.x5) {
                    if duration > 0 {
                        timelineControls.disabled(isExporting)
                        studioControls.disabled(isExporting)
                        outputSection
                        exportSection.disabled(projectFile?.problem == .sourceChanged)
                    } else if loadFailed {
                        AOMNotice(.error, "Couldn't open this recording.", detail: status.isEmpty ? nil : status) {
                            Button("Try Again") { Task { await open() } }
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([source]) }
                        }
                    } else {
                        ProgressView("Reading recording…")
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(AOMSpace.pageMargin)
            }
        }
        .background(AOMColor.canvas)
        .frame(minWidth: AOMFeatureSize.recordingEditorWidth - AOMSpace.x10,
               idealWidth: AOMFeatureSize.recordingEditorWidth,
               minHeight: AOMFeatureSize.recordingEditorHeight.lowerBound, idealHeight: Self.preferredHeight)
        .onChange(of: start) { _, value in
            restoreSourcePreview()
            saveSoon()
            previewPlayer?.seek(to: CMTime(seconds: value, preferredTimescale: 600),
                                toleranceBefore: .zero, toleranceAfter: .zero)
        }
        .onChange(of: end) { _, value in
            saveSoon()
            previewPlayer?.currentItem?.forwardPlaybackEndTime = CMTime(seconds: value, preferredTimescale: 600)
        }
        .onChange(of: muteAudio) { _, value in previewPlayer?.isMuted = value; saveProject() }
        .task(id: studioSettings) {
            // Coalesce slider events; cancelled tasks cannot install stale effects.
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            updatePreview()
            saveProject()
        }
        .task(id: edits) {
            // One drag is one step back.
            repeat {
                do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            } while NSEvent.pressedMouseButtons & 1 != 0
            settle()
        }
        .onChange(of: silenceStrength) { _, _ in markPauses() }
        .onDisappear { listening?.cancel(); playhead.rest(); previewPlayer?.pause(); savingSoon?.cancel(); saveProject(); AOMStudioRenderer.forgetPlates() }
        .task { await open() }
    }

    private func open() async {
        loadFailed = false
        do {
            let player = AVPlayer(url: source)
            previewPlayer = player
            playhead.follow(player)
            playhead.leaveSequence = { restoreSourcePreview() }
            editableCursorTrack = AOMCursorTrack.read(for: source)
            let seconds = try await RecordingExportService.duration(for: source)
            let audio = try? await AVURLAsset(url: source).loadTracks(withMediaType: .audio)
            audioTrackCount = audio?.count
            guard !Task.isCancelled else { return }
            let opened = AOMStudioProjectFile.open(for: source, duration: seconds)
            duration = seconds
            start = 0
            end = seconds
            keyEvents = editableCursorTrack?.keystrokes ?? []
            if let project = opened.project {
                clips = project.clips
                restore(project.settings)
                muteAudio = project.muteAudio
                report("Recovered the saved Studio project.")
            } else {
                // Start from what the recording's Presentation showed.
                restore(AOMStudioSettings.recordingDefaults(track: editableCursorTrack))
            }
            // Initial restoration triggers the same callbacks as a user edit.
            // Compare against the restored controls, not the on-disk schema.
            projectFile = opened.file
            savedDraft = draft(for: opened.file)
#if DEBUG || AOM_INTERNAL_PREVIEWS
            if RecordingPreviewSample.isOn {
                (clips, keyEvents, zoomKeyframes) = (RecordingPreviewSample.clips, RecordingPreviewSample.keys, RecordingPreviewSample.zooms)
                (showKeys, showsCuts, silenceMarks, sparedPauses) = (true, true, RecordingPreviewSample.pauses, [1])
                playhead.show(RecordingPreviewSample.playhead)
            }
#endif
            settled = edits
            updatePreview()
        } catch {
            loadFailed = true
            report(error.localizedDescription, tone: .danger)
        }
    }

    /// Export progress and the last result, under the preview: a spinner
    /// while exporting, the message in its tone, Show in Finder after a save.
    @ViewBuilder private var statusLine: some View {
        if isExporting || !status.isEmpty || resultURL != nil {
            HStack(spacing: AOMSpace.x2) {
                if isExporting {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                    Text("Exporting…").font(AOMFont.callout).foregroundStyle(AOMColor.text)
                } else if !status.isEmpty {
                    if statusTone != .neutral {
                        Image(systemName: statusTone.symbol).foregroundStyle(statusTone.color).accessibilityHidden(true)
                    }
                    Text(status)
                        .aomText(AOMFont.callout, statusTone == .danger ? AOMColor.dangerText : AOMColor.textGuide)
                        .lineLimit(2)
                }
                Spacer(minLength: AOMSpace.x2)
                if !isExporting, let resultURL {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([resultURL]) }
                }
            }
            .frame(minHeight: AOMSize.rowSingle)
            .accessibilityElement(children: .combine)
        }
    }

    private func report(_ message: String, tone: AOMTone = .neutral) {
        status = message
        statusTone = tone
    }

    // MARK: - Rows

    /// A row inside a section card with the `AOMSettingRow` metrics, for
    /// content that needs its own layout (lists, sliders, number fields).
    private func cardRow<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: AOMSpace.x3) { content() }
            .padding(.horizontal, AOMSpace.rowInset)
            .padding(.vertical, AOMSpace.x1)
            .frame(maxWidth: .infinity, minHeight: AOMSize.rowStandard, alignment: .leading)
            .overlay(alignment: .top) { AOMRowDivider() }
            .accessibilityElement(children: .contain)
    }

    /// Rows that can be hundreds, the shortcuts typed in a recording or the
    /// ranges left after cutting silences. 9.2: eight show at once, the rest
    /// scroll, and only those in view are made; they were all made, two text
    /// fields each, whenever any value of the editor changed.
    @ViewBuilder
    private func longList<Rows: View>(_ count: Int, @ViewBuilder rows: () -> Rows) -> some View {
        if count <= Self.listRows { rows() } else {
            ScrollView { LazyVStack(spacing: 0) { rows() } }
                .scrollIndicators(.aomQuiet)
                .frame(height: CGFloat(Self.listRows) * AOMSize.rowStandard)
        }
    }
    private static let listRows = 8

    /// A slider row: its title, a slider that takes the free width and,
    /// when it helps, the value it sets.
    private func sliderRow<V: BinaryFloatingPoint>(_ title: String, value: Binding<V>, in range: ClosedRange<V>,
                                                   step: V.Stride? = nil, label: String? = nil) -> some View
        where V.Stride: BinaryFloatingPoint {
        cardRow {
            Text(title).font(AOMFont.body).foregroundStyle(AOMColor.text)
                .frame(width: AOMFeatureSize.editorRowTitle, alignment: .leading)
            Group {
                if let step {
                    // Rounded, not stepped: a tick for each of 240 steps is a
                    // dotted rule under the track (AOMRowSlider's rule).
                    let low = Double(range.lowerBound), high = Double(range.upperBound), stride = Double(step)
                    Slider(value: Binding(get: { Double(value.wrappedValue) },
                                          set: { value.wrappedValue = V(AOMRowSlider.snapped($0, range: low...high, step: stride)) }), in: low...high)
                } else { Slider(value: value, in: range) }
            }
            .accessibilityLabel(title)
            if let label {
                Text(label).font(AOMFont.body).monospacedDigit().foregroundStyle(AOMColor.textGuide)
                    .frame(width: AOMFeatureSize.editorRowValue, alignment: .trailing)
            }
        }
    }

    private static func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }

    // MARK: - Cut sequence

    private var timelineControls: some View {
        AOMSection("Cut Sequence", detail: Self.clock(outputDuration),
                   footer: "Ranges export in this order; split and remove a middle range to cut it. Preview uses source time so edits remain anchored after reordering.") {
            // The timeline trims the parts themselves; this is for adding one more.
            if !clips.isEmpty {
                sliderRow("From", value: $start, in: 0...max(0.1, duration), step: 0.1, label: Self.clock(start))
                    .onChange(of: start) { _, next in if next >= end { end = min(duration, next + 0.1) } }
                sliderRow("To", value: $end, in: 0...max(0.1, duration), step: 0.1, label: Self.clock(end))
                    .onChange(of: end) { _, next in if next <= start { start = max(0, next - 0.1) } }
            }
            AOMSettingRow("Selected range", detail: Self.range(AOMStudioClip(start: start, end: end))) {
                HStack(spacing: AOMSpace.x2) {
                    Button("Append Selected Range") { if validRange { clips.append(AOMStudioClip(start: start, end: end)); saveProject() } }
                    Button("Use Only Selected Range") { clips = [AOMStudioClip(start: start, end: end)]; saveProject() }.disabled(!validRange)
                }
            }
            // 7.22 (DeepSeek 7.21 report §4.3): Screen Studio's remove silences.
            // 9.4: they are painted on the timeline first, and change with the choice.
            AOMSettingRow("Pauses", detail: pauseWords,
                          help: "Finds the quiet stretches in the sound and paints them on the timeline. Click one there to keep it. Cutting keeps a little around speech; the movie itself is not changed.") {
                HStack(spacing: AOMSpace.x2) {
                    AOMPopUp("Cut", selection: $silenceStrength) {
                        Text("Long Pauses").tag(0); Text("Pauses").tag(1); Text("Every Gap").tag(2)
                    }
                    .labelsHidden().fixedSize()
                    if silenceMarks.isEmpty {
                        Button(findingPauses ? "Listening…" : "Show Pauses") { findPauses(forCamera: false) }
                            .disabled(findingPauses || cuttingSilences || muteAudio || audioTrackCount == 0)
                    } else {
                        Button("Hide Pauses") { silenceMarks = []; sparedPauses = [] }
                    }
                    Button(cuttingSilences ? "Listening…" : "Cut Silences") { cutSilences() }
                        .disabled(cuttingSilences || isExporting || muteAudio || audioTrackCount == 0 || !validRange)
                }
            }
            AOMSettingRow("Preview") {
                HStack(spacing: AOMSpace.x2) {
                    Button("Preview Sequence") { previewSequence() }
                    Button("Source") { restoreSourcePreview() }
                }
            }
            if let file = projectFile, file.problem == nil {
                AOMSettingRow("Project", detail: file.isCopy
                              ? "Editing a copy: \(file.destination.lastPathComponent)"
                              : "Autosaves beside the original movie") {
                    Button("Save Project") { saveProject(explicit: true) }
                }
            }
            longList(clips.count) {
                AOMReorderStack(items: clips, isLong: clips.count > Self.listRows, name: { Self.range($0) }, move: { from, to in
                    clips = AOMReorderPlan.moved(clips, from: from, to: to)
                    saveProject()
                }) { clip, index, handle in
                    cardRow {
                        handle
                        Text("\(index + 1). \(Self.range(clip))")
                            .font(AOMFont.body.monospacedDigit()).foregroundStyle(AOMColor.text)
                        Spacer()
                        // Splits where the player stands (3.3 split at the Zoom
                        // "At" value instead).
                        Button("Split at Playhead") { split(clipAt: index) }
                            .help("Split this range where the preview's playhead is")
                        AOMIconButton("trash", label: "Remove Range", role: .destructive) { clips.remove(at: index); saveProject() }
                    }
                    .aomActionMenu(ring: AOMRadius.well) {
                        [.choice("Split at Playhead", symbol: "scissors") { split(clipAt: index) }]
                            + handle.actions(remove: "Remove Range") { clips.remove(at: index); saveProject() }
                    }
                }
            }
        }
    }

    private var pauseWords: String? {
        guard !silenceMarks.isEmpty else { return nil }
        let cut = pausesToCut
        return AOMTimelineEdit.words(pauses: Self.pausesCut(cut, from: exportClips), seconds: AOMSilenceCutter.removedSeconds(cut, from: exportClips))
    }

    private var silenceOptions: AOMSilenceCutter.Options { [.gentle, .standard, .tight][min(2, max(0, silenceStrength))] }

    /// The pauses on show for the strength that is chosen now.
    private func markPauses() {
        guard !silenceMarks.isEmpty else { return }
        silenceMarks = AOMSilenceCutter.silentRanges(levels: levels, options: silenceOptions)
        sparedPauses = []
    }

    private func soundLevels() async throws -> [Float] {
        if levels.isEmpty { levels = try await AOMSilenceCutter.levels(of: AOMStudioSourceLink.resolve(source)) }
        return levels
    }

    private static func range(_ clip: AOMStudioClip) -> String { "\(clock(clip.start)) → \(clock(clip.end))" }

    private func cutSilences() {
        let base = exportClips
        cuttingSilences = true
        listening = Task { @MainActor in
            defer { cuttingSilences = false }
            do {
                // Those on the timeline, without the ones clicked away there.
                let silences = silenceMarks.isEmpty ? AOMSilenceCutter.silentRanges(levels: try await soundLevels(), options: silenceOptions) : pausesToCut
                let next = AOMSilenceCutter.removing(silences, from: base)
                let removed = AOMSilenceCutter.removedSeconds(silences, from: base)
                // 9.6.2: parts that were moved or cut meanwhile stay as they are now.
                guard !Task.isCancelled else { return }
                guard exportClips.map({ [$0.start, $0.end] }) == base.map({ [$0.start, $0.end] }) else {
                    report("The parts changed meanwhile, so nothing was cut. Press Cut Silences again.", tone: .neutral)
                    return
                }
                guard removed >= 0.05, !next.isEmpty else {
                    report("No pauses long enough to cut were found.", tone: .neutral)
                    return
                }
                silenceMarks = []
                sparedPauses = []
                showsCuts = true
                restoreSourcePreview()
                clips = next
                saveProject()
                let count = Self.pausesCut(silences, from: base)
                report("Cut \(count) pause\(count == 1 ? "" : "s"), \(Self.clock(removed)) shorter. ⌘Z brings them back.", tone: .success)
            } catch is CancellationError {
            } catch {
                report(error.localizedDescription, tone: .warning)
            }
        }
    }

    /// How many of the pauses the cut took something of. 9.3.1: it was worked out
    /// from the number of ranges, and a pause at the start or the end counted as none.
    static func pausesCut(_ silences: [ClosedRange<Double>], from clips: [AOMStudioClip]) -> Int {
        silences.reduce(0) { $0 + (AOMSilenceCutter.removedSeconds([$1], from: clips) > 0.001 ? 1 : 0) }
    }

    /// 7.23: finds the pauses once — for the strip, or to hide the camera.
    private func findPauses(forCamera: Bool) {
        findingPauses = true
        Task { @MainActor in
            defer { findingPauses = false }
            do {
                let silences = AOMSilenceCutter.silentRanges(levels: try await soundLevels(), options: forCamera ? .standard : silenceOptions)
                if !forCamera { (silenceMarks, sparedPauses) = (silences, []) }
                if forCamera {
                    cameraHidden = AOMStudioTimeline.cameraHiddenRanges(silences: silences)
                    saveProject()
                    updatePreview()
                    report(cameraHidden.isEmpty ? "No pause is long enough to hide the camera."
                           : "The camera hides for \(cameraHidden.count) pause\(cameraHidden.count == 1 ? "" : "s").",
                           tone: cameraHidden.isEmpty ? .neutral : .success)
                } else {
                    report(silences.isEmpty ? "No pauses found." : "The pauses are painted on the timeline. Click one to keep it.", tone: .neutral)
                }
            } catch {
                report(error.localizedDescription, tone: .warning)
            }
        }
    }

    // MARK: - Studio (zoom, background, cursor, clicks, layers)

    /// All edits remain anchored to source time, including after changing trim bounds.
    @ViewBuilder private var studioControls: some View {
        zoomSection
        if !zoomKeyframes.isEmpty { keyframesSection }
        backgroundControls
        cursorSection
        clickAndHighlightControls
        if !keyEvents.isEmpty { shortcutSection }
        if FileManager.default.fileExists(atPath: AOMStudioCameraFrames.url(for: source).path) { cameraSection }
    }

    private var zoomSection: some View {
        AOMSection("Zoom", detail: zoomKeyframes.isEmpty ? nil : "\(zoomKeyframes.count) keyframe\(zoomKeyframes.count == 1 ? "" : "s")",
                   help: "Set the time, zoom and focus, then Add Keyframe. Suggest Smart Zooms uses recorded clicks, with pointer dwell as a fallback. Load a keyframe from the list to move or replace it.") {
            sliderRow("At", value: $zoomAt, in: 0...max(0.1, duration), step: 0.1, label: Self.clock(zoomAt))
                .onChange(of: zoomAt) { _, value in
                    restoreSourcePreview()
                    previewPlayer?.pause()
                    previewPlayer?.seek(to: CMTime(seconds: value, preferredTimescale: 600),
                                        toleranceBefore: .zero, toleranceAfter: .zero)
                }
            sliderRow("Zoom", value: $zoomLevel, in: 1...3, step: 0.1, label: String(format: "%.1f×", zoomLevel))
            sliderRow("Focus X", value: $focusX, in: 0...1, label: Self.percent(focusX))
            sliderRow("Focus Y", value: $focusY, in: 0...1, label: Self.percent(focusY))
            sliderRow("Zoom-transition blur", value: $motionBlurRadius, in: 0...8, label: String(format: "%.1f", motionBlurRadius))
                .disabled(isExporting)
            if editableCursorTrack != nil {
                AOMToggleRow("Follow the pointer while zoomed", detail: "The zoomed view pans with the cursor", isOn: $followCursor)
                    .disabled(isExporting)
            }
            AOMSettingRow("Keyframes") {
                HStack(spacing: AOMSpace.x2) {
                    Button("Add Keyframe") {
                        guard zoomAt >= start, zoomAt <= end else {
                            report("Select a zoom time inside the trim range.", tone: .warning)
                            return
                        }
                        zoomKeyframes.removeAll { $0.id == editingKeyframeID || abs($0.time - zoomAt) < 0.001 }
                        editingKeyframeID = nil
                        zoomKeyframes.append(AOMStudioZoomKeyframe(
                            time: zoomAt, magnification: zoomLevel,
                            focusX: focusX, focusY: focusY))
                        zoomKeyframes.sort { $0.time < $1.time }
                    }
                    .disabled(isExporting || !validRange)
                    // 7.23 (Screen Studio's zoom slices): one zoom over a stretch of time.
                    Button("Add Zoom Range") {
                        let range = AOMStudioTimeline.rangeKeyframes(start: zoomAt, end: zoomAt + zoomLength, magnification: zoomLevel,
                                                                     focusX: focusX, focusY: focusY, duration: duration)
                        guard !range.isEmpty else { return }
                        let span = (range.first!.time - 0.001)...(range.last!.time + 0.001)
                        zoomKeyframes.removeAll { span.contains($0.time) }
                        zoomKeyframes += range
                        zoomKeyframes.sort { $0.time < $1.time }
                        report("Zoom \(String(format: "%.1f×", zoomLevel)) from \(Self.clock(zoomAt)) for \(String(format: "%.1f", zoomLength)) s.", tone: .success)
                    }
                    .help("Zooms in at the At time, holds for the length, then zooms out")
                    .disabled(isExporting || !validRange)
                    Stepper(String(format: "%.1f s", zoomLength), value: $zoomLength, in: 0.5...30, step: 0.5)
                        .fixedSize()
                    Button("Suggest Smart Zooms") {
                        guard let track = editableCursorTrack else { return }
                        let suggested = AOMStudioTimeline.suggestedZooms(track: track, start: start, end: end)
                        guard !suggested.isEmpty else {
                            report("No recorded clicks, typing, scrolling or cursor pauses found. Add a keyframe by hand.", tone: .warning)
                            return
                        }
                        zoomKeyframes = suggested
                        report("Added \(suggested.count / 4) editable zoom suggestions.", tone: .success)
                    }
                    .disabled(editableCursorTrack == nil || !validRange)
                }
            }
        }
    }

    private var keyframesSection: some View {
        AOMSection("Zoom Keyframes") {
            ForEach(zoomKeyframes) { keyframe in
                cardRow {
                    Button {
                        editingKeyframeID = keyframe.id
                        zoomAt = keyframe.time
                        zoomLevel = keyframe.magnification
                        focusX = keyframe.focusX
                        focusY = keyframe.focusY
                    } label: {
                        Label("\(Self.clock(keyframe.time)) — \(String(format: "%.1f×", keyframe.magnification))",
                              systemImage: editingKeyframeID == keyframe.id ? "diamond.fill" : "diamond")
                            .aomText(AOMFont.body.monospacedDigit(), AOMColor.text)
                    }
                    .buttonStyle(.plain)
                    .help("Load this keyframe to edit it, then Add Keyframe to replace it")
                    Spacer()
                    Button(role: .destructive) {
                        zoomKeyframes.removeAll { $0.id == keyframe.id }
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .disabled(isExporting)
                    .accessibilityLabel("Remove zoom keyframe")
                }
            }
        }
    }

    private var cursorSection: some View {
        AOMSection("Cursor",
                   footer: editableCursorTrack == nil
                   ? (embeddedTrack == nil
                      ? "Editable cursor motion requires a new recording with Cursor Track enabled in Capture Settings."
                      : "Using the saved cursor layer. The original motion track is unavailable.")
                   : (editableCursorTrack?.pointerInVideo == true
                      ? "The system pointer is already in this video; the cursor track adds only the highlight." : nil)) {
            if let track = editableCursorTrack {
                AOMToggleRow("Smooth editable cursor", detail: "\(track.points.count) cursor samples", isOn: $includeSmoothedCursor)
                // 7.23: Screen Studio's Smooth ↔ Precise.
                cardRow {
                    Text("Motion").font(AOMFont.body).foregroundStyle(AOMColor.text)
                        .frame(width: AOMFeatureSize.editorRowTitle, alignment: .leading)
                    Text("Precise").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    Slider(value: $cursorSmoothing, in: 0...1).accessibilityLabel("Cursor smoothing")
                    Text("Smooth").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                }
                .disabled(!includeSmoothedCursor)
                sliderRow("Cursor size", value: $cursorSize, in: 0.5...2, step: 0.1, label: String(format: "%.1f×", cursorSize))
            }
            AOMSettingRow("Cursor") {
                AOMPopUp("Cursor", selection: $cursorStyle) { ForEach(AOMStudioCursorStyle.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) } }
            }
            AOMToggleRow("Click ripples", isOn: $showRipples)
        }
    }

    private var studioSettings: AOMStudioSettings {
        AOMStudioSettings(keyframes: zoomKeyframes, backdrop: .none,
                          paddingFraction: 0, motionBlurRadius: motionBlurRadius,
                          cursorPoints: embeddedTrack?.points ?? (includeSmoothedCursor
                              ? pointer.points(of: editableCursorTrack, smoothing: cursorSmoothing) : []),
                          cursorOverlaySize: cursorSize, clicks: embeddedTrack?.clicks ?? editableCursorTrack?.clicks ?? [],
                          showClickRipples: showRipples, cursorStyle: cursorStyle,
                          keystrokes: keyEvents.filter { $0.isValid }.sorted { $0.time < $1.time }, showKeystrokes: showKeys,
                          keystrokeScale: keyScale, keystrokeY: keyY, showCamera: showCamera,
                          cameraSize: cameraSize, cameraX: cameraX, cameraY: cameraY, cameraRoundness: cameraRoundness,
                          aspect: outputAspect, resolution: outputResolution, keystrokeStyle: keyStyle,
                          background: background, clickStyle: clickStyle,
                          cursorHighlight: highlightOn ? highlight : nil,
                          followsCursor: followCursor ? true : nil,
                          cameraHiddenRanges: cameraHidden.isEmpty ? nil : cameraHidden,
                          cursorSmoothing: cursorSmoothing == 0.5 ? nil : cursorSmoothing)
    }

    // MARK: - Click marks and cursor highlight (3.3.3, C06)

    private var clickAndHighlightControls: some View {
        AOMSection("Clicks & Highlight") {
            AOMSettingRow("Click style") {
                AOMPopUp("Click style", selection: $clickStyle.shape, AOMClickRingStyle.allCases) { Text($0.displayName).tag($0) }
            }
            AOMSettingRow("Click colors", detail: "Left and right clicks") {
                HStack(spacing: AOMSpace.x3) {
                    ColorPicker("Left click", selection: Self.cgColor($clickStyle.leftColor))
                    ColorPicker("Right click", selection: Self.cgColor($clickStyle.rightColor))
                }
            }
            sliderRow("Click size", value: $clickStyle.size, in: AOMClickStyle.sizeRange)
            sliderRow("Duration", value: $clickStyle.duration, in: AOMClickStyle.durationRange,
                      label: String(format: "%.2f s", clickStyle.duration))
            Group {
                AOMToggleRow("Cursor highlight", isOn: $highlightOn)
                Group {
                    AOMSettingRow("Highlight color", indent: true) {
                        ColorPicker("Color", selection: Self.cgColor($highlight.color))
                    }
                    sliderRow("Highlight size", value: $highlight.size, in: AOMCursorHighlight.sizeRange)
                }
                .disabled(!highlightOn)
            }
            .disabled(editableCursorTrack?.points.isEmpty ?? true)
        }
        .disabled(isExporting)
    }

    // MARK: - Shortcut and camera layers

    private var shortcutSection: some View {
        AOMSection("Shortcut Layer") {
            AOMToggleRow("Shortcut layer", isOn: $showKeys)
            Group {
                sliderRow("Size", value: $keyScale, in: 0.5...2, label: String(format: "%.1f×", keyScale))
                sliderRow("Vertical position", value: $keyY, in: 0...1, label: Self.percent(keyY))
                AOMSettingRow("Badge style") {
                    AOMSegmented("Badge style", selection: $keyStyle) {
                        ForEach(AOMKeystrokeStyle.allCases) { Text($0.displayName).tag($0) }
                    }
                }
            }
            .disabled(!showKeys)
            longList(keyEvents.count) {
                ForEach($keyEvents) { $key in
                    cardRow {
                        Text(key.label).font(AOMFont.body).foregroundStyle(AOMColor.text)
                            .frame(width: AOMFeatureSize.editorRowTitle, alignment: .leading)
                        // Dragged on the timeline; here for the keyboard.
                        Stepper("At \(Self.clock(key.time))", value: $key.time, in: 0...max(0.1, duration), step: 0.1)
                        Stepper(String(format: "for %.1f s", key.duration), value: $key.duration, in: AOMTimelineEdit.shortest...10, step: 0.1)
                        Spacer()
                        Button("Show") { playhead.show(key.time) }.help("Goes to it on the timeline")
                        Button("Delete") { keyEvents.removeAll { $0.id == key.id } }
                    }
                }
            }
        }
    }

    private var cameraSection: some View {
        AOMSection("Camera Layer") {
            AOMToggleRow("Camera layer", isOn: $showCamera)
            Group {
                sliderRow("Size", value: $cameraSize, in: 0.1...0.6, label: Self.percent(cameraSize))
                sliderRow("Roundness", value: $cameraRoundness, in: 0...0.5, label: Self.percent(cameraRoundness))
                sliderRow("Camera X", value: $cameraX, in: 0...1, label: Self.percent(cameraX))
                sliderRow("Camera Y", value: $cameraY, in: 0...1, label: Self.percent(cameraY))
                // 7.23 (Screen Studio hideDuringSilenceMs): the camera steps away while nobody speaks.
                AOMToggleRow("Hide during pauses", detail: cameraHidden.isEmpty ? "Fades out for pauses of 1.4 s or more"
                                                     : "Hidden for \(cameraHidden.count) pause\(cameraHidden.count == 1 ? "" : "s")",
                             isOn: Binding(get: { !cameraHidden.isEmpty }, set: { on in
                                 if on { findPauses(forCamera: true) } else { cameraHidden = []; saveProject() }
                             }))
                    .disabled(findingPauses || muteAudio || audioTrackCount == 0)
            }
            .disabled(!showCamera)
        }
    }

    // MARK: - Output and export

    private var outputSection: some View {
        AOMSection("Output",
                   footer: "Shortcut and camera layers require a new AOM recording; older videos retain their baked overlays.") {
            AOMSettingRow("Aspect") {
                AOMPopUp("Aspect", selection: $outputAspect) { ForEach(AOMStudioAspect.allCases, id: \.self) { Text($0.displayName).tag($0) } }
            }
            AOMSettingRow("Resolution") {
                AOMPopUp("Resolution", selection: $outputResolution) { ForEach(AOMStudioResolution.allCases, id: \.self) { Text($0.displayName).tag($0) } }
            }
            AOMSettingRow("MP4 quality") {
                AOMPopUp("MP4 Quality", selection: $quality) {
                    ForEach(RecordingExportService.StudioQuality.allCases) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }
            }
            if audioTrackCount == 0 {
                Text("No audio track").aomText(AOMFont.callout, AOMColor.textGuide)
            } else {
                AOMToggleRow((audioTrackCount ?? 0) > 1 ? "Mute All Audio Tracks" : "Mute Audio", isOn: $muteAudio)
            }
        }
        .disabled(isExporting)
    }

    private var exportSection: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            if outputDuration > 120 {
                AOMNotice(.warning, "GIF exports support clips of up to 120 seconds.", detail: "Trim the range first.") {
                    Button("Trim to 120 Seconds") { trim(to: 120) }
                }
            }
            AOMSection("Export", footer: "Each export saves a new file and keeps the original recording.") {
                AOMSettingRow("Edited movie", detail: "MP4 with every Studio layer") {
                    Button {
                        export(gif: false, rendered: true)
                    } label: {
                        Label("Render Edited MP4", systemImage: "film.stack")
                    }
                    .aomPrimaryButton()
                    .disabled(isExporting || !validRange)
                }
                AOMSettingRow("Cut sequence", detail: "The ranges above, in order") {
                    Button {
                        export(gif: false)
                    } label: {
                        Label("Export Cut Sequence", systemImage: "scissors")
                    }
                    .disabled(isExporting || !validRange)
                }
                AOMSettingRow("Animated GIF", detail: "Up to 120 seconds") {
                    Button {
                        export(gif: true)
                    } label: {
                        Label("Export GIF", systemImage: "photo.stack")
                    }
                    .disabled(isExporting || !validRange || outputDuration > 120)
                }
                Group {
                    AOMSettingRow("GIF frame rate", indent: true) {
                        AOMPopUp("GIF FPS", selection: $fps) {
                            Text("5").tag(5)
                            Text("8").tag(8)
                            Text("10").tag(10)
                            Text("15").tag(15)
                            Text("20").tag(20)
                            Text("30").tag(30)
                        }
                    }
                    AOMSettingRow("GIF size", indent: true, help: "Longest edge of the GIF frames") {
                        AOMPopUp("Size", selection: $gifSize, CaptureSettings.recordingGIFSizeChoices, id: \.self) { Text("\($0) px").tag($0) }
                        .help("Longest edge of the GIF frames")
                    }
                    AOMSettingRow("Loop", indent: true) {
                        Toggle("Loop", isOn: $gifLoops)
                            .help("Off plays the GIF once")
                    }
                }
                .disabled(isExporting)
            }
        }
    }

    // MARK: - Background (3.3.3, C05)

    /// Colour, gradient, picture or desktop picture behind the video, with
    /// padding, corners and shadow. The preview above updates as they change.
    private var backgroundControls: some View {
        AOMSection("Background") {
            AOMSettingRow("Background") {
                AOMPopUp("Background", selection: Binding(get: { background.kind }, set: { selectBackground($0) })) {
                    ForEach(AOMVideoBackgroundKind.allCases) { Text($0.displayName).tag($0) }
                }
            }
            switch background.kind {
            case .solid:
                AOMSettingRow("Color", indent: true) {
                    ColorPicker("Color", selection: Self.cgColor($background.color, opaque: true), supportsOpacity: false)
                }
            case .gradient:
                AOMSettingRow("Gradient", indent: true) {
                    AOMPopUp("Gradient", selection: $background.gradient, AOMGradientPreset.allCases) { Text($0.displayName).tag($0) }
                }
            case .image:
                AOMSettingRow("Picture", detail: pictureDetail,
                              indent: true) {
                    Button("Choose Image…") { chooseBackgroundImage() }
                }
            case .wallpaper:
                AOMSettingRow("Desktop picture",
                              detail: pictureDetail,
                              indent: true) {
                    Button("Use Current Desktop Picture") { selectBackground(.wallpaper) }
                }
            case .none:
                EmptyView()
            }
            Group {
                sliderRow("Padding", value: $background.padding, in: AOMVideoBackground.paddingRange)
                sliderRow("Corners", value: $background.cornerRadius, in: AOMVideoBackground.cornerRange)
                sliderRow("Shadow", value: $background.shadow, in: AOMVideoBackground.shadowRange)
            }
            .disabled(isExporting || !background.isActive)
        }
        .disabled(isExporting)
    }

    private var pictureDetail: String {
        if missingPicture { return "Picture unavailable · using the \(background.gradient.displayName) gradient" }
        return background.imagePath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "No image chosen"
    }

    private func selectBackground(_ kind: AOMVideoBackgroundKind) {
        switch kind {
        case .image:
            // Reuse a picture chosen earlier; otherwise ask for one.
            if background.kind != .wallpaper, let path = background.imagePath, FileManager.default.isReadableFile(atPath: path) {
                missingPicture = false
                background.kind = .image
            } else {
                chooseBackgroundImage()
            }
        case .wallpaper:
            let path = AOMVideoBackground.currentWallpaperPath()
            AOMStudioBackgroundImages.invalidate(path)
            background.imagePath = path
            missingPicture = path == nil
            background.kind = .wallpaper
            if path == nil { report("The desktop picture isn't a readable image file, so the \(background.gradient.displayName) gradient is used instead.", tone: .warning) }
        default:
            background.kind = kind
        }
    }

    private func chooseBackgroundImage() {
        let panel = AOMFilePicker.open(folders: false, multiple: false, types: [.image], message: "Choose a picture to place behind the recording")
        guard AOMOverlayActivation.runModal(panel) == .OK, let url = panel.url else { return }
        AOMStudioBackgroundImages.invalidate(url.path)
        background.imagePath = url.path
        missingPicture = false
        background.kind = .image
    }

    /// A ColorPicker binding over a stored sRGB colour.
    private static func cgColor(_ color: Binding<AOMRGBAColor>, opaque: Bool = false) -> Binding<CGColor> {
        Binding(get: { color.wrappedValue.cgColor }, set: { picked in
            guard var converted = AOMRGBAColor(cgColor: picked) else { return }
            if opaque { converted.alpha = 1 }
            color.wrappedValue = converted
        })
    }

    private func updatePreview() {
        guard let player = previewPlayer, let item = player.currentItem else { return }
        let effect = studioSettings
        let sequence = previewIsSequence ? exportClips : []
        if effect.showCamera, camera == nil { camera = AOMStudioCameraFrames(source: source) }
        let camera = effect.showCamera ? camera : nil
        let filters = AVMutableVideoComposition(
            asset: item.asset, applyingCIFiltersWithHandler: { request in
                let outputTime = CMTimeGetSeconds(request.compositionTime)
                let sourceTime = sequence.isEmpty ? outputTime : (AOMStudioClip.sourceTime(at: outputTime, clips: sequence) ?? sequence.last!.end)
                let image = AOMStudioRenderer.frame(request.sourceImage,
                    time: sourceTime, settings: effect, cameraImage: camera?.frame(at: sourceTime))
                request.finish(with: image, context: nil)
            })
        filters.renderSize = effect.outputSize(source: filters.renderSize)
        item.videoComposition = filters
        // Refresh even while paused so changing a slider changes the image.
        let time = player.currentTime()
        if time.isNumeric {
            player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
        }
    }

    private func splitAtPlayhead() {
        let time = playhead.time
        restoreSourcePreview()
        guard let index = parts.firstIndex(where: { time > $0.start + AOMTimelineEdit.shortest && time < $0.end - AOMTimelineEdit.shortest }) else {
            report("Move the playhead inside a part, at least 0.2 seconds from its ends, to split it.", tone: .warning)
            return
        }
        var next = parts
        let clip = next[index]
        next.replaceSubrange(index...index, with: [AOMStudioClip(start: clip.start, end: time), AOMStudioClip(start: time, end: clip.end)])
        clips = next
        saveProject()
        report("Split at \(Self.clock(time)).")
    }

    private func split(clipAt index: Int) {
        guard clips.indices.contains(index) else { return }
        let clip = clips[index]
        guard !previewIsSequence, let time = previewPlayer?.currentTime().seconds, time.isFinite else {
            report("Show the source (not the sequence preview) and move its playhead into the range to split it.", tone: .warning)
            return
        }
        guard time > clip.start + 0.05, time < clip.end - 0.05 else {
            report("Move the playhead inside \(Self.clock(clip.start)) → \(Self.clock(clip.end)) to split this range.", tone: .warning)
            return
        }
        clips.replaceSubrange(index...index, with: [AOMStudioClip(start: clip.start, end: time), AOMStudioClip(start: time, end: clip.end)])
        saveProject()
        report("Split at \(Self.clock(time)).")
    }

    private func export(gif: Bool, rendered: Bool = false) {
        guard validRange, !isExporting else { return }
        isExporting = true
        Self.exporting.insert(source)
        report("")
        resultURL = nil
        let begin = start, finish = end, frames = fps
        let gifSide = gifSize, gifRepeats = gifLoops
        let muted = muteAudio, selectedQuality = quality
        let studio = studioSettings
        let selected = exportClips
        saveProject()
        Task {
            var succeeded = false
            do {
                guard var file = projectFile else { throw AOMStudioProjectFile.Problem.sourceChanged }
                do { try file.checkRecording() }
                catch { projectFile = file; throw error }
                let exported: URL
                if gif {
                    exported = try await RecordingExportService.gif(
                        source: source, start: begin, end: finish, fps: frames, studio: studio, clips: selected,
                        maxDimension: gifSide, loops: gifRepeats)
                } else if rendered {
                    exported = try await RecordingExportService.render(
                        source: source, start: begin, end: finish,
                        muteAudio: muted, quality: selectedQuality,
                        studio: studio, clips: selected)
                } else {
                    // Cut sequence: the ranges only, without Studio layers
                    // (Codex F11: it rendered the same effects as Edited MP4).
                    exported = try await RecordingExportService.render(
                        source: source, start: begin, end: finish,
                        muteAudio: muted, quality: selectedQuality, studio: Self.plainCut,
                        outputSuffix: "Cut", clips: selected)
                }
                resultURL = exported
                succeeded = true
                report("Saved \(exported.lastPathComponent). The original recording was not modified.", tone: .success)
            } catch {
                report("Couldn't export: \(error.localizedDescription) Your edits are kept.", tone: .danger)
            }
            isExporting = false
            Self.exporting.remove(source)
            RecordingExportEditorController.shared.exportFinished(source, succeeded: succeeded)
        }
    }

    /// Studio settings that draw nothing on top of the recording.
    static var plainCut: AOMStudioSettings {
        var plain = AOMStudioSettings()
        plain.showCamera = false
        plain.showKeystrokes = false
        plain.showClickRipples = false
        return plain
    }

    private func restoreSourcePreview() {
        guard previewIsSequence else { return }
        previewIsSequence = false
        playhead.sequence = []
        previewPlayer?.replaceCurrentItem(with: AVPlayerItem(url: source))
        updatePreview()
    }

    private func previewSequence() {
        let selected = exportClips
        Task {
            do {
                let asset = AVURLAsset(url: source)
                let composition = AVMutableComposition()
                let videoTracks = try await asset.loadTracks(withMediaType: .video)
                let audioTracks = try await asset.loadTracks(withMediaType: .audio)
                let tracks = videoTracks + audioTracks
                for original in tracks {
                    guard let track = composition.addMutableTrack(withMediaType: original.mediaType, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
                    track.preferredTransform = try await original.load(.preferredTransform)
                    let available = try await original.load(.timeRange)
                    var offset = CMTime.zero
                    for clip in selected {
                        let range = try RecordingExportService.validatedRange(start: clip.start, end: clip.end, duration: duration)
                        let segment = CMTimeRangeGetIntersection(range, otherRange: available)
                        if segment.duration > .zero { try track.insertTimeRange(segment, of: original, at: CMTimeAdd(offset, CMTimeSubtract(segment.start, range.start))) }
                        offset = CMTimeAdd(offset, range.duration)
                    }
                }
                previewIsSequence = true
                playhead.sequence = selected
                previewPlayer?.replaceCurrentItem(with: AVPlayerItem(asset: composition))
                updatePreview()
                previewPlayer?.isMuted = muteAudio
                previewPlayer?.play()
            } catch { report("Couldn't preview the sequence: \(error.localizedDescription)", tone: .danger) }
        }
    }

    private func draft(for file: AOMStudioProjectFile) -> AOMStudioProject? {
        guard duration > 0, let bytes = file.sourceBytes else { return nil }
        // exportClips synthesizes a new ID for an unsplit trim each time.
        // A stable ID lets an untouched editor close without rewriting it.
        let ranges = clips.isEmpty ? [AOMStudioClip(id: draftClipID, start: start, end: end)] : clips
        return AOMStudioProject(sourceName: source.lastPathComponent, sourceBytes: bytes, sourceDuration: duration,
                                clips: ranges, settings: studioSettings, muteAudio: muteAudio)
    }

    /// After a drag, not with each of its steps: a save writes the whole
    /// project, the pointer's path included.
    private func saveSoon() {
        savingSoon?.cancel()
        savingSoon = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            saveProject()
        }
    }

    private func saveProject(explicit: Bool = false, copy: URL? = nil) {
        guard var file = projectFile, file.problem == nil || copy != nil,
              let project = draft(for: file), explicit || project != savedDraft else { return }
        do {
            try file.save(project, as: copy)
            projectFile = file
            savedDraft = project
            if explicit {
                report(file.isCopy ? "Saved \(file.destination.lastPathComponent). The original project is unchanged."
                       : "Studio project saved beside the original movie.", tone: .success)
            }
        } catch {
            projectFile = file
            report("Couldn’t save the Studio project: \(error.localizedDescription)", tone: .danger)
        }
    }

    private func saveProjectCopy() {
        let panel = AOMFilePicker.save(name: source.lastPathComponent + " - Copy.aom-studio.json", types: [.json],
                                       directory: source.deletingLastPathComponent(), title: "Save a Studio Project Copy",
                                       message: "Choose a new name. This window will save to the copy. Reopening the recording still checks its original project.")
        guard AOMOverlayActivation.runModal(panel) == .OK, let url = panel.url else { return }
        saveProject(explicit: true, copy: url)
    }

    private func restore(_ settings: AOMStudioSettings) {
        zoomKeyframes = settings.keyframes
        followCursor = settings.followsCursor == true
        let assets = RecordingProjectAssets(settings: settings, hasRawTrack: editableCursorTrack != nil)
        embeddedTrack = assets.embeddedTrack
        background = assets.background
        if background.kind == .image || background.kind == .wallpaper {
            // Invalidate both positive and negative entries when reopening.
            AOMStudioBackgroundImages.invalidate(background.imagePath)
        }
        missingPicture = assets.missingPicture
        motionBlurRadius = settings.motionBlurRadius; cursorSize = settings.cursorOverlaySize
        includeSmoothedCursor = !settings.cursorPoints.isEmpty; cursorStyle = settings.cursorStyle
        clickStyle = settings.clickStyle ?? .legacy
        highlightOn = settings.cursorHighlight != nil
        highlight = settings.cursorHighlight ?? AOMCursorHighlight()
        showRipples = settings.showClickRipples; keyEvents = settings.keystrokes; showKeys = settings.showKeystrokes
        keyScale = settings.keystrokeScale; keyY = settings.keystrokeY; showCamera = settings.showCamera
        keyStyle = settings.keystrokeStyle ?? .dark
        cameraSize = settings.cameraSize; cameraX = settings.cameraX; cameraY = settings.cameraY; cameraRoundness = settings.cameraRoundness
        cameraHidden = settings.cameraHiddenRanges ?? []
        cursorSmoothing = settings.cursorSmoothing ?? 0.5
        outputAspect = settings.aspect; outputResolution = settings.resolution
    }

    private static func clock(_ time: Double) -> String {
        guard time.isFinite, time >= 0 else { return "00:00.0" }
        let minutes = Int(time) / 60
        let seconds = time.truncatingRemainder(dividingBy: 60)
        return String(format: "%02d:%04.1f", minutes, seconds)
    }
}

/// A project can outlive the recording’s separate telemetry and picture.
/// Embedded motion has already been smoothed; don’t process it a second time.
struct RecordingProjectAssets {
    let background: AOMVideoBackground
    let missingPicture: Bool
    let embeddedTrack: AOMCursorTrack?

    init(settings: AOMStudioSettings, hasRawTrack: Bool,
         readable: (String) -> Bool = { FileManager.default.isReadableFile(atPath: $0) }) {
        let saved = settings.background ?? AOMVideoBackground(legacy: settings.backdrop, padding: settings.paddingFraction)
        background = saved
        missingPicture = (saved.kind == .wallpaper || saved.kind == .image) && !(saved.imagePath.map(readable) ?? false)
        embeddedTrack = !hasRawTrack && (!settings.cursorPoints.isEmpty || !settings.clicks.isEmpty)
            ? AOMCursorTrack(points: settings.cursorPoints, clicks: settings.clicks) : nil
    }
}

/// Direct Quick Access entry point; each movie keeps its own editing window.
@MainActor
final class RecordingExportEditorController: NSObject, NSWindowDelegate, AOMUnsavedWork {
    static let shared = RecordingExportEditorController()
    private var windows: [URL: NSWindow] = [:]
    /// Windows the user asked to close while they exported (Codex F12).
    private var closeWhenDone: Set<URL> = []

    /// Closes the window if the user tried to while its export ran. 9.5.9:
    /// not when it failed; the reason went with the window.
    func exportFinished(_ source: URL, succeeded: Bool) {
        guard closeWhenDone.remove(source) != nil, let window = windows[source] else { return }
        if succeeded { return window.close() }
        GestureHUD.shared.show(title: "Not Exported", detail: "The window is still open, with the reason and your edits", kind: .failure)
    }

    /// The window of a recording, as tests find it.
    func window(for source: URL) -> NSWindow? { windows[AOMStudioSourceLink.resolve(source)] }

    func open(source: URL) {
        let source = AOMStudioSourceLink.resolve(source)
        if let existing = windows[source] {
            AOMOverlayActivation.present(existing)
            return
        }
        let height = RecordingExportEditor.preferredHeight
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: AOMFeatureSize.recordingEditorWidth, height: height),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.minSize = NSSize(width: AOMFeatureSize.recordingEditorWidth - AOMSpace.x10,
                                height: AOMFeatureSize.recordingEditorHeight.lowerBound)
        window.title = "Edit Recording — \(source.lastPathComponent)"
        // One ground from the title down, and the app's buttons, as in the tool windows.
        window.titlebarAppearsTransparent = true
        window.backgroundColor = AOMThemePalette.dynamic(.canvas)
        window.applyCaptureVisibilityPreference()
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: RecordingExportEditor(source: source,
            onClose: { [weak window] in window?.close() }).aomButtonDefaults().background(AOMColor.canvas))
        windows[source] = window
        // 9.3.1: on the display it was asked for on, not always the first.
        if let visible = NSScreen.underPointer?.visibleFrame {
            window.setFrameOrigin(NSPoint(x: visible.midX - window.frame.width / 2, y: visible.midY - window.frame.height / 2))
        }
        AOMOverlayActivation.present(window)
    }

    /// An export that hasn't finished; the cuts themselves are kept as they are made.
    func unsavedWork(in window: NSWindow) -> String? {
        windows.first { $0.value === window && RecordingExportEditor.exporting.contains($0.key) }?.key.lastPathComponent
    }

    /// An export writes from this window's state; closing waits for it.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let source = windows.first(where: { $0.value === sender })?.key,
              RecordingExportEditor.exporting.contains(source) else { return true }
        closeWhenDone.insert(source)
        GestureHUD.shared.show(title: "Exporting", detail: "The window closes once the export finishes")
        return false
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              let source = windows.first(where: { $0.value === window })?.key else { return }
        windows.removeValue(forKey: source)
        // 9.3.1: its player, its pictures and the last change go or are saved with
        // it (`onDisappear`), whatever still holds the window.
        DispatchQueue.main.async { window.contentView = nil }
    }
}

/// AVKit's AppKit player view in SwiftUI. The SwiftUI `VideoPlayer` overlay
/// aborted while building its view on macOS 27.2 (the preview build crashed
/// in `_AVKit_SwiftUI` class metadata), so AOM hosts `AVPlayerView`
/// directly: the same inline controls, no overlay library involved.
struct AOMPlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.showsFullScreenToggleButton = false
        view.player = player
        view.setAccessibilityLabel("Video preview")
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }
}
