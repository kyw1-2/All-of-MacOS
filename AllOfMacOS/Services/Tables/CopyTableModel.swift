import AOMCore
import AppKit
import UniformTypeIdentifiers

/// 9.4 (Copy Table): the tables of one picture, shown as cells to look over
/// and put right before they are copied.
@MainActor
final class CopyTableModel: ObservableObject {
    @Published var tables: [RecognizedTable]
    @Published var index = 0
    @Published private(set) var isReading = false
    @Published private(set) var problem: String?
    /// Worked out from where the text stands, so a cell may be wrong.
    @Published private(set) var isEstimate = false
    private(set) var read: [RecognizedTable]
    let image: CGImage?
    private var task: Task<Void, Never>?

    init(image: CGImage?, tables: [RecognizedTable] = [], isEstimate: Bool = false) {
        self.image = image
        self.tables = tables
        self.isEstimate = isEstimate
        read = tables
    }

    var table: RecognizedTable? { tables.indices.contains(index) ? tables[index] : nil }
    var isChanged: Bool { tables != read }
    var size: String? {
        guard let table else { return nil }
        return "\(table.rowCount) row\(table.rowCount == 1 ? "" : "s"), \(table.columnCount) column\(table.columnCount == 1 ? "" : "s")"
    }

    func start() {
        guard tables.isEmpty, let image else { return }
        task?.cancel()
        isReading = true
        problem = nil
        task = Task { [weak self] in
            do {
                let reading = try await TableRecognizer.read(image, options: .fromSettings(.shared, keepsLineBreaks: true))
                guard !Task.isCancelled, let self else { return }
                self.tables = reading.tables
                self.read = reading.tables
                self.index = 0
                self.isEstimate = reading.isEstimate
                self.problem = reading.tables.isEmpty ? "No text was found in the picture." : nil
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.problem = error.localizedDescription
            }
            self?.isReading = false
        }
    }

    func stop() { task?.cancel() }

    // MARK: Putting it right

    func set(_ text: String, row: Int, column: Int) {
        guard let table, table[row, column] != text else { return }
        tables[index][row, column] = text
    }

    func change(_ edit: (inout RecognizedTable) -> Void) {
        guard tables.indices.contains(index) else { return }
        edit(&tables[index])
    }

    func revert() { tables = read }

    // MARK: Taking it along

    /// `pasteboard`: for tests. Tabs and lines are what Numbers, Excel and
    /// Google Sheets put into cells.
    @discardableResult
    func copy(as format: RecognizedTable.Format, to pasteboard: NSPasteboard = .general) -> Bool {
        guard let table, !table.isEmpty else { return false }
        let text = table.text(as: format)
        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else {
            GestureHUD.shared.show(title: "Couldn't Copy", detail: "The table could not be put on the clipboard.", kind: .failure)
            return false
        }
        if format == .tsv { pasteboard.setString(text, forType: .tabularText) }
        if pasteboard === NSPasteboard.general {
            GestureHUD.shared.show(title: format == .tsv ? "Table Copied" : "Copied as \(format.title)", detail: size)
        }
        return true
    }

    func saveCSV() {
        guard let table else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "Table.csv"
        guard AOMOverlayActivation.runModal(panel) == .OK, let url = panel.url else { return }
        // Excel reads a CSV without this mark as another alphabet than UTF-8.
        let data = Data([0xEF, 0xBB, 0xBF]) + Data(table.csv.utf8)
        do { try data.write(to: url, options: .atomic) } catch {
            GestureHUD.shared.show(title: "Couldn't Save", detail: error.localizedDescription, kind: .failure)
        }
    }

    /// Pure: wide enough for its longest line within limits; a Korean letter
    /// takes about two Latin ones.
    nonisolated static func width(of column: Int, in table: RecognizedTable) -> CGFloat {
        let longest = (0..<table.rowCount).flatMap { table[$0, column].split(separator: "\n") }.map { line in
            line.unicodeScalars.reduce(CGFloat(0)) { $0 + ($1.value > 0x2E80 ? 13 : 7.5) }
        }.max() ?? 0
        return min(260, max(72, longest + 24))
    }
}
