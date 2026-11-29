import AppKit
import SwiftUI

/// 7.28 (Hookmark): what the item in front is linked to, and every link.
struct LinkedItemsView: View {
    @ObservedObject var links: ItemLinks
    @State private var showAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("", selection: $showAll) {
                Text("This Item").tag(false)
                Text("All Links (\(links.library.links.count))").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if showAll { allLinks } else { current }
            Text("Link Current Item marks what's in front; run it on a second item to link the two both ways. Files are found again after a move.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(minWidth: 440, minHeight: 320, alignment: .topLeading)
    }

    private var current: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(links.relatedTitle.isEmpty ? "No item read yet" : links.relatedTitle).font(.headline).lineLimit(2)
            if links.related.isEmpty {
                Text("Nothing is linked to this item yet.").font(.callout).foregroundStyle(.secondary)
                Spacer()
            } else {
                List(links.related) { item in row(item) }.listStyle(.inset)
            }
        }
    }

    private var allLinks: some View {
        List {
            ForEach(Array(links.library.links.enumerated()), id: \.offset) { _, link in
                if let a = links.item(link.a), let b = links.item(link.b) {
                    HStack(spacing: 8) {
                        Button(a.title) { links.open(a) }.buttonStyle(.link).lineLimit(1)
                        Image(systemName: "arrow.left.arrow.right").font(.caption).foregroundStyle(.secondary)
                        Button(b.title) { links.open(b) }.buttonStyle(.link).lineLimit(1)
                        Spacer()
                        Button { links.unlink(link.a, link.b) } label: { Image(systemName: "link.badge.minus") }
                            .buttonStyle(.borderless).help("Remove this link").accessibilityLabel("Remove link")
                    }
                }
            }
        }
        .listStyle(.inset)
    }

    private func row(_ item: ItemLinks.Item) -> some View {
        HStack(spacing: 10) {
            Image(systemName: Self.symbol(item)).frame(width: 18).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).font(.callout.weight(.medium)).lineLimit(1)
                Text(Self.detail(item)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Button("Open") { links.open(item) }.controlSize(.small)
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

extension AOMFileToolsLauncher {
    static func linkedItems() {
        AOMToolWindows.shared.show("linked-items", title: "Linked Items", size: NSSize(width: 520, height: 420),
                                   minSize: NSSize(width: 440, height: 320), autosave: "AOMLinkedItemsWindow") {
            LinkedItemsView(links: ItemLinks.shared)
        }
    }
}
