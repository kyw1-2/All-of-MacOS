import AOMCore
import AppKit
import SwiftUI
import Vision
import ImageIO
import UniformTypeIdentifiers

/// Only the live gesture is append-only. Replacing or clearing its draft
/// (including Undo and a tool change) discards the extrema with it. The
/// persisted object, selection handles and rendering code still use rect.
struct AnnotationCanvasDraft {
    private(set) var object: AnnotationObject?
    private var extrema: Extrema?

    init(_ object: AnnotationObject? = nil) { self.object = object }

    // Keep the original extrema, not rect.maxX / maxY: reconstructing a
    // maximum from an origin and a rounded width can lose a fractional point.
    private struct Extrema {
        var low: CGPoint
        var high: CGPoint

        mutating func include(_ point: CGPoint) {
            low.x = min(low.x, point.x)
            low.y = min(low.y, point.y)
            high.x = max(high.x, point.x)
            high.y = max(high.y, point.y)
        }
    }

    mutating func append(_ point: CGPoint, tool: AnnotationKind, style: AnnotationStyle) {
        guard tool.isFreehand, point.x.isFinite, point.y.isFinite else { return }
        let startsStroke = object?.kind != tool
        var next = Extrema(low: point, high: point)
        if !startsStroke {
            if let extrema {
                next = extrema
                next.include(point)
            } else if let object {
                // A replaced draft may already have moved or edited points.
                // Rebuild once from those points, never a stale bounding box.
                for old in object.points {
                    guard old.x.isFinite, old.y.isFinite else { return }
                    next.include(old)
                }
            }
        }
        let size = CGSize(width: next.high.x - next.low.x, height: next.high.y - next.low.y)
        guard size.width.isFinite, size.height.isFinite else { return }
        let rect = CGRect(origin: next.low, size: size)
        if startsStroke {
            object = AnnotationObject(kind: tool, rect: rect, style: style, points: [point])
        } else {
            object?.points.append(point)
            object?.rect = rect
        }
        extrema = next
    }
}

/// How large the canvas is drawn just now, for the next step of the zoom. Not a
/// state: nothing is drawn from it.
final class AnnotationShownZoom {
    private(set) var value: CGFloat = 1
    func note(_ value: CGFloat) -> CGFloat {
        self.value = value
        return value
    }
}

extension AnnotationEditorView {
    // MARK: - Canvas

    private var privacyDraft: AnnotationObject? {
        guard let draft, draft.kind == .blur || draft.kind == .pixelate else { return nil }
        return draft
    }

    /// What the drag, the slider or the keys under way change with every event.
    private var movingIDs: Set<UUID> {
        if let resizeOriginal { return [resizeOriginal.id] }
        if moveHasChanged { return Set(moveOriginals.map(\.id)) }
        return sliding ? selectedIDs : typedIDs
    }

    /// 9.2: a key changed these: they alone are drawn until it rests, as with
    /// a drag. Every letter and every step of an arrow key drew the whole
    /// document at full size.
    func changedByKey(_ ids: Set<UUID>) {
        typedIDs = ids
        settling?.cancel()
        settling = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { typedIDs = [] }
        }
    }

    var canvas: some View {
        GeometryReader { geometry in
            let imageSize = CGSize(width: CGFloat(document.croppedImage.width) / scale,
                                   height: CGFloat(document.croppedImage.height) / scale)
            let canvasSize = document.canvasSize(scale: scale)
            let fit = shownZoom.note(zoom ?? fitScale(for: canvasSize, in: geometry.size))
            let drawn = canvasSize.scaled(by: fit)
            let origin = document.imageOrigin(scale: scale).scaled(by: fit)
            ScrollView([.horizontal, .vertical]) {
                ZStack(alignment: .topLeading) {
                    if let rendered = renderCache.picture(of: document, scale: scale, draft: privacyDraft, moving: movingIDs,
                                                          backgroundWithin: backgroundHeld ? drawn.scaled(by: displayScale) : nil) {
                        Image(decorative: rendered, scale: scale).resizable()
                            .frame(width: drawn.width, height: drawn.height)
                    }
                    ZStack(alignment: .topLeading) {
                        Color.clear
                        ForEach(document.objects) { object in
                            if object.id == selectedID, tool == .move {
                                if object.kind == .image {
                                    imageLayerHandles(for: object, fit: fit)
                                } else {
                                    selectionHandles(for: object, fit: fit)
                                }
                            } else if extraSelection.contains(object.id), tool == .move {
                                ZStack {
                                    Rectangle().path(in: object.rect.scaled(by: fit))
                                        .stroke(Color.white.opacity(0.85), lineWidth: 2)
                                    Rectangle().path(in: object.rect.scaled(by: fit))
                                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                                }
                                .allowsHitTesting(false)
                            }
                        }
                        if let draft, draft.kind != .blur && draft.kind != .pixelate { DraftOverlay(object: draft, fit: fit, scale: scale) }
                        if let smartGuides { AnnotationSmartGuidesOverlay(result: smartGuides, fit: fit) }
                        if cropMode, let cropRect { cropOverlay(cropRect: cropRect, fit: fit, imageSize: imageSize) }
                        if tool == .eraser, let eraserLast {
                            // Black under white: the ring reads on light and dark
                                // pixels in either appearance (Color.primary turned white).
                            Circle()
                                .fill(Color.white.opacity(0.22))
                                .overlay(Circle().strokeBorder(Color.black.opacity(0.55), lineWidth: 2))
                                .overlay(Circle().strokeBorder(Color.white.opacity(0.9), lineWidth: 1))
                                .frame(width: eraserSize * 2 * fit, height: eraserSize * 2 * fit)
                                .position(eraserLast.scaled(by: fit))
                                .allowsHitTesting(false)
                        }
                    }
                    .frame(width: imageSize.width * fit, height: imageSize.height * fit)
                    .contentShape(Rectangle())
                    .coordinateSpace(name: "annotationCanvas")
                    .gesture(canvasGesture(fit: fit, imageSize: imageSize))
                    .allowsHitTesting(!canvasLocked)
                    .offset(x: origin.x, y: origin.y)
                    if let dropPlacement { AnnotationDropZoneOverlay(active: dropPlacement) }
                }
                .frame(width: drawn.width, height: drawn.height)
                .onDrop(of: AnnotationCanvasDropDelegate.acceptedTypes,
                        delegate: AnnotationCanvasDropDelegate(canvasSize: drawn, placement: $dropPlacement,
                                                               onDrop: { image, imageScale, placement in
                                                                   combine(image, imageScale: imageScale,
                                                                           placement: placement)
                                                               },
                                                               onDropLayer: { image, imageScale, location in
                                                                   // ⌥-drop: a free layer under the pointer.
                                                                   let point = CGPoint(x: (location.x - origin.x) / fit,
                                                                                       y: (location.y - origin.y) / fit)
                                                                   insertImageLayer(image, imageScale: imageScale ?? scale,
                                                                                    center: point)
                                                               },
                                                               onUnreadable: { status = "Could not read that as an image." }))
                .shadow(color: .black.opacity(0.16), radius: 14, y: 3)
                .padding(24)
                .frame(minWidth: geometry.size.width, minHeight: geometry.size.height)
                .background(NativeScrollChrome(.overlay))
            }.scrollIndicators(.aomQuiet)
            .background(Color(nsColor: .underPageBackgroundColor))
            .overlay(alignment: .bottom) {
                if isWriting || status != nil {
                    statusCapsule
                }
            }
            .contextMenu { canvasMenu }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Messages clear themselves once read (3.3 kept the last one forever);
        // one that ends in "…" stays until the work it names is done.
        .task(id: status) {
            guard let shown = status else { return }
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                 userInfo: [.announcement: shown,
                                            .priority: NSAccessibilityPriorityLevel.medium.rawValue])
            guard !shown.hasSuffix("…") else { return }
            let seconds = ClipboardStatusTiming.seconds(for: shown) + (Self.isProblem(shown) ? 3 : 0)
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled, status == shown { status = nil }
        }
    }

    /// A failure or a "nothing to do" message: shown with the warning glyph.
    static func isProblem(_ message: String) -> Bool {
        ["failed", "Could not", "Couldn't", "Nothing to", "No image", "No matching", "too large"]
            .contains { message.localizedCaseInsensitiveContains($0) }
    }

    /// 9.3.1: a file is being written. While Save As waits for a name it isn't
    /// yet, and the capsule said "Saving…" all that time.
    private var isWriting: Bool { exportInFlight && !choosingName }

    /// A message over the canvas: the opaque capsule, not a material (c.4),
    /// with a spinner while a save runs and Show in Finder after one.
    private var statusCapsule: some View {
        let message = isWriting ? "Saving…" : (status ?? "")
        let problem = !isWriting && Self.isProblem(message)
        return HStack(spacing: AOMSpace.x2) {
            if isWriting {
                ProgressView().controlSize(.small).accessibilityHidden(true)
            } else if problem {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(AOMColor.warning)
                    .accessibilityHidden(true)
            }
            Text(message).font(AOMFont.callout).foregroundStyle(AOMColor.text)
                .lineLimit(2)
            if !isWriting, let url = lastSavedURL, message.hasPrefix("Saved ") {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    .buttonStyle(.link)
                    .font(AOMFont.callout.weight(.medium))
            }
        }
        .padding(.horizontal, AOMSpace.x3).padding(.vertical, AOMSpace.x1 + 1)
        .aomInPanelCapsule().padding(.bottom, AOMSpace.x3)
        .frame(maxWidth: AOMSize.toastMaxWidth)
        .accessibilityElement(children: .contain)
    }

    /// Right-click on the canvas: what the … menu and the keys do, nearest
    /// first (b.4: every surface has its context menu).
    @ViewBuilder private var canvasMenu: some View {
        if document.canUndo { Button("Undo") { document.undo(); restoreSelectionAfterHistoryChange() } }
        if document.canRedo { Button("Redo") { document.redo(); restoreSelectionAfterHistoryChange() } }
        Divider()
        if selectedID != nil {
            Button("Copy Object") { copyObjects() }
            Button("Duplicate Object") { duplicateObjects() }
            Menu("Arrange") {
                Button(AnnotationArrangement.bringToFront.title) { arrangeSelection(.bringToFront) }
                Button(AnnotationArrangement.bringForward.title) { arrangeSelection(.bringForward) }
                Button(AnnotationArrangement.sendBackward.title) { arrangeSelection(.sendBackward) }
                Button(AnnotationArrangement.sendToBack.title) { arrangeSelection(.sendToBack) }
            }
            Button("Delete Object", role: .destructive) { deleteSelection() }
            Divider()
        }
        Button("Copy Image") { copyToClipboard() }
        Button("Paste Object") { pasteObjects() }
        if !document.objects.isEmpty { Button("Select All Objects") { selectAllObjects() } }
        Divider()
        Button("Zoom In") { zoomIn() }
        Button("Zoom Out") { zoomOut() }
        Button("Fit to Window") { zoom = nil }
    }

    private static let zoomSteps: [CGFloat] = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4]

    /// The next step from what is on show. 9.3.1: from Fit it went by 100 %, so
    /// Zoom In on a large capture shown at 40 % went to 125 %, and Zoom Out to
    /// 75 % made it larger.
    static func zoomStep(from shown: CGFloat, closer: Bool) -> CGFloat {
        closer ? zoomSteps.first { $0 > shown + 0.001 } ?? max(4, shown)
            : zoomSteps.last { $0 < shown - 0.001 } ?? min(0.25, shown)
    }

    func zoomIn() { zoom = Self.zoomStep(from: zoom ?? shownZoom.value, closer: true) }

    func zoomOut() { zoom = Self.zoomStep(from: zoom ?? shownZoom.value, closer: false) }

    private func fitScale(for imageSize: CGSize, in available: CGSize) -> CGFloat {
        guard imageSize.width > 0, imageSize.height > 0 else { return 1 }
        return max(0.01, min((available.width - 48) / imageSize.width, (available.height - 48) / imageSize.height))
    }

    private func selectionHandles(for object: AnnotationObject, fit: CGFloat) -> some View {
        let rect = object.rect.scaled(by: fit)
        return ZStack {
            Rectangle()
                .path(in: rect)
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            ForEach(ResizeHandle.allCases, id: \.self) { handle in
                Circle()
                    .fill(Color.white)
                    .overlay(Circle().stroke(Color.accentColor, lineWidth: 1.5))
                    .frame(width: 9, height: 9)
                    .position(handle.position(in: rect))
                    .highPriorityGesture(handleGesture(handle, object: object, fit: fit))
            }
        }
        .allowsHitTesting(true)
    }

    private func cropOverlay(cropRect: CGRect, fit: CGFloat, imageSize: CGSize) -> some View {
        let rect = cropRect.scaled(by: fit)
        return ZStack {
            Path { path in
                path.addRect(CGRect(origin: .zero, size: imageSize.scaled(by: fit)))
                path.addRect(rect)
            }
            .fill(Color.black.opacity(0.5), style: FillStyle(eoFill: true)).allowsHitTesting(false)
            Rectangle().path(in: rect).stroke(Color.white, lineWidth: 1).allowsHitTesting(false)
            Path { path in
                for division in 1...2 {
                    let fraction = CGFloat(division) / 3
                    path.move(to: CGPoint(x: rect.minX + rect.width * fraction, y: rect.minY))
                    path.addLine(to: CGPoint(x: rect.minX + rect.width * fraction, y: rect.maxY))
                    path.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * fraction))
                    path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * fraction))
                }
            }.stroke(Color.white.opacity(0.65), lineWidth: 1).allowsHitTesting(false)
            ForEach(ResizeHandle.allCases, id: \.self) { handle in
                RoundedRectangle(cornerRadius: 2, style: .continuous).fill(.white)
                    .frame(width: 12, height: 7).position(handle.position(in: rect))
                    .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("annotationCanvas"))
                        .onChanged { value in
                            if cropHandleOriginal == nil { cropHandleOriginal = cropRect }
                            guard let original = cropHandleOriginal else { return }
                            self.cropRect = crop(original, by: handle, to: value.location.scaled(by: 1 / fit))
                        }
                        .onEnded { _ in cropHandleOriginal = nil })
            }
        }
    }

    /// The crop with one handle moved. 9.3.1: in the ratio that was chosen,
    /// which any handle left while the menu went on naming it.
    private func crop(_ original: CGRect, by handle: ResizeHandle, to point: CGPoint) -> CGRect {
        let resized = handle.resize(original, to: point)
        guard cropAspect > 0 else { return boundedCrop(resized) }
        return AnnotationCropPreset.rect(ratio: cropAspect, covering: resized.size, from: handle.across(original),
                                         toward: CGPoint(x: handle.xDirection, y: handle.yDirection), in: pictureBounds)
    }

    // MARK: - Gestures

    /// Whether a drag drew something. 9.3.1: a click with the arrow, the tool
    /// an editor opens with, left a small arrow's head behind, and one with the
    /// pen a stroke of one point, which nobody sees but the layers.
    static func isDrawn(_ draft: AnnotationObject) -> Bool {
        if draft.kind.isFreehand { return draft.points.count > 1 }
        if draft.kind == .line || draft.kind == .arrow {
            let (start, end) = draft.lineEndpoints
            return hypot(end.x - start.x, end.y - start.y) >= 2
        }
        return draft.rect.width >= 2
    }

    /// 8.16 (N11): reads where text sits in the picture, once, for baseline
    /// guides. 9.2: of this picture; after a crop, a turn or a resize objects
    /// still caught on the lines of the one before.
    private func readTextBaselines(imageSize: CGSize) {
        let image = document.croppedImage
        textBaselines = (image, [])
        Task { @MainActor in
            guard let lines = try? await TextRecognitionService.recognizeWithLayout(image), textBaselines?.image === image else { return }
            textBaselines?.lines = AnnotationSmartGuides.baselines(fromNormalized: lines.prefix(200).map { $0.box }, imageHeight: imageSize.height)
        }
    }

    private func canvasGesture(fit: CGFloat, imageSize: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let point = value.startLocation.scaled(by: 1 / fit)
                let current = value.location.scaled(by: 1 / fit)

                if cropMode {
                    guard cropHandleOriginal == nil else { return }
                    var rect = CGRect(x: min(point.x, current.x), y: min(point.y, current.y),
                                      width: abs(current.x - point.x), height: abs(current.y - point.y))
                    if cropAspect > 0 {
                        let toward = CGPoint(x: current.x < point.x ? -1 : 1, y: current.y < point.y ? -1 : 1)
                        cropRect = AnnotationCropPreset.rect(ratio: cropAspect, covering: rect.size, from: point, toward: toward, in: pictureBounds)
                        return
                    }
                    if snapToEdges && !NSEvent.modifierFlags.contains(.command) {
                        let tolerance = 8 / fit
                        if rect.minX < tolerance { rect.size.width += rect.minX; rect.origin.x = 0 }
                        if rect.minY < tolerance { rect.size.height += rect.minY; rect.origin.y = 0 }
                        if abs(rect.maxX - imageSize.width) < tolerance { rect.size.width = imageSize.width - rect.minX }
                        if abs(rect.maxY - imageSize.height) < tolerance { rect.size.height = imageSize.height - rect.minY }
                    }
                    cropRect = boundedCrop(rect)
                    return
                }

                if tool == .move {
                    // Clicking picks the topmost object under the pointer;
                    // ⇧-click adds/removes it from a multi-selection.
                    if dragStart == nil {
                        dragStart = point
                        moveHasChanged = false
                        let hit = document.objects.last { object in
                            // Image layers hit-test their rotated outline (3.3.3).
                            object.kind == .image
                                ? AnnotationTransformGeometry.contains(point, rect: object.rect,
                                                                       rotation: object.resolvedRotation, tolerance: 4)
                                : object.rect.insetBy(dx: -4, dy: -4).contains(point)
                        }
                        if NSEvent.modifierFlags.contains(.shift), let hit {
                            toggleSelection(hit.id)
                            moveOriginals = []
                        } else {
                            if let hit, selectedIDs.contains(hit.id) {
                                makePrimary(hit.id)
                            } else {
                                extraSelection.removeAll()
                                selectedID = hit?.id
                            }
                            moveOriginals = hit == nil ? [] : document.objects.filter { selectedIDs.contains($0.id) }
                        }
                        if let hit { style = hit.style }
                    }
                    if !moveOriginals.isEmpty {
                        var dx = current.x - point.x, dy = current.y - point.y
                        guard dx != 0 || dy != 0 || moveHasChanged else { return }
                        // 8.16 (N11): edges, centres, equal spacing, then text baselines.
                        if smartGuidesEnabled && !NSEvent.modifierFlags.contains(.command) {
                            let moving = moveOriginals.dropFirst().reduce(moveOriginals[0].rect) { $0.union($1.rect) }
                            let movingIDs = Set(moveOriginals.map(\.id))
                            let others = document.objects.filter { !movingIDs.contains($0.id) }.map(\.rect)
                            if textBaselines?.image !== document.croppedImage { readTextBaselines(imageSize: imageSize) }
                            let guided = AnnotationSmartGuides.snap(moving: moving.offsetBy(dx: dx, dy: dy), others: others,
                                                                    canvas: imageSize, tolerance: 6 / fit, scale: scale,
                                                                    baselines: textBaselines?.lines ?? [])
                            dx += guided.offset.width
                            dy += guided.offset.height
                            smartGuides = guided
                        } else if smartGuides != nil {
                            smartGuides = nil
                        }
                        if !moveHasChanged {
                            document.beginChange()
                            moveHasChanged = true
                        }
                        for original in moveOriginals {
                            document.update(original.offsetBy(dx: dx, dy: dy))
                        }
                    }
                    return
                }

                if tool == .text || tool == .counter {
                    return // handled on tap
                }

                if tool == .eraser {
                    eraseStep(to: current)
                    return
                }

                if tool.isFreehand {
                    canvasDraft.append(current, tool: tool, style: style)
                    return
                }

                guard tool.isShape else { return }
                draft = AnnotationObject(kind: tool,
                                         rect: CGRect(x: min(point.x, current.x), y: min(point.y, current.y),
                                                      width: abs(current.x - point.x), height: abs(current.y - point.y)),
                                         style: style,
                                         // Lines and arrows keep the drag direction.
                                         points: tool == .line || tool == .arrow ? [point, current] : [])
            }
            .onEnded { value in
                defer { dragStart = nil; activeHandle = nil; moveOriginals = []; moveHasChanged = false; smartGuides = nil }
                if cropMode {
                    return
                }
                if tool == .move { return }
                if tool == .eraser {
                    if eraserLast == nil { eraseStep(to: value.location.scaled(by: 1 / fit)) }
                    finishEraserStroke()
                    return
                }
                if tool == .text || tool == .counter {
                    let point = value.location.scaled(by: 1 / fit)
                    placeTextLike(at: point)
                    return
                }
                if let draft, Self.isDrawn(draft) {
                    document.add(draft)
                    selectedID = draft.id
                }
                draft = nil
            }
    }

    private func handleGesture(_ handle: ResizeHandle, object: AnnotationObject, fit: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("annotationCanvas"))
            .onChanged { value in
                if resizeOriginal == nil { resizeOriginal = object; document.beginChange() }
                guard let original = resizeOriginal else { return }
                var updated = original
                updated.rect = handle.resize(original.rect, to: value.location.scaled(by: 1 / fit))
                // Freehand strokes and (3.3.3) line/arrow ends follow the rect.
                if original.kind.isFreehand || ((original.kind == .line || original.kind == .arrow) && original.points.count == 2) {
                    updated.points = original.points.map { point in
                        CGPoint(x: updated.rect.minX + (point.x - original.rect.minX) * updated.rect.width / max(1, original.rect.width),
                                y: updated.rect.minY + (point.y - original.rect.minY) * updated.rect.height / max(1, original.rect.height))
                    }
                }
                // A text box's height follows its wrapped lines.
                document.update(fittedText(updated))
            }
            .onEnded { _ in resizeOriginal = nil }
    }

    /// Places a text or counter object where the user clicked.
    private func placeTextLike(at point: CGPoint) {
        if tool == .text {
            // Text starts as a fixed-size box and grows as it is typed; an
            // empty box would be invisible and un-selectable.
            var object = AnnotationObject(kind: .text,
                                          rect: CGRect(x: point.x, y: point.y, width: 220, height: style.fontSize * 1.4),
                                          style: style, text: "Text")
            object.style.fontSize = style.fontSize
            object = fittedText(object)
            document.add(object)
            selectedID = object.id
            // Type straight into the properties bar's text field.
            DispatchQueue.main.async { textFieldFocused = true }
        } else {
            var object = AnnotationObject(kind: .counter,
                                          rect: CGRect(x: point.x - 14, y: point.y - 14, width: 28, height: 28),
                                          style: style, text: (style.counterStyle ?? .numbers).format(counterValue))
            object.style.color = style.color
            document.add(object)
            counterValue = min(9999, counterValue + 1)
            selectedID = object.id
        }
    }

    func applyCrop(_ rect: CGRect) {
        // Convert the canvas-space crop into image pixels for the document.
        let base = document.croppedImage
        let existing = document.cropRect ?? CGRect(x: 0, y: 0, width: CGFloat(base.width), height: CGFloat(base.height))
        let rect = boundedCrop(rect)
        let factor = scale
        let scaled = CGRect(x: existing.minX + rect.minX * factor,
                            y: existing.minY + rect.minY * factor,
                            width: rect.width * factor,
                            height: rect.height * factor)
        let cut = scaled.integral
        document.setCrop(cut)
        // 9.3.1: by whole pixels, as the picture was cut: a redaction slid by
        // up to one pixel off what it covers.
        let dx = (existing.minX - cut.minX) / factor, dy = (existing.minY - cut.minY) / factor
        document.objects = document.objects.map { $0.offsetBy(dx: dx, dy: dy) }
        cropRect = nil
        cropMode = false
        tool = .move
        // Object coordinates are relative to the cropped canvas, so a crop would
        // otherwise leave every existing annotation pointing at the wrong place.
        status = "Cropped."
    }
}
