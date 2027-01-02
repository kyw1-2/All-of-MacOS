import AOMCore
import SwiftUI

/// What is known of the automations that a list of actions, or the bar, is about.
struct AutomationSelectionSnapshot: Equatable {
    /// As they are listed.
    let ids: [AutomationEditorID]
    /// For the bar: the name of one, how many there are of several.
    let title: String
    let details: [String]
    let isRunning: Bool
    /// One that has steps that can run.
    let canRun: Bool
    /// Some of them are off and can start, and some are on.
    let canTurnOn: Bool
    let canTurnOff: Bool
    /// All of them are on Today.
    let isPinned: Bool
    /// The folder all of them are in, and whether one of them is in any.
    let folder: String?
    let isInFolder: Bool

    var isSingle: Bool { ids.count == 1 }

    init?(_ triggers: [Trigger], preset: UUID, isRunning: (AutomationEditorID) -> Bool = { _ in false }) {
        guard let first = triggers.first else { return nil }
        ids = triggers.map { AutomationEditorID(preset: preset, trigger: $0.id) }
        let isSingle = triggers.count == 1
        self.isRunning = isSingle && isRunning(ids[0])
        canRun = isSingle && first.canRunEditorSteps
        let working = triggers.filter { $0.valueBindingIssue == nil }
        canTurnOn = working.contains { !$0.isEnabled }
        canTurnOff = working.contains(where: \.isEnabled)
        isPinned = triggers.allSatisfy(\.isFavorite)
        let folders = triggers.map(AutomationFolders.folder(of:))
        folder = folders.allSatisfy { $0 == folders[0] } ? folders[0] : nil
        isInFolder = folders.contains { $0 != nil }
        if isSingle {
            title = first.displayName
            details = [first.aomHasCustomName ? first.input.displayName : nil, first.isEnabled ? nil : "Off"].compactMap { $0 }
        } else {
            title = AutomationWords.automations(triggers.count)
            let on = triggers.filter(\.isEnabled).count
            details = on == 0 ? ["All off"] : on == triggers.count ? ["All on"]
                : ["\(on.formatted()) on", "\((triggers.count - on).formatted()) off"]
        }
    }

    /// The automations as they are now, or nil when one of them is gone from
    /// what the list shows.
    func current(in listed: [Trigger], preset: UUID) -> [Trigger]? {
        let find = Dictionary(listed.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let now = ids.compactMap { $0.preset == preset ? find[$0.trigger] : nil }
        return now.count == ids.count ? now : nil
    }
}

/// How the page says how many there are and what became of them.
enum AutomationWords {
    static func automations(_ count: Int) -> String { count == 1 ? "1 automation" : "\(count.formatted()) automations" }

    /// For the button that deletes, and for Edit ▸ Undo.
    static func delete(_ count: Int) -> String { count == 1 ? "Delete Automation" : "Delete \(count.formatted()) Automations" }

    static func done(_ word: String, _ triggers: [Trigger]) -> String {
        triggers.count == 1 ? "\(word) “\(triggers[0].displayName)”" : "\(word) \(automations(triggers.count))"
    }
}

/// 9.3 (U2): what can be done to automations, said once, as for captures and
/// clips. The bar, the right-click menu, "…", the menu of the table, the keys
/// and VoiceOver of the Automations page are made from it.
@MainActor
struct AutomationActionList {
    struct Page {
        let run: @MainActor (Trigger) -> Void
        let turn: @MainActor ([Trigger], _ on: Bool) -> Void
        let pin: @MainActor ([Trigger], _ on: Bool) -> Void
        let rename: @MainActor (Trigger) -> Void
        let duplicate: @MainActor ([Trigger]) -> Void
        /// Takes it into a selection of several, or out of it. Nil in the
        /// table, which has macOS's own way.
        var choose: (@MainActor (Trigger) -> Void)?
        /// 9.27: the folders there are. Nil takes them out of theirs.
        var folders: [String] = []
        let move: @MainActor ([Trigger], _ folder: String?) -> Void
        let newFolder: @MainActor ([Trigger]) -> Void
        let delete: @MainActor ([Trigger]) -> Void
    }

    let automations: AutomationSelectionSnapshot
    /// Several are being picked and this is one of them.
    var isPicked = false
    let page: Page
    /// The automations as they are now, or nil when one is gone: a menu can
    /// stay open over an edit, a search or a deletion.
    let live: @MainActor () -> [Trigger]?

    var actions: [AOMBarAction] { AOMBarAction.list { action($0) } }
    func actions(only verbs: Set<AOMVerb>) -> [AOMBarAction] { AOMBarAction.list(only: verbs) { action($0) } }

    private func action(_ verb: AOMVerb) -> AOMBarAction? {
        switch verb {
        case .run:
            guard automations.canRun, var run = one(verb, automations.isRunning ? "Running…" : nil,
                                                    key: .init(.return, modifiers: .command), { page.run($0) }) else { return nil }
            run.isEnabled = !automations.isRunning
            // While a step is being edited too.
            run.isBound = true
            return run
        case .turnOn:
            return automations.canTurnOn ? all(verb) { page.turn($0, true) } : nil
        case .turnOff:
            return automations.canTurnOff ? all(verb) { page.turn($0, false) } : nil
        case .pinToToday:
            let isPinned = automations.isPinned
            return all(verb, isPinned ? "Unpin from Today" : nil) { page.pin($0, !isPinned) }
        case .rename:
            return one(verb) { page.rename($0) }
        case .duplicate:
            return all(verb) { page.duplicate($0) }
        case .choose:
            return page.choose.flatMap { choose in one(verb, isPicked ? "Deselect" : nil) { choose($0) } }
        case .moveTo:
            return AOMBarAction(verb, "Move to Folder", choices: folders)
        case .delete:
            return all(verb, automations.isSingle ? nil : AutomationWords.delete(automations.ids.count)) { page.delete($0) }
        default:
            return nil
        }
    }

    /// A new folder first (Finder's New Folder with Selection), then the ones
    /// there are, then out of theirs.
    private var folders: [AOMBarAction] {
        func choice(_ title: String, id: String, symbol: String, isOn: Bool? = nil, startsGroup: Bool = false,
                    _ perform: @escaping @MainActor ([Trigger]) -> Void) -> AOMBarAction {
            .choice(title, id: id, symbol: symbol, isOn: isOn, startsGroup: startsGroup) { [live] in
                if let now = live() { perform(now) }
            }
        }
        var lines = [choice(automations.isSingle ? "New Folder…" : "New Folder with Selection…", id: "folder.new", symbol: "folder.badge.plus") { page.newFolder($0) }]
        for (index, name) in page.folders.enumerated() {
            lines.append(choice(name, id: "folder." + name, symbol: AutomationFolders.symbol(name),
                                isOn: automations.folder == name ? true : nil, startsGroup: index == 0) { page.move($0, name) })
        }
        if automations.isInFolder {
            lines.append(choice("Remove from Folder", id: "folder.none", symbol: "folder.badge.minus", startsGroup: true) { page.move($0, nil) })
        }
        return lines
    }

    private func all(_ verb: AOMVerb, _ title: String? = nil, key: SwiftUI.KeyboardShortcut? = nil,
                     _ perform: @escaping @MainActor ([Trigger]) -> Void) -> AOMBarAction {
        AOMBarAction(verb, title, key: key) { [live] in
            if let now = live() { perform(now) }
        }
    }

    private func one(_ verb: AOMVerb, _ title: String? = nil, key: SwiftUI.KeyboardShortcut? = nil,
                     _ perform: @escaping @MainActor (Trigger) -> Void) -> AOMBarAction? {
        guard automations.isSingle else { return nil }
        return all(verb, title, key: key) { if let trigger = $0.first { perform(trigger) } }
    }
}
