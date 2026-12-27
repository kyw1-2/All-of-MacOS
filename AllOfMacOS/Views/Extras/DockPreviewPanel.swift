import AOMCore
import AppKit
import SwiftUI

/// What a Dock preview shows: one app's windows.
@MainActor
final class DockPreviewModel: ObservableObject {
    struct Card: Identifiable {
        let entry: SwitcherEntry
        let picture: WindowSwitcherController.Picture
        var id: CGWindowID { entry.windowID }
    }

    let app: NSRunningApplication
    let size: DockPreviews.Size
    var pid: pid_t { app.processIdentifier }
    var name: String { app.localizedName ?? "" }
    /// Screen Recording is on: without it there are icons and names only.
    var seesWindows = false
    @Published private(set) var cards: [Card] = []
    @Published private(set) var others = 0
    var chosen: (Card) -> Void = { _ in }
    var closes: (Card) -> Void = { _ in }
    var minimizes: (Card) -> Void = { _ in }

    init(app: NSRunningApplication, size: DockPreviews.Size) {
        self.app = app
        self.size = size
    }

    func take(_ entries: [SwitcherEntry]) {
        cards = entries.prefix(DockPreviews.most).map { entry in
            Card(entry: entry, picture: .init(seesWindows ? SwitcherThumbnailCache.shared.image(for: entry.windowID) : nil))
        }
        others = max(0, entries.count - DockPreviews.most)
    }

    /// Pure: as wide as the screen has room for; beside a Dock at the side,
    /// one column until it would be taller than the screen.
    nonisolated static func columns(_ count: Int, side: AOMDockPlace.Side, card: CGSize, in screen: CGSize) -> Int {
        guard count > 1 else { return 1 }
        if side == .bottom { return min(count, max(1, Int(screen.width * 0.9 / card.width))) }
        let rows = max(1, Int(screen.height * 0.8 / card.height))
        return min(count, Int((Double(count) / Double(rows)).rounded(.up)))
    }
}

/// The panel of a Dock preview. It never takes the keys or AOM's place in front.
@MainActor
final class DockPreviewPanel {
    let window: NSPanel
    private(set) var model: DockPreviewModel!
    /// The icon and the card, without the room for its shadow. AppKit coordinates.
    private(set) var icon = CGRect.zero
    private(set) var card = CGRect.zero
    private(set) var side = AOMDockPlace.Side.bottom

    init() {
        window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        AOMHUDWindow.configure(window)
        window.level = .popUpMenu
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = true
        window.isMovable = false
    }

    func show(_ model: DockPreviewModel, beside icon: CGRect, side: AOMDockPlace.Side, on screen: CGRect) {
        (self.model, self.icon, self.side) = (model, icon, side)
        let cardSize = DockPreviewView.cardSize(model.size)
        let columns = DockPreviewModel.columns(model.cards.count, side: side, card: cardSize, in: screen.size)
        let view = FirstClickHostingView(rootView: DockPreviewView(model: model, columns: columns).fixedSize())
        let size = view.fittingSize
        window.contentView = view
        card = AOMDockPlace.frame(of: size, beside: icon, side: side, in: screen)
        window.setFrame(card, display: true)
    }
}

/// A click in it counts though AOM isn't in front.
final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct DockPreviewView: View {
    @ObservedObject var model: DockPreviewModel
    let columns: Int

    /// A card with its name and the space round it.
    static func cardSize(_ size: DockPreviews.Size) -> CGSize {
        CGSize(width: size.picture.width + AOMSpace.x4, height: size.picture.height + AOMSpace.x8)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack(spacing: AOMSpace.x2) {
                if let icon = model.app.icon {
                    Image(nsImage: icon).resizable().frame(width: AOMIcon.listBadge, height: AOMIcon.listBadge).accessibilityHidden(true)
                }
                Text(model.name).aomText(AOMFont.headline, AOMColor.text).lineLimit(1)
                if model.others > 0 {
                    Text("\(model.others) more").aomText(AOMFont.caption, AOMColor.textGuide)
                }
            }
            .padding(.horizontal, AOMSpace.x1)
            Grid(alignment: .topLeading, horizontalSpacing: AOMSpace.x1, verticalSpacing: AOMSpace.x1) {
                ForEach(rows, id: \.first?.id) { row in
                    GridRow { ForEach(row) { DockPreviewCard(model: model, card: $0, picture: $0.picture) } }
                }
            }
        }
        .padding(AOMSpace.x3)
        .aomFloatingGlass()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Windows of \(model.name)")
    }

    private var rows: [[DockPreviewModel.Card]] {
        stride(from: 0, to: model.cards.count, by: max(1, columns)).map { Array(model.cards[$0..<min($0 + max(1, columns), model.cards.count)]) }
    }
}

private struct DockPreviewCard: View {
    let model: DockPreviewModel
    let card: DockPreviewModel.Card
    @ObservedObject var picture: WindowSwitcherController.Picture
    @State private var isHovered = false

    private var canClose: Bool { card.entry.axWindow != nil }
    private var canMinimize: Bool { canClose && card.entry.state == .normal }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
        Button { model.chosen(card) } label: {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                face
                    .frame(width: model.size.picture.width, height: model.size.picture.height)
                    .background(AOMColor.raised, in: shape)
                    .clipShape(shape)
                    .opacity(card.entry.state == .normal ? 1 : 0.7)
                HStack(spacing: AOMSpace.x1) {
                    Text(card.entry.title.isEmpty ? model.name : card.entry.title)
                        .aomText(AOMFont.caption, AOMColor.text).lineLimit(1).truncationMode(.middle)
                    if let state = card.entry.state.label {
                        Text(state).aomText(AOMFont.caption, AOMColor.textGuide).lineLimit(1).fixedSize()
                    }
                }
                .frame(width: model.size.picture.width, alignment: .leading)
            }
            .padding(AOMSpace.x1 + AOMSpace.x0_5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(isHovered ? AOMColor.rowHover : .clear, in: RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous))
        .overlay(alignment: .topTrailing) {
            if isHovered, canClose {
                HStack(spacing: 0) {
                    if canMinimize {
                        AOMIconButton("minus", label: "Minimize") { model.minimizes(card) }
                    }
                    AOMIconButton("xmark", label: "Close") { model.closes(card) }
                }
                .background(AOMColor.surface, in: Capsule())
                .padding(AOMSpace.x2)
            }
        }
        .onHover { isHovered = $0 }
        .accessibilityLabel([card.entry.title.isEmpty ? model.name : card.entry.title, card.entry.state.label].compactMap { $0 }.joined(separator: ", "))
        // 9.6.2: the same two without a pointer, and only where they work.
        .accessibilityActions {
            if canMinimize { Button("Minimize") { model.minimizes(card) } }
            if canClose { Button("Close") { model.closes(card) } }
        }
    }

    @ViewBuilder private var face: some View {
        if let image = picture.image {
            Image(decorative: image, scale: 2).resizable().scaledToFit()
        } else if let icon = model.app.icon {
            Image(nsImage: icon).resizable().scaledToFit().padding(AOMSpace.x5)
        } else {
            Image(systemName: "macwindow").font(AOMFont.title).foregroundStyle(AOMColor.textSecondary)
        }
    }
}
