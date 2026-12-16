import AOMCore
import SwiftUI

/// Root favorites are an ordered preference, not a second command registry.
/// Never persist text, icons, actions or results. In particular a stored path
/// is only an ID to match in the current app catalog, never a URL to open.
@MainActor
final class LauncherFavorites {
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

    private static let commands: Set<String> = [
        "quickentry", "scratchpad", "automation.catalog", "window.screen.layouts",
        "system.screen.keepAwake", "audio.screen.devices", "audio.mixer", "battery.screen",
        "tools.btBatteries", "launcher.screen.themes", "menubar.editMenu",
        "emoji.screen", "symbols.screen", "capture.area", "capture.window",
        "files.tool.comparePDFs", "files.tool.compareFolders", "files.tool.zipExtract"
    ]

    private static func isAppID(_ id: String) -> Bool {
        guard id.hasPrefix("app./"), id.hasSuffix(".app"), id.utf8.count <= 4096,
              !id.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return false }
        let parts = id.dropFirst(5).split(separator: "/", omittingEmptySubsequences: false)
        return parts.last != ".app" && parts.allSatisfy { !$0.isEmpty && $0 != ".." && $0 != "." }
    }

    init(defaults: UserDefaults? = nil) {
        let storage: UserDefaults? = defaults ?? ((PresetManager.isRunningTests || PresetManager.isUIPreview) ? nil : .standard)
        self.defaults = storage
        var seen = Set<String>()
        ids = (storage?.stringArray(forKey: Self.key) ?? []).filter {
            (Self.commands.contains($0) || Self.isAppID($0)) && seen.insert($0).inserted
        }
    }

    static func allows(_ item: Item, switches: AOMModuleSwitches) -> Bool {
        guard !item.isDimmed, !item.primary.isDestructive, item.placement == .ranked,
              item.sourceIntent == nil, item.sendText == nil else { return false }
        switch item.section {
        case .applications: return isAppID(item.id)
        case .commands:
            guard commands.contains(item.id) else { return false }
            if let module = AOMModuleSwitch.owner(ofPaletteItem: item.id) { return switches.isOn(module) }
            return true
        default: return false
        }
    }

    /// Include even never-used apps, but only if the snapshot still lists
    /// them. Favorites do not consume any of the five learned suggestions.
    func applicationIDs(among available: [String], knowledge: PaletteKnowledge, now: Date = Date()) -> [String] {
        guard !ids.isEmpty else { return knowledge.suggestions(among: available, limit: 5, now: now) }
        let pinned = Set(ids)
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
        let pinned = Set(ids)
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
        guard ids.contains(item.id) else { return [.add] }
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
        defaults?.set(ids, forKey: Self.key)
        return true
    }
}

extension QuickCommandPalette {
    /// Shared by the Action Panel and the contextual menu. A context menu
    /// can outlive a query, a scope change, or the row it was opened for.
    func favoriteActions(for item: PaletteItem) -> [PaletteAction] {
        guard navigation.isRoot, let source = resultsCache.key, source.route.isEmpty else { return [] }
        let favorites = LauncherFavorites.shared
        let id = item.id
        return favorites.edits(for: item, in: resultsCache.items, switches: .shared).map { edit in
            PaletteAction(title: edit.label.title, symbol: edit.label.symbol, effect: .stay, panelGroup: .favorites) {
                guard navigation.isRoot else { return }
                let current = results
                guard source == resultsCache.key,
                      favorites.apply(edit, id: id, in: current, switches: .shared) else {
                    screens.show("Results changed. Choose the item again.")
                    return
                }
                selectedID = edit == .remove && !isSearching && searchScope == .all ? nil : id
                refreshToken &+= 1
                isFieldFocused = true
            }
        }
    }
}
