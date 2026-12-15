import AOMCore
import Foundation

/// Source belongs to the selection: a screenshot may be in Downloads, too.
enum FilesRecentScope: String, Hashable {
    case downloads = "Downloads", screenshots = "Screenshots"

    func selection(for url: URL) -> FilesLocationSelection {
        self == .downloads ? .download(url) : .screenshot(url)
    }

    /// Scope switches never silently retarget an open inspector. Favorites
    /// belong to the other column and survive either switch.
    func reconcile(_ selection: FilesLocationSelection?, visible: [URL]) -> FilesLocationSelection? {
        guard let selection else { return nil }
        if case .favorite = selection { return selection }
        return self.selection(for: selection.url) == selection && visible.contains(selection.url) ? selection : nil
    }
}

/// One selection across the lists; the same path can appear in several.
enum FilesLocationSelection: Equatable {
    case favorite(String)
    case download(URL)
    case screenshot(URL)

    var url: URL {
        switch self {
        case .favorite(let path): URL(fileURLWithPath: path, isDirectory: true)
        case .download(let url), .screenshot(let url): url
        }
    }
}

/// In-memory fixtures. Never substitute paths from the person’s real home folder.
enum FilesPageSamples {
    #if DEBUG || AOM_INTERNAL_PREVIEWS
    static var enabled: Bool {
        PresetManager.isUIPreview && CommandLine.arguments.contains("--aom-preview-sample-data")
    }

    static let downloadsFolder = URL(fileURLWithPath: "/Sample Files/Downloads", isDirectory: true)
    static let screenshotFolder = URL(fileURLWithPath: "/Sample Files/Screenshots", isDirectory: true)
    static let favorites = ["/Sample Files/Projects", "/Sample Files/References", "/Sample Files/Archive"]
    private static let now = Date()
    static let downloads = [
        FilesRecentFile(url: downloadsFolder.appendingPathComponent("Project brief.pdf"), added: now.addingTimeInterval(-420), size: 420_000, isFolder: false),
        FilesRecentFile(url: downloadsFolder.appendingPathComponent("Reference notes.txt"), added: now.addingTimeInterval(-1_200), size: 2_560, isFolder: false)
    ]
    static let screenshots = [
        FilesRecentFile(url: screenshotFolder.appendingPathComponent("Workbench.png"), added: now.addingTimeInterval(-3_600), size: 820_000, isFolder: false)
    ]

    static func info(for url: URL) -> FilesItemInfo? {
        guard enabled else { return nil }
        if let file = (downloads + screenshots).first(where: { $0.url == url }) {
            return FilesItemInfo(kind: file.url.pathExtension.uppercased() + " document", bytes: file.size, modified: file.added)
        }
        return FilesItemInfo(kind: "Folder", exists: url.path != favorites.last)
    }

    /// 7.38: the path selected in the `files-inspector` picture. Otherwise
    /// the sample selects nothing, as a first visit doesn't, so the page has
    /// its whole width and the inspector stays folded.
    static var preselected: FilesLocationSelection? {
        guard enabled else { return nil }
        if CommandLine.arguments.contains("--aom-preview-files-recent") {
            return downloads.first.map { FilesLocationSelection.download($0.url) }
        }
        if CommandLine.arguments.contains("--aom-preview-files-missing") {
            return favorites.last.map(FilesLocationSelection.favorite)
        }
        return CommandLine.arguments.contains("--aom-preview-files-selection")
            ? favorites.first.map(FilesLocationSelection.favorite) : nil
    }
    #else
    static var enabled: Bool { false }
    static let downloadsFolder = URL.downloadsDirectory
    static let screenshotFolder = URL.desktopDirectory
    static let favorites: [String] = []
    static let downloads: [FilesRecentFile] = []
    static let screenshots: [FilesRecentFile] = []
    static func info(for url: URL) -> FilesItemInfo? { nil }
    static var preselected: FilesLocationSelection? { nil }
    #endif

}
