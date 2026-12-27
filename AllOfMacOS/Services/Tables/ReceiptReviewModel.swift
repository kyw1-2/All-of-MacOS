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

    func start() {}
    /// The window closed: what comes late is dropped.
    func stop() {}
    func set(_ field: ReceiptField, of id: UUID, to text: String) {}
    func leaveOut(_ id: UUID, _ out: Bool) {}
    /// The ready rows as cells; false when the clipboard refused.
    func copy(header: Bool) -> Bool { false }
    func csv(header: Bool) -> Data { Data() }
}
