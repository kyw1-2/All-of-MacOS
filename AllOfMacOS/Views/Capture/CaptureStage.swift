import AOMCore
import AppKit
import Combine
import SwiftUI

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
struct CaptureStage: View {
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
struct CaptureFilmstrip: View {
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
struct CaptureRecordingClock: View {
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
