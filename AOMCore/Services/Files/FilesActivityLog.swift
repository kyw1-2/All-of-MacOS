import AppKit
import Foundation

/// 7.3 (Codex 7.2.3 report, recommended feature 1): what the file tools did
/// this session — Drop Shelf moves, Batch Rename, conversions — in one
/// list, so a result is still there after its toast is gone. Each entry
/// keeps the files it touched and the ones that failed with why; an entry
/// that can still be undone or retried keeps that action. Nothing is
/// written to disk: the list lives until AOM quits.
@MainActor
public final class FilesActivityLog: ObservableObject {
    public static let shared = FilesActivityLog(jobs: .shared)
    private let jobs: AOMJobs?

    init(jobs: AOMJobs? = nil) { self.jobs = jobs }

    public struct Entry: Identifiable {
        public let id = UUID()
        public let date: Date
        public let tool: String
        public let title: String
        public fileprivate(set) var files: [URL]
        public let failures: [FilesTransfer.Failure]
        /// Undo for the files that are still the ones this changed.
        public var undo: (() -> Void)?
        /// Runs the failed part again.
        public var retry: (() -> Void)?

        public var summary: String {
            failures.isEmpty ? "\(files.count) file\(files.count == 1 ? "" : "s")"
                : "\(files.count) done · \(failures.count) failed"
        }
    }

    @Published public private(set) var entries: [Entry] = []
    public static let limit = 50

    public func record(_ title: String, tool: String, files: [URL], failures: [FilesTransfer.Failure],
                       undo: (() -> Void)? = nil, retry: (() -> Void)? = nil, date: Date = Date()) {
        let entry = Entry(date: date, tool: tool, title: title, files: files, failures: failures, undo: undo, retry: retry)
        entries.insert(entry, at: 0)
        if entries.count > Self.limit {
            let removed = entries.removeLast()
            jobs?.removeActivities([removed.id])
        }
        guard undo != nil, let jobs else { return }
        let id = entry.id
        let reasons = failures.map { AOMJobFailure($0.url.lastPathComponent, $0.reason) }
        jobs.recordActivity(id, kind: .transfer, title: "\(tool) — \(title)",
                            end: AOMJobEnd(files.isEmpty ? .failed : .done, entry.summary, failures: reasons),
                            undo: { [weak self] in self?.run(id, retry: false) })
    }

    public func follow(_ moves: [FilesTransfer.Move]) {
        var updated = entries
        var changed = false
        for index in updated.indices {
            let files = updated[index].files.map { url in
                moves.reduce(url) { $1.destination(for: $0) ?? $0 }
            }
            if files != updated[index].files {
                updated[index].files = files
                changed = true
            }
        }
        if changed { entries = updated }
    }

    /// An entry's Undo or Retry can run once; afterwards the entry stays as a record.
    public func run(_ id: UUID, retry: Bool) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let action = retry ? entries[index].retry : entries[index].undo
        entries[index].undo = nil
        entries[index].retry = nil
        jobs?.removeActivities([id])
        action?()
    }
}
