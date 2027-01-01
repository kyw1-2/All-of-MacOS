import Foundation
import os

private let focusLog = AOMApp.log("focus")

/// A Focus file that couldn't be read, shown on the Focus page with Show in
/// Finder (7.2.3, audit B08).
public struct FocusDataProblem: Equatable {
    public var title: String
    /// The copy that was kept, or the file nothing is saved over.
    public var file: URL
    public var blocksSaving: Bool
    public var detail: String

    public init(title: String, file: URL, blocksSaving: Bool, detail: String) {
        self.title = title
        self.file = file
        self.blocksSaving = blocksSaving
        self.detail = detail
    }
}

/// 7.3 (Codex 7.2.3 audit): the Focus rule from 7.2.3 for every file of
/// records AOM keeps — the Drop Shelf's shelf.json and Ask AI's chats.json
/// started empty when they couldn't be decoded, and the next save replaced
/// the damaged copy. A file that can't be decoded is kept as
/// "<name>.unreadable-<date>.<ext>" before anything is saved; one that
/// can't be read at all blocks saving.
///
/// 7.54: moved from the app's FocusStorage.swift (which keeps
/// `FocusStorage.Loaded` as a name for `Loaded`) so the Drop Shelf in AOMCore
/// loads the same way.
public enum AOMCheckedFile {
    /// What reading a file found. Only a missing file starts fresh.
    public enum Loaded<T> {
        case missing
        case loaded(T)
        /// It couldn't be decoded and was moved aside to `URL`, so saving
        /// a new one loses nothing.
        case setAside(URL)
        /// It is there (at `URL`) but couldn't be read or moved aside:
        /// nothing may be saved over it. Says why.
        case blocked(URL, String)

        public var value: T? { if case .loaded(let value) = self { return value }; return nil }

        /// The Focus page's notice; `what` names the data ("Your focus history").
        public func problem(_ what: String) -> FocusDataProblem? {
            switch self {
            case .missing, .loaded: return nil
            case .setAside(let aside):
                return FocusDataProblem(title: "\(what) couldn't be read", file: aside, blocksSaving: false,
                                        detail: "It was kept as \(aside.lastPathComponent) in the same folder, and a new one was started.")
            case .blocked(let file, let reason):
                return FocusDataProblem(title: "\(what) can't be saved", file: file, blocksSaving: true, detail: reason)
            }
        }
    }

    /// Only an absent directory entry is a first run. fileExists also reports
    /// false for an inaccessible path or a link whose target is unavailable.
    public static func readIfPresent(_ url: URL) throws -> Data? {
        do { return try Data(contentsOf: url) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            var info = stat()
            guard lstat(url.path, &info) != 0, errno == ENOENT else { throw error }
            return nil
        }
    }

    /// A regular file in place of the directory prevents even the first save.
    /// Retry only after checking for an existing history at the repaired path.
    public static func parentIsRegularFile(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.deletingLastPathComponent().path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
    }

    public static func load<T>(_ url: URL, owner: String, now: Date = Date(), decode: (Data) throws -> T) -> Loaded<T> {
        let files = FileManager.default
        let name = url.lastPathComponent
        let data: Data
        do {
            guard let bytes = try readIfPresent(url) else { return .missing }
            data = bytes
        } catch {
            return .blocked(url, "\(name) is there but couldn't be read, so \(owner) won't save over it. Check its permissions, then reopen All of MacOS.")
        }
        if let value = try? decode(data) { return .loaded(value) }
        let directory = url.deletingLastPathComponent()
        let stamp = AOMFormatters.iso8601.string(from: now).replacingOccurrences(of: ":", with: "-")
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension.isEmpty ? "json" : (name as NSString).pathExtension
        var aside = directory.appendingPathComponent("\(base).unreadable-\(stamp).\(ext)")
        var copy = 2
        while files.fileExists(atPath: aside.path) {
            aside = directory.appendingPathComponent("\(base).unreadable-\(stamp) \(copy).\(ext)")
            copy += 1
        }
        do {
            try files.moveItem(at: url, to: aside)
            focusLog.notice("\(owner, privacy: .public) couldn't read \(name, privacy: .public); kept it as \(aside.lastPathComponent, privacy: .public)")
            return .setAside(aside)
        } catch {
            return .blocked(url, "\(name) couldn't be read or set aside, so \(owner) won't save over it.")
        }
    }
}
