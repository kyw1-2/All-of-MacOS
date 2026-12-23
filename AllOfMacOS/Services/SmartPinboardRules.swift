import AOMCore
import Foundation

/// 8.15 (feature spec C02): the Smart Rules of every pinboard, kept beside
/// the clipboard settings. A rule only pins a new copy that is on no
/// pinboard yet, so it never moves something the person filed by hand.
@MainActor
final class SmartPinboardRuleStore: ObservableObject {
    static let shared = SmartPinboardRuleStore()
    static let defaultsKey = "AOMSmartPinboardRules"

    @Published private(set) var rules: [SmartPinboardRule]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.defaultsKey),
           let saved = try? JSONDecoder().decode([SmartPinboardRule].self, from: data) {
            rules = saved
        } else {
            rules = []
        }
    }

    func rules(for boardID: UUID) -> [SmartPinboardRule] { rules.filter { $0.boardID == boardID } }

    /// Replaces one board's rules, keeping the others and their order.
    func setRules(_ boardRules: [SmartPinboardRule], for boardID: UUID) {
        var next = rules.filter { $0.boardID != boardID }
        next.append(contentsOf: boardRules.map { var rule = $0; rule.boardID = boardID; return rule })
        save(next)
    }

    /// Drops the rules of pinboards that no longer exist.
    func prune(keeping boards: [ClipboardPinboard]) {
        let ids = Set(boards.map(\.id))
        let kept = rules.filter { ids.contains($0.boardID) }
        if kept != rules { save(kept) }
    }

    private func save(_ next: [SmartPinboardRule]) {
        rules = next
        if let data = try? JSONEncoder().encode(next) { defaults.set(data, forKey: Self.defaultsKey) }
    }

    static func candidate(_ entry: ClipboardEntry, isSecret: Bool) -> SmartPinboardCandidate {
        SmartPinboardCandidate(kind: entry.kind, text: entry.text, sourceName: entry.sourceName,
                               sourceBundleID: entry.sourceBundleID, isSecret: isSecret)
    }
}

extension ClipboardStore {
    /// Pins a just-captured copy to the pinboards its Smart Rules choose.
    func fileBySmartRules(_ entryID: UUID, rules: SmartPinboardRuleStore = .shared) {
        guard !rules.rules.isEmpty, let entry = entries.first(where: { $0.id == entryID }),
              entry.pinboardIDs.isEmpty else { return }
        let live = rules.rules.filter { rule in boards.contains { $0.id == rule.boardID } }
        let candidate = SmartPinboardRuleStore.candidate(entry, isSecret: ClipboardIntelligence.shared.itemClass(entry) == .secret)
        let targets = SmartPinboardEngine.boards(for: candidate, rules: live, firstMatchOnly: settings.onePinboardPerItem)
        for board in targets { pin(entryID: entryID, boardID: board) }
    }

    /// The history copies (on no pinboard) that a board's rules would file.
    /// 9.2 (re-review 04-30): all of them, looked through off the main thread;
    /// it stopped at the newest 200 and didn't say so.
    func smartRuleMatches(_ boardRules: [SmartPinboardRule]) async -> Set<UUID> {
        guard !boardRules.isEmpty else { return [] }
        let loose = entries.filter { $0.pinboardIDs.isEmpty }
        let candidates = loose.map { (id: $0.id, copy: SmartPinboardRuleStore.candidate($0, isSecret: false)) }
        let matched = await Task.detached(priority: .userInitiated) {
            Set(candidates.filter { item in
                boardRules.contains { SmartPinboardEngine.verdict($0, item.copy) == .matched }
            }.map(\.id))
        }.value
        // Whether a copy is a secret is known here, and asked only of a match.
        var found: Set<UUID> = []
        for entry in loose where matched.contains(entry.id) {
            if ClipboardIntelligence.shared.itemClass(entry) != .secret { found.insert(entry.id) }
            if found.count % 50 == 49 { await Task.yield() }
        }
        return found
    }
}
