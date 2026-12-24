import AOMCore
import AppKit
import SwiftUI

/// 7.66 (redesign P0): an item as Notes and Mail list one — the source app's
/// icon (the picture, the colour), the title in Headline over the kind and the
/// source, the time at the end. 9.3 (U2): under the pointer the time gives way
/// to the two actions used most and "…", as at the end of every row.
struct ClipboardLibraryRow: View {
    let entry: ClipboardEntry
    let title: AttributedString
    /// Nil for what AOM itself made.
    let source: String?
    /// Not in the Pinned section, whose title already says it.
    let showsPin: Bool
    let isSelected: Bool
    /// The keys are on it while others are picked.
    let isAtCursor: Bool
    /// Whether it is among those being picked; nil: nothing is.
    let mark: Bool?
    let isPicking: Bool
    let onPick: () -> Void
    let onCopy: () -> Void
    let onDrag: () -> NSItemProvider
    /// Some of what can be done to this one, whatever else is chosen.
    let own: @MainActor (Set<AOMVerb>) -> [AOMBarAction]
    /// The menu.
    let actions: @MainActor () -> [AOMBarAction]
    @State private var isHovered = false
    @State private var isMenuOpen = false
    /// One of the lists at the end of the row is.
    @State private var isListOpen = false

    var body: some View {
        let detail = [entry.kind.displayName, source].compactMap { $0 }.aomMetaLine()
        HStack(spacing: AOMSpace.x3) {
            ClipboardRowLead(entry: entry, concealed: ClipboardSecretDisplay.conceals(entry))
                .overlay(alignment: .bottomTrailing) { AOMPickMark(isPicked: mark).offset(x: AOMSpace.x1, y: AOMSpace.x1) }
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text(title)
                    .font(AOMFont.headline)
                    .lineLimit(1)
                    // 7.21 (HIG Lists and tables): a link or file keeps its
                    // beginning and its end ("developer.apple.com/…/sidebars").
                    .truncationMode(entry.kind == .link || entry.kind == .file ? .middle : .tail)
                Text(detail)
                    .aomText(AOMFont.callout, .aomGuide)
                    .lineLimit(1)
            }
            .layoutPriority(1)
            Spacer(minLength: AOMSpace.x1)
            if !isPicking, isHovered || isListOpen {
                AOMRowActions(target: "Clip", symbols: own(ClipActionList.row), isOpen: $isListOpen, actions: actions)
            } else {
                end
            }
        }
        .padding(.vertical, AOMSpace.x1)
        .frame(minHeight: ClipboardRowLead.side + AOMSpace.x2)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .help(ClipboardSecretDisplay.title(entry))
        .simultaneousGesture(TapGesture(count: 2).onEnded { if !isPicking { onCopy() } })
        .onDrag(onDrag)
        .overlay {
            // The list would choose this one alone.
            if isPicking { Color.clear.contentShape(Rectangle()).onTapGesture(perform: onPick).accessibilityHidden(true) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(mark.map { $0 ? "Selected" : "Not selected" } ?? "")
        .aomActionMenu(isOpen: $isMenuOpen, actions)
        .listRowSeparator(.hidden)
        .aomRowPlate(isSelected, ringed: isMenuOpen || isAtCursor)
    }

    private var end: some View {
        VStack(alignment: .trailing, spacing: AOMSpace.x0_5) {
            Text(AOMRelativeTime.string(entry.lastCopiedAt))
                .aomText(AOMFont.caption.monospacedDigit(), .aomGuide)
                .lineLimit(1)
            if showsPin, !entry.pinboardIDs.isEmpty {
                Image(systemName: "pin.fill").font(AOMFont.caption).foregroundStyle(.secondary)
                    .accessibilityLabel("Pinned")
            }
        }
        .fixedSize()
    }
}

/// A list row's leading mark: the picture for an image, the colour for a
/// colour, a lock for a hidden item, otherwise the source app's icon (the
/// kind's symbol when the app is unknown). Images decode off the main thread.
private struct ClipboardRowLead: View {
    let entry: ClipboardEntry
    let concealed: Bool
    @Environment(\.aomPageActivity) private var pageActivity
    @State private var decoded: (revision: UUID, image: CGImage)?
    static let side: CGFloat = 32

    var body: some View {
        content
            .frame(width: Self.side, height: Self.side)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var content: some View {
        let shape = RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
        if concealed {
            symbol("lock")
        } else if entry.kind == .color, let hex = entry.text {
            shape.fill(Color(nsColor: ClipboardColorEditor.color(hex) ?? .black))
                .overlay(shape.strokeBorder(AOMColor.hairline, lineWidth: 0.5))
        } else if entry.kind == .image {
            Group {
                if let image = decoded?.revision == entry.contentVersion ? decoded?.image : nil {
                    Image(decorative: image, scale: 1).resizable().interpolation(.medium).aspectRatio(contentMode: .fill)
                } else {
                    symbol("photo")
                }
            }
            .frame(width: Self.side, height: Self.side)
            .clipShape(shape)
            .overlay(shape.strokeBorder(AOMColor.hairline, lineWidth: 0.5))
            .aomVisibleTask(id: entry.contentVersion) { await decode() }
        } else if let icon = AppMetadataCache.shared.icon(for: entry.sourceBundleID) {
            Image(nsImage: icon).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
        } else {
            symbol(entry.kind.symbol)
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .aomText(AOMFont.body, .secondary)
            .frame(width: Self.side, height: Self.side)
            .background(AOMColor.track, in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
    }

    private func decode() async {
        guard decoded?.revision != entry.contentVersion else { return }
        let snapshot = entry
        // Three times the row's side covers any display.
        guard let result = await ClipboardThumbnailCache.shared.preview(of: snapshot, maximumPixels: Int(Self.side) * 3),
              !Task.isCancelled, pageActivity.isActive, let image = result.image else { return }
        decoded = (snapshot.contentVersion, image)
    }
}
