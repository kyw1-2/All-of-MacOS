import Foundation

/// The files in a compound file ([MS-CFB]), which a .hwp is. Only for reading;
/// every number in it is doubted, as the file may be cut off or made to harm.
struct HangulCompoundFile {
    static let signature: [UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]

    private struct Stream { let start: UInt32, size: Int }

    private let bytes: [UInt8]
    private let sector: Int, small: Int, cutoff: Int
    private var next: [UInt32] = []
    private var nextSmall: [UInt32] = []
    private var smalls: [UInt8] = []
    private var streams: [String: Stream] = [:]

    /// The paths of its files, as "BodyText/Section0".
    var paths: [String] { Array(streams.keys) }

    init(_ data: Data) throws {
        bytes = [UInt8](data)
        guard bytes.count >= 512, bytes.starts(with: Self.signature) else { throw HangulDocument.Failure.notHangul }
        let shift = Int(bytes.le16(30)), smallShift = Int(bytes.le16(32))
        guard shift == 9 || shift == 12, smallShift == 6 else { throw HangulDocument.Failure.damaged }
        sector = 1 << shift
        small = 1 << smallShift
        cutoff = Int(bytes.le32(56))
        let count = max(0, bytes.count / sector)

        // Where the table of sectors lies: 109 in the header, the rest in a chain.
        var tables = (0..<109).map { bytes.le32(76 + 4 * $0) }
        var more = bytes.le32(68), seen = Set<UInt32>()
        while Self.isSector(more) {
            guard seen.insert(more).inserted else { throw HangulDocument.Failure.damaged }
            let part = try self.part(more)
            let numbers = stride(from: 0, to: sector, by: 4).map { bytes.le32(part.lowerBound + $0) }
            tables += numbers.dropLast()
            more = numbers[numbers.count - 1]
        }
        for table in tables where Self.isSector(table) {
            guard next.count <= count + sector else { throw HangulDocument.Failure.damaged }
            let part = try self.part(table)
            next += stride(from: 0, to: sector, by: 4).map { bytes.le32(part.lowerBound + $0) }
        }

        let directory = try chain(from: bytes.le32(48), upTo: bytes.count)
        try findStreams(directory)
        if Self.isSector(bytes.le32(60)) {
            let table = try chain(from: bytes.le32(60), upTo: bytes.count)
            nextSmall = stride(from: 0, to: table.count - table.count % 4, by: 4).map { table.le32($0) }
        }
    }

    /// A file's bytes, or nil when there is none of that name.
    func file(_ path: String) throws -> [UInt8]? {
        guard let stream = streams[path] else { return nil }
        guard stream.size > 0 else { return [] }
        guard stream.size <= bytes.count else { throw HangulDocument.Failure.damaged }
        var found: [UInt8]
        if stream.size >= cutoff {
            found = try chain(from: stream.start, upTo: stream.size)
        } else {
            found = []
            var at = stream.start, visited = Set<UInt32>()
            while Self.isSector(at), found.count < stream.size {
                let low = Int(at) * small
                guard low + small <= smalls.count, Int(at) < nextSmall.count, visited.insert(at).inserted else {
                    throw HangulDocument.Failure.damaged
                }
                found += smalls[low..<(low + small)]
                at = nextSmall[Int(at)]
            }
        }
        guard found.count >= stream.size else { throw HangulDocument.Failure.damaged }
        found.removeLast(found.count - stream.size)
        return found
    }

    private static func isSector(_ number: UInt32) -> Bool { number < 0xFFFF_FFFA }

    private func part(_ number: UInt32) throws -> Range<Int> {
        let low = (Int(number) + 1) * sector
        guard low + sector <= bytes.count else { throw HangulDocument.Failure.damaged }
        return low..<(low + sector)
    }

    /// Ends at `most` bytes, so a chain that bites its tail ends as well.
    private func chain(from start: UInt32, upTo most: Int) throws -> [UInt8] {
        var found: [UInt8] = []
        var at = start, visited = Set<UInt32>()
        while Self.isSector(at), found.count < most {
            // The last sector of a file may be cut short.
            let low = (Int(at) + 1) * sector
            guard low < bytes.count, Int(at) < next.count, visited.insert(at).inserted else { throw HangulDocument.Failure.damaged }
            found += bytes[low..<min(bytes.count, low + sector)]
            at = next[Int(at)]
        }
        return found
    }

    private mutating func findStreams(_ directory: [UInt8]) throws {
        let count = directory.count / 128
        guard count > 0 else { throw HangulDocument.Failure.damaged }
        let root = bytes.le32(48)
        guard Self.isSector(root) else { throw HangulDocument.Failure.damaged }
        smalls = try chain(from: directory.le32(116), upTo: min(bytes.count, max(0, Int(directory.le32(120)))))

        var seen = Set<Int>()
        var waiting: [(entry: UInt32, folder: String)] = [(directory.le32(76), "")]
        while let (entry, folder) = waiting.popLast() {
            let index = Int(entry), at = index * 128
            guard index < count, seen.insert(index).inserted else { continue }
            let length = min(64, Int(directory.le16(at + 64)))
            let units = stride(from: 0, to: max(0, length - 2), by: 2).map { directory.le16(at + $0) }
            let path = folder + String(decoding: units, as: UTF16.self)
            // A chain of nested storage entries otherwise retains every
            // growing prefix in the pending sibling list.
            guard path.utf8.count <= 4096 else { throw HangulDocument.Failure.tooLarge }
            waiting.append((directory.le32(at + 68), folder))
            waiting.append((directory.le32(at + 72), folder))
            switch directory[at + 66] {
            case 1: waiting.append((directory.le32(at + 76), path + "/"))
            case 2: streams[path] = Stream(start: directory.le32(at + 116), size: Int(directory.le32(at + 120)))
            default: break
            }
        }
    }
}

extension [UInt8] {
    /// Little-endian numbers; past the end they are 0.
    func le16(_ at: Int) -> UInt16 { at >= 0 && at + 2 <= count ? UInt16(self[at]) | UInt16(self[at + 1]) << 8 : 0 }
    func le32(_ at: Int) -> UInt32 { UInt32(le16(at)) | UInt32(le16(at + 2)) << 16 }
}
