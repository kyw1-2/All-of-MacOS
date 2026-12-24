import Foundation

/// 9.3 (U3): how a table is sorted: by nothing (its own order), or by one
/// column. Pressing a column's title goes up, down, then back to its own order.
public struct AOMColumnSort<Column: Hashable & Sendable>: Equatable, Sendable {
    public private(set) var column: Column?
    public private(set) var isDescending = false

    public init() {}

    public mutating func press(_ pressed: Column) {
        switch (column == pressed, isDescending) {
        case (false, _): (column, isDescending) = (pressed, false)
        case (true, false): isDescending = true
        case (true, true): self = Self()
        }
    }

    /// `rows` as they are to be shown; those that are equal keep their order.
    public func applied<Row>(to rows: [Row], _ compare: (_ column: Column, _ a: Row, _ b: Row) -> ComparisonResult) -> [Row] {
        guard let column else { return rows }
        let wanted: ComparisonResult = isDescending ? .orderedDescending : .orderedAscending
        return rows.enumerated().sorted { a, b in
            let result = compare(column, a.element, b.element)
            return result == .orderedSame ? a.offset < b.offset : result == wanted
        }.map(\.element)
    }
}

public extension Comparable {
    func compared(to other: Self) -> ComparisonResult {
        self == other ? .orderedSame : self < other ? .orderedAscending : .orderedDescending
    }
}

/// What a list of files can be sorted by. Folders stay in front of the files.
public enum AOMFileColumn: String, CaseIterable, Sendable {
    case name, size, modified

    public var title: String {
        switch self {
        case .name: "Name"
        case .size: "Size"
        case .modified: "Modified"
        }
    }

    public struct Facts {
        public let name: String, isFolder: Bool, size: Int64, modified: Date?

        public init(name: String, isFolder: Bool, size: Int64, modified: Date?) {
            (self.name, self.isFolder, self.size, self.modified) = (name, isFolder, size, modified)
        }
    }

    public static func sorted<Row>(_ rows: [Row], by sort: AOMColumnSort<Self>, _ facts: (Row) -> Facts) -> [Row] {
        guard sort.column != nil else { return rows }
        let all = rows.map { (row: $0, facts: facts($0)) }
        return [true, false].flatMap { folders in
            sort.applied(to: all.filter { $0.facts.isFolder == folders }) { column, a, b in
                switch column {
                case .name: a.facts.name.localizedStandardCompare(b.facts.name)
                // A folder's size isn't known.
                case .size: folders ? .orderedSame : a.facts.size.compared(to: b.facts.size)
                case .modified: (a.facts.modified ?? .distantPast).compared(to: b.facts.modified ?? .distantPast)
                }
            }.map(\.row)
        }
    }
}
