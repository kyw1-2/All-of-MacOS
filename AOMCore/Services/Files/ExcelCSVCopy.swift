import Foundation

public enum ExcelCSVCopy {
    public static let maximumBytes = 200_000_000
    public enum Encoding: String, Sendable {
        case utf8, cp949, utf16LE, utf16BE
    }

    public enum Conversion: Equatable, Sendable {
        case alreadyCompatible
        case converted(Data, Encoding)
    }

    public enum Outcome: Equatable, Sendable {
        case alreadyCompatible
        case created(URL, Encoding)
    }

    public enum Failure: LocalizedError, Equatable {
        case unknownEncoding, tooLarge, onlineOnly, unreadable, changed, cannotWrite, cancelled
        public var errorDescription: String? { nil }
    }

    public static func convert(_ data: Data) throws -> Conversion { fatalError() }
    /// Destination defaults to the original's folder. Retry cannotWrite with another folder.
    public static func makeCopy(of source: URL, in folder: URL? = nil) async throws -> Outcome { fatalError() }
}
