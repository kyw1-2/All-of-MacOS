import Combine
import Foundation

/// How hard a shake has to be before the Drop Shelf opens.
public enum FilesShakeSensitivity: String, CaseIterable, Identifiable, Codable {
    case low, medium, high

    public var title: String {
        switch self {
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        }
    }
}

/// The Files module's settings. Keys start with "AOMFiles" so Settings › Data ›
/// Reset Preferences resets them. Tests and UI previews use a private suite so
/// they never change the installed app's settings.
@MainActor
public final class FilesSettings: ObservableObject {
    public static let shared = FilesSettings()

    public enum Key {
        public static let dialogHelper = "AOMFilesDialogHelper"
        static let finderWindows = "AOMFilesDialogFinderWindows"
        public static let recentFolders = "AOMFilesDialogRecentFolders"
        static let newestFiles = "AOMFilesDialogNewestFiles"
        public static let hiddenRecents = "AOMFilesDialogHiddenRecents"
        public static let recentFiles = "AOMFilesDialogRecentFiles"
        static let clipboardPath = "AOMFilesDialogClipboardPath"
        public static let shortcuts = "AOMFilesDialogShortcuts"
        public static let favorites = "AOMFilesFavorites"
        public static let excludedApps = "AOMFilesExcludedApps"
        public static let shake = "AOMFilesShelfShake"
        static let shiftWhileDragging = "AOMFilesShelfShift"
        public static let edge = "AOMFilesShelfEdge"
        public static let sensitivity = "AOMFilesShakeSensitivity"
        static let hideAfterDragOut = "AOMFilesShelfHideAfterDragOut"
    }

    /// The Open and Save dialog helper (off until turned on).
    @Published public var dialogHelper: Bool { didSet { store(dialogHelper, Key.dialogHelper) } }
    @Published public var showsFinderWindows: Bool { didSet { store(showsFinderWindows, Key.finderWindows) } }
    @Published public var showsRecentFolders: Bool { didSet { store(showsRecentFolders, Key.recentFolders) } }
    /// Recent folders include the folders of the newest files in Downloads and on the Desktop.
    @Published var includesNewestFiles: Bool { didSet { store(includesNewestFiles, Key.newestFiles) } }
    /// 9.5.8: folders left out of the recent ones only, as `FilesPath.key` gives
    /// them. The folder, a favorite of it and its Finder window stay.
    @Published public private(set) var hiddenRecents: [String] {
        didSet { defaults.set(hiddenRecents, forKey: Key.hiddenRecents); changed() }
    }
    /// 9.6: the newest downloads and screenshots, beside an Open dialog.
    @Published public var showsRecentFiles: Bool { didSet { store(showsRecentFiles, Key.recentFiles) } }
    @Published public var showsClipboardPath: Bool { didSet { store(showsClipboardPath, Key.clipboardPath) } }
    /// ⌘⌥1–9 jump to the first nine favourites while a dialog is open.
    @Published public var favoriteShortcuts: Bool { didSet { store(favoriteShortcuts, Key.shortcuts) } }
    /// Folder paths in the person's order.
    @Published public var favorites: [String] {
        didSet {
            favoriteKeys = Self.keys(favorites)
            defaults.set(favorites, forKey: Key.favorites)
            changed()
        }
    }
    /// `FilesPath.key` of each favourite. 9.2 (re-review 10-22): made when they
    /// change. Every row of the dialog helper followed the links of all of them.
    private lazy var favoriteKeys = Self.keys(favorites)
    private static func keys(_ paths: [String]) -> Set<String> { Set(paths.map { FilesPath.key($0) }) }
    /// Bundle identifiers where neither the dialog panel nor the shake shelf appears.
    @Published public var excludedApps: [String] { didSet { defaults.set(excludedApps, forKey: Key.excludedApps); changed() } }
    /// Shaking the pointer while dragging files opens the Drop Shelf (off until turned on).
    @Published public var shakeOpensShelf: Bool { didSet { store(shakeOpensShelf, Key.shake) } }
    /// Pressing Shift while dragging files also opens it.
    @Published public var shiftOpensShelf: Bool { didSet { store(shiftOpensShelf, Key.shiftWhileDragging) } }
    /// 7.23 (DeepSeek design reference §2.5, DaisyDisk's drop area): a file
    /// dragged against the left or right edge of a screen opens the shelf there.
    @Published public var edgeOpensShelf: Bool { didSet { store(edgeOpensShelf, Key.edge) } }
    /// 7.3: the shelf hides once its files were dropped somewhere (off until turned on).
    @Published public var hideShelfAfterDragOut: Bool { didSet { store(hideShelfAfterDragOut, Key.hideAfterDragOut) } }
    @Published public var sensitivity: FilesShakeSensitivity {
        didSet { defaults.set(sensitivity.rawValue, forKey: Key.sensitivity); changed() }
    }

    public let defaults: UserDefaults
    /// Every change, after it is stored (the module restarts what it changes).
    public let didChange = PassthroughSubject<Void, Never>()
    private static let isolatedDefaults = UserDefaults(suiteName: "AOMFiles-Isolated-\(UUID().uuidString)")!

    public init(defaults: UserDefaults? = nil) {
        let defaults = defaults ?? ((AOMSupportDirectory.isRunningTests || AOMUIPreview.isActive) ? Self.isolatedDefaults : .standard)
        self.defaults = defaults
        func flag(_ key: String, _ fallback: Bool) -> Bool { defaults.object(forKey: key) as? Bool ?? fallback }
        dialogHelper = flag(Key.dialogHelper, false)
        showsFinderWindows = flag(Key.finderWindows, true)
        showsRecentFolders = flag(Key.recentFolders, true)
        includesNewestFiles = flag(Key.newestFiles, true)
        hiddenRecents = defaults.stringArray(forKey: Key.hiddenRecents) ?? []
        showsRecentFiles = flag(Key.recentFiles, true)
        showsClipboardPath = flag(Key.clipboardPath, true)
        favoriteShortcuts = flag(Key.shortcuts, false)
        favorites = defaults.stringArray(forKey: Key.favorites) ?? FilesPath.defaultFavorites()
        excludedApps = defaults.stringArray(forKey: Key.excludedApps) ?? []
        shakeOpensShelf = flag(Key.shake, false)
        shiftOpensShelf = flag(Key.shiftWhileDragging, false)
        edgeOpensShelf = flag(Key.edge, false)
        hideShelfAfterDragOut = flag(Key.hideAfterDragOut, false)
        sensitivity = defaults.string(forKey: Key.sensitivity).flatMap(FilesShakeSensitivity.init(rawValue:)) ?? .medium
    }

    private func store(_ value: Bool, _ key: String) {
        defaults.set(value, forKey: key)
        changed()
    }

    private func changed() { didChange.send() }

    public func isExcluded(_ bundleID: String?) -> Bool {
        guard let bundleID, !bundleID.isEmpty else { return false }
        return excludedApps.contains { $0.caseInsensitiveCompare(bundleID) == .orderedSame }
    }

    public func exclude(_ bundleID: String) {
        guard !bundleID.isEmpty, !isExcluded(bundleID) else { return }
        excludedApps.append(bundleID)
    }

    // MARK: Recent folders

    public func hideRecent(_ path: String) {
        let key = FilesPath.key(path)
        guard !hiddenRecents.contains(key) else { return }
        hiddenRecents.append(key)
    }

    public func showRecent(_ path: String) {
        let key = FilesPath.key(path)
        hiddenRecents.removeAll { $0 == path || $0 == key }
    }

    public func showAllRecents() { if !hiddenRecents.isEmpty { hiddenRecents = [] } }

    // MARK: Favourites

    public func addFavorite(_ folder: URL) {
        let key = FilesPath.key(folder.path)
        guard !isFavorite(key: key) else { return }
        favorites.append(key)
    }

    public func removeFavorite(_ path: String) {
        let key = FilesPath.key(path)
        favorites.removeAll { FilesPath.key($0) == key }
    }

    public func isFavorite(_ path: String) -> Bool { isFavorite(key: FilesPath.key(path)) }

    /// The same for a path that came out of `FilesPath.key`; asks nothing of the disk.
    public func isFavorite(key: String) -> Bool { favoriteKeys.contains(key) }

    public func moveFavorite(from source: Int, to destination: Int) {
        guard favorites.indices.contains(source), destination >= 0, destination <= favorites.count else { return }
        var list = favorites
        let item = list.remove(at: source)
        list.insert(item, at: min(destination, list.count))
        favorites = list
    }

    public func resetFavorites() { favorites = FilesPath.defaultFavorites() }
}
