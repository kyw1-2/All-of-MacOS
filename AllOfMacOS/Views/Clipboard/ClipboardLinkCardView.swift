import AOMCore
import SwiftUI

/// The body of a link card in the shelf. With link cards off (the default)
/// it is the offline site tile AOM has always drawn and nothing touches the
/// network. With them on, the page's title, site name and image load once
/// per session (parity gap P03); a title the user gave the item still wins.
@MainActor
struct ClipboardLinkCardContent: View {
    let entry: ClipboardEntry
    let compact: Bool
    let side: CGFloat
    /// The source app's colour, as it reads on the card.
    let mark: Color
    /// The user's title, or the host when the item was never renamed.
    let title: String
    let userTitled: Bool
    let fetches: Bool

    @State private var loadedKey: LoadKey?
    @State private var loadedCard: ClipboardLinkCard?
    @State private var loadedImage: CGImage?

    private struct LoadKey: Equatable { let id: UUID; let version: UUID; let fetches: Bool; let compact: Bool }
    private var loadKey: LoadKey {
        LoadKey(id: entry.id, version: entry.contentVersion, fetches: fetches, compact: compact)
    }
    private var card: ClipboardLinkCard? { loadedKey == loadKey && fetches ? loadedCard : nil }
    private var image: CGImage? { loadedKey == loadKey && fetches && !compact ? loadedImage : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? AOMSpace.x1 : AOMSpace.x2) {
            ZStack {
                RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
                    .fill(mark.opacity(0.12))
                if let image {
                    Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFill()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                } else {
                    Image(systemName: "safari")
                        .font(compact ? AOMFont.pageStatus.weight(.regular) : AOMFont.title.weight(.regular))
                        .imageScale(compact ? .medium : .large)
                        .foregroundStyle(mark)
                }
            }
            // The tile takes what the words leave it; at a set height the
            // card's header was pushed out.
            .frame(maxWidth: .infinity, maxHeight: compact ? AOMSpace.x10 + AOMSpace.x1 : side * 0.36)
            .clipShape(RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
            .layoutPriority(-1)
            Text(userTitled ? title : (card?.title ?? title))
                .aomText(compact ? AOMFont.caption.weight(.semibold) : AOMFont.headline, AOMColor.text)
                .lineLimit(2)
            if !compact, let site = card?.siteName, site.caseInsensitiveCompare(card?.title ?? "") != .orderedSame {
                Text(site).font(AOMFont.caption.weight(.medium)).foregroundStyle(AOMColor.textGuide).lineLimit(1)
            }
            Text(entry.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? entry.previewText)
                .aomText(compact ? AOMFont.badge : AOMFont.caption, AOMColor.accent)
                .lineLimit(card?.siteName == nil ? 2 : 1).truncationMode(.middle)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: loadKey) {
            guard !Task.isCancelled else { return }
            let key = loadKey
            loadedKey = key
            loadedCard = nil
            loadedImage = nil
            guard fetches, let url = ClipboardLinkPolicy.fetchableURL(for: entry) else { return }
            let store = ClipboardLinkMetadataStore.shared
            loadedCard = store.cachedCard(for: url)
            guard let loaded = await store.card(for: url, enabled: fetches),
                  !Task.isCancelled, loadedKey == key else { return }
            loadedCard = loaded
            guard !compact, let picture = await store.image(for: loaded, enabled: fetches),
                  !Task.isCancelled, loadedKey == key else { return }
            loadedImage = picture
        }
    }
}
