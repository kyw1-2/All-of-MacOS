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
        .padding(AOMSpace.x1)
        .aomCardBackground()
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("File tools")
    }

    private func tile(_ entry: Entry) -> some View {
        Button { model.run(entry.tool) } label: {
            HStack(spacing: AOMSpace.x3) {
                Image(systemName: entry.symbol).foregroundStyle(AOMColor.textGuide)
                Text(entry.title).aomText(AOMFont.body, AOMColor.text).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(AOMSpace.x3)
            .frame(minWidth: AOMFeatureSize.fileTool, maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .buttonStyle(AOMRowButtonStyle(radius: AOMRadius.control, dips: true))
        .help(entry.summary)
        .accessibilityLabel("Open \(entry.title)")
        .accessibilityHint(entry.summary)
    }
}
