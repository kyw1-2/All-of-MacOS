import CoreGraphics
import Foundation

/// 9.8 (Receipt Rows): what a printed receipt says, as one row of a spreadsheet.
public enum ReceiptField: String, CaseIterable, Sendable {
    case date, merchant, amount, currency

    public var title: String {
        switch self {
        case .date: "Date"
        case .merchant: "Merchant"
        case .amount: "Amount"
        case .currency: "Currency"
        }
    }
}

/// A line as it was read; the box is normalised, from the bottom left.
public struct ReceiptLine: Equatable, Sendable {
    public var text: String
    public var box: CGRect

    public init(_ text: String, box: CGRect = .zero) {
        self.text = text
        self.box = box
    }
}

public struct ReceiptCandidate: Equatable, Sendable {
    /// As the row holds it: "2026-12-28", "11000", "KRW".
    public var value: String
    /// The line it stands in.
    public var line: ReceiptLine

    public init(value: String, line: ReceiptLine) {
        self.value = value
        self.line = line
    }
}

public struct ReceiptRow: Identifiable, Equatable, Sendable {
    public enum Note: String, Sendable {
        /// Says refund or cancelled: the sign is the person's to set.
        case refund
        /// Looks like two receipts on one page.
        case several
        /// Nothing could be read.
        case unreadable
    }

    public var id: UUID
    /// From 0.
    public var page: Int
    public var values: [ReceiptField: String]
    /// Every value the page offers for a field, the likeliest first.
    public var candidates: [ReceiptField: [ReceiptCandidate]]
    /// Fields that need a look: missing, or more than one answer.
    public var doubts: Set<ReceiptField>
    public var notes: Set<Note>
    public var isLeftOut: Bool

    public init(id: UUID = UUID(), page: Int, values: [ReceiptField: String] = [:], candidates: [ReceiptField: [ReceiptCandidate]] = [:],
                doubts: Set<ReceiptField> = [], notes: Set<Note> = [], isLeftOut: Bool = false) {
        self.id = id
        self.page = page
        self.values = values
        self.candidates = candidates
        self.doubts = doubts
        self.notes = notes
        self.isLeftOut = isLeftOut
    }

    /// Nothing in doubt, every value valid, and not left out.
    public var isReady: Bool { false }
}

public enum ReceiptFields {
    public static func read(_ lines: [ReceiptLine], page: Int, id: UUID = UUID()) -> ReceiptRow { ReceiptRow(id: id, page: page) }

    /// What the person typed or picked settles that field.
    public static func setting(_ field: ReceiptField, to text: String, in row: ReceiptRow) -> ReceiptRow { row }

    /// Why a value can't be used, in a few words; nil when it can.
    public static func problem(_ field: ReceiptField, _ text: String) -> String? { nil }

    /// Date, merchant, amount and currency of the ready rows, in page order.
    /// No cell begins a formula in a spreadsheet.
    public static func table(_ rows: [ReceiptRow], header: Bool) -> RecognizedTable { RecognizedTable([]) }
}
