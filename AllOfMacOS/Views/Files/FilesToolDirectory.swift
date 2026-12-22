import AOMCore
import SwiftUI

/// The four file tools people look for by name, as tiles under the shelf. The
/// page header's Tools menu has every one of them.
struct FilesToolDirectory: View {
    @ObservedObject var model: FileToolsModel

    private typealias Entry = (tool: FileToolsModel.Tool, symbol: String, tint: AOMTint, title: String, summary: String)
    private static let tools: [Entry] = [
        (.fileCompare, "rectangle.split.2x1.fill", .indigo, "Compare", "Two files, folders or PDFs side by side"),
        (.archives, "archivebox.fill", .amber, "Archives", "7z, RAR, tar and protected ZIP"),
        (.convertMedia, "photo.fill.on.rectangle.fill", .purple, "Convert Media", "Videos, sounds and images to other formats"),
        (.remoteFiles, "network", .teal, "Remote and Sync", "Files on other machines, kept in step")
    ]

    var body: some View {
        // Four in a row, or two by two.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: AOMSpace.x3) { ForEach(Self.tools, id: \.tool) { tile($0) } }
            Grid(horizontalSpacing: AOMSpace.x3, verticalSpacing: AOMSpace.x3) {
                GridRow { ForEach(Self.tools.prefix(2), id: \.tool) { tile($0) } }
                GridRow { ForEach(Self.tools.dropFirst(2), id: \.tool) { tile($0) } }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("File tools")
    }

    private func tile(_ entry: Entry) -> some View {
        Button { model.run(entry.tool) } label: {
            HStack(spacing: AOMSpace.x3) {
                AOMIconTile(entry.symbol, tint: entry.tint, size: AOMIcon.actionTile)
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.title).aomText(AOMFont.headline.weight(.semibold), AOMColor.text).lineLimit(1)
                    Text(entry.summary).aomText(AOMFont.callout, AOMColor.textGuide).lineLimit(2).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(AOMSpace.x3)
            .frame(minWidth: AOMFeatureSize.fileTool, maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .buttonStyle(AOMCardButtonStyle(radius: AOMRadius.tile))
        .help(entry.summary)
        .accessibilityLabel("Open \(entry.title)")
        .accessibilityHint(entry.summary)
    }
}
