import Foundation

public struct MarkdownCellTable: Equatable, Sendable {
    public let rows: [[String]]
    public init(rows: [[String]]) { self.rows = rows }

    public static func parse(_ text: String) throws -> MarkdownCellTable { fatalError() }
    public var tsv: String { fatalError() }
    public var html: String { fatalError() }
    public func representations() -> (tsv: String, html: String) { (tsv, html) }
}
