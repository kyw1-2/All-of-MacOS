#if DEBUG || AOM_INTERNAL_PREVIEWS
import AOMCore
import SwiftUI

/// Opt-in snapshot seam. Load a real saved ID without touching the user's
/// settings or usage history. The fixture never runs a command or app.
@MainActor
enum LauncherFavoritesPreview {
    static let enabled = PresetManager.isUIPreview &&
        ProcessInfo.processInfo.arguments.contains("--aom-preview-launcher-favorites")
    static let favorite = "window.screen.layouts"
    static let suggestion = "scratchpad"

    static func store() -> LauncherFavorites {
        let suite = "AOMLauncherFavoritesPreview." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite) else { return LauncherFavorites() }
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set([favorite], forKey: LauncherFavorites.key)
        return LauncherFavorites(defaults: defaults)
    }

    static let knowledge: PaletteKnowledge = {
        var value = PaletteKnowledge()
        for _ in 0..<PaletteKnowledge.suggestionMinimumUses { value.record(itemID: suggestion, query: "") }
        return value
    }()
}

@MainActor
extension View {
    @ViewBuilder func launcherFavoritesPreviewHeading(_ title: String, resultID: String, index: Int) -> some View {
        if LauncherFavoritesPreview.enabled, resultID == LauncherFavoritesPreview.favorite,
           title == LauncherFavorites.heading {
            aomPreviewSection("launcher.favorites.heading", ["title": title, "index": index])
        } else if LauncherFavoritesPreview.enabled, resultID == LauncherFavoritesPreview.suggestion, title == "Suggestions" {
            aomPreviewSection("launcher.suggestions.heading", ["title": title, "index": index])
        } else {
            self
        }
    }

    @ViewBuilder func launcherFavoritesPreviewRow(_ item: QuickCommandPalette.PaletteItem, index: Int, searching: Bool) -> some View {
        if LauncherFavoritesPreview.enabled, item.id == LauncherFavoritesPreview.favorite {
            aomPreviewSection("launcher.favorites.row", [
                "id": item.id, "index": index, "favorited": item.group == LauncherFavorites.heading, "searching": searching
            ])
        } else {
            self
        }
    }
}
#endif
