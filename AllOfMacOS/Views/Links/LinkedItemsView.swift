import AppKit
import SwiftUI

/// 7.28 (Hookmark): what the item in front is linked to, and every link.
struct LinkedItemsView: View {
    @ObservedObject var links: ItemLinks
    @State private var showAll = false

    var body: some View {
        // 7.31: on the tool-window layout (7.30) — it was the last 7.28 window
        // drawn with literal padding and system fonts.
        AOMToolScaffold(focus: showAll ? "\(links.library.links.count) link\(links.library.links.count == 1 ? "" : "s")"
                                       : (links.relatedTitle.isEmpty ? nil : links.relatedTitle),
                        detail: showAll ? nil : (links.related.isEmpty ? nil : "\(links.related.count) linked"),
                        help: "Link Current Item marks what's in front; run it on a second item to link the two both ways. Files are found again after a move. Copy Link gives an aom://link address that opens this list from a note.",
                        helpTopic: "Linked Items", showsStatus: false) {
            AOMSegmented("Show", selection: $showAll) {
                Text("This Item").tag(false)
                Text("All Links").tag(true)
            }
            .labelsHidden()
            .fixedSize()
            Spacer(minLength: AOMSpace.x2)
            Button("Link Current Item") { links.linkCurrentItem() }
                .help("Mark the item in front, then link it to the next one")
        } content: {
            if showAll { allLinks } else { current }
        }
        .frame(minWidth: 460, minHeight: 340)
    }

    private var current: some View {
        AOMToolListCard("Linked to", isEmpty: links.related.isEmpty) {
            List(links.related) { item in row(item) }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
        } empty: {
            AOMEmptyState(links.relatedTitle.isEmpty ? "No item read yet" : "Nothing linked yet", systemImage: "link",
                          message: "Run Link Current Item on two items to link them.")
        }
    }

    private var allLinks: some View {
        AOMToolListCard("All links", isEmpty: links.library.links.isEmpty) {
            List {
                ForEach(Array(links.library.links.enumerated()), id: \.offset) { _, link in
                    if let a = links.item(link.a), let b = links.item(link.b) {
                        HStack(spacing: AOMSpace.x2) {
                            Button(a.title) { links.open(a) }.buttonStyle(.link).lineLimit(1)
                            Image(systemName: "arrow.left.arrow.right").font(AOMFont.caption).foregroundStyle(AOMColor.textSecondary)
                            Button(b.title) { links.open(b) }.buttonStyle(.link).lineLimit(1)
                            Spacer(minLength: AOMSpace.x2)
                            Button { links.unlink(link.a, link.b) } label: { Image(systemName: "link.badge.minus") }
                                .buttonStyle(.borderless).help("Remove this link").accessibilityLabel("Remove link")
                        }
                        .frame(minHeight: AOMSize.rowStandard)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        } empty: {
            AOMEmptyState("No links yet", systemImage: "link", message: "Link Current Item links two items both ways.")
        }
    }

    private func row(_ item: ItemLinks.Item) -> some View {
        HStack(spacing: AOMSpace.x2) {
            Image(systemName: Self.symbol(item)).frame(width: AOMIcon.row).foregroundStyle(AOMColor.textSecondary)
            VStack(alignment: .leading, spacing: 0) {
                Text(item.title).font(AOMFont.headline).lineLimit(1)
                Text(Self.detail(item)).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: AOMSpace.x2)
            Button("Open") { links.open(item) }.controlSize(.small)
        }
        .frame(minHeight: AOMSize.listRowDouble)
        .contextMenu {
            Button("Open") { links.open(item) }
            Button("Copy Link") {
                AOMPlainText.write(ItemLinks.deepLink(for: item.id))
            }
        }
    }

    static func symbol(_ item: ItemLinks.Item) -> String {
        guard let url = URL(string: item.url) else { return "link" }
        if url.isFileURL { return url.hasDirectoryPath ? "folder" : "doc" }
        switch url.scheme ?? "" {
        case "http", "https": return "globe"
        case "message": return "envelope"
        default: return "link"
        }
    }

    static func detail(_ item: ItemLinks.Item) -> String {
        guard let url = URL(string: item.url) else { return item.url }
        return url.isFileURL ? (url.path as NSString).abbreviatingWithTildeInPath : (url.host ?? item.url)
    }
}

/// 7.63 (Ghidra report §2 #10, Hookmark's Related): what a file is linked
/// to, in a Files row — a link mark beside its name, kept current as links
/// change, and a Linked Items menu in its context menu. Nothing when it has
/// no links. Matched by path only (rows redraw often); the window behind
/// "All Linked Items…" also finds a moved file's links through its bookmark.
struct LinkedItemsMark: View {
    let url: URL
    @ObservedObject private var links = ItemLinks.shared

    var body: some View {
        let count = links.linked(to: url).count
        if count > 0 {
            Image(systemName: "link")
                .font(AOMFont.caption)
                .foregroundStyle(AOMColor.textSecondary)
                .help("Linked to \(count) item\(count == 1 ? "" : "s")")
                .accessibilityLabel("Linked to \(count) item\(count == 1 ? "" : "s")")
        }
    }
}

/// A view of its own: a row's menu is asked for when it opens.
struct LinkedItemsMenu: View {
    let url: URL

    init(_ url: URL) { self.url = url }

    var body: some View {
        let linked = ItemLinks.shared.linked(to: url)
        if !linked.isEmpty {
            Menu("Linked Items") {
                ForEach(linked) { item in
                    Button { ItemLinks.shared.open(item) } label: { Label(item.title, systemImage: LinkedItemsView.symbol(item)) }
                }
                Divider()
                Button("All Linked Items…") { ItemLinks.shared.showRelated(toFile: url) }
            }
        }
    }
}

extension AOMFileToolsLauncher {
    static func linkedItems() {
        AOMToolWindows.shared.show("linked-items", title: "Linked Items", size: NSSize(width: 520, height: 420),
                                   minSize: NSSize(width: 440, height: 320), autosave: "AOMLinkedItemsWindow") {
            LinkedItemsView(links: ItemLinks.shared)
        }
    }
}
