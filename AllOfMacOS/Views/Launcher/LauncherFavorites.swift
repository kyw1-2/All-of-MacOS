import AOMCore
import SwiftUI

/// Root favorites are an ordered preference, not a second command registry.
/// Never persist text, icons, actions or results. In particular a stored path
/// is only an ID to match in the current app catalog, never a URL to open.
@MainActor
final class LauncherFavorites: ObservableObject {
    typealias Item = QuickCommandPalette.PaletteItem
    static let shared: LauncherFavorites = {
#if DEBUG || AOM_INTERNAL_PREVIEWS
        if LauncherFavoritesPreview.enabled { return LauncherFavoritesPreview.store() }
#endif
        return LauncherFavorites()
    }()
    static let heading = "Favorites"
    static let key = "AOMLauncherFavorites.v1"
    private let defaults: UserDefaults?
    private(set) var ids: [String]

    @Published private(set) var revision: UInt = 0
    private var pinned: Set<String>

    // A display name is available even if a module or its hardware is
    // unavailable. This registry contains no executable commands.
    private static let commands: [String: String] = [
        "quickentry": "Quick Entry", "scratchpad": "Scratchpad",
        "automation.catalog": PaletteRoute.automationCatalog.title,
        "window.screen.layouts": PaletteRoute.windowLayouts.title,
        "system.screen.keepAwake": PaletteRoute.keepAwake.title,
        "audio.screen.devices": PaletteRoute.soundDevices.title,
        "audio.mixer": "Floating Mixer", "battery.screen": PaletteRoute.battery.title,
        "tools.btBatteries": "Bluetooth Batteries", "launcher.screen.themes": PaletteRoute.themes.title,
        "menubar.editMenu": "Edit AOM Menu", "emoji.screen": PaletteRoute.emoji.title,
        "symbols.screen": PaletteRoute.symbols.title, "capture.area": "Capture Area",
        "capture.window": "Capture Window", "files.tool.comparePDFs": "Compare PDFs",
        "files.tool.compareFolders": "Compare Folders", "files.tool.zipExtract": "Extract from ZIP"
    ]

    private static func isAppID(_ id: String) -> Bool {
        guard id.hasPrefix("app./"), id.hasSuffix(".app"), id.utf8.count <= 4096,
              !id.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return false }
        let parts = id.dropFirst(5).split(separator: "/", omittingEmptySubsequences: false)
        return parts.last != ".app" && parts.allSatisfy { !$0.isEmpty && $0 != ".." && $0 != "." }
    }

    convenience init(defaults: UserDefaults? = nil) {
        let storage: UserDefaults? = defaults ?? ((PresetManager.isRunningTests || PresetManager.isUIPreview) ? nil : .standard)
        self.init(storage: storage, initial: storage?.stringArray(forKey: Self.key) ?? [])
    }

#if DEBUG || AOM_INTERNAL_PREVIEWS
    convenience init(previewIDs: [String]) {
        self.init(storage: nil, initial: previewIDs)
    }
#endif

    private init(storage: UserDefaults?, initial: [String]) {
        self.defaults = storage
        var seen = Set<String>()
        ids = initial.filter {
            (Self.commands[$0] != nil || Self.isAppID($0)) && seen.insert($0).inserted
        }
        pinned = seen
    }

    func contains(_ id: String) -> Bool { pinned.contains(id) }

    private func save() {
        pinned = Set(ids)
        defaults?.set(ids, forKey: Self.key)
        revision &+= 1
    }

    /// Settings must be able to forget an unavailable app or an off tool.
    /// Only presentation data crosses this boundary, never a URL, a lookup
    /// against the disk, an activation closure, or a trigger.
    struct Saved: Identifiable, Equatable {
        let id: String
        let title: String
        let folder: String?
        let revision: UInt

        var name: String { folder.map { "\(title) in \($0)" } ?? title }

        /// Neither a missing cache nor an empty result proves uninstallation.
        @MainActor func reason(listedApps: Set<String>?, switches: AOMModuleSwitches) -> String? {
            if folder != nil {
                guard let listedApps else { return "Checking apps…" }
                return listedApps.contains(id) ? nil : "Not in launcher list"
            }
            guard let owner = AOMModuleSwitch.owner(ofPaletteItem: id), !switches.isOn(owner) else { return nil }
            return "\(owner.title) is off"
        }
    }

    var saved: [Saved] {
        ids.map { id in
            if let title = Self.commands[id] {
                return Saved(id: id, title: title, folder: nil, revision: revision)
            }
            let path = String(id.dropFirst("app.".count)) as NSString
            return Saved(id: id, title: String(path.lastPathComponent.dropLast(".app".count)),
                         folder: path.deletingLastPathComponent, revision: revision)
        }
    }

    /// `to`: its place among the saved ones afterwards.
    enum ManagementEdit: Equatable { case move(to: Int), remove }

    @discardableResult
    func manage(_ entry: Saved, _ edit: ManagementEdit) -> Bool {
        guard entry.revision == revision, let i = ids.firstIndex(of: entry.id) else { return false }
        switch edit {
        case .move(let to):
            guard ids.indices.contains(to), to != i else { return false }
            ids = AOMReorderPlan.moved(ids, from: i, to: to)
        case .remove: ids.remove(at: i)
        }
        save()
        return true
    }

    static func allows(_ item: Item, switches: AOMModuleSwitches) -> Bool {
        guard !item.isDimmed, !item.primary.isDestructive, item.placement == .ranked,
              item.sourceIntent == nil, item.sendText == nil else { return false }
        switch item.section {
        case .applications: return isAppID(item.id)
        case .commands:
            guard commands[item.id] != nil else { return false }
            if let module = AOMModuleSwitch.owner(ofPaletteItem: item.id) { return switches.isOn(module) }
            return true
        default: return false
        }
    }

    /// Include even never-used apps, but only if the snapshot still lists
    /// them. Favorites do not consume any of the five learned suggestions.
    func applicationIDs(among available: [String], knowledge: PaletteKnowledge, now: Date = Date()) -> [String] {
        guard !ids.isEmpty else { return knowledge.suggestions(among: available, limit: 5, now: now) }
        let apps = available.filter { pinned.contains($0) }
        let others = apps.isEmpty ? available : available.filter { !pinned.contains($0) }
        return apps + knowledge.suggestions(among: others, limit: 5, now: now)
    }

    /// A search (including aliases) or a narrowed scope keeps exactly the
    /// ordinary provider order. The caller already gated all live modules.
    func results(for items: [Item], query: String, scope: QuickCommandPalette.SearchScope,
                 knowledge: PaletteKnowledge, switches: AOMModuleSwitches, now: Date = Date()) -> [Item] {
        typealias Search = QuickCommandPalette.PaletteSearch
        guard scope == .all, Search.trimmedQuery(query).isEmpty, !ids.isEmpty else {
            return Search.results(for: items, query: query, knowledge: knowledge, now: now)
        }
        var live: [String: Item] = [:]
        var others: [Item] = []
        others.reserveCapacity(items.count)
        for var item in items {
            if pinned.contains(item.id), Self.allows(item, switches: switches) {
                item.group = Self.heading
                item.isSuggestion = false
                if live[item.id] == nil { live[item.id] = item }
            } else {
                others.append(item)
            }
        }
        return ids.compactMap { live[$0] } + Search.results(for: others, query: query, knowledge: knowledge, now: now)
    }

    enum Edit: Equatable {
        case add, remove, up(String), down(String)

        var label: (title: String, symbol: String) {
            switch self {
            case .add: ("Add to Favorites", "star")
            case .remove: ("Remove from Favorites", "star.slash")
            case .up: ("Move Favorite Up", "arrow.up")
            case .down: ("Move Favorite Down", "arrow.down")
            }
        }
    }

    func edits(for item: Item, in rows: [Item], switches: AOMModuleSwitches) -> [Edit] {
        guard Self.allows(item, switches: switches) else { return [] }
        guard contains(item.id) else { return [.add] }
        guard item.group == Self.heading else { return [.remove] }
        let visible = rows.prefix { $0.group == Self.heading }
        guard let i = visible.firstIndex(where: { $0.id == item.id }) else { return [] }
        var edits: [Edit] = [.remove]
        if i > 0 { edits.append(.up(visible[i - 1].id)) }
        if i + 1 < visible.endIndex { edits.append(.down(visible[i + 1].id)) }
        return edits
    }

    /// Re-resolve the row, operation and (for moves) neighbor. Swapping the
    /// two live IDs leaves slots for unavailable apps and disabled tools intact.
    @discardableResult
    func apply(_ edit: Edit, id: String, in rows: [Item], switches: AOMModuleSwitches) -> Bool {
        guard let row = rows.first(where: { $0.id == id }),
              edits(for: row, in: rows, switches: switches).contains(edit) else { return false }
        switch edit {
        case .add: ids.append(id)
        case .remove: ids.removeAll { $0 == id }
        case .up(let other), .down(let other):
            guard let a = ids.firstIndex(of: id), let b = ids.firstIndex(of: other),
                  let neighbor = rows.first(where: { $0.id == other }),
                  Self.allows(neighbor, switches: switches) else { return false }
            ids.swapAt(a, b)
        }
        save()
        return true
    }
}

extension QuickCommandPalette {
    /// Store the exact intent, not a row index or a callback. If the selection
    /// or the saved list changed, an old "add" must never become a removal.
    struct FavoriteChoice: Equatable {
        let id: String
        let title: String
        let source: PaletteResultsCache.Key
        let edit: LauncherFavorites.Edit

        @MainActor init?(_ item: PaletteItem?, source: PaletteResultsCache.Key?,
                         store: LauncherFavorites, switches: AOMModuleSwitches) {
            guard let item, let source, source.route == nil, source.favoritesRevision == store.revision,
                  LauncherFavorites.allows(item, switches: switches) else { return nil }
            id = item.id
            title = item.title
            self.source = source
            edit = store.contains(item.id) ? .remove : .add
        }

        var label: String {
            edit == .add ? "Add \(title) to Favorites" : "Remove \(title) from Favorites"
        }

        @MainActor func matches(_ item: PaletteItem?, source: PaletteResultsCache.Key?,
                                store: LauncherFavorites, switches: AOMModuleSwitches) -> Bool {
            self == Self(item, source: source, store: store, switches: switches)
        }
    }

    func favoriteButton(_ item: PaletteItem?) -> AOMIconButton? {
        guard navigation.isRoot, !showsActions,
              let choice = FavoriteChoice(item, source: resultsCache.key, store: launcherFavorites, switches: .shared)
        else { return nil }
        return AOMIconButton(choice.edit == .add ? "star" : "star.fill", label: choice.label) {
            guard isPresented, navigation.isRoot, !showsActions, !editingQuicklinks, !editingLinkRouter,
                  NSApp.modalWindow == nil,
                  (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true,
                  choice.matches(selection(in: results), source: resultsCache.key,
                                 store: launcherFavorites, switches: .shared) else { return }
            editFavorite(choice.edit, id: choice.id, source: choice.source)
        }
    }

    /// Shared by the footer, Action Panel and context menu. These paths
    /// never run the primary command, save the query or teach suggestions.
    private func editFavorite(_ edit: LauncherFavorites.Edit, id: String, source: PaletteResultsCache.Key) {
        guard navigation.isRoot else { return }
        let current = results
        guard source == resultsCache.key, source.favoritesRevision == launcherFavorites.revision,
              launcherFavorites.apply(edit, id: id, in: current, switches: .shared) else {
            screens.show("Results changed. Choose the item again.")
            return
        }
        selectedID = edit == .remove && !isSearching && searchScope == .all ? nil : id
        isFieldFocused = true
    }

    func favoriteActions(for item: PaletteItem) -> [PaletteAction] {
        guard navigation.isRoot, let source = resultsCache.key, source.route == nil else { return [] }
        let id = item.id
        return launcherFavorites.edits(for: item, in: resultsCache.items, switches: .shared).map { edit in
            PaletteAction(title: edit.label.title, symbol: edit.label.symbol,
                          effect: .editFavorite(edit, revision: source.favoritesRevision), panelGroup: .favorites) {
                editFavorite(edit, id: id, source: source)
            }
        }
    }
}
