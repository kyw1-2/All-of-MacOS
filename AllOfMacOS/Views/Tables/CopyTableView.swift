import AOMCore
import AppKit
import SwiftUI

/// 9.4 (Copy Table): the cells as they were read, to correct, then one press
/// for a spreadsheet, CSV or Markdown.
struct CopyTableView: View {
    @ObservedObject var model: CopyTableModel
    let close: @MainActor () -> Void

    var body: some View {
        AOMToolScaffold(focus: "Table", detail: model.size,
                        help: "Click a cell to correct it. Right-click a row to join it with the one above, for a cell of two lines that was read as two rows.",
                        helpTopic: "Copy Table", showsStatus: false) {
            if model.tables.count > 1 {
                AOMPopUp("Table", selection: $model.index) {
                    ForEach(model.tables.indices, id: \.self) { Text("Table \($0 + 1) of \(model.tables.count)").tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            if model.isChanged { Button("Undo Changes") { model.revert() } }
            Spacer(minLength: AOMSpace.x2)
            Menu("Copy As") {
                Button("CSV") { model.copy(as: .csv) }
                Button("Markdown") { model.copy(as: .markdown) }
                Divider()
                Button("Save as CSV…") { model.saveCSV() }
            }
            .fixedSize()
            .disabled(model.table == nil)
            Button("Copy Cells") { if model.copy(as: .tsv) { close() } }
                .aomPrimaryButton()
                .keyboardShortcut(.defaultAction)
                .disabled(model.table == nil)
                .help("Paste into Numbers, Excel or Google Sheets")
        } content: {
            content
        }
        .frame(minWidth: 520, minHeight: 300)
        .onAppear { model.start() }
        .onDisappear { model.stop() }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("table.cells", ["rows": model.table?.rowCount ?? 0, "columns": model.table?.columnCount ?? 0])
#endif
    }

    @ViewBuilder private var content: some View {
        if model.isReading {
            ProgressView("Reading the table…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let problem = model.problem {
            AOMEmptyState("No Table Found", systemImage: "tablecells", message: problem) {
                Button("Choose Another Area") {
                    close()
                    CaptureCoordinator.shared.captureTable()
                }
                .aomPrimaryButton()
            }
        } else if let table = model.table {
            VStack(alignment: .leading, spacing: AOMSpace.x3) {
                if model.isEstimate {
                    AOMNotice(.info, "Check the Cells", detail: Self.estimate) {
                        Button("Choose Another Area") {
                            close()
                            CaptureCoordinator.shared.captureTable()
                        }
                    }
                }
                grid(table)
            }
        }
    }

    static var estimate: String {
        if #available(macOS 26.0, *) { return "macOS saw no table here, so AOM sorted the text into cells by where it stands." }
        return "This version of macOS can’t read tables, so AOM sorted the text into cells by where it stands."
    }

    private func grid(_ table: RecognizedTable) -> some View {
        let widths = (0..<table.columnCount).map { CopyTableModel.width(of: $0, in: table) }
        return ScrollView([.horizontal, .vertical]) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(0..<table.rowCount, id: \.self) { row in
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(0..<table.columnCount, id: \.self) { column in
                            CopyTableCell(text: table[row, column], width: widths[column], isHeader: row == 0,
                                          label: "Row \(row + 1), column \(column + 1)") { model.set($0, row: row, column: column) }
                                .overlay(alignment: .trailing) {
                                    if column < table.columnCount - 1 { Rectangle().fill(AOMColor.hairline).frame(width: 1) }
                                }
                                .aomActionMenu { actions(row: row, column: column) }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .overlay(alignment: .bottom) {
                        if row < table.rowCount - 1 { Rectangle().fill(AOMColor.hairline).frame(height: 1) }
                    }
                }
            }
            .background(AOMColor.surface)
            .overlay { Rectangle().strokeBorder(AOMColor.hairline, lineWidth: 1) }
        }
        .defaultScrollAnchor(.topLeading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func actions(row: Int, column: Int) -> [AOMBarAction] {
        guard let table = model.table else { return [] }
        var list: [AOMBarAction] = []
        if row > 0 {
            list.append(.choice("Join with the Row Above", symbol: "arrow.up.to.line") { model.change { $0.joinRowAbove(row) } })
        }
        if table.rowCount > 1 { list.append(.choice("Remove Row", symbol: "minus.rectangle", startsGroup: true) { model.change { $0.removeRow(row) } }) }
        if table.columnCount > 1 {
            list.append(.choice("Remove Column", symbol: "minus.rectangle.portrait", startsGroup: table.rowCount <= 1) { model.change { $0.removeColumn(column) } })
        }
        return list
    }
}

/// One cell: plain text until it is clicked, as in a spreadsheet.
private struct CopyTableCell: View {
    let text: String
    let width: CGFloat
    let isHeader: Bool
    let label: String
    let set: (String) -> Void
    @State private var draft = ""
    @FocusState private var isEditing: Bool

    var body: some View {
        TextField(label, text: $draft, prompt: Text(""), axis: .vertical)
            .textFieldStyle(.plain)
            .labelsHidden()
            .aomText(isHeader ? AOMFont.headline : AOMFont.body, AOMColor.text)
            .lineLimit(1...6)
            .focused($isEditing)
            .padding(.horizontal, AOMSpace.x2)
            .padding(.vertical, AOMSpace.x1 + AOMSpace.x0_5)
            .frame(width: width, alignment: .topLeading)
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .background(isEditing ? AOMColor.accent.opacity(0.12) : (isHeader ? AOMColor.canvas : .clear))
            .contentShape(Rectangle())
            .onTapGesture { isEditing = true }
            .onAppear { draft = text }
            .onChange(of: text) { _, new in if new != draft { draft = new } }
            .onChange(of: draft) { _, new in set(new) }
            .accessibilityLabel(label)
            .accessibilityValue(text.isEmpty ? "Blank" : text)
    }
}

extension AOMFileToolsLauncher {
    /// A window for each picture, so that two tables can be compared.
    static func copyTable(_ image: CGImage) { show(CopyTableModel(image: image)) }

    static func show(_ model: CopyTableModel) {
        let key = "table." + UUID().uuidString
        AOMToolWindows.shared.show(key, title: "Copy Table", size: NSSize(width: 720, height: 460),
                                   minSize: NSSize(width: 520, height: 300), autosave: "AOMCopyTableWindow") {
            CopyTableView(model: model) { AOMToolWindows.shared.close(key) }
        }
    }
}
