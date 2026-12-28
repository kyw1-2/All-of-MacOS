import AOMCore
import SwiftUI

/// The four file tools people look for by name, below recent files. The
/// page header's Tools menu has every one of them.
struct FilesToolDirectory: View {
    @ObservedObject var model: FileToolsModel

    private typealias Entry = (tool: FileToolsModel.Tool, symbol: String, title: String, summary: String)
    private static let tools: [Entry] = [
        (.fileCompare, "rectangle.split.2x1.fill", "Compare", "Two files, folders or PDFs side by side"),
        (.archives, "archivebox.fill", "Archives", "7z, RAR, tar and protected ZIP"),
        (.convertMedia, "photo.fill.on.rectangle.fill", "Convert Media", "Videos, sounds and images to other formats"),
        (.remoteFiles, "network", "Remote and Sync", "Files on other machines, kept in step")
    ]

    var body: some View {
        AOMModuleGrid(minimum: AOMFeatureSize.fileTool) { ForEach(Self.tools, id: \.tool) { tile($0) } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("File tools")
    }

    private func tile(_ entry: Entry) -> some View {
        Button { model.run(entry.tool) } label: {
            AOMModuleFace(title: entry.title, detail: entry.summary, symbol: entry.symbol)
        }
        .buttonStyle(AOMModuleButtonStyle())
        .help(entry.summary)
        .accessibilityLabel("Open \(entry.title)")
        .accessibilityHint(entry.summary)
    }
}
