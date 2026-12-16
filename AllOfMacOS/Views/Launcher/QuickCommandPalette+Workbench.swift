import SwiftUI

extension QuickCommandPalette {
    /// Share the results buffer with SwiftUI. Materialising Array(enumerated())
    /// used to copy every item, including its action closures, on every arrow.
    /// Identity is the result ID, never its current position in the ranking.
    struct IndexedResults: RandomAccessCollection {
        struct Row: Identifiable {
            let index: Int
            let item: PaletteItem
            var id: String { item.id }
        }

        let items: [PaletteItem]
        var startIndex: Int { items.startIndex }
        var endIndex: Int { items.endIndex }
        subscript(index: Int) -> Row { Row(index: index, item: items[index]) }
    }

    /// One inspector slot. At narrow widths the actions replace the list
    /// rather than covering the target or pushing the search out of view.
    enum Inspector: Equatable {
        case none, details, actions

        static func resolve(actions: Bool, details: Bool) -> Inspector {
            actions ? .actions : details ? .details : .none
        }

        func width(in panel: CGFloat) -> CGFloat {
            switch self {
            case .none: return 0
            case .details: return panel >= 600 ? (panel * 0.54).rounded() : 0
            case .actions: return panel >= 600 ? min(panel * 0.46, 312).rounded() : panel
            }
        }
    }

    /// Stamping the commands, not just the row, matters for e.g. an AI
    /// response finishing while Stop is highlighted. Never let the old
    /// index silently point at a new (possibly destructive) command.
    struct ActionTarget: Equatable {
        struct Choice: Equatable {
            let title: String
            let effect: PaletteAction.Effect
            let destructive: Bool
            let editor: LauncherActionPanel.Editor?
        }
        let id: String
        let title: String
        let choices: [Choice]
        private let sourceIntent: SourceIntent?

        init(item: PaletteItem, actions: [PaletteAction]) {
            id = item.id
            title = item.title
            sourceIntent = item.sourceIntent
            choices = actions.map { Choice(title: $0.title, effect: $0.effect, destructive: $0.isDestructive, editor: $0.inlineEditor) }
        }

        func matches(_ item: PaletteItem, actions: [PaletteAction]) -> Bool {
            guard !item.isDimmed, item.id == id, item.title == title,
                  item.sourceIntent == sourceIntent, actions.count == choices.count else { return false }
            return zip(choices, actions).allSatisfy { key, action in
                key.title == action.title && key.destructive == action.isDestructive
                    && key.effect == action.effect && key.editor == action.inlineEditor
            }
        }
    }

    /// Only the actual ⌘↩ action can be shown here. Save its identity, not
    /// its callback. A changed query, route, source generation or selection
    /// invalidates an old click, even for rows with fixed IDs such as Latest Download.
    struct QuickChoice: Equatable {
        let source: PaletteResultsCache.Key
        let id: String
        let subject: String
        let verb: String
        let role: PaletteAction.QuickRole
        private let sourceIntent: SourceIntent?

        init?(_ item: PaletteItem?, source: PaletteResultsCache.Key?) {
            guard let source, source.route.isEmpty, let item, !item.isDimmed,
                  !item.primary.isDestructive, let action = item.secondaries.first,
                  let role = action.quickRole, !action.isDestructive, action.effect == .close,
                  action.inlineEditor == nil else { return nil }
            self.source = source
            id = item.id
            subject = item.actionSubject
            sourceIntent = item.sourceIntent
            verb = action.title
            self.role = role
        }

        func resolve(_ current: PaletteItem, source: PaletteResultsCache.Key?) -> PaletteAction? {
            guard Self(current, source: source) == self else { return nil }
            return current.secondaries.first
        }
    }

    func selection(in items: [PaletteItem]) -> PaletteItem? {
        // The common implicit selection is already the first result.
        guard let selectedID else { return items.first }
        return items.first { $0.id == selectedID }
            ?? screens.neighbor(of: selectedID).flatMap { id in items.first { $0.id == id } }
            ?? items.first
    }

    func presentedActions(for item: PaletteItem?) -> [PaletteAction] {
        guard let actionTarget, let item, navigation.current != .killProcess else { return [] }
        let actions = panelActions(item)
        return actionTarget.matches(item, actions: actions) ? actions : []
    }

    /// A marked Return cannot follow a selection to its neighbour, rerank
    /// onto a different row, or run any command except an opted-in Open.
    struct ComposedDestination: Equatable {
        let source: PaletteResultsCache.Key
        let build: Int
        let selectedID: String?
        let target: ActionTarget

        init?(_ item: PaletteItem?, source: PaletteResultsCache.Key?, build: Int,
              selectedID: String?, text: String) {
            guard let item, let source, source.route.isEmpty, !text.isEmpty,
                  source.query.utf8.elementsEqual(text.utf8),
                  selectedID == nil || selectedID == item.id,
                  item.section == .applications || item.section == .navigation,
                  item.primary.opensOnHangulCommit, item.primary.effect == .close,
                  !item.isDimmed, !item.primary.isDestructive, item.primary.inlineEditor == nil,
                  item.sourceIntent == nil else { return nil }
            self.source = source
            self.build = build
            self.selectedID = selectedID
            target = ActionTarget(item: item, actions: [item.primary])
        }
    }

    private func composedDestination(_ text: String) -> (ComposedDestination, PaletteItem)? {
        guard host == .launcher, isPresented, navigation.isRoot, !showsActions,
              inlineActionEditor == nil, confirmation == nil, !editingQuicklinks, !editingLinkRouter,
              query.utf8.elementsEqual(text.utf8),
              let key = resultsCache.key, key.scope == searchScope, key.refresh == refreshToken,
              key.generation == generation, let row = selection(in: resultsCache.items),
              let destination = ComposedDestination(row, source: key, build: resultsCache.builds,
                                                    selectedID: selectedID, text: text) else { return nil }
        return (destination, row)
    }

    func prepareComposedReturn(_ text: String) -> AOMComposition.Action? {
        guard let (expected, _) = composedDestination(text) else { return nil }
        return {
            guard let (actual, row) = composedDestination(text), actual == expected else { return }
            perform(row.primary, of: row)
        }
    }

    /// Row click, the footer and unmodified Return all pass this same gate.
    func chooseAction(at index: Int, target: ActionTarget?) {
        guard inlineActionEditor == nil, let target, target == actionTarget, let item = selection(in: results) else { return }
        let actions = presentedActions(for: item)
        guard actions.indices.contains(index),
              LauncherActionPanel.rows(actions, query: actionQuery).contains(where: { $0.index == index }) else { return }
        let action = actions[index]
        if action.inlineEditor == nil { actionTarget = nil }
        perform(action, of: item)
    }
}
