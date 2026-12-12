import SwiftUI

/// The browser is a workspace, not a file operation. A direct entry point
/// stays reachable even with a tall favorites list or a narrow window.
struct FilesTwoPaneShortcut: View {
    @ObservedObject var model: FileToolsModel

    var body: some View {
        Button {
            guard !FilesPageSamples.enabled else { return }
            model.run(.dualPane)
        } label: {
            Label("Two-Pane", systemImage: "rectangle.split.2x1")
        }
        .help("Browse two folders side by side")
        .accessibilityLabel("Open Two-Pane Browser")
    }
}

/// 7.46: the file tools people reach for, one row each with its symbol, a
/// line of what it does and its own Open button. The page used to hide them
/// all behind one Tools menu; the complete menu stays in the header.
struct FilesToolDirectory: View {
    @ObservedObject var model: FileToolsModel

    private static let rows: [(tool: FileToolsModel.Tool, symbol: String, title: String, summary: String)] = [
        (.folderCompare, "folder.badge.questionmark", "Compare Folders", "Show what differs between two folders"),
        (.fileCompare, "doc.on.doc", "Compare Two Files", "Show the changes between two files"),
        (.archives, "archivebox", "Archives", "Open and extract 7z, RAR, tar and protected ZIP"),
        (.convertMedia, "photo.on.rectangle", "Convert Media", "Change image and video formats with presets"),
        (.remoteFiles, "network", "Remote and Sync", "Reach files on other machines and keep them in step")
    ]

    var body: some View {
        AOMSection("Tools", help: "Every file tool is also in the Tools menu in the page header.") {
            ForEach(Self.rows, id: \.tool) { row in
                HStack(spacing: AOMSpace.x3) {
                    Image(systemName: row.symbol)
                        .font(AOMFont.title)
                        .symbolRenderingMode(.hierarchical)
                        .frame(width: AOMIcon.row)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                        Text(row.title).font(AOMFont.headline)
                        Text(row.summary).font(AOMFont.caption)
                            .foregroundStyle(AOMColor.textGuide)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Button("Open") { model.run(row.tool) }
                        .buttonStyle(AOMSoftButtonStyle())
                        .help("Open \(row.title)")
                        .accessibilityLabel("Open \(row.title)")
                }
                .padding(.horizontal, AOMSpace.rowInset)
                .padding(.vertical, AOMSpace.x2)
                .overlay(alignment: .top) {
                    if row.tool != Self.rows.first?.tool { AOMRowDivider(inset: AOMSpace.rowSymbolInset) }
                }
                .accessibilityElement(children: .contain)
            }
        }
    }
}
