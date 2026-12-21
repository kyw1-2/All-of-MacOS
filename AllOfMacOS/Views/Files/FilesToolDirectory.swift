import SwiftUI

/// The file tools people reach for, one line each. 9.0: every one has its own
/// icon tile and says what it does under its name, which used to be a tooltip
/// only. The complete menu stays in the header.
struct FilesToolDirectory: View {
    @ObservedObject var model: FileToolsModel

    private static let rows: [(tool: FileToolsModel.Tool, symbol: String, tint: AOMTint, title: String, summary: String)] = [
        (.fileCompare, "rectangle.split.2x1.fill", .indigo, "Compare", "Two files, folders or PDFs side by side"),
        (.archives, "archivebox.fill", .amber, "Archives", "7z, RAR, tar and protected ZIP"),
        (.convertMedia, "photo.fill.on.rectangle.fill", .purple, "Convert Media", "Videos, sounds and images to other formats"),
        (.remoteFiles, "network", .teal, "Remote and Sync", "Files on other machines, kept in step")
    ]

    var body: some View {
        AOMSection("Tools", help: "Every file tool is also in the Tools menu in the page header.") {
            ForEach(Self.rows, id: \.tool) { row in
                Button { model.run(row.tool) } label: {
                    HStack(spacing: AOMSpace.x3) {
                        AOMIconTile(row.symbol, tint: row.tint, size: AOMIcon.launcherTile)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(row.title).aomText(AOMFont.body.weight(.medium), AOMColor.text)
                            Text(row.summary).aomText(AOMFont.callout, AOMColor.textGuide).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(AOMFont.caption.weight(.semibold))
                            .foregroundStyle(AOMColor.textTertiary)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, AOMSpace.rowInset)
                    .padding(.vertical, AOMSpace.x2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .aomCalmHover(radius: AOMRadius.control)
                .help(row.summary)
                .accessibilityLabel("Open \(row.title)")
                .accessibilityHint(row.summary)
                .overlay(alignment: .top) {
                    if row.tool != Self.rows.first?.tool {
                        AOMRowDivider(inset: AOMSpace.rowInset + AOMIcon.launcherTile + AOMSpace.x3)
                    }
                }
            }
        }
    }
}
