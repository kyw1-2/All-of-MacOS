import Foundation

public struct SelectionTotal: Equatable, Sendable {
    public static let maximumLength = 20_000
    public let total: Decimal
    public let count: Int
    public let average: Decimal
    public let formattedTotal: String
    public let formattedAverage: String

    public init(total: Decimal, count: Int, average: Decimal, formattedTotal: String, formattedAverage: String) {
        self.total = total
        self.count = count
        self.average = average
        self.formattedTotal = formattedTotal
        self.formattedAverage = formattedAverage
    }

    public static func parse(_ text: String, locale: Locale = .current) -> SelectionTotal? { nil }
}
