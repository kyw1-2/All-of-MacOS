import AOMCore
import AppKit
import Combine
import SwiftUI

// MARK: - Subviews

/// 7.48: one capture in the gallery (CleanShot's history item, Paste's card):
/// the picture on its well with the most used actions over it on hover, the
/// name and its kind, size and time under it, and "…" with all of them.
struct CaptureCard: View {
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
enum CaptureGalleryMetrics {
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
