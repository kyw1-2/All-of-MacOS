import AppKit

// A feature's own commands, for the panel's clipboard rows and the AOM menu, so
// both run the same thing.

struct AOMFeatureCommand: Identifiable {
    let id: String
    let title: String
    let symbol: String
    /// The panel goes first (a capture must not catch the panel), then it runs.
    var closesPanel = false
    let run: @MainActor () -> Void
}

@MainActor
enum AOMFeatureMenus {
    /// Clipboard → Open History / Pause or Resume Collecting.
    static func clipboard() -> [AOMFeatureCommand] {
        let store = ClipboardStore.shared
        let open = AOMFeatureCommand(id: "clipboard.open", title: "Open History", symbol: "list.bullet.rectangle", closesPanel: true) {
            ClipboardPanelController.shared.show()
        }
        let collect = store.paused
        guard WorkspaceHistoryState.current(store).allowsCollection(collect, engineOn: AppState.current?.globalEnabled == true)
        else { return [open] }
        let change = AOMFeatureCommand(id: collect ? "clipboard.resume" : "clipboard.pause",
                                       title: collect ? "Resume Collecting" : "Pause Collecting",
                                       symbol: collect ? "play.circle" : "pause.circle") {
            WorkspaceHistoryState.setCollection(collect, in: store, engineOn: AppState.current?.globalEnabled == true)
        }
        return [open, change]
    }
}
