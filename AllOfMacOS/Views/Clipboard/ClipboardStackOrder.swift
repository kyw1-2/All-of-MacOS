import AOMCore
import AppKit

/// A captured queue, not a list of clipboard contents. A clip can occur twice;
/// each gesture targets one occurrence in the order that was on screen.
struct ClipboardStackOrder: Equatable, Codable {
    let ids: [UUID]
    let reversed: Bool
    // Identical IDs do not imply the same queue: a duplicate can move,
    // or an old session can be closed and another opened with the same IDs.
    var generation: UInt64 = 0

    enum Edit { case first, last, up, down, remove }

    struct Row {
        let position: Int
        let entry: ClipboardEntry
        var paletteID: String { "stack.\(position).\(entry.id.uuidString)" }
    }

    func rows(in entries: [ClipboardEntry], now: Date = Date()) -> [Row] {
        guard !ids.isEmpty else { return [] }
        let wanted = Set(ids)
        var byID: [UUID: ClipboardEntry] = [:]
        for entry in entries where wanted.contains(entry.id) && !entry.hasExpired(at: now) {
            byID[entry.id] = entry
            if byID.count == wanted.count { break }
        }
        let result: [Row] = ids.enumerated().compactMap { index, id in
            byID[id].map { Row(position: index, entry: $0) }
        }
        return reversed ? Array(result.reversed()) : result
    }

    func destination(for change: Edit, at index: Int) -> Int? {
        guard ids.indices.contains(index) else { return nil }
        let target: Int
        switch change {
        case .first: target = reversed ? ids.count - 1 : 0
        case .last: target = reversed ? 0 : ids.count - 1
        case .up: target = index + (reversed ? 1 : -1)
        case .down: target = index + (reversed ? -1 : 1)
        case .remove: return nil
        }
        return target != index && ids.indices.contains(target) ? target : nil
    }

    func editing(_ change: Edit, at index: Int) -> [UUID]? {
        guard ids.indices.contains(index) else { return nil }
        var result = ids
        let item = result.remove(at: index)
        if case .remove = change { return result }
        guard let target = destination(for: change, at: index) else { return nil }
        result.insert(item, at: target)
        return result
    }
}

/// One queue-only undo. Never retain a payload, replay a paste, edit the
/// destination app or restore a deleted, changed, expired or single-use clip.
struct ClipboardStackReceipt: Equatable {
    let id: UUID
    let version: UUID
    let token = UUID()

    init?(_ entry: ClipboardEntry, now: Date = Date()) {
        guard !entry.pastesOnce, !entry.hasExpired(at: now) else { return nil }
        id = entry.id
        version = entry.contentVersion
    }

    func available(in entries: [ClipboardEntry], now: Date = Date()) -> Bool {
        entries.contains { $0.id == id && $0.contentVersion == version && !$0.pastesOnce && !$0.hasExpired(at: now) }
    }
}

/// These keys are local to the launcher's queue inspector. The floating
/// panel never takes focus and the destination keeps all its editing keys.
enum ClipboardStackKey: Equatable {
    case up, down, putBack

    static func action(code: UInt16, modifiers: NSEvent.ModifierFlags, query: String, actionsOpen: Bool,
                       composing: Bool, editorCanUndo: Bool, editingText: Bool = false) -> Self? {
        guard query.isEmpty, !actionsOpen, !composing, !editingText,
              modifiers.intersection([.command, .option, .control, .shift]) == .command else { return nil }
        switch code {
        case 126: return .up
        case 125: return .down
        case 6 where !editorCanUndo && !modifiers.contains(.function): return .putBack
        default: return nil
        }
    }
}
