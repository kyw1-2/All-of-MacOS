import AOMCore
import AppKit

/// 9.8: the files to come back to. Today and the launcher read the same store.
@MainActor
final class FileReturnStore: ObservableObject {
    static let shared = FileReturnStore()
    /// Posted on the main queue after `items` changed.
    nonisolated static let didChange = Notification.Name("AOMFileReturnsDidChange")

    enum Kept: Equatable {
        /// macOS will tell it at this moment.
        case notifies(Date)
        /// Kept, but notifications are off for AOM: Today shows it.
        case todayOnly(Date)
        case failed(String)
    }

    enum Place: Equatable {
        case here(URL)
        /// Why it can't be found: "“Backup” isn't connected".
        case missing(String)
    }

    /// By time.
    @Published private(set) var items: [FileReturn] = []
    /// A notification was pressed; the app shows that row.
    var onOpen: ((UUID) -> Void)?

    init(items: [FileReturn] = []) { self.items = items }

    /// Once at launch: takes the notifications' answers and compares what macOS has waiting.
    func start() {}

    /// The one kept for this same file, wherever it was moved.
    func existing(for url: URL) -> FileReturn? { nil }

    /// Keeps it, or moves the one kept already. Asks macOS for permission the first time only.
    func remind(_ url: URL, at date: Date) async -> Kept { .failed("") }

    func move(_ id: UUID, to date: Date) async -> Kept { .failed("") }

    /// Done or no longer wanted: the row, its bookmark and its notifications go.
    func finish(_ id: UUID) {}

    /// Mounts nothing and shows no dialog.
    func find(_ id: UUID) async -> Place { .missing("") }

    /// The person picked the file themself.
    func relink(_ id: UUID, to url: URL) async -> Bool { false }
}
