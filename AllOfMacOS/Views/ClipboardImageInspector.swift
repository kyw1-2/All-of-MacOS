import AOMCore
import SwiftUI

/// An image item in a preview (parity gap P04): the picture, the places
/// where the search matches its text, and a region the user drags out to
/// read (on-device OCR of the full-resolution crop) or copy as an image.
///
/// `selection` is a unit rectangle with a top-left origin, owned by the
/// caller so its key handler can copy the region's text with ⌘C.
@MainActor
struct ClipboardImageInspector: View {
    let entry: ClipboardEntry
    let image: CGImage
    let query: String
    let store: ClipboardStore
    @Binding var selection: CGRect?
    @Binding var regionText: String?
    var onStatus: (String) -> Void = { _ in }

    @State private var lines: [ClipboardOCRLine] = []
    @State private var dragOrigin: CGPoint?
    @State private var reading = false
    @State private var readTask: Task<Void, Never>?
    @State private var copyTask: Task<Void, Never>?

    private var imageSize: CGSize { CGSize(width: image.width, height: image.height) }
    /// The places the search was found at. 9.2: found again when the text or the
    /// search changes, not with every move of a selection being drawn.
    @State private var matches: [CGRect] = []
    private func findMatches() {
        matches = ClipboardImageText.matchBoxes(in: lines, terms: ClipboardSearchQuery(query).highlightValues)
    }

    var body: some View {
        GeometryReader { geometry in
            let fitted = ClipboardImageText.fittedRect(imageSize: imageSize, in: CGRect(origin: .zero, size: geometry.size))
            ZStack(alignment: .topLeading) {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
                    .frame(width: geometry.size.width, height: geometry.size.height)
                ForEach(Array(matches.enumerated()), id: \.offset) { _, box in
                    let rect = ClipboardImageText.viewRect(for: box, in: fitted).insetBy(dx: -AOMSpace.x0_5, dy: -1)
                    RoundedRectangle(cornerRadius: AOMRadius.control - 1, style: .continuous)
                        .fill(AOMFeatureColor.findHighlight.opacity(0.32))
                        .overlay(RoundedRectangle(cornerRadius: AOMRadius.control - 1, style: .continuous)
                            .strokeBorder(AOMFeatureColor.findHighlight, lineWidth: 1.5))
                        .frame(width: max(AOMSpace.x1, rect.width), height: max(AOMSpace.x1, rect.height))
                        .position(x: rect.midX, y: rect.midY)
                        .allowsHitTesting(false)
                }
                if let selection {
                    let rect = ClipboardImageText.viewRect(for: selection, in: fitted)
                    Path { path in
                        path.addRect(fitted)
                        path.addRect(rect)
                    }
                    .fill(AOMFeatureColor.mediaDim, style: FillStyle(eoFill: true))
                    .allowsHitTesting(false)
                    Rectangle().strokeBorder(AOMColor.accent, lineWidth: 1.5)
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .local)
                .onChanged { value in
                    let origin = dragOrigin ?? value.startLocation
                    if dragOrigin == nil { dragOrigin = origin; regionText = nil; reading = false; readTask?.cancel(); copyTask?.cancel() }
                    let drawn = CGRect(x: min(origin.x, value.location.x), y: min(origin.y, value.location.y),
                                       width: abs(value.location.x - origin.x), height: abs(value.location.y - origin.y))
                    let unit = ClipboardImageText.unitRect(for: drawn, in: fitted)
                    selection = unit.width > 0 && unit.height > 0 ? unit : nil
                }
                .onEnded { _ in
                    dragOrigin = nil
                    readSelection()
                })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(matches.isEmpty ? "Image" : "Image, \(matches.count) matching text areas highlighted")
            .accessibilityHint("Drag over the image to read or copy part of it.")
        }
        .overlay(alignment: .bottom) { regionBar }
        .onChange(of: [entry.id, entry.contentVersion]) { _, _ in clear() }
        .onChange(of: query) { findMatches() }
        .task(id: [entry.id, entry.contentVersion]) {
            lines = entry.recognizedLines ?? []
            findMatches()
            if entry.recognizedLines == nil {
                let result = await store.recognizedLayout(for: entry.id, revision: entry.contentVersion)
                guard !Task.isCancelled else { return }
                lines = result
                findMatches()
            }
        }
        .onDisappear { readTask?.cancel(); copyTask?.cancel() }
        .help("Drag over the image to read or copy part of it")
    }

    @ViewBuilder private var regionBar: some View {
        if selection != nil {
            HStack(spacing: AOMSpace.x2) {
                if reading {
                    ProgressView().controlSize(.small)
                    Text("Reading text…").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                } else {
                    Text(regionText.map { $0.isEmpty ? "No text found in this area." : $0 } ?? "Let go to read this area.")
                        .font(AOMFont.caption).foregroundStyle(AOMColor.text).lineLimit(2).truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                Spacer(minLength: 0)
                Button("Copy Text") { copyText() }
                    .disabled(reading || (regionText ?? "").isEmpty)
                    .help("Copy the text in the selected area (⌘C)")
                Button("Copy Image") { copyImage() }
                    .help("Copy the selected area as an image")
                Button { clear() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(AOMColor.textSecondary) }
                    .buttonStyle(.plain).help("Clear Selection").accessibilityLabel("Clear Selection")
            }
            .font(AOMFont.callout.weight(.medium))
            .controlSize(.small)
            .buttonStyle(AOMSoftButtonStyle())
            .padding(.horizontal, AOMSpace.x3).padding(.vertical, AOMSpace.x2)
            .aomCard(radius: AOMRadius.well, padding: 0)
            .aomElevation(.raised)
            .padding(AOMSpace.x2)
        }
    }

    private func readSelection() {
        guard let region = selection else { return }
        readTask?.cancel()
        reading = true
        let stored = lines, entry = entry
        readTask = Task { @MainActor in
            // 9.3.1: the picture is read and decrypted away from the main
            // thread, where letting go of a selection waited for it. One that
            // can't be read any more still has its indexed text.
            let data = await Task.detached(priority: .userInitiated) { entry.imageData }.value
            guard !Task.isCancelled else { return }
            let text = await ClipboardImageText.recognizeRegion(imageData: data ?? Data(), region: region, storedLines: stored)
            guard !Task.isCancelled, selection == region else { return }
            regionText = text
            reading = false
        }
    }

    private func copyText() {
        guard let text = regionText, !text.isEmpty else { return }
        do { try store.copyDerivedText(text); onStatus("Text from the selected area copied.") }
        catch { onStatus(error.localizedDescription) }
    }

    private func copyImage() {
        guard let region = selection else { return }
        let entry = entry, since = store.clipboardVersion
        copyTask?.cancel()
        copyTask = Task {
            let crop = await Task.detached(priority: .userInitiated) {
                entry.imageData.flatMap { ClipboardImageText.croppedImage(imageData: $0, region: region) }
            }.value
            guard !Task.isCancelled else { return }
            guard let crop else { onStatus("Select a larger area to copy."); return }
            do { try await store.copyDerivedImage(crop, since: since); onStatus("Selected area copied as an image.") }
            catch is CancellationError {}
            catch { onStatus(error.localizedDescription) }
        }
    }

    private func clear() {
        readTask?.cancel()
        copyTask?.cancel()
        reading = false
        selection = nil
        regionText = nil
    }
}

/// Highlights of search matches on an image card's thumbnail.
struct ClipboardImageMatchOverlay: View {
    let lines: [ClipboardOCRLine]
    let terms: [String]
    let imageSize: CGSize

    var body: some View {
        GeometryReader { geometry in
            let fitted = ClipboardImageText.fittedRect(imageSize: imageSize, in: CGRect(origin: .zero, size: geometry.size))
            ForEach(Array(ClipboardImageText.matchBoxes(in: lines, terms: terms, limit: 40).enumerated()), id: \.offset) { _, box in
                let rect = ClipboardImageText.viewRect(for: box, in: fitted).insetBy(dx: -1.5, dy: -1)
                RoundedRectangle(cornerRadius: AOMRadius.control - 2, style: .continuous)
                    .fill(AOMFeatureColor.findHighlight.opacity(0.35))
                    .overlay(RoundedRectangle(cornerRadius: AOMRadius.control - 2, style: .continuous)
                        .strokeBorder(AOMFeatureColor.findHighlight, lineWidth: 1))
                    .frame(width: max(3, rect.width), height: max(3, rect.height))
                    .position(x: rect.midX, y: rect.midY)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
