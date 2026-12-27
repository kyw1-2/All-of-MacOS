import ApplicationServices
import Foundation

/// 9.6: a finished download or screenshot, offered beside an Open dialog.
public struct FilesAttachable: Identifiable, Equatable, Sendable {
    public let url: URL
    public let added: Date
    /// "PDF", "Screenshot".
    public let kind: String
    /// Its folder, where another one here has the same name.
    public let place: String?
    /// The file itself, whatever takes its name later.
    let fileID: UInt64?

    public var id: String { url.path }
    public var name: String { url.lastPathComponent }

    public init(url: URL, added: Date, kind: String, place: String? = nil, fileID: UInt64? = nil) {
        self.url = url
        self.added = added
        self.kind = kind
        self.place = place
        self.fileID = fileID
    }

    /// The one that was listed is still there, under this name.
    public var isStillThere: Bool {
        guard let found = FilesAttachList.fileID(url) else { return false }
        return fileID.map { $0 == found } ?? true
    }
}

/// Which files are offered. Read when a dialog opens and when the pointer
/// comes to the panel; nothing watches the folders.
public enum FilesAttachList {
    public static let limit = 4
    /// Older ones are found faster in their folder.
    static let days: TimeInterval = 7 * 86_400

    /// The newest of `downloads` and the screenshots of `shots`, one list.
    public static func read(downloads: URL, shots: [URL], now: Date = Date()) -> [FilesAttachable] {
        let since = now.addingTimeInterval(-days)
        func isOffered(_ file: FilesRecentFile) -> Bool { !file.isFolder && (file.size ?? 1) > 0 && file.added >= since && isFinished(file.url) }
        var found = FilesRecentScanner.newest(in: downloads, limit: limit * 3).filter(isOffered).map { ($0, kind($0.url)) }
        for folder in shots where FilesPath.key(folder.path) != FilesPath.key(downloads.path) {
            // Newest first, so Spotlight is asked about a few.
            let pictures = FilesRecentScanner.newest(in: folder, limit: limit * 5) {
                FilesRecentScanner.screenshotExtensions.contains($0.pathExtension.lowercased())
            }
            found += pictures.lazy.filter { isOffered($0) && FilesRecentScanner.isScreenshot($0.url) }.prefix(limit).map { ($0, "Screenshot") }
        }
        return offered(found.map { (url: $0.0.url, added: $0.0.added, kind: $0.1) })
    }

    /// Pure: the newest first, each once, with the folder where a name is there twice.
    static func offered(_ files: [(url: URL, added: Date, kind: String)]) -> [FilesAttachable] {
        var seen: Set<String> = []
        let shown = files.sorted { ($1.added, $0.url.path) < ($0.added, $1.url.path) }
            .filter { seen.insert(FilesPath.key($0.url.path)).inserted }.prefix(limit)
        let names = Dictionary(grouping: shown) { $0.url.lastPathComponent.lowercased() }
        return shown.map { file in
            let twice = (names[file.url.lastPathComponent.lowercased()]?.count ?? 0) > 1
            return FilesAttachable(url: file.url, added: file.added, kind: file.kind,
                                   place: twice ? file.url.deletingLastPathComponent().lastPathComponent : nil, fileID: fileID(file.url))
        }
    }

    /// No browser is still writing it: some keep the parts beside a file that
    /// has its last name already.
    static func isFinished(_ url: URL, fileManager: FileManager = .default) -> Bool {
        guard !FilesRecentScanner.isInProgressDownload(url) else { return false }
        return !FilesRecentScanner.inProgressExtensions.contains { fileManager.fileExists(atPath: url.path + "." + $0) }
    }

    static func kind(_ url: URL) -> String {
        let ending = url.pathExtension
        return ending.isEmpty || ending.count > 8 ? "File" : ending.uppercased()
    }

    static func fileID(_ url: URL) -> UInt64? {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.systemFileNumber] as? NSNumber)?.uint64Value
    }

    /// Where screenshots are read from without macOS asking for a folder: the
    /// Desktop, Downloads, Pictures or a folder of one's own in the home folder.
    static func isReadable(_ folder: URL, home: String = NSHomeDirectory()) -> Bool {
        let path = FilesPath.key(folder.path)
        guard path.hasPrefix(FilesPath.key(home) + "/") else { return false }
        let first = path.dropFirst(FilesPath.key(home).count + 1).split(separator: "/").first.map(String.init) ?? ""
        return !["Documents", "Library"].contains(first)
    }
}

/// What is selected in a dialog, as Accessibility tells it.
struct FilesDialogSelection: Equatable {
    var path: String?
    var names: Set<String> = []

    /// Pure: `file` is among them. An item that tells its path is judged by it
    /// alone: another file may have the same name.
    static func holds(_ file: URL, in items: [FilesDialogSelection]) -> Bool {
        let key = FilesPath.key(file.path), name = file.lastPathComponent
        return items.contains { item in
            if let path = item.path { return FilesPath.key(path) == key }
            return item.names.contains(name)
        }
    }

    /// Icons, the list and the columns each keep their selection in a list of
    /// their own; a long folder is never walked through.
    static func read(in dialog: AXUIElement) -> [FilesDialogSelection] {
        var found: [FilesDialogSelection] = [], queue = [(dialog, 0)], index = 0
        while index < queue.count, index < 300 {
            let (element, depth) = queue[index]
            index += 1
            let info = FilesAX.basics(element)
            if let role = info.role, ["AXList", "AXOutline", "AXTable", "AXGrid"].contains(role) {
                for attribute in [kAXSelectedChildrenAttribute, kAXSelectedRowsAttribute] {
                    let items = FilesAX.value(element, attribute) as? [AXUIElement] ?? []
                    found += items.prefix(8).map(item)
                }
            } else if depth < 10 {
                queue += info.children.prefix(80).map { ($0, depth + 1) }
            }
        }
        return found
    }

    private static func item(_ root: AXUIElement) -> FilesDialogSelection {
        var item = FilesDialogSelection(), queue = [(root, 0)], index = 0
        while index < queue.count, index < 24 {
            let (element, depth) = queue[index]
            index += 1
            if item.path == nil, let url = FilesAX.value(element, kAXURLAttribute) as? NSURL { item.path = url.filePathURL?.path }
            for name in ["AXFilename", kAXValueAttribute, kAXTitleAttribute] {
                if let text = FilesAX.string(element, name), !text.isEmpty { item.names.insert(text) }
            }
            if depth < 4 { queue += FilesAX.basics(element).children.prefix(12).map { ($0, depth + 1) } }
        }
        return item
    }
}
