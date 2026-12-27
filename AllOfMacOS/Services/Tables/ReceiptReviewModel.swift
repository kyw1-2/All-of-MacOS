import AOMCore
import AppKit

/// 9.8: the scanned pages, read one by one on this Mac. Nothing of it is kept.
@MainActor
final class ReceiptReviewModel: ObservableObject {
    let pages: [CGImage]
    /// One for each page read so far, in page order.
    @Published private(set) var rows: [ReceiptRow]
    /// The page being read; nil when done or stopped.
    @Published private(set) var reading: Int?

    var ready: [ReceiptRow] { rows.filter(\.isReady) }

    /// `rows`: only the previews'.
    init(pages: [CGImage], rows: [ReceiptRow] = []) {
        self.pages = pages
        self.rows = rows
    }

    private var task: Task<Void, Never>?
    private var generation = UUID()
    var recognize: (CGImage) async throws -> [ReceiptLine] = { image in
        try await TextRecognitionService.recognizeWithLayout(image).map { ReceiptLine($0.text, box: $0.box) }
    }
    var write: (String) -> Bool = { text in
        let board = NSPasteboard.general
        board.clearContents()
        guard board.setString(text, forType: .string) else { return false }
        board.setString(text, forType: .tabularText)
        return true
    }

    func start() {
        guard task == nil, rows.count < pages.count else { return }
        let token = UUID()
        generation = token
        let first = rows.count
        reading = first
        task = Task { [weak self, pages, recognize] in
            for index in first..<pages.count {
                guard !Task.isCancelled, self?.generation == token else { return }
                self?.reading = index
                let lines = (try? await recognize(pages[index])) ?? []
                guard !Task.isCancelled, self?.generation == token else { return }
                let row = await Task.detached(priority: .userInitiated) {
                    ReceiptFields.read(lines, page: index)
                }.value
                guard !Task.isCancelled, self?.generation == token else { return }
                self?.rows.append(row)
            }
            guard self?.generation == token else { return }
            self?.reading = nil
            self?.task = nil
        }
    }

    func stop() {
        generation = UUID()
        task?.cancel()
        task = nil
        reading = nil
    }

    func set(_ field: ReceiptField, of id: UUID, to text: String) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        rows[index] = ReceiptFields.setting(field, to: text, in: rows[index])
    }

    func leaveOut(_ id: UUID, _ out: Bool) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        rows[index].isLeftOut = out
    }

    func copy(header: Bool) -> Bool {
        guard !ready.isEmpty else { return false }
        return write(ReceiptFields.table(rows, header: header).text(as: .tsv))
    }

    func csv(header: Bool) -> Data {
        guard !ready.isEmpty else { return Data() }
        let text = ReceiptFields.table(rows, header: header).text(as: .csv)
        return Data([0xEF, 0xBB, 0xBF]) + Data(text.utf8)
    }
}
