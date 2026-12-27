import Foundation

/// 9.3 (U2, U3): what is chosen in a list, and where its keys are. Every list
/// and gallery where several can be chosen follows these rules and no others.
///
/// A click chooses one, ⌘ adds or takes away one, ⇧ takes all up to it. The
/// arrows do the same. Space starts picking: the arrows and the pointer then
/// only go from one to the next, Space and a click take it or leave it, ⇧Space
/// takes all up to it, and Esc ends it.
public struct AOMListSelection<ID: Hashable>: Equatable {
    /// Where the keys are. While one is chosen, the page shows its details.
    public private(set) var cursor: ID?
    public private(set) var chosen: Set<ID>
    public private(set) var isPicking = false
    /// Where a range begins.
    private var start: ID?

    public init(_ id: ID? = nil) {
        cursor = id
        start = id
        chosen = id.map { [$0] } ?? []
    }

    public init(_ ids: Set<ID>, cursor: ID?) {
        chosen = ids
        self.cursor = cursor
        start = cursor
    }

    /// The only one, or nil while none or several are.
    public var single: ID? { chosen.count == 1 ? chosen.first : nil }
    public func contains(_ id: ID) -> Bool { chosen.contains(id) }
    /// The chosen ones as they are listed.
    public func ids(in order: [ID]) -> [ID] { order.filter(chosen.contains) }

    // MARK: Pointer

    /// `order`: what the list shows now, from the first to the last.
    public mutating func click(_ id: ID, command: Bool = false, shift: Bool = false, in order: [ID]) {
        if shift, let run = run(to: id, in: order) {
            chosen = isPicking || command ? chosen.union(run) : run
            cursor = id
        } else if command || isPicking {
            toggle(id, in: order)
        } else {
            self = Self(id)
        }
    }

    /// A native list has changed its choice itself, by a click, an arrow or
    /// Select All: `ids` is what it says is chosen now. The keys are where it
    /// grew, at the end away from where they were.
    public mutating func adopt(_ ids: Set<ID>, in order: [ID]) {
        // 9.6.2: late news of rows that a filter has taken away since chose what
        // nobody saw, and in an empty list ended AOM.
        let ids = ids.intersection(order)
        guard ids != chosen else { return }
        let before = cursor.flatMap(order.firstIndex(of:)) ?? 0
        let listed = order.indices.filter { ids.contains(order[$0]) }
        let added = listed.filter { !chosen.contains(order[$0]) }
        let end = added.max { abs($0 - before) < abs($1 - before) }
            ?? (cursor.map(ids.contains) == true ? before : listed.min { abs($0 - before) < abs($1 - before) })
        chosen = ids
        cursor = end.map { order[$0] }
        if ids.count < 2 || start.map(ids.contains) != true { start = cursor }
    }

    // MARK: Keys

    /// An arrow, Home or End: to `id`. ⇧ takes everything on the way.
    public mutating func move(to id: ID, extending: Bool = false, in order: [ID]) {
        if extending, let run = run(to: id, in: order) {
            chosen = isPicking ? chosen.union(run) : run
            cursor = id
        } else if isPicking {
            cursor = id
        } else {
            self = Self(id)
        }
    }

    /// "Select" in a menu: picking starts, with `id` among the chosen ones. Nil
    /// takes none yet.
    public mutating func startPicking(with id: ID? = nil) {
        isPicking = true
        guard let id else { return }
        chosen.insert(id)
        (cursor, start) = (id, id)
    }

    /// Space. The first one starts picking with what is chosen already, or with
    /// the first of the list.
    public mutating func pick(extending: Bool = false, in order: [ID]) {
        guard let first = order.first else { return }
        let id = cursor.flatMap { order.contains($0) ? $0 : nil } ?? first
        if !isPicking {
            startPicking(with: id)
        } else if extending, let run = run(to: id, in: order) {
            chosen.formUnion(run)
        } else {
            if chosen.remove(id) == nil { chosen.insert(id) }
            (cursor, start) = (id, id)
        }
    }

    public mutating func chooseAll(in order: [ID]) {
        guard let first = order.first else { return }
        chosen = Set(order)
        if cursor.map(chosen.contains) != true { cursor = first }
        start = cursor
    }

    /// A group of the list, such as the captures of one day: all of them, or
    /// none when they were all chosen. The others stay as they are.
    public mutating func toggleGroup(_ ids: [ID], in order: [ID]) {
        let group = Set(ids)
        if group.isSubset(of: chosen) { chosen.subtract(group) } else { chosen.formUnion(group) }
        if !isPicking, cursor.map(chosen.contains) != true { cursor = order.first(where: chosen.contains) }
        start = cursor
    }

    /// Esc, and the bar's Done. False when nothing was chosen: the key is for
    /// something else then.
    @discardableResult
    public mutating func end() -> Bool {
        guard isPicking || !chosen.isEmpty else { return false }
        self = Self()
        return true
    }

    // MARK: The list changed

    /// A search, a filter or somebody else took rows away. What isn't listed
    /// isn't chosen: Delete must never reach what nobody sees. The keys go on
    /// at the first one that is still chosen. `keepsOne`: a page that always
    /// shows one of them.
    public mutating func reconcile(with order: [ID], keepsOne: Bool = false) {
        let listed = Set(order)
        chosen.formIntersection(listed)
        if cursor.map(listed.contains) != true { cursor = order.first(where: chosen.contains) }
        if start.map(listed.contains) != true { start = cursor }
        if isPicking {
            if order.isEmpty { self = Self() }
        } else if let cursor, !chosen.contains(cursor) {
            self.cursor = order.first(where: chosen.contains)
        }
        if keepsOne, cursor == nil, let first = order.first { self = Self(first) }
    }

    /// `ids` are going, from the list as it still is. One that was chosen by
    /// itself hands on to the row that takes its place; of several the rest
    /// stay, and no neighbour is added to them.
    public mutating func remove(_ ids: Set<ID>, from order: [ID]) {
        let wasAll = !chosen.isEmpty && chosen.isSubset(of: ids)
        let last = order.lastIndex(where: ids.contains)
        let rest = order.filter { !ids.contains($0) }
        reconcile(with: rest)
        guard wasAll, let last, !rest.isEmpty else { return }
        self = Self(order[last...].first { !ids.contains($0) } ?? rest[rest.count - 1])
    }

    // MARK: Helpers

    private mutating func toggle(_ id: ID, in order: [ID]) {
        if chosen.remove(id) == nil {
            chosen.insert(id)
            (cursor, start) = (id, id)
        } else if isPicking {
            (cursor, start) = (id, id)
        } else if cursor == id {
            cursor = order.first(where: chosen.contains)
            start = cursor
        }
    }

    private func run(to id: ID, in order: [ID]) -> Set<ID>? {
        guard let start, let from = order.firstIndex(of: start), let to = order.firstIndex(of: id) else { return nil }
        return Set(order[min(from, to)...max(from, to)])
    }
}

extension AOMListSelection: Sendable where ID: Sendable {}
