import Foundation

/// 9.5: what an SSD keeps about itself: the health log every NVMe disk has
/// (NVM Express base specification, log page 02h). Pure.
public struct DiskHealth: Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let isInternal: Bool
    /// Bits the disk sets when something is wrong with it.
    public let warnings: UInt8
    public let celsius: Int?
    /// What is left of the cells kept in reserve, and when the disk calls it too little.
    public let sparePercent: Int
    public let spareLimit: Int
    /// Of the writing it was made for. It goes past 100 on a disk that lives longer.
    public let usedPercent: Int
    public let bytesRead: Double
    public let bytesWritten: Double
    public let timesOn: UInt64
    public let hoursOn: UInt64
    public let badShutdowns: UInt64
    /// Data the disk couldn't read back.
    public let mediaErrors: UInt64

    public static let logSize = 512

    /// Nil when the log is short or empty, as some adapters answer.
    public init?(log: [UInt8], id: String, name: String, isInternal: Bool) {
        guard log.count >= Self.logSize, log[0..<192].contains(where: { $0 != 0 }) else { return nil }
        /// The numbers are 16 bytes long; no disk needs more than the first 8.
        func number(_ offset: Int) -> UInt64 { (0..<8).reduce(0) { $0 | UInt64(log[offset + $1]) << (8 * UInt64($1)) } }
        (self.id, self.name, self.isInternal) = (id, name, isInternal)
        warnings = log[0]
        let kelvin = Int(log[1]) | Int(log[2]) << 8
        celsius = (200...400).contains(kelvin) ? kelvin - 273 : nil
        (sparePercent, spareLimit, usedPercent) = (Int(log[3]), Int(log[4]), Int(log[5]))
        // Counted in thousands of 512 bytes.
        bytesRead = Double(number(32)) * 512_000
        bytesWritten = Double(number(48)) * 512_000
        (timesOn, hoursOn, badShutdowns, mediaErrors) = (number(112), number(128), number(144), number(160))
    }

    public enum Verdict: Equatable, Sendable {
        case good
        case watch(String)
        case replace(String)
    }

    /// What it comes to, the worst first.
    public var verdict: Verdict {
        if warnings & 0x08 != 0 { return .replace("The disk can only be read now. Copy what is on it") }
        if warnings & 0x04 != 0 { return .replace("The disk says it is no longer reliable. Copy what is on it") }
        if warnings & 0x01 != 0 || (spareLimit > 0 && sparePercent < spareLimit) { return .replace("Hardly any spare cells are left. Copy what is on it") }
        if mediaErrors > 0 { return .watch("Some data couldn’t be read back. Keep a backup") }
        if usedPercent >= 100 { return .watch("It wrote as much as it was made for. It may go on for long, with a backup") }
        if usedPercent >= 80 { return .watch("Most of the writing it was made for is done") }
        if warnings & 0x02 != 0 { return .watch("It is too hot or too cold just now") }
        return .good
    }

    public var lifeLeft: Int { max(0, 100 - usedPercent) }
}

/// A disk that keeps quiet about its health, by name.
public struct SilentDisk: Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public init(id: String, name: String) { (self.id, self.name) = (id, name) }
}
