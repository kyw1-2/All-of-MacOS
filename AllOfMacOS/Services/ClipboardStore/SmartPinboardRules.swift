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

    nonisolated static func candidate(_ entry: ClipboardEntry) -> SmartPinboardCandidate {
        SmartPinboardCandidate(kind: entry.kind, text: entry.text, sourceName: entry.sourceName,
                               sourceBundleID: entry.sourceBundleID)
    }
}

/// What a board's rules find in History. Pure.
struct SmartPinboardPlan: Equatable, Sendable {
    /// On no pinboard: these would be pinned.
    var loose: Set<UUID> = []
    var here = 0
    var elsewhere = 0

    var button: String { loose.isEmpty ? "Pin Matching Copies" : loose.count == 1 ? "Pin 1 Copy" : "Pin \(loose.count) Copies" }

    var note: String {
        guard !loose.isEmpty || here + elsewhere > 0 else { return "No copies in History match" }
        let others = [here > 0 ? "\(here) already here" : nil, elsewhere > 0 ? "\(elsewhere) on other pinboards, left there" : nil].compactMap { $0 }
        return others.joined(separator: " · ")
    }
}

extension ClipboardStore {
    /// Pins a just-captured copy to the pinboards its Smart Rules choose.
    func fileBySmartRules(_ entryID: UUID, rules: SmartPinboardRuleStore = .shared) {
        guard !rules.rules.isEmpty, let entry = entries.first(where: { $0.id == entryID }),
              entry.pinboardIDs.isEmpty else { return }
        let live = rules.rules.filter { rule in boards.contains { $0.id == rule.boardID } }
        let candidate = SmartPinboardRuleStore.candidate(entry)
        let targets = SmartPinboardEngine.boards(for: candidate, rules: live, firstMatchOnly: settings.onePinboardPerItem)
        for board in targets { pin(entryID: entryID, boardID: board) }
    }

    /// The history copies (on no pinboard) that a board's rules would file.
    /// 9.2 (re-review 04-30): all of them, looked through off the main thread;
    /// it stopped at the newest 200 and didn't say so.
    func smartRuleMatches(_ boardRules: [SmartPinboardRule]) async -> Set<UUID> {
        await smartRulePlan(boardRules, boardID: UUID()).loose
    }

    /// 9.5.9: the same, with how many match and are on the board, or on
    /// another one, where they stay.
    func smartRulePlan(_ boardRules: [SmartPinboardRule], boardID: UUID) async -> SmartPinboardPlan {
        guard !boardRules.isEmpty else { return SmartPinboardPlan() }
        let entries = entries
        return await Task.detached(priority: .userInitiated) {
            var plan = SmartPinboardPlan()
            for entry in entries {
                let copy = SmartPinboardRuleStore.candidate(entry)
                guard boardRules.contains(where: { SmartPinboardEngine.verdict($0, copy) == .matched }) else { continue }
                if entry.pinboardIDs.isEmpty { plan.loose.insert(entry.id) }
                else if entry.pinboardIDs.contains(boardID) { plan.here += 1 }
                else { plan.elsewhere += 1 }
            }
            return plan
        }.value
    }

    /// Pins what the plan found and nobody put anywhere since. Those it pinned.
    func pin(_ plan: SmartPinboardPlan, boardID: UUID) -> Set<UUID> {
        let ids = Set(entries.filter { plan.loose.contains($0.id) && $0.pinboardIDs.isEmpty }.map(\.id))
        return pin(entryIDs: ids, boardID: boardID) > 0 ? ids : []
    }

    /// Undo of that: only those still where it put them.
    func unfile(_ ids: Set<UUID>, boardID: UUID) {
        restorePinboards(Dictionary(uniqueKeysWithValues: entries.filter { ids.contains($0.id) && $0.pinboardIDs == [boardID] }.map { ($0.id, []) }))
    }
}
