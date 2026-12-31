import AOMCore
import SwiftUI

enum SnapAssistMetrics {
    static let card = CGSize(width: AOMFeatureSize.switcherThumbnail.width + AOMSpace.x3,
                             height: AOMFeatureSize.switcherThumbnail.height + 52)
    static let gap = AOMSpace.x3
    static let padding = AOMSpace.x5
    /// The line on top and the padding below.
    static let chrome: CGFloat = 76
}

struct SnapAssistView: View {
    @ObservedObject var assist: SnapAssist

    var body: some View {
        VStack(spacing: AOMSpace.x3) {
            HStack {
                Text("Fill this side").aomText(AOMFont.headline, AOMColor.text)
                Spacer(minLength: AOMSpace.x2)
                AOMIconButton("xmark", label: "Close") { assist.dismiss() }
            }
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(SnapAssistMetrics.card.width), spacing: SnapAssistMetrics.gap),
                                         count: max(1, assist.grid.columns)), spacing: SnapAssistMetrics.gap) {
                    ForEach(assist.cards) { card in SnapAssistCard(card: card, picture: card.picture) { assist.choose(card) } }
                }
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: CGFloat(assist.grid.rows) * (SnapAssistMetrics.card.height + SnapAssistMetrics.gap))
            .frame(maxHeight: .infinity)
        }
        .padding(SnapAssistMetrics.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .aomFloatingSurface(.panel, radius: AOMRadius.panel)
        .onHover { assist.hover($0) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Windows for the other side")
    }
}

private struct SnapAssistCard: View {
    let card: SnapAssist.Card
    @ObservedObject var picture: WindowSwitcherController.Picture
    let choose: () -> Void
    @State private var isHovered = false

    var body: some View {
        let inner = RoundedRectangle(cornerRadius: AOMRadius.concentric(AOMRadius.card, inset: AOMSpace.x1 + AOMSpace.x0_5), style: .continuous)
        Button(action: choose) {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                face
                    .frame(width: AOMFeatureSize.switcherThumbnail.width, height: AOMFeatureSize.switcherThumbnail.height)
                    .background(AOMColor.raised, in: inner)
                    .clipShape(inner)
                HStack(spacing: AOMSpace.x1) {
                    if picture.image != nil, let icon = card.icon {
                        Image(nsImage: icon).resizable().frame(width: AOMIcon.listBadge, height: AOMIcon.listBadge).accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(card.title.isEmpty ? card.appName : card.title).aomText(AOMFont.callout, AOMColor.text)
                            .lineLimit(1).truncationMode(.middle)
                        if !card.title.isEmpty { Text(card.appName).aomText(AOMFont.caption, AOMColor.textGuide).lineLimit(1) }
                    }
                }
                .frame(width: AOMFeatureSize.switcherThumbnail.width, alignment: .leading)
            }
            .padding(AOMSpace.x1 + AOMSpace.x0_5)
            .background(isHovered ? AOMFill.accent(.chosen) : .clear,
                        in: RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(LauncherChipPressStyle())
        .onHover { isHovered = $0 }
        .accessibilityLabel("\(card.title.isEmpty ? card.appName : card.title), \(card.appName)")
    }

    @ViewBuilder private var face: some View {
        if let image = picture.image {
            Image(decorative: image, scale: 2).resizable().scaledToFit()
        } else if let icon = card.icon {
            Image(nsImage: icon).resizable().scaledToFit().padding(AOMSpace.x6)
        } else {
            Image(systemName: "macwindow").font(AOMFont.title.weight(.regular)).foregroundStyle(AOMColor.textSecondary)
        }
    }
}
