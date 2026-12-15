import SwiftUI

/// 7.67 (redesign P1): the file tools people reach for, one quiet line each —
/// the glyph, the name and a chevron; what a tool does is its tooltip. They
/// sat as loud as the files, each with its own Open button. The complete
/// menu stays in the header.
struct FilesToolDirectory: View {
    @ObservedObject var model: FileToolsModel

    private static let rows: [(tool: FileToolsModel.Tool, symbol: String, title: String, summary: String)] = [
        (.fileCompare, "rectangle.split.2x1", "Compare", "Two files, folders or PDFs side by side"),
        (.archives, "archivebox", "Archives", "Open and extract 7z, RAR, tar and protected ZIP"),
        (.convertMedia, "photo.on.rectangle", "Convert Media", "Change image and video formats with presets"),
        (.remoteFiles, "network", "Remote and Sync", "Reach files on other machines and keep them in step")
    ]

    var body: some View {
        AOMSection("Tools", help: "Every file tool is also in the Tools menu in the page header.") {
            ForEach(Self.rows, id: \.tool) { row in
                Button { model.run(row.tool) } label: {
                    HStack(spacing: AOMSpace.x2) {
                        Image(systemName: row.symbol)
                            .foregroundStyle(AOMColor.textSecondary)
                            .frame(width: AOMIcon.row)
                            .accessibilityHidden(true)
                        Text(row.title).font(AOMFont.body)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(AOMFont.caption.weight(.semibold))
                            .foregroundStyle(AOMColor.textTertiary)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, AOMSpace.rowInset)
                    .frame(minHeight: AOMSize.rowStandard)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .aomCalmHover(radius: AOMRadius.control)
                .help(row.summary)
                .accessibilityLabel("Open \(row.title)")
                .accessibilityHint(row.summary)
                .overlay(alignment: .top) {
                    if row.tool != Self.rows.first?.tool { AOMRowDivider(inset: AOMSpace.rowSymbolInset) }
                }
            }
        }
    }
}
