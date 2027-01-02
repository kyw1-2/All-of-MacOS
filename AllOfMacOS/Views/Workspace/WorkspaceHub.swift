import AOMCore
import Foundation

/// What the home page may offer or run.
enum WorkspaceEntryPolicy {
    /// A context menu may stay open while sync replaces its target. Never
    /// silently substitute another automation, even one that reused an ID.
    static func stillCurrent(_ reviewed: Trigger, in current: [Trigger]) -> Bool {
        var found = false
        for trigger in current where trigger.id == reviewed.id {
            guard !found, trigger == reviewed else { return false }
            found = true
        }
        return found
    }

    /// An empty or disabled layout needs a choice, not activation of a
    /// different starter set. A paused engine cannot make a zone active.
    enum TilingOffer: Equatable { case configure, enable }
    static func tilingOffer(engine: Bool, drag: Bool, swipe: Bool, zones: [CustomSnapZone]) -> TilingOffer? {
        guard engine, !drag, !swipe else { return nil }
        return zones.contains { $0.isEnabled && $0.isValid } ? .enable : .configure
    }

    /// A restored or emptied preset on a Mac where automations ran before is
    /// not a new start.
    static func needsFirstAutomation(hasTriggers: Bool, hasFired: Bool) -> Bool { !hasTriggers && !hasFired }
}

/// 9.23: the first page has two places, each a row in the sidebar. They share
/// one route (`AOMMainTab.home`) and the preference there has always been.
enum AOMWorkspaceDestination: String, CaseIterable, Hashable {
    static let key = "AOMWorkspaceShowsNow"
    case today, allTools
    init(showingToday: Bool) { self = showingToday ? .today : .allTools }
    var title: String { self == .today ? "Today" : "All Tools" }
    var symbol: String { self == .today ? "calendar" : "square.grid.2x2" }

    static func visible(showingToday: Bool) -> Self {
#if DEBUG || AOM_INTERNAL_PREVIEWS
        if PresetManager.isUIPreview, ProcessInfo.processInfo.arguments.contains(where: {
            $0 == "--aom-preview-workspace-tools" || $0 == "--aom-preview-setup-guide"
        }) { return .allTools }
#endif
        return Self(showingToday: showingToday)
    }

    /// 9.24: once as AOM starts. All Tools was remembered for good, so a person
    /// who had looked something up there met a page of thirty tools under the
    /// name Today every day after.
    static func startOnToday(_ defaults: UserDefaults = .standard) { defaults.removeObject(forKey: key) }

    /// The menu, the panel and a link name one of the two places; only the page's own switch remembers.
    @MainActor static func open(_ place: Self, in navigation: AOMNavigation) {
        UserDefaults.standard.set(place == .today, forKey: key)
        navigation.selected = .home
    }
}
